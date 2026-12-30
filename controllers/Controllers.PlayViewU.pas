{*******************************************************************************
  Unit Name: Controllers.PlayViewU
  Purpose: View models shared by the play page and its HTMX fragments

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Every builder returns a JSON object or array for ViewData, which takes
    ownership. The same builders serve the full page and the partial
    refreshes, so both always show the same data.
*******************************************************************************}

unit Controllers.PlayViewU;

interface

uses
  JsonDataObjects,
  Models.AdventureU, Models.ItemTemplateU;

type
  /// <summary>Looks up a translated text by key.</summary>
  TL10nFunc = reference to function(const AKey: string): string;

/// <summary>Header data of an adventure.</summary>
function BuildAdventureJson(const AAdv: TAdventure): TJsonObject;
/// <summary>Current and start value of every stat.</summary>
function BuildStatsJson(AAdvId: Int64;
  const ACurrentLang, ADefaultLang: string): TJsonArray;
/// <summary>Current items grouped by category; empty groups are left out.</summary>
/// <param name="ACount">Receives the number of distinct items.</param>
function BuildInventoryJson(AAdvId: Int64; const AL10n: TL10nFunc;
  out ACount: Integer): TJsonArray;
/// <summary>Category choices for a select box.</summary>
function BuildCategoryOptions(const ASelected: string;
  const AL10n: TL10nFunc): TJsonArray;
/// <summary>Integer stats as choices for an item effect.</summary>
function BuildEffectOptions(ABookId: Int64;
  const ASelected, ACurrentLang, ADefaultLang: string): TJsonArray;
/// <summary>Item templates of a book in labelled groups.</summary>
/// <param name="AStartOnly">Only the "choose one at the start" items.</param>
function BuildTemplateGroups(ABookId: Int64; AStartOnly: Boolean;
  const ALang: string; const AL10n: TL10nFunc): TJsonArray;
/// <summary>Dice buttons of a book.</summary>
function BuildDiceJson(ABookId: Int64; const AL10n: TL10nFunc): TJsonArray;
/// <summary>Localised form of a stored expression, e.g. 2d6 -> 2W6.</summary>
function DiceLabel(const AExpression: string; const AL10n: TL10nFunc): string;
/// <summary>Available and consumed spells. Returns False without spells.</summary>
function BuildSpellsJson(AAdvId: Int64; const ALang: string;
  out AAvailable, AConsumed: TJsonArray): Boolean;
/// <summary>Localised title of a book.</summary>
function PickBookTitle(ABookId: Int64;
  const ACurrentLang, ADefaultLang, AFallback: string): string;
/// <summary>True for seed books and the user's own custom books.</summary>
function UserCanUseBook(AUserId, ABookId: Int64): Boolean;

implementation

uses
  System.SysUtils, System.Generics.Collections,
  Models.BookU, Models.StatDefU, Models.AdventureSpellU,
  Repositories.BooksU, Repositories.ItemTemplatesU,
  Services.AdventureStateU, Services.DiceU, Services.LocalizedTitleU;

const
  CMainConnection = 'FFMain';

function BuildAdventureJson(const AAdv: TAdventure): TJsonObject;
begin
  Result := TJsonObject.Create;
  Result.L['id']           := AAdv.Id;
  Result.S['title']        := AAdv.Title;
  Result.S['status']       := AAdv.Status;
  Result.L['book_id']      := AAdv.BookId;
  Result.L['last_step_id'] := AAdv.LastStepId;
end;

function BuildStatsJson(AAdvId: Int64;
  const ACurrentLang, ADefaultLang: string): TJsonArray;
var
  LState: TAdventureStateService;
  LStats: TList<TStatSnapshot>;
  LStat: TStatSnapshot;
  LObj: TJsonObject;
begin
  Result := TJsonArray.Create;
  LState := TAdventureStateService.Create(CMainConnection);
  try
    LStats := LState.GetStatsHistory(AAdvId, ACurrentLang, ADefaultLang);
    try
      for LStat in LStats do
      begin
        LObj := Result.AddObject;
        LObj.L['stat_def_id']  := LStat.StatDefId;
        LObj.S['display_name'] := LStat.DisplayName;
        LObj.S['kind']         := LStat.Kind;
        LObj.S['value']        := LStat.Value;
        LObj.S['start_value']  := LStat.StartValue;
        LObj.B['is_integer']   := SameText(LStat.Kind, 'integer');
      end;
    finally
      LStats.Free;
    end;
  finally
    LState.Free;
  end;
