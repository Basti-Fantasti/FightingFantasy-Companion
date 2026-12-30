{*******************************************************************************
  Unit Name: Tests.E2E.BaseU
  Purpose: Shared server and database setup of the end-to-end test fixtures

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Boots the full FFCompanion WebBroker stack inside the test process using
    TIdHTTPWebBrokerBridge bound to a unique temporary SQLite database. The
    fixtures derive from TE2ETestBase and drive the server over HTTP.

    Path handling:
      - TAppConfig.AppPath resolves to the test executable directory. Required
        runtime assets (l10n, templates, data) are copied next to the exe at
        SetUp time so the controller's L10n loader, the TemplatePro view
        engine and the seed loader all find their inputs without depending on
        the current working directory.
      - The static-files middleware tolerates a missing static dir, so we do
        not have to mirror it.

    Database lifecycle:
      - DATABASE_PATH points at a per-test unique file under TPath.GetTempPath
        so concurrent test runs (and re-runs after crashes) do not collide.
      - The FFMain FireDAC connection def is created lazily by WebModuleCreate
        on the first request; TearDown closes and deletes it, then removes
        the backing SQLite file.

  Dependencies:
    - DUnitX
    - IdHTTPWebBrokerBridge (Indy DMVC bridge)
    - Web.WebReq, Web.WebBroker, WebModuleU (boot the engine)
*******************************************************************************}

unit Tests.E2E.BaseU;

interface

uses
  DUnitX.TestFramework,
  System.Classes;

const
  /// <summary>FireDAC connection definition used by the server.</summary>
  CConnName = 'FFMain';

type
  /// <summary>
  ///   Base of all end-to-end fixtures. Starts a server with a fresh, seeded
  ///   database before each test and removes both afterwards.
  /// </summary>
  TE2ETestBase = class
  private
    FServer: TObject;
    FDbPath: string;
    FPrevCurrentDir: string;
    FAssetsPrepared: Boolean;
    /// <summary>
    ///   Copies l10n, templates and data trees from the repository root next
    ///   to the test executable so TAppConfig.AppPath-based asset resolution
    ///   works regardless of the current working directory.
    /// </summary>
    procedure PrepareAssets;
    /// <summary>Starts the WebBroker bridge on the configured port.</summary>
    procedure StartServer(APort: Integer);
    /// <summary>Stops the bridge and frees the underlying object.</summary>
    procedure StopServer;
  protected
    /// <summary>Root URL of the running server, without trailing slash.</summary>
    FBaseUrl: string;
    /// <summary>Extracts the integer value of a named hidden input field.</summary>
    function ExtractHiddenInt(const AHtml, AFieldName: string): Int64;
    /// <summary>
    ///   Returns the value of the named Set-Cookie from a response header list,
    ///   or '' when absent. Parses up to the first ';'.
    /// </summary>
    function ExtractSetCookie(AHeaders: TStrings; const AName: string): string;
  public
    /// <summary>Starts the server on a new seeded database.</summary>
    [Setup] procedure SetUp;
    /// <summary>Stops the server and deletes the database.</summary>
    [TearDown] procedure TearDown;
  end;

implementation

uses
  System.SysUtils, System.IOUtils,
  System.RegularExpressions,
  Winapi.Windows,
  Web.HTTPApp, Web.WebReq, Web.WebBroker,
  IdHTTPWebBrokerBridge,
  FireDAC.Stan.Intf, FireDAC.Comp.Client, FireDAC.Stan.Def,
  MVCFramework.SQLGenerators.Sqlite,
  WebModuleU,
  AppConfigU,
  Repositories.MigrationU,
  Services.BookCatalogU;

const
  CTestPort = 18900;

function RepoRoot: string;
begin
  // tests\bin\Win64\Debug\FFCompanionTests.exe -> four levels up = repo root.
  Result := TPath.GetFullPath(
    TPath.Combine(ExtractFileDir(ParamStr(0)), '..\..\..\..'));
end;

