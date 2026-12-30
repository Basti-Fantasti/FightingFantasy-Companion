{*******************************************************************************
  Unit Name: Controllers.AdventureCreateU
  Purpose: HTTP controller for the new-adventure form

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Shows the form, serves its book-specific sections (stats, gear, start
    choice, spells) as an HTMX fragment and creates the adventure through
    TAdventureCreateService. Must be registered before TAdventuresController:
    otherwise /adventures/new would match /adventures/($Id).
*******************************************************************************}

unit Controllers.AdventureCreateU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Controllers.BaseU;

type
  /// <summary>Controller behind "new adventure".</summary>
  [MVCPath('')]
  TAdventureCreateController = class(TBaseController)
  strict private
    procedure RenderNewForm(const AError: string);
  public
    /// <summary>Renders the new-adventure form with a localised book dropdown.</summary>
    [MVCPath('/adventures/new')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetNew;

    /// <summary>
    ///   Creates a new adventure from the submitted form (book_id, title) and
    ///   redirects to the play view for the new id.
    /// </summary>
    [MVCPath('/adventures')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    procedure PostCreate;

    /// <summary>
    ///   HTMX fragment endpoint returning the book-specific form sections
    ///   (stats, starting gear, spell picks) for the new-adventure form. The
    ///   client requests this whenever the book select changes so the form
    ///   reflects the selected book's stat defs, starting items, and spell
    ///   defs without a full page reload.
    /// </summary>
    [MVCPath('/adventures/new/sections')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetNewSections;
  end;

implementation

uses
  System.SysUtils, System.Generics.Collections,
  JsonDataObjects,
  AppConfigU,
  Models.BookU, Models.StatDefU, Models.StartingItemU, Models.SpellDefU,
  Repositories.BooksU, Repositories.SpellDefsU,
  Repositories.BookStartingItemsU,
  Services.AdventureCreateU, Services.LocalizedTitleU,
  Controllers.PlayViewU;

const
  CMainConnection = 'FFMain';

resourcestring
  SInvalidBook = 'Invalid book selection.';

{ TAdventureCreateController }

procedure TAdventureCreateController.GetNew;
begin
  RequireLogin;
  RenderNewForm('');
end;

/// <summary>
///   Renders the new-adventure form with the user's available books and an
///   optional error message shown in a notification banner above the form.
///   Shared between GetNew (no error) and PostCreate validation failures so
///   the user sees a properly chromed page instead of a bare error string.
/// </summary>
procedure TAdventureCreateController.RenderNewForm(const AError: string);
var
  LBookRepo: TBooksRepo;
  LBooks: TArray<TBook>;
  LBook: TBook;
  LArr: TJsonArray;
  LObj: TJsonObject;
  LCurrentLang, LDefaultLang: string;
begin
  LCurrentLang := ViewData['current_lang'].AsString;
  LDefaultLang := TAppConfig.DefaultLanguage;

  LArr := TJsonArray.Create;
  LBookRepo := TBooksRepo.Create(CMainConnection);
  try
    LBooks := LBookRepo.ListBooksForUser(CurrentUserId);
    for LBook in LBooks do
    begin
      LObj := LArr.AddObject;
      LObj.L['id']    := LBook.Id;
      LObj.S['title'] := PickBookTitle(LBook.Id,
        LCurrentLang, LDefaultLang, LBook.Slug);
    end;
  finally
    LBookRepo.Free;
  end;

  ViewData['books'] := LArr;
  ViewData['error'] := AError;
  Render(RenderView('pages/adventures/new'));
end;

procedure TAdventureCreateController.PostCreate;
var
  LSvc: TAdventureCreateService;
  LReq: TAdventureCreateRequest;
  LBookRepo: TBooksRepo;
  LSpellRepo: TSpellDefsRepo;
  LItemsRepo: TBookStartingItemsRepo;
  LStatDefs: TArray<TStatDef>;
  LSpells: TArray<TSpellDef>;
  LGearRows: TArray<TStartingItemRow>;
  LGear: TStartingItemRow;
  LIdx: Integer;
  LNewId: Int64;
  LLang: string;
  LMagicStatDefId: Int64;
  LBookIdStr, LTitle: string;
  LBookId: Int64;
begin
  RequireLogin;
  LLang := ViewData['current_lang'].AsString;

  LBookIdStr := Trim(Context.Request.ContentParam('book_id'));
  LTitle     := Trim(Context.Request.ContentParam('title'));
  LBookId    := StrToInt64Def(LBookIdStr, 0);

  if LBookId <= 0 then
  begin
    Context.Response.StatusCode := HTTP_STATUS.BadRequest;
    RenderNewForm(L10n('adv_error_book_required'));
    Exit;
  end;
  if LTitle = '' then
  begin
    Context.Response.StatusCode := HTTP_STATUS.BadRequest;
    RenderNewForm(L10n('adv_error_title_required'));
    Exit;
  end;

  if not UserCanUseBook(CurrentUserId, LBookId) then
  begin
    Context.Response.StatusCode := HTTP_STATUS.BadRequest;
    RenderNewForm(L10n('adv_error_invalid_book'));
    Exit;
  end;

  // Gather book-specific definitions so we know which form fields to read
  // and so we can default missing values back to the book defaults.
  LBookRepo  := TBooksRepo.Create(CMainConnection);
  LSpellRepo := TSpellDefsRepo.Create(CMainConnection);
  LItemsRepo := TBookStartingItemsRepo.Create(CMainConnection);
  try
    LStatDefs := LBookRepo.GetStatDefs(LBookId);
    LSpells   := LSpellRepo.ListByBook(LBookId);
    LGearRows := LItemsRepo.ListByBookLocalized(LBookId, LLang);
  finally
    LItemsRepo.Free;
    LSpellRepo.Free;
    LBookRepo.Free;
  end;

  LReq := Default(TAdventureCreateRequest);
  LReq.UserId := CurrentUserId;
  LReq.BookId := LBookId;
  LReq.Title  := LTitle;
  LReq.Lang   := LLang;

  // Stats: one form field per stat def (stat_<id>). We also note the
  // magic stat def id (case-insensitive name match) so the service can
  // enforce the spell budget against it.
  SetLength(LReq.StatValues, Length(LStatDefs));
  LMagicStatDefId := 0;
  for LIdx := 0 to High(LStatDefs) do
  begin
    LReq.StatValues[LIdx].StatDefId := LStatDefs[LIdx].Id;
    LReq.StatValues[LIdx].Value :=
      Trim(Context.Request.ContentParam(
        'stat_' + IntToStr(LStatDefs[LIdx].Id)));
    if SameText(LStatDefs[LIdx].Name, 'magic') then
      LMagicStatDefId := LStatDefs[LIdx].Id;
  end;

  // Gear: per starting-item slug, three fields (keep flag, optional rename,
  // quantity override). Missing name falls back to the localised default;
  // missing quantity falls back to the book-defined quantity.
  SetLength(LReq.GearRows, Length(LGearRows));
  for LIdx := 0 to High(LGearRows) do
  begin
    LGear := LGearRows[LIdx];
    LReq.GearRows[LIdx].Slug := LGear.Slug;
    LReq.GearRows[LIdx].Keep :=
      Context.Request.ContentParam('gear_keep_' + LGear.Slug) = '1';
    LReq.GearRows[LIdx].Name :=
      Trim(Context.Request.ContentParam('gear_name_' + LGear.Slug));
    if LReq.GearRows[LIdx].Name = '' then
      LReq.GearRows[LIdx].Name := LGear.DisplayName;
    LReq.GearRows[LIdx].Category := LGear.Category;
    LReq.GearRows[LIdx].Quantity := StrToIntDef(
      Context.Request.ContentParam('gear_qty_' + LGear.Slug),
      LGear.Quantity);
  end;

  LReq.StartTemplateId := StrToInt64Def(
    Context.Request.ContentParam('start_template'), 0);

  // Spells: only meaningful when the book actually has spell defs. The
  // budget is anchored on the magic stat def id (0 when no magic stat).
  if Length(LSpells) > 0 then
    LReq.SpellBudgetStatDefId := LMagicStatDefId
  else
    LReq.SpellBudgetStatDefId := 0;
  SetLength(LReq.SpellPicks, Length(LSpells));
  for LIdx := 0 to High(LSpells) do
  begin
    LReq.SpellPicks[LIdx].SpellDefId := LSpells[LIdx].Id;
    LReq.SpellPicks[LIdx].Count := StrToIntDef(
      Context.Request.ContentParam(
        'spell_count_' + IntToStr(LSpells[LIdx].Id)),
      0);
  end;

  LSvc := TAdventureCreateService.Create(CMainConnection);
  try
    try
      LNewId := LSvc.CreateAdventure(LReq);
    except
      on E: EAdventureCreateError do
      begin
        Context.Response.StatusCode := HTTP_STATUS.BadRequest;
        RenderNewForm(E.Message);
        Exit;
      end;
    end;
  finally
    LSvc.Free;
  end;

  Redirect('/adventures/' + IntToStr(LNewId));
end;

procedure TAdventureCreateController.GetNewSections;
var
  LBookIdStr: string;
  LBookId: Int64;
  LBookRepo: TBooksRepo;
  LSpellRepo: TSpellDefsRepo;
  LItemsRepo: TBookStartingItemsRepo;
  LStatDefs: TArray<TStatDef>;
  LSpells: TArray<TSpellDef>;
  LGearRows: TArray<TStartingItemRow>;
  LStatsArr, LGearArr, LSpellsArr, LChoices: TJsonArray;
  LObj: TJsonObject;
  LIdx: Integer;
  LLang, LDefaultLang: string;
  LStatTitles: TArray<TStatDefTitle>;
  LStatTitle: TStatDefTitle;
  LStatTitleDict: TDictionary<string, string>;
  LSpellTitles: TArray<TSpellDefTitle>;
  LSpellTitleNames, LSpellTitleDescs: TDictionary<string, string>;
  LSpellTitle: TSpellDefTitle;
  LSpellBudget: Integer;
begin
  RequireLogin;
  LLang := ViewData['current_lang'].AsString;
  LDefaultLang := TAppConfig.DefaultLanguage;

  LBookIdStr := Context.Request.QueryStringParam('book_id');
  LBookId := StrToInt64Def(LBookIdStr, 0);

  // No book selected yet: render an empty fragment so the form clears.
  if LBookId <= 0 then
  begin
    Render('');
    Exit;
  end;

  if not UserCanUseBook(CurrentUserId, LBookId) then
  begin
    Context.Response.StatusCode := HTTP_STATUS.BadRequest;
    Render(SInvalidBook);
    Exit;
  end;

  LBookRepo  := TBooksRepo.Create(CMainConnection);
  LSpellRepo := TSpellDefsRepo.Create(CMainConnection);
  LItemsRepo := TBookStartingItemsRepo.Create(CMainConnection);
  try
    LStatDefs := LBookRepo.GetStatDefs(LBookId);
    LSpells   := LSpellRepo.ListByBook(LBookId);
    LGearRows := LItemsRepo.ListByBookLocalized(LBookId, LLang);

    LStatsArr  := TJsonArray.Create;
    LGearArr   := TJsonArray.Create;
    LSpellsArr := TJsonArray.Create;
    // ViewData takes ownership of the arrays.

    // Stats: resolve a localised display_name for each stat def using the
    // same fallback chain as the play view (current lang -> default lang ->
    // machine name).
    LSpellBudget := 0;
    for LIdx := 0 to High(LStatDefs) do
    begin
      LStatTitleDict := TDictionary<string, string>.Create;
      try
        LStatTitles := LBookRepo.GetStatDefTitles(LStatDefs[LIdx].Id);
        for LStatTitle in LStatTitles do
          LStatTitleDict.AddOrSetValue(LStatTitle.Lang, LStatTitle.DisplayName);
        LObj := LStatsArr.AddObject;
        LObj.L['id']            := LStatDefs[LIdx].Id;
        LObj.S['display_name']  := TLocalizedTitleService.Pick(LStatTitleDict,
          LLang, LDefaultLang, LStatDefs[LIdx].Name);
        LObj.S['default_value'] := LStatDefs[LIdx].DefaultValue;
        LObj.B['is_magic']      := SameText(LStatDefs[LIdx].Name, 'magic');
      finally
        LStatTitleDict.Free;
      end;
      // Capture the default magic value so the template can render the
      // spell-picker budget. The picker reads the live input value via the
      // is_magic flag above so the budget tracks edits to the stat input.
      if SameText(LStatDefs[LIdx].Name, 'magic') then
        LSpellBudget := StrToIntDef(LStatDefs[LIdx].DefaultValue, 0);
    end;

    for LIdx := 0 to High(LGearRows) do
    begin
      LObj := LGearArr.AddObject;
      LObj.S['slug']         := LGearRows[LIdx].Slug;
      LObj.S['display_name'] := LGearRows[LIdx].DisplayName;
      LObj.I['quantity']     := LGearRows[LIdx].Quantity;
    end;

    // Spells: resolve display_name + description per spell, preferring the
    // current language and falling back to any available title row (mirrors
    // the four-step pattern used elsewhere but lighter — we just want
    // something readable in the picker).
    for LIdx := 0 to High(LSpells) do
    begin
      LSpellTitleNames := TDictionary<string, string>.Create;
      LSpellTitleDescs := TDictionary<string, string>.Create;
      try
        LSpellTitles := LSpellRepo.ListTitles(LSpells[LIdx].Id);
        for LSpellTitle in LSpellTitles do
        begin
          LSpellTitleNames.AddOrSetValue(LSpellTitle.Lang, LSpellTitle.DisplayName);
          LSpellTitleDescs.AddOrSetValue(LSpellTitle.Lang, LSpellTitle.Description);
        end;
        LObj := LSpellsArr.AddObject;
        LObj.L['id']           := LSpells[LIdx].Id;
        LObj.S['display_name'] := TLocalizedTitleService.Pick(LSpellTitleNames,
          LLang, LDefaultLang, LSpells[LIdx].Slug);
        LObj.S['description']  := TLocalizedTitleService.Pick(LSpellTitleDescs,
          LLang, LDefaultLang, '');
      finally
        LSpellTitleDescs.Free;
        LSpellTitleNames.Free;
      end;
    end;
  finally
    LItemsRepo.Free;
    LSpellRepo.Free;
    LBookRepo.Free;
  end;

  ViewData['book_id']        := LBookIdStr;
  ViewData['stats']          := LStatsArr;
  ViewData['gear']           := LGearArr;
  ViewData['spells']         := LSpellsArr;
  ViewData['spell_budget']   := IntToStr(LSpellBudget);
  ViewData['spells_present'] := Length(LSpells) > 0;
  ViewData['gear_present']   := Length(LGearRows) > 0;
  LChoices := BuildTemplateGroups(LBookId, True, LLang, L10n);
  ViewData['start_choices']         := LChoices;
  ViewData['start_choices_present'] := LChoices.Count > 0;

  Render(RenderView('pages/adventures/_new_sections'));
end;

end.
