{*******************************************************************************
  Unit Name: Controllers.BaseU
  Purpose: Base controller providing l10n, HTMX, flash, and current-user plumbing

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TBaseController, the shared ancestor for every FFCompanion DMVC
    controller. OnBeforeAction loads the localised JSON catalogue, detects the
    preferred language, marks HTMX fragment vs. full-page rendering, and pulls
    the current user from the session. Helpers wrap flash messages, HTMX
    redirects, and a thin RenderPage shim.

    The current_user wiring is a placeholder: Phase 3 will populate
    Session['user_id'] / Session['username'] via the auth controller.

  Dependencies:
    - DMVCFramework (MVCFramework, MVCFramework.Commons, MVCFramework.HTMX)
    - JsonDataObjects
    - AppConfigU
*******************************************************************************}

unit Controllers.BaseU;

interface

uses
  MVCFramework, MVCFramework.Commons, JsonDataObjects,
  Models.AdventureU;

type
  /// <summary>
  ///   Abstract base for all FFCompanion controllers. Adds l10n loading,
  ///   HTMX detection, flash messaging via HX-Trigger, and session-backed
  ///   current-user resolution. Inherit from this instead of TMVCController.
  /// </summary>
  TBaseController = class(TMVCController)
  strict private
    FL10n: TJsonObject;
    FCurrentUserId: Int64;
    FCurrentUsername: string;
  protected
    /// <summary>
    ///   Loads the per-request localisation catalogue, populates ViewData
    ///   (l10n, current_lang, ispage, current_user) and reads the current
    ///   user from the session. Invoked by DMVC before every action.
    /// </summary>
    procedure OnBeforeAction(AContext: TWebContext;
      const AActionName: string; var AHandled: Boolean); override;

    /// <summary>
    ///   Emits an HX-Trigger event named "showFlash" carrying type and message
    ///   for the client-side flash notification handler in static/js/app.js.
    /// </summary>
    /// <param name="AType">One of success, error, info, warning.</param>
    /// <param name="AMessage">Already-localised message to display.</param>
    procedure Flash(const AType, AMessage: string);

    /// <summary>
    ///   Aborts the request when no user is bound to the session. For HTMX
    ///   requests, raises 401 with an HX-Redirect header pointing at /login
    ///   (HTMX honours HX-Redirect on any status). For regular browser
    ///   requests, issues a 302 redirect to /login, since browsers do not
    ///   follow Location headers on 401 responses.
    /// </summary>
    procedure RequireLogin;

    /// <summary>True when the current request carries the HX-Request header.</summary>
    function IsHTMXRequest: Boolean;

    /// <summary>Thin wrapper around RenderView for symmetry with the layout chrome.</summary>
    function RenderPage(const AViewName: string): string;

    /// <summary>
    ///   Looks up a localised string in the catalogue loaded for the current
    ///   request. Use this when a controller needs the translated text of an
    ///   l10n key (e.g. for ViewData passed to a template).
    /// </summary>
    /// <param name="AKey">l10n key (must exist in both de.json and en.json).</param>
    /// <returns>Translated text, or empty string when the key is absent.</returns>
    function L10n(const AKey: string): string;

    /// <summary>
    ///   Loads an adventure of the current user. Otherwise responds with 404
    ///   (never 403, so ids of other users do not leak) and returns False.
    /// </summary>
    function TryLoadOwnedAdventure(AAdvId: Int64;
      out AAdv: TAdventure): Boolean;

    /// <summary>
    ///   Sends HTMX client events. Non-ASCII characters are escaped because
    ///   HTTP headers cannot carry them reliably.
    /// </summary>
    /// <param name="AJson">JSON object: event name -> detail.</param>
    procedure SendTriggers(const AJson: string);

    /// <summary>Responds with an error status and a notification fragment.</summary>
    procedure RenderError(AStatus: Integer; const AMessage: string);

    /// <summary>Reads the raw remember-me token from the request cookie ('' if absent).</summary>
    function ReadRememberCookie: string;

    /// <summary>
    ///   Writes the persistent remember-me cookie (HttpOnly, SameSite=Lax,
    ///   Secure behind an HTTPS proxy, 30-day retention).
    /// </summary>
    procedure SetRememberCookie(const ARawToken: string);

    /// <summary>Expires the remember-me cookie on the client.</summary>
    procedure ClearRememberCookie;

    /// <summary>Issues a fresh remember-me token for the user and sets the cookie.</summary>
    procedure IssueRememberCookie(AUserId: Int64);

    /// <summary>Revokes the current remember-me token (DB + cookie). Logout helper.</summary>
    procedure RevokeRememberCookie;

    /// <summary>
    ///   When no live session user is present, attempts to restore the session
    ///   from the persistent remember-me cookie. Rotates the token only on
    ///   non-HTMX navigations to avoid a race on concurrent HTMX fan-out.
    /// </summary>
    procedure TryRehydrateFromRememberCookie(AContext: TWebContext);

    /// <summary>Numeric id of the logged-in user; 0 when anonymous.</summary>
    property CurrentUserId: Int64 read FCurrentUserId;

    /// <summary>Username of the logged-in user; empty when anonymous.</summary>
    property CurrentUsername: string read FCurrentUsername;
  public
    destructor Destroy; override;
  end;