procedure CopyTreeIfMissing(const ASrc, ADst: string);
var
  LFiles: TArray<string>;
  LFile, LRel, LDstFile, LDstDir: string;
begin
  if not TDirectory.Exists(ASrc) then
    Exit;
  if not TDirectory.Exists(ADst) then
    TDirectory.CreateDirectory(ADst);
  LFiles := TDirectory.GetFiles(ASrc, '*', TSearchOption.soAllDirectories);
  for LFile in LFiles do
  begin
    LRel := LFile.Substring(Length(ASrc));
    if LRel.StartsWith(TPath.DirectorySeparatorChar) then
      LRel := LRel.Substring(1);
    LDstFile := TPath.Combine(ADst, LRel);
    LDstDir := ExtractFilePath(LDstFile);
    if not TDirectory.Exists(LDstDir) then
      TDirectory.CreateDirectory(LDstDir);
    // Always overwrite: a stale copy of a tracked asset (e.g. books_seed.yaml
    // missing newly added spells) silently breaks tests that depend on the
    // fresh content. The copy is cheap and only runs once per process.
    TFile.Copy(LFile, LDstFile, True);
  end;
end;

{ TE2ETestBase }

procedure TE2ETestBase.PrepareAssets;
var
  LExeDir, LRoot: string;
begin
  if FAssetsPrepared then
    Exit;
  LExeDir := ExtractFileDir(ParamStr(0));
  LRoot := RepoRoot;
  CopyTreeIfMissing(TPath.Combine(LRoot, 'l10n'),
    TPath.Combine(LExeDir, 'l10n'));
  CopyTreeIfMissing(TPath.Combine(LRoot, 'templates'),
    TPath.Combine(LExeDir, 'templates'));
  CopyTreeIfMissing(TPath.Combine(LRoot, 'static'),
    TPath.Combine(LExeDir, 'static'));
  CopyTreeIfMissing(TPath.Combine(LRoot, 'data'),
    TPath.Combine(LExeDir, 'data'));
  FAssetsPrepared := True;
end;

procedure TE2ETestBase.StartServer(APort: Integer);
var
  LBridge: TIdHTTPWebBrokerBridge;
begin
  if (WebRequestHandler.WebModuleClass = nil) or
     not WebRequestHandler.WebModuleClass.InheritsFrom(TWebModule) then
    WebRequestHandler.WebModuleClass := WebModuleClass;

  LBridge := TIdHTTPWebBrokerBridge.Create(nil);
  try
    LBridge.DefaultPort := APort;
    LBridge.Active := True;
    FServer := LBridge;
  except
    LBridge.Free;
    raise;
  end;
end;

procedure TE2ETestBase.StopServer;
var
  LBridge: TIdHTTPWebBrokerBridge;
begin
  if FServer = nil then
    Exit;
  LBridge := TIdHTTPWebBrokerBridge(FServer);
  try
    LBridge.Active := False;
  except
    // swallow: shutdown errors must not mask the test outcome
  end;
  LBridge.Free;
  FServer := nil;
end;

procedure EnsureFreshFFMainDef(const ADbPath: string);
var
  LDef: IFDStanConnectionDef;
begin
  LDef := FDManager.ConnectionDefs.FindConnectionDef(CConnName);
  if LDef <> nil then
  begin
    try FDManager.CloseConnectionDef(CConnName); except end;
    try LDef.Delete; except end;
  end;
  TMigrationRunner.CreateFileConnection(ADbPath);
end;

procedure TE2ETestBase.SetUp;
var
  LGuid: TGUID;
  LPort: Integer;
  LCatalog: TBookCatalogService;
