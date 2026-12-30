{*******************************************************************************
  Unit Name: Tests.E2E.PlaythroughU
  Purpose: End-to-end smoke test driving the in-process DMVC server via HTTP

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Boots the full FFCompanion WebBroker stack inside the test process using
    TIdHTTPWebBrokerBridge bound to a unique temporary SQLite database, drives
    a complete playthrough (signup, create adventure, log six steps with one
    revisit, undo the revisit) via real HTTP requests, and asserts the final
    graph.json payload matches the expected shape.

    The test is the only one in the suite that exercises every layer end to
    end. It complements the per-unit fixtures by guaranteeing the controllers,
    views, middlewares, services and repositories compose correctly.

    Server and database handling live in Tests.E2E.BaseU.

  Dependencies:
    - DUnitX
    - IdHTTPWebBrokerBridge (Indy DMVC bridge)
    - Web.WebReq, Web.WebBroker, WebModuleU (boot the engine)
    - IdHTTP, IdCookieManager (drive HTTP with session cookies)
    - JsonDataObjects (parse graph.json)
*******************************************************************************}

unit Tests.E2E.PlaythroughU;

interface

uses
  DUnitX.TestFramework,
  Tests.E2E.BaseU;

type
  /// <summary>
  ///   End-to-end test fixture that boots the DMVC server in-process and
  ///   drives a complete playthrough over HTTP.
  /// </summary>
  [TestFixture]
  [Category('E2E')]
  TPlaythroughE2ETests = class(TE2ETestBase)
  public
    /// <summary>
    ///   Runs the signup + adventure + six-step + undo sequence and asserts
    ///   the resulting graph.json shape (5 nodes, 4 edges, current=200,
    ///   section 42 visits=1).
    /// </summary>
    [Test] procedure FullPlaythroughProducesExpectedGraph;
    /// <summary>
    ///   Drives signup + adventure creation + one real section step + spell
    ///   cast over HTTP, then undoes the section step over HTTP and verifies
    ///   that the consumed spell is restored (available count goes back up,
    ///   consumed count returns to zero).
    /// </summary>
    [Test] procedure UndoStep_RevivesCastSpells;
    /// <summary>
    ///   After signup, a request carrying only the ff_remember cookie (no
    ///   session cookie) is rehydrated: a protected route returns 200, not a
    ///   redirect to /login.
    /// </summary>
    [Test] procedure RememberCookieRehydratesSession;
    /// <summary>
    ///   A request with a forged ff_remember cookie and no session is treated
    ///   as anonymous: the protected route 302-redirects to /login.
    /// </summary>
    [Test] procedure ForgedRememberCookieRedirectsToLogin;
    /// <summary>
    ///   An anonymous full-page request to a protected route redirects to
    ///   /login with expired=1 and a next pointing back at the page.
    /// </summary>
    [Test] procedure AnonymousProtectedRequestRedirectsWithNext;
    /// <summary>
    ///   Logout (even with only a remember cookie and no live session) sends a
    ///   Set-Cookie clearing ff_remember AND revokes the token server-side, so
    ///   the same token no longer authenticates afterwards.
    /// </summary>
    [Test] procedure LogoutClearsAndRevokesRememberCookie;
    /// <summary>
    ///   Undoing the latest step must refresh the step form over HTMX so the
    ///   "from" field rolls back without a page reload: the undo response
    ///   carries the step form as an out-of-band swap with from_section set to
    ///   the prior step's destination.
    /// </summary>
    [Test] procedure UndoRefreshesStepFormFromField;
    /// <summary>
    ///   Adding an item via the add-item modal must return the refreshed
    ///   inventory panel in the same response — no F5 needed. Regression guard
    ///   for "add only works after reload" (Bug 2).
    /// </summary>
    [Test] procedure AddItemViaModalAppearsWithoutReload;
    /// <summary>
    ///   Renaming an item via the rename endpoint must update the panel
    ///   immediately. Verifies that item_id is exposed in the panel and that
    ///   the rename response reflects the corrected name.
    /// </summary>
    [Test] procedure RenameItemUpdatesPanel;
    /// <summary>
    ///   A full-page GET /adventures/1 must embed a numeric item id in each
    ///   inventory item's modal-open URL so that the item button is functional
    ///   without requiring an HTMX partial refresh. Regression guard for the
    ///   GetAdventureData path that previously omitted id and description.
    /// </summary>
    [Test] procedure InitialPlayPageItemHasModalLink;
  end;