implementation

uses
  System.SysUtils, System.IOUtils, System.DateUtils, System.NetEncoding, System.StrUtils,
  Web.HTTPApp,
  MVCFramework.Logger, MVCFramework.HTMX,
  AppConfigU,
  Services.AssetVersionU, SafeRedirectU, Services.RememberTokenU,
  Repositories.UsersU, Repositories.AdventuresU, Models.UserU;

resourcestring
  SL10nFileNotFound = 'Translation file not found, falling back to default: %s';
  SNotAuthenticated = 'Authentication required';
  SAdventureGone = 'Adventure not found.';

const
  CMainConnection   = 'FFMain';   // matches the FireDAC def used by controllers
  COOKIE_REMEMBER   = 'ff_remember';
  COOKIE_TTL_DAYS   = 30;

destructor TBaseController.Destroy;
begin
  FL10n.Free;
  inherited;
end;

procedure TBaseController.OnBeforeAction(AContext: TWebContext;
  const AActionName: string; var AHandled: Boolean);
var
  LPrefLang, LFName, LUid: string;
  LCurrentUser: TJsonObject;
begin
  inherited;

  // HTMX detection: templates use {{if ispage}} to skip layout chrome on
  // partial fragment responses.
  ViewData['ispage'] := not AContext.Request.IsHTMX;

  // Language detection chain: ?lang query, Accept-Language, configured default.
  LPrefLang := AContext.Request.QueryStringParam('lang');
  if LPrefLang.IsEmpty then
    LPrefLang := AContext.Request.ClientPreferredLanguage;
  if LPrefLang.IsEmpty then
    LPrefLang := TAppConfig.DefaultLanguage
  else
    LPrefLang := LPrefLang.Split(['-'])[0]; // de-DE -> de

  LFName := TPath.Combine(TAppConfig.AppPath,
    TPath.Combine('l10n', LPrefLang + '.json'));
  if not TFile.Exists(LFName) then
  begin
    LogW(Format(SL10nFileNotFound, [LFName]));
    LFName := TPath.Combine(TAppConfig.AppPath,
      TPath.Combine('l10n', TAppConfig.DefaultLanguage + '.json'));
  end;

  FreeAndNil(FL10n);
  FL10n := TJsonObject(TJsonObject.ParseFromFile(LFName));
  ViewData['l10n'] := FL10n;
  ViewData['current_lang'] := LPrefLang;

  // Expose the app version to every full page and HTMX fragment so the footer
  // (and any future surface) can render it without per-controller wiring.
  ViewData['app_version'] := TAppConfig.AppVersion;
  // Appended to all static URLs, see Services.AssetVersionU.
  ViewData['asset_version'] := TAssetVersion.Current;

  // Current user from session (populated by AuthController in Phase 3).
  FCurrentUserId := 0;
  FCurrentUsername := '';
  if AContext.SessionStarted then
  begin
    LUid := Session['user_id'];
    if not LUid.IsEmpty then
    begin
      FCurrentUserId := StrToInt64Def(LUid, 0);
      FCurrentUsername := Session['username'];
      LCurrentUser := TJsonObject.Create;
      LCurrentUser.S['username'] := FCurrentUsername;
      ViewData['current_user'] := LCurrentUser;
    end;
  end;

  // Durable login: fall back to the persistent remember-me token. Skip on the
  // logout endpoint so logging out does not first re-establish (and rotate)
  // the very session being torn down, which would orphan a freshly issued
  // token row.
  if (FCurrentUserId = 0) and
     not SameText(AContext.Request.PathInfo, '/logout') then
    TryRehydrateFromRememberCookie(AContext);