begin
  FPrevCurrentDir := GetCurrentDir;
  PrepareAssets;

  CreateGUID(LGuid);
  FDbPath := TPath.Combine(TPath.GetTempPath,
    'ff-e2e-' + GUIDToString(LGuid).Replace('{', '').Replace('}', '')
    + '.db');

  SetEnvironmentVariable('DATABASE_PATH', PChar(FDbPath));
  SetEnvironmentVariable('DEFAULT_LANGUAGE', 'de');

  // Switch cwd to the exe dir so the static-files middleware (and any other
  // relative-path consumers) resolve against the asset copy we just made.
  SetCurrentDir(ExtractFileDir(ParamStr(0)));

  // E2E_PORT lets several test processes run side by side.
  LPort := StrToIntDef(GetEnvironmentVariable('E2E_PORT'), CTestPort);
  StartServer(LPort);
  FBaseUrl := Format('http://127.0.0.1:%d', [LPort]);

  // WebModuleCreate registers the FFMain conn def + runs migrations + loads
  // seeds lazily on first request, but the Indy bridge reuses a cached
  // TWebModule across tests in this fixture, skipping re-registration after
  // TearDown wipes the def. Also CreateFileConnection is a no-op when a def
  // already exists, so we must ensure no stale def points at the previous
  // test's (now-deleted) db file. Recreate everything here so each test
  // sees a fresh def + schema + seeded book catalogue.
  EnsureFreshFFMainDef(FDbPath);
  TMigrationRunner.RunOnConnection(CConnName);
  LCatalog := TBookCatalogService.Create(CConnName);
  try
    LCatalog.LoadSeed(TAppConfig.SeedYamlPath);
  finally
    LCatalog.Free;
  end;
end;

procedure TE2ETestBase.TearDown;
var
  LDef: IFDStanConnectionDef;
begin
  StopServer;

  // Tear down the FFMain connection def created by WebModuleCreate so the
  // next test gets a fresh database path.
  LDef := FDManager.ConnectionDefs.FindConnectionDef(CConnName);
  if LDef <> nil then
  begin
    try
      FDManager.CloseConnectionDef(CConnName);
    except
      // ignore
    end;
    try
      LDef.Delete;
    except
      // ignore
    end;
  end;

  SetEnvironmentVariable('DATABASE_PATH', nil);
  SetEnvironmentVariable('DEFAULT_LANGUAGE', nil);
  SetCurrentDir(FPrevCurrentDir);

  if (FDbPath <> '') and TFile.Exists(FDbPath) then
  begin
    try
      TFile.Delete(FDbPath);
    except
      // best-effort; OS may still hold the handle briefly after FireDAC close
    end;
  end;
end;

function TE2ETestBase.ExtractHiddenInt(const AHtml,
  AFieldName: string): Int64;
var
  LMatch: TMatch;
  LPattern: string;
begin
  // Matches: <input ... name="<field>" ... value="<digits>"> OR value before name
  LPattern := 'name="' + AFieldName + '"\s+value="(-?\d+)"';
  LMatch := TRegEx.Match(AHtml, LPattern);
  if not LMatch.Success then
  begin
    LPattern := 'value="(-?\d+)"\s+name="' + AFieldName + '"';
    LMatch := TRegEx.Match(AHtml, LPattern);
  end;
  if not LMatch.Success then
    Result := 0
  else
    Result := StrToInt64Def(LMatch.Groups[1].Value, 0);
end;

function TE2ETestBase.ExtractSetCookie(AHeaders: TStrings;
  const AName: string): string;
var
  I, LSemi: Integer;
  LLine, LPrefix, LVal: string;
begin
  Result := '';
  LPrefix := AName + '=';
  for I := 0 to AHeaders.Count - 1 do
  begin
    LLine := AHeaders[I];
    // Headers come as 'Set-Cookie: ff_remember=abc; Path=/; ...'
    if LLine.StartsWith('Set-Cookie:', True) then
      LLine := Trim(Copy(LLine, Length('Set-Cookie:') + 1, MaxInt));
    if LLine.StartsWith(LPrefix, True) then
    begin
      LVal := Copy(LLine, Length(LPrefix) + 1, MaxInt);
      LSemi := Pos(';', LVal);
      if LSemi > 0 then
        LVal := Copy(LVal, 1, LSemi - 1);
      Exit(Trim(LVal));
    end;
  end;
end;

end.