implementation

uses
  System.SysUtils, System.Classes, System.NetEncoding,
  System.RegularExpressions,
  IdHTTP, IdCookieManager, IdGlobalProtocols,
  JsonDataObjects,
  Repositories.SpellDefsU,
  Repositories.AdventureSpellsU,
  Models.SpellDefU, Models.AdventureSpellU;

{ TPlaythroughE2ETests }

procedure TPlaythroughE2ETests.FullPlaythroughProducesExpectedGraph;
var
  LHttp: TIdHTTP;
  LCookies: TIdCookieManager;
  LBody: TStringList;

  procedure PostForm(const APath: string; AFormFields: TStringList;
    AExpectedStatus: Integer; out AResponse: string);
  var
    LStream: TStringStream;
  begin
    LHttp.HandleRedirects := False;
    LStream := TStringStream.Create('', TEncoding.UTF8);
    try
      try
        AResponse := LHttp.Post(FBaseUrl + APath, AFormFields);
      except
        on E: Exception do
          AResponse := LStream.DataString;
      end;
    finally
      LStream.Free;
    end;
    if AExpectedStatus <> 0 then
      Assert.AreEqual(AExpectedStatus, LHttp.ResponseCode,
        Format('Unexpected status for POST %s: body=%s', [APath, AResponse]));
  end;

  function GetText(const APath: string): string;
  begin
    LHttp.HandleRedirects := False;
    Result := LHttp.Get(FBaseUrl + APath);
  end;

  procedure LogStep(AToSection: Integer; var ALastStepId: Int64);
  var
    LForm: TStringList;
    LResp: string;
    LNewId: Int64;
  begin
    LForm := TStringList.Create;
    try
      LForm.Add('last_step_id=' + IntToStr(ALastStepId));
      LForm.Add('to_section=' + IntToStr(AToSection));
      LForm.Add('note=');
      PostForm('/adventures/1/steps', LForm, 200, LResp);
      LNewId := ExtractHiddenInt(LResp, 'last_step_id');
      Assert.IsTrue(LNewId > ALastStepId,
        Format('LogStep to=%d did not advance last_step_id (was %d, got %d). Response: %s',
          [AToSection, ALastStepId, LNewId, LResp]));
      ALastStepId := LNewId;
    finally
      LForm.Free;
    end;
  end;

var
  LResp, LLocation, LGraphJson: string;
  LJson, LNode: TJsonObject;
  LNodes, LEdges: TJsonArray;
  LLastStepId, LRevisitStepId: Int64;
  LFound42: Boolean;
  I: Integer;
  LRespCode: Integer;