end;

function BuildInventoryJson(AAdvId: Int64; const AL10n: TL10nFunc;
  out ACount: Integer): TJsonArray;
var
  LState: TAdventureStateService;
  LItems: TList<TInventoryItem>;
  LItem: TInventoryItem;
  LCategory: string;
  LGroup, LObj: TJsonObject;
begin
  Result := TJsonArray.Create;
  LState := TAdventureStateService.Create(CMainConnection);
  try
    LItems := LState.GetCurrentInventory(AAdvId);
    try
      ACount := LItems.Count;
      for LCategory in ITEM_CATEGORIES do
      begin
        LGroup := nil;
        for LItem in LItems do
        begin
          if LItem.Meta.Category <> LCategory then
            Continue;
          if LGroup = nil then
          begin
            LGroup := Result.AddObject;
            LGroup.S['key']   := LCategory;
            LGroup.S['label'] := AL10n('cat_' + LCategory);
          end;
          LObj := LGroup.A['entries'].AddObject;
          LObj.L['id']          := LItem.Id;
          LObj.S['name']        := LItem.Name;
          LObj.S['description'] := LItem.Description;
          LObj.I['quantity']    := LItem.Quantity;
          LObj.B['usable']      := LItem.Meta.Charges > 0;
          LObj.B['has_charges'] := LItem.Meta.Charges > 1;
          LObj.B['show_quantity'] := (LItem.Meta.Charges <= 1)
            or (LItem.Quantity > 1);
          LObj.S['charges'] := Format('%d/%d',
            [LItem.ChargesLeft, LItem.Quantity * LItem.Meta.Charges]);
        end;
        if LGroup <> nil then
          LGroup.I['count'] := LGroup.A['entries'].Count;
      end;
    finally
      LItems.Free;
    end;
  finally
    LState.Free;
  end;
end;

function BuildCategoryOptions(const ASelected: string;
  const AL10n: TL10nFunc): TJsonArray;
var
  LCategory: string;
  LObj: TJsonObject;
begin
  Result := TJsonArray.Create;
  for LCategory in ITEM_CATEGORIES do
  begin
    LObj := Result.AddObject;
    LObj.S['key']      := LCategory;
    LObj.S['label']    := AL10n('cat_' + LCategory);
    LObj.B['selected'] := LCategory = ASelected;
  end;
end;

function BuildEffectOptions(ABookId: Int64;
  const ASelected, ACurrentLang, ADefaultLang: string): TJsonArray;
var
  LBooks: TBooksRepo;
  LDef: TStatDef;
  LTitle: TStatDefTitle;
  LTitles: TDictionary<string, string>;
  LObj: TJsonObject;
begin
  Result := TJsonArray.Create;
  LBooks := TBooksRepo.Create(CMainConnection);
  LTitles := TDictionary<string, string>.Create;
  try
    for LDef in LBooks.GetStatDefs(ABookId) do
    begin
      if not SameText(LDef.Kind, 'integer') then
        Continue;
      LTitles.Clear;
      for LTitle in LBooks.GetStatDefTitles(LDef.Id) do
        LTitles.AddOrSetValue(LTitle.Lang, LTitle.DisplayName);
      LObj := Result.AddObject;
      LObj.S['key']      := LDef.Name;
      LObj.S['label']    := TLocalizedTitleService.Pick(LTitles, ACurrentLang,
        ADefaultLang, LDef.Name);
      LObj.B['selected'] := SameText(LDef.Name, ASelected);
    end;
  finally
    LTitles.Free;
    LBooks.Free;
  end;
end;

function BuildTemplateGroups(ABookId: Int64; AStartOnly: Boolean;
  const ALang: string; const AL10n: TL10nFunc): TJsonArray;
var
  LRepo: TItemTemplatesRepo;
  LTemplate: TItemTemplate;
  LGroup, LObj: TJsonObject;
  LKey, LLastKey: string;