end;

procedure TBaseController.Flash(const AType, AMessage: string);
var
  LObj, LFlash: TJsonObject;
begin
  LObj := TJsonObject.Create;
  try
    LFlash := LObj.O['showFlash'];
    LFlash.S['type'] := AType;
    LFlash.S['message'] := AMessage;
    SendTriggers(LObj.ToJSON);
  finally
    LObj.Free;
  end;
end;

procedure TBaseController.SendTriggers(const AJson: string);
var
  LChar: Char;
  LText: TStringBuilder;
begin
  LText := TStringBuilder.Create;
  try
    for LChar in AJson do
      if Ord(LChar) > 126 then
        LText.Append('\u').Append(IntToHex(Ord(LChar), 4))
      else
        LText.Append(LChar);
    Context.Response.SetCustomHeader('HX-Trigger', LText.ToString);
  finally
    LText.Free;
  end;
end;

procedure TBaseController.RenderError(AStatus: Integer; const AMessage: string);
begin
  Context.Response.StatusCode := AStatus;
  Render('<div class="notification is-danger">' +
    TNetEncoding.HTML.Encode(AMessage) + '</div>');
end;

function TBaseController.TryLoadOwnedAdventure(AAdvId: Int64;
  out AAdv: TAdventure): Boolean;
var
  LRepo: TAdventuresRepo;
begin
  LRepo := TAdventuresRepo.Create(CMainConnection);
  try
    Result := LRepo.TryGetById(AAdvId, AAdv)
      and (AAdv.UserId = CurrentUserId);
  finally
    LRepo.Free;
  end;
  if not Result then
  begin
    Context.Response.StatusCode := HTTP_STATUS.NotFound;
    Render(SAdventureGone);
  end;
end;

procedure TBaseController.RequireLogin;
var
  LNext, LTarget: string;
begin
  if FCurrentUserId <> 0 then
    Exit;

  if IsHTMXRequest then
    LNext := SanitizeNextUrl(PathFromUrl(Context.Request.HXGetCurrentUrl))
  else
    LNext := SanitizeNextUrl(Context.Request.PathInfo +
      IfThen(Context.Request.QueryString <> '', '?' + Context.Request.QueryString, ''));

  LTarget := '/login?expired=1&next=' + TNetEncoding.URL.Encode(LNext);

  if IsHTMXRequest then
    Context.Response.HXSetRedirect(LTarget)
  else
    Context.Response.SetCustomHeader('Location', LTarget);

  // Abort the action so it cannot continue and overwrite the redirect status
  // (e.g. a not-found lookup setting 404). The redirect header set above
  // survives exception rendering: HTMX honours HX-Redirect, and a browser
  // follows the Location on the 302.
  if IsHTMXRequest then
    raise EMVCException.Create(HTTP_STATUS.Unauthorized, SNotAuthenticated)
  else
    raise EMVCException.Create(HTTP_STATUS.Found, SNotAuthenticated);
end;

function TBaseController.IsHTMXRequest: Boolean;
begin
  Result := Context.Request.IsHTMX;
end;

function TBaseController.ReadRememberCookie: string;
begin
  Result := Context.Request.Cookie(COOKIE_REMEMBER);
end;

procedure TBaseController.SetRememberCookie(const ARawToken: string);
var
  LCookie: TCookie;