begin
  LHttp := TIdHTTP.Create(nil);
  LCookies := TIdCookieManager.Create(LHttp);
  try
    LHttp.CookieManager := LCookies;
    LHttp.AllowCookies := True;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException, hoWantProtocolErrorContent];

    // ---- 1. Signup
    LBody := TStringList.Create;
    try
      LBody.Add('username=alice');
      LBody.Add('password=secret123');
      LResp := LHttp.Post(FBaseUrl + '/signup', LBody);
      LRespCode := LHttp.ResponseCode;
      Assert.IsTrue((LRespCode = 302) or (LRespCode = 303) or (LRespCode = 200),
        Format('Unexpected /signup status %d, body=%s', [LRespCode, LResp]));
    finally
      LBody.Free;
    end;

    // ---- 2. Create adventure
    LBody := TStringList.Create;
    try
      LBody.Add('book_id=1');
      LBody.Add('title=Test Adventure');
      LResp := LHttp.Post(FBaseUrl + '/adventures', LBody);
      LRespCode := LHttp.ResponseCode;
      Assert.IsTrue((LRespCode = 302) or (LRespCode = 303),
        Format('Expected redirect from /adventures, got %d, body=%s',
          [LRespCode, LResp]));
      LLocation := LHttp.Response.Location;
      Assert.AreEqual('/adventures/1', LLocation,
        'Expected redirect to /adventures/1');
    finally
      LBody.Free;
    end;

    // ---- 3. Log six steps; first step starts from whatever last_step_id
    //         the adventure page exposes (the setup step's id since Task 11
    //         introduced a synthetic setup step at seq=1).
    LLastStepId := ExtractHiddenInt(GetText('/adventures/1'), 'last_step_id');
    LogStep(1,   LLastStepId);  // step 1, from=NULL to=1
    LogStep(42,  LLastStepId);  // step 2, 1 -> 42
    LogStep(187, LLastStepId);  // step 3, 42 -> 187
    LogStep(42,  LLastStepId);  // step 4, 187 -> 42 (will be undone)
    LRevisitStepId := LLastStepId;
    LogStep(87,  LLastStepId);  // step 5, 42 -> 87
    LogStep(200, LLastStepId);  // step 6, 87 -> 200

    // ---- 4. Undo step 4 (the revisit to §42)
    LBody := TStringList.Create;
    try
      // Empty form body — undo takes no form fields, but Indy requires a body.
      LBody.Add('');
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/steps/' + IntToStr(LRevisitStepId) + '/undo', LBody);
      LRespCode := LHttp.ResponseCode;
      Assert.AreEqual(200, LRespCode,
        Format('Undo failed: status=%d, body=%s', [LRespCode, LResp]));
    finally
      LBody.Free;
    end;

    // ---- 5. Fetch graph.json and assert structure
    LGraphJson := GetText('/adventures/1/graph.json');
    Assert.AreEqual(200, LHttp.ResponseCode,
      'graph.json fetch failed: ' + LGraphJson);

    LJson := TJsonObject(TJsonObject.Parse(LGraphJson));
    try
      Assert.AreEqual(200, LJson.I['current'],
        'Expected current=200 (last to_section)');

      LNodes := LJson.A['nodes'];
      LEdges := LJson.A['edges'];
      Assert.AreEqual(5, LNodes.Count,
        Format('Expected 5 nodes (sections 1, 42, 187, 87, 200), got %d. JSON=%s',
          [LNodes.Count, LGraphJson]));
      Assert.AreEqual(4, LEdges.Count,
        Format('Expected 4 edges (1->42, 42->187, 42->87, 87->200), got %d. JSON=%s',
          [LEdges.Count, LGraphJson]));

      LFound42 := False;
      for I := 0 to LNodes.Count - 1 do
      begin
        LNode := LNodes.O[I];
        if LNode.I['section'] = 42 then
        begin
          LFound42 := True;
          Assert.AreEqual(1, LNode.I['visits'],
            'Section 42 visits expected 1 (revisit was undone)');
        end;
      end;
      Assert.IsTrue(LFound42, 'Node for section 42 missing from graph');
    finally
      LJson.Free;
    end;
  finally
    LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.UndoStep_RevivesCastSpells;
var
  LHttp: TIdHTTP;
  LCookies: TIdCookieManager;
  LBody: TStringList;
  LResp, LLocation: string;
  LRespCode: Integer;
  LLastStepId, LSectionStepId, LStrengthSpellDefId: Int64;
  LSpellDefs: TArray<TSpellDef>;
  LSpells: TSpellDefsRepo;
  LAS: TAdventureSpellsRepo;
  LGroups: TArray<TAdventureSpellGroup>;
  LDef: TSpellDef;
  LGroup: TAdventureSpellGroup;
  LAvailable, LConsumed: Integer;
  I: Integer;