begin
  Result := TJsonArray.Create;
  LGroup := nil;
  LLastKey := '';
  LRepo := TItemTemplatesRepo.Create(CMainConnection);
  try
    for LTemplate in LRepo.ListByBook(ABookId, ALang) do
    begin
      if AStartOnly and not LTemplate.StartChoice then
        Continue;
      LKey := LTemplate.Meta.Category + '/' + LTemplate.GroupKey;
      if (LGroup = nil) or (LKey <> LLastKey) then
      begin
        LGroup := Result.AddObject;
        LGroup.S['label'] := AL10n('cat_' + LTemplate.Meta.Category);
        if LTemplate.GroupKey <> '' then
          LGroup.S['label'] := LGroup.S['label'] + ': ' +
            AL10n('tpl_group_' + LTemplate.GroupKey);
        LLastKey := LKey;
      end;
      LObj := LGroup.A['entries'].AddObject;
      LObj.L['id']   := LTemplate.Id;
      LObj.S['name'] := LTemplate.DisplayName;
    end;
  finally
    LRepo.Free;
  end;
end;

function DiceLabel(const AExpression: string; const AL10n: TL10nFunc): string;
begin
  Result := StringReplace(AExpression, 'd', AL10n('dice_letter'), []);
end;

function BuildDiceJson(ABookId: Int64; const AL10n: TL10nFunc): TJsonArray;
var
  LBooks: TBooksRepo;
  LSpec: TDiceSpec;
  LObj: TJsonObject;
begin
  Result := TJsonArray.Create;
  LBooks := TBooksRepo.Create(CMainConnection);
  try
    for LSpec in TDiceSpec.ForBook(LBooks.GetDice(ABookId)) do
    begin
      LObj := Result.AddObject;
      LObj.S['expression'] := LSpec.Expression;
      LObj.S['label']      := DiceLabel(LSpec.Expression, AL10n);
    end;
  finally
    LBooks.Free;
  end;
end;

function BuildSpellsJson(AAdvId: Int64; const ALang: string;
  out AAvailable, AConsumed: TJsonArray): Boolean;
var
  LState: TAdventureStateService;
  LGroups: TArray<TAdventureSpellGroup>;
  LGroup: TAdventureSpellGroup;

  procedure Add(AList: TJsonArray; ACount: Integer);
  var
    LObj: TJsonObject;
  begin
    if ACount <= 0 then
      Exit;
    LObj := AList.AddObject;
    LObj.L['id']           := LGroup.SpellDefId;
    LObj.S['display_name'] := LGroup.DisplayName;
    LObj.I['count']        := ACount;
    LObj.B['count_gt_one'] := ACount > 1;
  end;

begin
  LState := TAdventureStateService.Create(CMainConnection);
  try
    LGroups := LState.GetSpellSnapshot(AAdvId, ALang);
  finally
    LState.Free;
  end;
  AAvailable := TJsonArray.Create;
  AConsumed := TJsonArray.Create;
  for LGroup in LGroups do
  begin
    Add(AAvailable, LGroup.Available);
    Add(AConsumed, LGroup.Consumed);
  end;
  Result := Length(LGroups) > 0;
end;

function PickBookTitle(ABookId: Int64;
  const ACurrentLang, ADefaultLang, AFallback: string): string;
var
  LBooks: TBooksRepo;
  LTitle: TBookTitle;
  LTitles: TDictionary<string, string>;
begin
  LBooks := TBooksRepo.Create(CMainConnection);
  LTitles := TDictionary<string, string>.Create;
  try
    for LTitle in LBooks.GetBookTitles(ABookId) do
      LTitles.AddOrSetValue(LTitle.Lang, LTitle.Title);
    Result := TLocalizedTitleService.Pick(LTitles, ACurrentLang, ADefaultLang,
      AFallback);
  finally
    LTitles.Free;
    LBooks.Free;
  end;
end;

function UserCanUseBook(AUserId, ABookId: Int64): Boolean;
var
  LBooks: TBooksRepo;
  LBook: TBook;
begin
  Result := False;
  LBooks := TBooksRepo.Create(CMainConnection);
  try
    for LBook in LBooks.ListBooksForUser(AUserId) do
      if LBook.Id = ABookId then
        Exit(True);
  finally
    LBooks.Free;
  end;
end;

end.