begin
  LCookie := Context.Response.Cookies.Add;
  LCookie.Name := COOKIE_REMEMBER;
  LCookie.Value := ARawToken;
  LCookie.Path := '/';
  // Browser retention only; the authoritative expiry is the server-side row.
  LCookie.Expires := IncDay(Now, COOKIE_TTL_DAYS);
  LCookie.HttpOnly := True;
  LCookie.SameSite := 'Lax';
  LCookie.Secure :=
    SameText(Context.Request.Headers['X-Forwarded-Proto'], 'https');
end;

procedure TBaseController.ClearRememberCookie;
var
  LCookie: TCookie;
begin
  LCookie := Context.Response.Cookies.Add;
  LCookie.Name := COOKIE_REMEMBER;
  LCookie.Value := '';
  LCookie.Path := '/';
  LCookie.Expires := EncodeDate(2000, 1, 1);   // in the past -> delete
  LCookie.HttpOnly := True;
  LCookie.SameSite := 'Lax';
  LCookie.Secure :=
    SameText(Context.Request.Headers['X-Forwarded-Proto'], 'https');
end;

procedure TBaseController.IssueRememberCookie(AUserId: Int64);
var
  LSvc: TRememberTokenService;
  LRaw: string;
begin
  LSvc := TRememberTokenService.Create(CMainConnection);
  try
    LRaw := LSvc.Issue(AUserId);
  finally
    LSvc.Free;
  end;
  SetRememberCookie(LRaw);
end;

procedure TBaseController.RevokeRememberCookie;
var
  LRaw: string;
  LSvc: TRememberTokenService;
begin
  LRaw := ReadRememberCookie;
  if LRaw <> '' then
  begin
    LSvc := TRememberTokenService.Create(CMainConnection);
    try
      LSvc.Revoke(LRaw);
    finally
      LSvc.Free;
    end;
  end;
  ClearRememberCookie;
end;

function TBaseController.RenderPage(const AViewName: string): string;
begin
  Result := RenderView(AViewName);
end;

function TBaseController.L10n(const AKey: string): string;
begin
  if Assigned(FL10n) and FL10n.Contains(AKey) then
    Result := FL10n.S[AKey]
  else
    Result := '';
end;

procedure TBaseController.TryRehydrateFromRememberCookie(AContext: TWebContext);
var
  LRaw, LNewRaw: string;
  LSvc: TRememberTokenService;
  LUsersRepo: TUsersRepo;
  LUserId: Int64;
  LUser: TUser;
  LCurrentUser: TJsonObject;
begin
  LRaw := AContext.Request.Cookie(COOKIE_REMEMBER);
  if LRaw = '' then
    Exit;

  LSvc := TRememberTokenService.Create(CMainConnection);
  try
    if not LSvc.Resolve(LRaw, LUserId) then
    begin
      ClearRememberCookie;          // expired or forged
      Exit;
    end;

    LUsersRepo := TUsersRepo.Create(CMainConnection);
    try
      if not LUsersRepo.FindById(LUserId, LUser) then
      begin
        ClearRememberCookie;        // user no longer exists
        Exit;
      end;
    finally
      LUsersRepo.Free;
    end;

    // Re-establish the DMVC memory session so the rest of the visit is cheap.
    Session['user_id'] := IntToStr(LUser.Id);
    Session['username'] := LUser.Username;
    FCurrentUserId := LUser.Id;
    FCurrentUsername := LUser.Username;
    LCurrentUser := TJsonObject.Create;
    LCurrentUser.S['username'] := FCurrentUsername;
    ViewData['current_user'] := LCurrentUser;

    // Rotate + slide only on top-level navigation. A page can fan out several
    // concurrent HTMX requests after a restart; if each rotated, the first
    // would delete the token and the rest would fail. Read-only resolve above
    // is idempotent and race-safe.
    if not AContext.Request.IsHTMX then
    begin
      LNewRaw := LSvc.Renew(LRaw);
      if LNewRaw <> '' then
        SetRememberCookie(LNewRaw);
    end;
  finally
    LSvc.Free;
  end;
end;

end.