begin
  LHttp := TIdHTTP.Create(nil);
  LCookies := TIdCookieManager.Create(LHttp);
  try
    LHttp.CookieManager := LCookies;
    LHttp.AllowCookies := True;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions +
      [hoNoProtocolErrorException, hoWantProtocolErrorContent];

    // ---- 1. Signup
    LBody := TStringList.Create;
    try
      LBody.Add('username=bob');
      LBody.Add('password=secret123');
      LResp := LHttp.Post(FBaseUrl + '/signup', LBody);
      LRespCode := LHttp.ResponseCode;
      Assert.IsTrue((LRespCode = 302) or (LRespCode = 303) or
        (LRespCode = 200),
        Format('Unexpected /signup status %d, body=%s', [LRespCode, LResp]));
    finally
      LBody.Free;
    end;

    // ---- 2. Create adventure (no spell_count_* fields => no spells yet)
    LBody := TStringList.Create;
    try
      LBody.Add('book_id=1');
      LBody.Add('title=Spell Undo Test');
      LResp := LHttp.Post(FBaseUrl + '/adventures', LBody);
      LRespCode := LHttp.ResponseCode;
      Assert.IsTrue((LRespCode = 302) or (LRespCode = 303),
        Format('Expected redirect from /adventures, got %d, body=%s',
          [LRespCode, LResp]));
      LLocation := LHttp.Response.Location;
      Assert.AreEqual('/adventures/1', LLocation,
        'Expected redirect to /adventures/1');
    finally
      LBody.Free;
    end;

    // ---- 3. Inject two strength spell instances directly via the in-process
    //         DB. Going through the create form would require parsing dynamic
    //         spell_count_<id> fields; the goal here is to test undo, not
    //         the form. The FFMain conn def was created lazily by the first
    //         request above.
    LSpells := TSpellDefsRepo.Create(CConnName);
    LAS := TAdventureSpellsRepo.Create(CConnName);
    try
      LSpellDefs := LSpells.ListByBook(1);
      LStrengthSpellDefId := 0;
      for LDef in LSpellDefs do
        if LDef.Slug = 'strength' then
          LStrengthSpellDefId := LDef.Id;
      Assert.IsTrue(LStrengthSpellDefId > 0,
        'Expected strength spell def to be seeded for book 1');
      LAS.Insert(1, LStrengthSpellDefId, 0);
      LAS.Insert(1, LStrengthSpellDefId, 1);
    finally
      LAS.Free;
      LSpells.Free;
    end;

    // ---- 4. Log a real section step so spell casting is allowed.
    LResp := LHttp.Get(FBaseUrl + '/adventures/1');
    LLastStepId := ExtractHiddenInt(LResp, 'last_step_id');
    Assert.IsTrue(LLastStepId > 0,
      'Setup step id missing from /adventures/1');
    LBody := TStringList.Create;
    try
      LBody.Add('last_step_id=' + IntToStr(LLastStepId));
      LBody.Add('to_section=10');
      LBody.Add('note=');
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/steps', LBody);
      Assert.AreEqual(200, LHttp.ResponseCode,
        Format('Step log failed: %d body=%s', [LHttp.ResponseCode, LResp]));
      LSectionStepId := ExtractHiddenInt(LResp, 'last_step_id');
      Assert.IsTrue(LSectionStepId > LLastStepId,
        'Section step id did not advance');
    finally
      LBody.Free;
    end;

    // ---- 5. Cast strength via HTTP.
    LBody := TStringList.Create;
    try
      LBody.Add('spell_def_id=' + IntToStr(LStrengthSpellDefId));
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/spells/cast', LBody);
      Assert.AreEqual(200, LHttp.ResponseCode,
        Format('Cast failed: %d body=%s', [LHttp.ResponseCode, LResp]));
    finally
      LBody.Free;
    end;

    // Sanity check: one consumed, one still available.
    LAS := TAdventureSpellsRepo.Create(CConnName);
    try
      LGroups := LAS.ListGroups(1);
      LAvailable := 0;
      LConsumed := 0;
      for I := 0 to High(LGroups) do
      begin
        LGroup := LGroups[I];
        if LGroup.SpellDefId = LStrengthSpellDefId then
        begin
          LAvailable := LGroup.Available;
          LConsumed := LGroup.Consumed;
        end;
      end;
      Assert.AreEqual(1, LAvailable, 'Expected 1 strength available after cast');
      Assert.AreEqual(1, LConsumed, 'Expected 1 strength consumed after cast');
    finally
      LAS.Free;
    end;

    // ---- 6. Undo the section step over HTTP.
    LBody := TStringList.Create;
    try
      LBody.Add('');
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/steps/' +
        IntToStr(LSectionStepId) + '/undo', LBody);
      Assert.AreEqual(200, LHttp.ResponseCode,
        Format('Undo failed: %d body=%s', [LHttp.ResponseCode, LResp]));
    finally
      LBody.Free;
    end;

    // ---- 7. Verify the spell was revived.
    LAS := TAdventureSpellsRepo.Create(CConnName);
    try
      LGroups := LAS.ListGroups(1);
      LAvailable := 0;
      LConsumed := 0;
      for I := 0 to High(LGroups) do
      begin
        LGroup := LGroups[I];
        if LGroup.SpellDefId = LStrengthSpellDefId then
        begin
          LAvailable := LGroup.Available;
          LConsumed := LGroup.Consumed;
        end;
      end;
      Assert.AreEqual(2, LAvailable,
        'Undo should restore strength availability to 2');
      Assert.AreEqual(0, LConsumed,
        'Undo should clear strength consumption');
    finally
      LAS.Free;
    end;
  finally
    LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.RememberCookieRehydratesSession;
