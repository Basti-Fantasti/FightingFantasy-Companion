{*******************************************************************************
  Unit Name: Tests.E2E.V030U
  Purpose: End-to-end tests of the features added in v0.3.0

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Covers potions, gems, dice, fights with own losses, the book switch and
    the cache handling of static files over real HTTP requests.

  Dependencies:
    - Tests.E2E.BaseU (server and database)
    - IdHTTP, IdCookieManager (drive HTTP with session cookies)
*******************************************************************************}

unit Tests.E2E.V030U;

interface

uses
  DUnitX.TestFramework,
  Tests.E2E.BaseU;

type
  /// <summary>End-to-end fixture for the v0.3.0 features.</summary>
  [TestFixture]
  [Category('E2E')]
  TV030E2ETests = class(TE2ETestBase)
  public
    /// <summary>
    ///   v0.3.0 flow: start potion, use with stat effect, undo offer, timeline
    ///   chips, gems from the book, dice whitelist, book switch.
    /// </summary>
    [Test] procedure PotionsGemsDiceAndBookSwitch;

    /// <summary>
    ///   Every static reference carries the content version, and static files
    ///   must be revalidated. Otherwise a browser combines new HTML with an
    ///   outdated stylesheet after an update.
    /// </summary>
    [Test] procedure StaticAssetsAreVersionedAndRevalidated;
  end;

implementation

uses
  System.SysUtils, System.Classes, System.RegularExpressions,
  IdHTTP, IdCookieManager,
  Repositories.BooksU, Models.BookU;

{ TV030E2ETests }

procedure TV030E2ETests.PotionsGemsDiceAndBookSwitch;
var
  LHttp: TIdHTTP;
  LCookies: TIdCookieManager;
  LResp, LTriggers, LStep, LItem, LStat, LTemplate, LRevert: string;
  LForest, LSwamp: Int64;

  function BookId(const ASlug: string): Int64;
  var
    LRepo: TBooksRepo;
    LBook: TBook;
  begin
    Result := 0;
    LRepo := TBooksRepo.Create(CConnName);
    try
      for LBook in LRepo.ListBooksForUser(1) do
        if LBook.Slug = ASlug then
          Result := LBook.Id;
    finally
      LRepo.Free;
    end;
    Assert.IsTrue(Result > 0, 'seed book missing: ' + ASlug);
  end;

  function Post(const APath: string; const AFields: array of string;
    AExpected: Integer): string;
  var
    LBody: TStringList;
    LField: string;
  begin
    LBody := TStringList.Create;
    try
      for LField in AFields do
        LBody.Add(LField);
      Result := LHttp.Post(FBaseUrl + APath, LBody);
    finally
      LBody.Free;
    end;
    Assert.AreEqual(AExpected, LHttp.ResponseCode, APath + ': ' + Result);
    LTriggers := LHttp.Response.RawHeaders.Values['HX-Trigger'];
  end;

  function Find(const AText, APattern: string): string;
  var
    LMatch: TMatch;
  begin
    LMatch := TRegEx.Match(AText, APattern, [roSingleLine]);
    Assert.IsTrue(LMatch.Success, 'not found: ' + APattern + ' in ' + AText);
    Result := LMatch.Groups[1].Value;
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
    Post('/signup', ['username=alice', 'password=secret123'], 302);
    LForest := BookId('forest-of-doom');
    LSwamp := BookId('scorpion-swamp');

    // Create with the strength potion as start choice and stamina 18.
    LResp := LHttp.Get(FBaseUrl + '/adventures/new/sections?book_id=' +
      IntToStr(LForest));
    LTemplate := Find(LResp,
      'name="start_template" value="(\d+)" required> St\S+rketrank');
    LStat := Find(LResp, '>St\S+rke</label>.*?name="stat_(\d+)"');
    Post('/adventures', ['book_id=' + IntToStr(LForest), 'title=Potion run',
      'stat_' + LStat + '=18', 'start_template=' + LTemplate], 302);
    LStep := IntToStr(ExtractHiddenInt(Post('/adventures/1/steps',
      ['last_step_id=' + IntToStr(ExtractHiddenInt(
        LHttp.Get(FBaseUrl + '/adventures/1'), 'last_step_id')),
       'to_section=5', 'note='], 200), 'last_step_id'));

    // Lose stamina, drink, and find the value back at its start.
    Post('/adventures/1/stats', ['stat_def_id=' + LStat, 'working=9',
      'reason=Ork', 'last_step_id=' + LStep], 200);
    LItem := Find(LHttp.Get(FBaseUrl + '/adventures/1/inventory'),
      'items/(\d+)/use');
    LResp := Post('/adventures/1/inventory/items/' + LItem + '/use',
      ['last_step_id=' + LStep], 200);
    Assert.IsTrue(LResp.Contains('1/2'), LResp);
    Assert.IsTrue(LTriggers.Contains('stats-changed')
      and LTriggers.Contains('St\u00E4rketrank'), LTriggers);
    LRevert := Find(LTriggers, '(/adventures/1/inventory/events/\d+/revert)');
    LResp := LHttp.Get(FBaseUrl + '/adventures/1/timeline');
    Assert.IsTrue(LResp.Contains('(1/2)'), LResp);
    Assert.IsFalse(LResp.Contains('(Ork)'), 'back at 18 = no net change');

    // Take it back: charge and wound return, a second time is refused.
    Assert.IsTrue(Post(LRevert, [], 200).Contains('2/2'));
    Assert.IsTrue(LHttp.Get(FBaseUrl + '/adventures/1/timeline')
      .Contains('(Ork)'));
    Post(LRevert, [], 409);
    Post('/adventures/1/inventory/items/' + LItem + '/use',
      ['last_step_id=0'], 409);

    // Only the book's dice are accepted.
    Assert.IsTrue(Post('/adventures/1/roll', ['expression=2d6'], 200)
      .Contains('2W6'));
    Post('/adventures/1/roll', ['expression=1d20'], 400);

    // The combat dialog gets the single dice, and they add up to the result.
    LResp := Post('/adventures/1/roll', ['expression=2d6', 'compact=1'], 200);
    Assert.AreEqual(StrToInt(Find(LResp, 'ff-dice-result">(\d+)<')),
      StrToInt(Find(LResp, 'data-value="(\d)"')) +
      StrToInt(Find(LResp, 'data-value="\d".*data-value="(\d)"')), LResp);

    // A fight shows the own values and stores the losses with it.
    LResp := LHttp.Get(FBaseUrl + '/adventures/1/combat/modal');
    Assert.IsTrue(LResp.Contains('data-base="9"'), LResp);
    Post('/adventures/1/combat', ['enemy_name=Troll', 'enemy_stamina_start=7',
      'own_stamina=-2', 'last_step_id=0'], 409);
    Post('/adventures/1/combat', ['enemy_name=Troll', 'enemy_skill=6',
      'enemy_stamina_start=7', 'enemy_delta=-7', 'own_stamina=-2',
      'own_luck=0', 'last_step_id=' + LStep], 200);
    Assert.IsTrue(LTriggers.Contains('stats-changed')
      and LTriggers.Contains('close-modal'), LTriggers);
    Assert.IsTrue(LHttp.Get(FBaseUrl + '/adventures/1/combat/modal')
      .Contains('data-base="7"'));
    LResp := LHttp.Get(FBaseUrl + '/adventures/1/timeline');
    Assert.IsTrue(LResp.Contains('Kampf: Troll') and LResp.Contains('besiegt'),
      LResp);

    // Switch to the swamp: potion and wound stay, gems become available.
    Assert.IsTrue(LHttp.Get(FBaseUrl + '/adventures/1/book?book_id=' +
      IntToStr(LSwamp)).Contains('name="book_id" value="' + IntToStr(LSwamp)));
    Post('/adventures/1/book', ['book_id=999999'], 400);
    Post('/adventures/1/book', ['book_id=' + IntToStr(LSwamp)], 302);
    LResp := LHttp.Get(FBaseUrl + '/adventures/1');
    Assert.IsTrue(LResp.Contains('2/2') and LResp.Contains('Ork'), LResp);
    LTemplate := Find(LHttp.Get(FBaseUrl + '/adventures/1/inventory/add/modal'),
      '"template_id":"(\d+)"[^>]*>\+ Feuer<');
    Post('/adventures/1/inventory', ['kind=gain', 'template_id=' + LTemplate,
      'quantity=4', 'keep_open=1', 'last_step_id=' + LStep], 200);
    Assert.IsFalse(LTriggers.Contains('close-modal'), LTriggers);
    Assert.IsTrue(LHttp.Get(FBaseUrl + '/adventures/1/timeline')
      .Contains('+ 4 Feuer'));
    // A template of another book is refused.
    Post('/adventures/1/inventory', ['kind=gain', 'template_id=1',
      'quantity=1', 'last_step_id=' + LStep], 404);
  finally
    LCookies.Free;
    LHttp.Free;
  end;