var
  LHttp: TIdHTTP;
  LForm: TStringList;
  LToken: string;
begin
  // 1) Sign up (sets ff_remember on the 302 response). Cookie manager off so
  //    we read the Set-Cookie header directly and control cookies ourselves.
  LHttp := TIdHTTP.Create(nil);
  LForm := TStringList.Create;
  try
    LHttp.AllowCookies := False;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LForm.Add('username=remember_alice');
    LForm.Add('password=secret123');
    LHttp.Post(FBaseUrl + '/signup', LForm);
    Assert.AreEqual(302, LHttp.Response.ResponseCode, 'signup should redirect');
    LToken := ExtractSetCookie(LHttp.Response.RawHeaders, 'ff_remember');
    Assert.IsTrue(LToken <> '', 'ff_remember cookie not set on signup');
  finally
    LForm.Free;
    LHttp.Free;
  end;

  // 2) New client carrying ONLY the remember cookie (no session cookie).
  LHttp := TIdHTTP.Create(nil);
  try
    LHttp.AllowCookies := False;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LHttp.Request.CustomHeaders.AddValue('Cookie', 'ff_remember=' + LToken);
    LHttp.Get(FBaseUrl + '/');
    Assert.AreEqual(200, LHttp.Response.ResponseCode,
      'protected route should be served after rehydration, not redirected');
  finally
    LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.ForgedRememberCookieRedirectsToLogin;
var
  LHttp: TIdHTTP;
begin
  LHttp := TIdHTTP.Create(nil);
  try
    LHttp.AllowCookies := False;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LHttp.Request.CustomHeaders.AddValue('Cookie', 'ff_remember=deadbeefnotreal');
    LHttp.Get(FBaseUrl + '/');
    Assert.AreEqual(302, LHttp.Response.ResponseCode);
    Assert.Contains(LHttp.Response.Location, '/login');
  finally
    LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.AnonymousProtectedRequestRedirectsWithNext;
var
  LHttp: TIdHTTP;
begin
  LHttp := TIdHTTP.Create(nil);
  try
    LHttp.AllowCookies := False;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LHttp.Get(FBaseUrl + '/adventures/1');
    Assert.AreEqual(302, LHttp.Response.ResponseCode);
    Assert.Contains(LHttp.Response.Location, 'expired=1');
    Assert.Contains(LHttp.Response.Location, 'next=');
  finally
    LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.LogoutClearsAndRevokesRememberCookie;
var
  LHttp: TIdHTTP;
  LForm: TStringList;
  LToken: string;
begin
  // Sign up to obtain a valid remember token.
  LHttp := TIdHTTP.Create(nil);
  LForm := TStringList.Create;
  try
    LHttp.AllowCookies := False;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LForm.Add('username=logout_bob');
    LForm.Add('password=secret123');
    LHttp.Post(FBaseUrl + '/signup', LForm);
    LToken := ExtractSetCookie(LHttp.Response.RawHeaders, 'ff_remember');
    Assert.IsTrue(LToken <> '', 'signup should set ff_remember');
  finally
    LForm.Free;
    LHttp.Free;
  end;

  // Log out carrying ONLY the remember cookie (simulates an expired memory
  // session). The response must clear the cookie.
  LHttp := TIdHTTP.Create(nil);
  LForm := TStringList.Create;
  try
    LHttp.AllowCookies := False;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LHttp.Request.CustomHeaders.AddValue('Cookie', 'ff_remember=' + LToken);
    LHttp.Post(FBaseUrl + '/logout', LForm);
    Assert.AreEqual(302, LHttp.Response.ResponseCode, 'logout should redirect');
    Assert.IsTrue(LHttp.Response.RawHeaders.Text.Contains('ff_remember='),
      'logout response should send a Set-Cookie clearing ff_remember');
  finally
    LForm.Free;
    LHttp.Free;
  end;

  // The revoked token must no longer authenticate.
  LHttp := TIdHTTP.Create(nil);
  try
    LHttp.AllowCookies := False;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LHttp.Request.CustomHeaders.AddValue('Cookie', 'ff_remember=' + LToken);
    LHttp.Get(FBaseUrl + '/');
    Assert.AreEqual(302, LHttp.Response.ResponseCode,
      'revoked remember token must not rehydrate a session');
  finally
    LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.UndoRefreshesStepFormFromField;
var
  LHttp: TIdHTTP;
  LCookies: TIdCookieManager;
  LBody: TStringList;
  LResp: string;
  LLastStepId, LStepTo20Id: Int64;

  procedure PostForm(const APath: string; AFields: TStrings;
    AExpectedStatus: Integer; out AResponse: string);
  begin
    LHttp.HandleRedirects := False;
    try
      AResponse := LHttp.Post(FBaseUrl + APath, AFields);
    except
      on E: Exception do
        AResponse := E.Message;
    end;
    if AExpectedStatus <> 0 then
      Assert.AreEqual(AExpectedStatus, LHttp.ResponseCode,
        Format('Unexpected status for POST %s: body=%s', [APath, AResponse]));
  end;

  procedure LogStep(AToSection: Integer; var ALastStepId: Int64);
  var
    LForm: TStringList;
    LStepResp: string;
  begin
    LForm := TStringList.Create;
    try
      LForm.Add('last_step_id=' + IntToStr(ALastStepId));
      LForm.Add('to_section=' + IntToStr(AToSection));
      LForm.Add('note=');
      PostForm('/adventures/1/steps', LForm, 200, LStepResp);
      ALastStepId := ExtractHiddenInt(LStepResp, 'last_step_id');
    finally
      LForm.Free;
    end;
  end;

begin
  LHttp := TIdHTTP.Create(nil);
  LCookies := TIdCookieManager.Create(LHttp);
  try
    LHttp.CookieManager := LCookies;
    LHttp.AllowCookies := True;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions +
      [hoNoProtocolErrorException, hoWantProtocolErrorContent];

    // Signup + create adventure.
    LBody := TStringList.Create;
    try
      LBody.Add('username=alice');
      LBody.Add('password=secret123');
      LHttp.Post(FBaseUrl + '/signup', LBody);
    finally
      LBody.Free;
    end;
    LBody := TStringList.Create;
    try
      LBody.Add('book_id=1');
      LBody.Add('title=Undo From-Field Test');
      LHttp.Post(FBaseUrl + '/adventures', LBody);
    finally
      LBody.Free;
    end;

    // Two moves: -> 10, then 10 -> 20. The second move is the one we undo.
    LLastStepId := ExtractHiddenInt(
      LHttp.Get(FBaseUrl + '/adventures/1'), 'last_step_id');
    LogStep(10, LLastStepId);
    LogStep(20, LLastStepId);
    LStepTo20Id := LLastStepId;

    // Undo the latest step. Indy needs a (here empty) body for the POST.
    LBody := TStringList.Create;
    try
      LBody.Add('');
      PostForm('/adventures/1/steps/' + IntToStr(LStepTo20Id) + '/undo',
        LBody, 200, LResp);
    finally
      LBody.Free;
    end;

    // The response must carry the step form as an out-of-band swap so the
    // "from" field updates live, rolled back to the prior destination (10).
    Assert.IsTrue(LResp.Contains('hx-swap-oob'),
      'undo response should swap the step form out-of-band. Body: ' + LResp);
    Assert.IsTrue(LResp.Contains('name="from_section" value="10"'),
      'step form "from" field should roll back to section 10. Body: ' + LResp);

    // An item gained after the undo must anchor to the surviving step;
    // anchored to the undone one it would vanish from the inventory.
    LLastStepId := ExtractHiddenInt(LResp, 'last_step_id');
    LBody := TStringList.Create;
    try
      LBody.Add('kind=gain');
      LBody.Add('item_name=PostUndoRing');
      LBody.Add('quantity=1');
      LBody.Add('last_step_id=' + IntToStr(LLastStepId));
      PostForm('/adventures/1/inventory', LBody, 200, LResp);
    finally
      LBody.Free;
    end;
    Assert.IsTrue(LResp.Contains('PostUndoRing'),
      'item added after an undo should stay visible. Body: ' + LResp);
  finally
    LCookies.Free;
    LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.AddItemViaModalAppearsWithoutReload;