end;

procedure TV030E2ETests.StaticAssetsAreVersionedAndRevalidated;
var
  LHttp: TIdHTTP;
  LHtml, LLastModified: string;
  LRef: TMatch;
  LRefs: TMatchCollection;
begin
  LHttp := TIdHTTP.Create(nil);
  try
    LHttp.HTTPOptions := LHttp.HTTPOptions + [hoNoProtocolErrorException];
    LHtml := LHttp.Get(FBaseUrl + '/login');
    LRefs := TRegEx.Matches(LHtml, '(?:href|src)="(/static/[^"]+)"');
    Assert.IsTrue(LRefs.Count >= 4, 'login page should reference static files');
    for LRef in LRefs do
      Assert.IsTrue(TRegEx.IsMatch(LRef.Groups[1].Value, '\?v=[0-9a-f]{12}$'),
        'no content version: ' + LRef.Groups[1].Value);

    LRef := TRegEx.Match(LHtml, '/static/css/app\.css[^"]*');
    LHttp.Get(FBaseUrl + LRef.Value);
    Assert.AreEqual(200, LHttp.Response.ResponseCode);
    Assert.AreEqual('no-cache', LHttp.Response.RawHeaders.Values['Cache-Control']);
    LLastModified := LHttp.Response.RawHeaders.Values['Last-Modified'];

    LHttp.Request.CustomHeaders.Values['If-Modified-Since'] := LLastModified;
    LHttp.Get(FBaseUrl + LRef.Value);
    Assert.AreEqual(304, LHttp.Response.ResponseCode,
      'an unchanged file should not be sent again');
  finally
    LHttp.Free;
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TV030E2ETests);

end.