var
  LHttp: TIdHTTP; LCookies: TIdCookieManager; LBody: TStringList;
  LResp: string; LLastStepId: Int64;
begin
  LHttp := TIdHTTP.Create(nil); LCookies := TIdCookieManager.Create(LHttp);
  try
    LHttp.CookieManager := LCookies; LHttp.AllowCookies := True;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException, hoWantProtocolErrorContent];
    LBody := TStringList.Create;
    try LBody.Add('username=alice'); LBody.Add('password=secret123');
      LHttp.Post(FBaseUrl + '/signup', LBody); finally LBody.Free; end;
    LBody := TStringList.Create;
    try LBody.Add('book_id=1'); LBody.Add('title=Add Modal Test');
      LHttp.Post(FBaseUrl + '/adventures', LBody); finally LBody.Free; end;
    LLastStepId := ExtractHiddenInt(LHttp.Get(FBaseUrl + '/adventures/1'), 'last_step_id');
    LBody := TStringList.Create;
    try LBody.Add('last_step_id=' + IntToStr(LLastStepId)); LBody.Add('to_section=10'); LBody.Add('note=');
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/steps', LBody);
      LLastStepId := ExtractHiddenInt(LResp, 'last_step_id'); finally LBody.Free; end;

    LResp := LHttp.Get(FBaseUrl + '/adventures/1/inventory/add/modal');
    Assert.IsTrue(LResp.Contains('name="item_name"'), 'add modal should render');

    LBody := TStringList.Create;
    try LBody.Add('kind=gain'); LBody.Add('item_name=Torch'); LBody.Add('quantity=1');
      LBody.Add('description=Burns bright'); LBody.Add('last_step_id=' + IntToStr(LLastStepId));
      LHttp.HandleRedirects := False;
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/inventory', LBody);
    finally LBody.Free; end;
    Assert.IsTrue(LResp.Contains('id="inventory-panel"') and LResp.Contains('Torch'),
      'committed add returns the refreshed panel with the new item. Body: ' + LResp);
  finally
    LCookies.Free; LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.RenameItemUpdatesPanel;
var
  LHttp: TIdHTTP; LCookies: TIdCookieManager; LBody: TStringList;
  LResp: string; LLastStepId, LItemId: Int64;
begin
  LHttp := TIdHTTP.Create(nil); LCookies := TIdCookieManager.Create(LHttp);
  try
    LHttp.CookieManager := LCookies; LHttp.AllowCookies := True;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException, hoWantProtocolErrorContent];
    LBody := TStringList.Create;
    try LBody.Add('username=alice'); LBody.Add('password=secret123');
      LHttp.Post(FBaseUrl + '/signup', LBody); finally LBody.Free; end;
    LBody := TStringList.Create;
    try LBody.Add('book_id=1'); LBody.Add('title=Inv Rename Test');
      LHttp.Post(FBaseUrl + '/adventures', LBody); finally LBody.Free; end;
    LLastStepId := ExtractHiddenInt(LHttp.Get(FBaseUrl + '/adventures/1'), 'last_step_id');
    LBody := TStringList.Create;
    try LBody.Add('last_step_id=' + IntToStr(LLastStepId)); LBody.Add('to_section=10'); LBody.Add('note=');
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/steps', LBody);
      LLastStepId := ExtractHiddenInt(LResp, 'last_step_id'); finally LBody.Free; end;
    LBody := TStringList.Create;
    try LBody.Add('kind=gain'); LBody.Add('item_name=Swrod'); LBody.Add('quantity=1');
      LBody.Add('last_step_id=' + IntToStr(LLastStepId));
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/inventory', LBody); finally LBody.Free; end;
    LItemId := StrToInt64(TRegEx.Match(LResp, 'inventory/items/(\d+)/modal').Groups[1].Value);
    Assert.IsTrue(LItemId > 0, 'panel must expose the new item id via modal link. Body: ' + LResp);
    LBody := TStringList.Create;
    try LBody.Add('name=Sword');
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/inventory/items/' +
        IntToStr(LItemId) + '/details', LBody); finally LBody.Free; end;
    Assert.IsTrue(LResp.Contains('Sword') and not LResp.Contains('Swrod'),
      'rename should replace the item name in the panel. Body: ' + LResp);
  finally
    LCookies.Free; LHttp.Free;
  end;
end;

procedure TPlaythroughE2ETests.InitialPlayPageItemHasModalLink;
var
  LHttp: TIdHTTP; LCookies: TIdCookieManager; LBody: TStringList;
  LResp, LPage: string; LLastStepId: Int64;
begin
  LHttp := TIdHTTP.Create(nil); LCookies := TIdCookieManager.Create(LHttp);
  try
    LHttp.CookieManager := LCookies; LHttp.AllowCookies := True;
    LHttp.HandleRedirects := False;
    LHttp.HTTPOptions := LHttp.HTTPOptions +
      [hoNoProtocolErrorException, hoWantProtocolErrorContent];

    // Signup.
    LBody := TStringList.Create;
    try LBody.Add('username=alice'); LBody.Add('password=secret123');
      LHttp.Post(FBaseUrl + '/signup', LBody); finally LBody.Free; end;

    // Create adventure.
    LBody := TStringList.Create;
    try LBody.Add('book_id=1'); LBody.Add('title=Modal Link Test');
      LHttp.Post(FBaseUrl + '/adventures', LBody); finally LBody.Free; end;

    // Log one step so we have a valid last_step_id.
    LLastStepId := ExtractHiddenInt(LHttp.Get(FBaseUrl + '/adventures/1'), 'last_step_id');
    LBody := TStringList.Create;
    try LBody.Add('last_step_id=' + IntToStr(LLastStepId));
      LBody.Add('to_section=5'); LBody.Add('note=');
      LResp := LHttp.Post(FBaseUrl + '/adventures/1/steps', LBody);
      LLastStepId := ExtractHiddenInt(LResp, 'last_step_id'); finally LBody.Free; end;

    // Add an item via POST /adventures/1/inventory.
    LBody := TStringList.Create;
    try LBody.Add('kind=gain'); LBody.Add('item_name=Lantern');
      LBody.Add('quantity=1'); LBody.Add('last_step_id=' + IntToStr(LLastStepId));
      LHttp.Post(FBaseUrl + '/adventures/1/inventory', LBody); finally LBody.Free; end;

    // Full-page GET — exercises the GetAdventureData path in AdventuresU,
    // not the RenderInventoryPanel path in InventoryU.
    LPage := LHttp.Get(FBaseUrl + '/adventures/1');
    Assert.AreEqual(200, LHttp.ResponseCode,
      'Full-page adventure GET should return 200. Body: ' + LPage);

    Assert.IsTrue(LPage.Contains('Lantern'),
      'Full-page render must include the added item name. Body: ' + LPage);

    Assert.IsTrue(TRegEx.IsMatch(LPage, 'inventory/items/\d+/modal'),
      'Full-page render must embed a numeric item id in the modal link. Body: ' + LPage);
  finally
    LCookies.Free; LHttp.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TPlaythroughE2ETests);

end.
