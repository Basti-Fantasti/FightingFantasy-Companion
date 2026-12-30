{*******************************************************************************
  Unit Name: Tests.Services.V030U
  Purpose: DUnitX tests for charges, step changes, book switch, dice, migration

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Each database test runs on its own migrated temp database with two books:
    "citadel" (skill, stamina, luck, magic) and "forest" (skill, stamina, luck).
    The adventure starts on "citadel" with a setup step that sets skill 10,
    stamina 18, luck 9 and magic 7.
*******************************************************************************}

unit Tests.Services.V030U;

interface

uses
  DUnitX.TestFramework,
  Models.ItemTemplateU;

type
  /// <summary>Dice expression parsing.</summary>
  [TestFixture]
  TDiceSpecTests = class
  public
    [TestCase('1d6', '1d6,True')]
    [TestCase('2d20 upper case', ' 2D20 ,True')]
    [TestCase('percentile', '1d100,True')]
    [TestCase('five dice', '5d6,False')]
    [TestCase('zero dice', '0d6,False')]
    [TestCase('odd sides', '1d7,False')]
    [TestCase('byte overflow', '1d260,False')]
    [TestCase('junk', 'abc,False')]
    procedure ParsesOnlySupportedDice(const AText: string; AExpected: Boolean);
    [Test] procedure ListFallsBackToDefault;
    [Test] procedure RollStaysInRange;
  end;

  /// <summary>Items, timeline changes, book switch and migration.</summary>
  [TestFixture]
  TV030ServiceTests = class
  private
    FDb: string;
    FUser, FCitadel, FForest, FAdv, FSetup, FStep: Int64;
    function StatId(ABook: Int64; const AName: string): Int64;
    function StatValue(const AName: string): string;
    function AddStep(ATo: Integer): Int64;
    function AddItem(AStep: Int64; const AName: string; AQty: Integer;
      const AMeta: TItemMeta): Int64;
    procedure Event(AStep, AItem: Int64; const AKind: string; AQty: Integer);
    procedure Change(AStep: Int64; const AStat, AOld, ANew, AReason: string);
    function Units(AItem: Int64): Integer;
    function Charges(AItem: Int64): Integer;
    function Chips(AStep: Int64): string;
    procedure Fight(AStamina, ALuck: Integer);
    procedure Undo(AStep: Int64; AUndone: Boolean);
    procedure Exec(const ASql: string);
    function Scalar(const ASql: string): string;
  public
    [Setup] procedure SetUp;
    [TearDown] procedure TearDown;
    [Test] procedure PotionRestoresStartValueAndCountsCharges;
    [Test] procedure LuckPotionAddsBonusWithoutRaisingStart;
    [Test] procedure PotionNeverLowersAStat;
    [Test] procedure UndoRestoresChargeAndStat;
    [Test] procedure StonesAreStruckOffOneByOne;
    [Test] procedure PlainItemsCannotBeUsed;
    [Test] procedure LosingAUnitKeepsFullPotions;
    [Test] procedure RevertUseRestoresChargeAndStat;
    [Test] procedure RevertRefusesOlderSteps;
    [Test] procedure FightStoresOwnLossesOncePerStat;
    [Test] procedure UndoneFightGivesLossesBack;
    [Test] procedure FightNeverDropsBelowZero;
    [Test] procedure FightWithoutLossesStoresNoChange;
    [Test] procedure StepChangesAreNetted;
    [Test] procedure SetupStartValuesAreNoChanges;
    [Test] procedure UndoneStepDoesNotInfluenceLaterSteps;
    [Test] procedure ForeignStatsAreCarriedByNameAndComeBack;
    [Test] procedure SwitchMovesOnlyChosenNotes;
    [Test] procedure SwitchPreviewListsHiddenStats;
    [Test] procedure MigrationUpgradesV020Schema;
  end;

implementation

uses
  System.SysUtils, System.Variants, System.Generics.Collections,
  FireDAC.Comp.Client,
  Repositories.MigrationU, Repositories.UsersU, Repositories.BooksU,
  Repositories.AdventuresU, Repositories.StepsU, Repositories.BookNotesU,
  Repositories.InventoryItemsU, Repositories.InventoryEventsU,
  Repositories.StatChangesU,
  Services.AdventureStateU, Services.DiceU, Services.CombatU, Services.InventoryActionsU,
  Services.StepChangesU, Services.BookSwitchU,
  TestHelpers.DbU;

{ TDiceSpecTests }

procedure TDiceSpecTests.ParsesOnlySupportedDice(const AText: string;
  AExpected: Boolean);
var
  LSpec: TDiceSpec;
begin
  Assert.AreEqual(AExpected, TDiceSpec.TryParse(AText, LSpec));
end;

procedure TDiceSpecTests.ListFallsBackToDefault;
begin
  Assert.AreEqual<Integer>(2, Length(TDiceSpec.ForBook('')));
  Assert.AreEqual<Integer>(3, Length(TDiceSpec.ForBook('1d6, 2d6, 1d20')));
  Assert.AreEqual('1W20', TDiceSpec.ForBook('1d20')[0].Display('W'));
end;

procedure TDiceSpecTests.RollStaysInRange;
var
  LSpec: TDiceSpec;
  I, LFace: Integer;
  LFaces: TArray<Integer>;
begin
  Assert.IsTrue(TDiceSpec.TryParse('2d20', LSpec));
  for I := 1 to 2000 do
  begin
    LFaces := LSpec.Roll;
    Assert.AreEqual<Integer>(2, Length(LFaces));
    for LFace in LFaces do
      Assert.IsTrue((LFace >= 1) and (LFace <= 20));
  end;
end;

{ TV030ServiceTests }

procedure TV030ServiceTests.Exec(const ASql: string);
var
  LC: TFDConnection;
begin
  LC := TFDConnection.Create(nil);
  try
    LC.ConnectionDefName := FDb;
    LC.Open;
    LC.ExecSQL(ASql);
  finally
    LC.Free;
  end;
end;

function TV030ServiceTests.Scalar(const ASql: string): string;
var
  LC: TFDConnection;
begin
  LC := TFDConnection.Create(nil);
  try
    LC.ConnectionDefName := FDb;
    LC.Open;
    Result := VarToStr(LC.ExecSQLScalar(ASql));
  finally
    LC.Free;
  end;
end;

procedure TV030ServiceTests.SetUp;
var
  LUsers: TUsersRepo;
  LBooks: TBooksRepo;
  LAdvs: TAdventuresRepo;
  LSteps: TStepsRepo;
  LName: string;
  LOrd: Integer;
begin
  FDb := TDbHelper.NewMemoryDb;
  LUsers := TUsersRepo.Create(FDb);
  LBooks := TBooksRepo.Create(FDb);
  LAdvs := TAdventuresRepo.Create(FDb);
  LSteps := TStepsRepo.Create(FDb);
  try
    FUser := LUsers.Insert('alice', 'h');
    FCitadel := LBooks.UpsertSeedBook('citadel', 'x');
    FForest := LBooks.UpsertSeedBook('forest', 'x');
    LOrd := 0;
    for LName in ['skill', 'stamina', 'luck', 'magic'] do
    begin
      LBooks.UpsertStatDef(FCitadel, LOrd, LName, 'integer', '0');
      if LName <> 'magic' then
        LBooks.UpsertStatDef(FForest, LOrd, LName, 'integer', '0');
      Inc(LOrd);
    end;
    FAdv := LAdvs.Create(FUser, FCitadel, 'run');
    FSetup := LSteps.InsertSetup(FAdv);
    LAdvs.SetLastStepId(FAdv, FSetup);
  finally
    LSteps.Free;
    LAdvs.Free;
    LBooks.Free;
    LUsers.Free;
  end;
  Change(FSetup, 'skill', '', '10', '');
  Change(FSetup, 'stamina', '', '18', '');
  Change(FSetup, 'luck', '', '9', '');
  Change(FSetup, 'magic', '', '7', '');
  FStep := AddStep(10);
end;

procedure TV030ServiceTests.TearDown;
begin
  TDbHelper.Drop(FDb);
end;

function TV030ServiceTests.StatId(ABook: Int64; const AName: string): Int64;
begin
  Result := StrToInt64(Scalar(Format(
    'SELECT id FROM stat_defs WHERE book_id=%d AND name=''%s''',
    [ABook, AName])));
end;

function TV030ServiceTests.StatValue(const AName: string): string;
var
  LSvc: TAdventureStateService;
  LList: TList<TStatSnapshot>;
  LStat: TStatSnapshot;
begin
  Result := '(missing)';
  LSvc := TAdventureStateService.Create(FDb);
  try
    LList := LSvc.GetStatsHistory(FAdv, 'de', 'de');
    try
      for LStat in LList do
        if LStat.Name = AName then
          Result := LStat.Value;
    finally
      LList.Free;
    end;
  finally
    LSvc.Free;
  end;
end;

function TV030ServiceTests.AddStep(ATo: Integer): Int64;
var
  LSteps: TStepsRepo;
  LAdvs: TAdventuresRepo;
begin
  LSteps := TStepsRepo.Create(FDb);
  LAdvs := TAdventuresRepo.Create(FDb);
  try
    Result := LSteps.Insert(FAdv, 0, ATo, '', False, False, False);
    LAdvs.UpdateLastStep(FAdv, Result);
  finally
    LAdvs.Free;
    LSteps.Free;
  end;
end;

procedure TV030ServiceTests.Undo(AStep: Int64; AUndone: Boolean);
var
  LSteps: TStepsRepo;
  LAdvs: TAdventuresRepo;
begin
  LSteps := TStepsRepo.Create(FDb);
  LAdvs := TAdventuresRepo.Create(FDb);
  try
    LSteps.SetUndone(AStep, AUndone);
    LAdvs.SyncLastStep(FAdv);
  finally
    LAdvs.Free;
    LSteps.Free;
  end;
end;

procedure TV030ServiceTests.Event(AStep, AItem: Int64; const AKind: string;
  AQty: Integer);
var
  LRepo: TInventoryEventsRepo;
begin
  LRepo := TInventoryEventsRepo.Create(FDb);
  try
    LRepo.Insert(AStep, AItem, AKind, 'x', AQty, '');
  finally
    LRepo.Free;
  end;
end;

function TV030ServiceTests.AddItem(AStep: Int64; const AName: string;
  AQty: Integer; const AMeta: TItemMeta): Int64;
var
  LRepo: TInventoryItemsRepo;
begin
  LRepo := TInventoryItemsRepo.Create(FDb);
  try
    Result := LRepo.FindOrCreateWithMeta(FAdv, AName, AMeta);
  finally
    LRepo.Free;
  end;
  Event(AStep, Result, 'gain', AQty);
end;

procedure TV030ServiceTests.Change(AStep: Int64;
  const AStat, AOld, ANew, AReason: string);
var
  LRepo: TStatChangesRepo;
begin
  LRepo := TStatChangesRepo.Create(FDb);
  try
    LRepo.Insert(AStep, StatId(FCitadel, AStat), AOld, ANew, AReason);
  finally
    LRepo.Free;
  end;
end;

function TV030ServiceTests.Units(AItem: Int64): Integer;
var
  LSvc: TAdventureStateService;
  LList: TList<TInventoryItem>;
  LItem: TInventoryItem;
begin
  Result := 0;
  LSvc := TAdventureStateService.Create(FDb);
  try
    LList := LSvc.GetCurrentInventory(FAdv);
    try
      for LItem in LList do
        if LItem.Id = AItem then
          Result := LItem.Quantity;
    finally
      LList.Free;
    end;
  finally
    LSvc.Free;
  end;
end;

function TV030ServiceTests.Charges(AItem: Int64): Integer;
var
  LSvc: TAdventureStateService;
  LList: TList<TInventoryItem>;
  LItem: TInventoryItem;
begin
  Result := 0;
  LSvc := TAdventureStateService.Create(FDb);
  try
    LList := LSvc.GetCurrentInventory(FAdv);
    try
      for LItem in LList do
        if LItem.Id = AItem then
          Result := LItem.ChargesLeft;
    finally
      LList.Free;
    end;
  finally
    LSvc.Free;
  end;
end;

/// <summary>Compact text form of a step's changes for assertions.</summary>
function TV030ServiceTests.Chips(AStep: Int64): string;
var
  LSvc: TStepChangesService;
  LAll: TDictionary<Int64, TStepChanges>;
  LEntry: TStepChanges;
  LChange: TStepChange;
begin
  Result := '';
  LSvc := TStepChangesService.Create(FDb);
  try
    LAll := LSvc.Build(FAdv, 'de', 'de');
    try
      if LAll.TryGetValue(AStep, LEntry) then
        for LChange in LEntry.Changes do
        begin
          if Result <> '' then
            Result := Result + '|';
          case LChange.Kind of
            sckGain: Result := Result + Format('+%d %s', [LChange.Amount, LChange.Name]);
            sckLose: Result := Result + Format('-%d %s', [LChange.Amount, LChange.Name]);
            sckUse: Result := Result + Format('use %s %d/%d',
              [LChange.Name, LChange.Remaining, LChange.Capacity]);
            sckStat: Result := Result + Format('%s %s>%s %s',
              [LChange.Name, LChange.OldValue, LChange.NewValue, LChange.Reason]);
          end;
        end;
    finally
      LAll.Free;
    end;
  finally
    LSvc.Free;
  end;
end;

procedure UseIt(const ADb: string; AAdv, AItem: Int64);
var
  LSvc: TInventoryActionService;
begin
  LSvc := TInventoryActionService.Create(ADb);
  try
    LSvc.UseItem(AAdv, AItem);
  finally
    LSvc.Free;
  end;
end;

procedure TV030ServiceTests.PotionRestoresStartValueAndCountsCharges;
var
  LItem: Int64;
begin
  LItem := AddItem(FStep, 'Potion', 1, TItemMeta.Make('potion', 2, 'stamina', 0));
  Change(FStep, 'stamina', '18', '9', '');
  AddStep(20);
  UseIt(FDb, FAdv, LItem);
  Assert.AreEqual('18', StatValue('stamina'));
  Assert.AreEqual(1, Units(LItem));
  Assert.AreEqual(1, Charges(LItem));
  UseIt(FDb, FAdv, LItem);
  Assert.AreEqual(0, Units(LItem), 'empty potion disappears');
  Assert.WillRaise(procedure begin UseIt(FDb, FAdv, LItem) end,
    EInventoryActionError);
end;

procedure TV030ServiceTests.LuckPotionAddsBonusWithoutRaisingStart;
var
  LItem: Int64;
begin
  LItem := AddItem(FStep, 'Luck', 1, TItemMeta.Make('potion', 2, 'luck', 1));
  UseIt(FDb, FAdv, LItem);
  Assert.AreEqual('10', StatValue('luck'));
  Change(FStep, 'luck', '10', '6', '');
  UseIt(FDb, FAdv, LItem);
  Assert.AreEqual('10', StatValue('luck'), 'second draught starts from 9 again');
end;

procedure TV030ServiceTests.PotionNeverLowersAStat;
var
  LItem: Int64;
begin
  LItem := AddItem(FStep, 'Potion', 1, TItemMeta.Make('potion', 2, 'stamina', 0));
  Change(FStep, 'stamina', '18', '20', '');
  UseIt(FDb, FAdv, LItem);
  Assert.AreEqual('20', StatValue('stamina'));
  Assert.AreEqual(1, Charges(LItem));
end;

procedure TV030ServiceTests.UndoRestoresChargeAndStat;
var
  LItem, LUseStep: Int64;
begin
  LItem := AddItem(FStep, 'Potion', 1, TItemMeta.Make('potion', 2, 'stamina', 0));
  Change(FStep, 'stamina', '18', '9', '');
  LUseStep := AddStep(20);
  UseIt(FDb, FAdv, LItem);
  Undo(LUseStep, True);
  Assert.AreEqual('9', StatValue('stamina'));
  Assert.AreEqual(2, Charges(LItem));
  Undo(LUseStep, False);
  Assert.AreEqual('18', StatValue('stamina'));
  Assert.AreEqual(1, Charges(LItem));
end;

procedure TV030ServiceTests.StonesAreStruckOffOneByOne;
var
  LItem: Int64;
begin
  LItem := AddItem(FStep, 'Fire', 4, TItemMeta.Make('stone', 1, '', 0));
  UseIt(FDb, FAdv, LItem);
  Assert.AreEqual(3, Units(LItem));
  Assert.AreEqual('+4 Fire|use Fire 3/0', Chips(FStep));
end;

procedure TV030ServiceTests.PlainItemsCannotBeUsed;
var
  LItem: Int64;
begin
  LItem := AddItem(FStep, 'Rope', 1, TItemMeta.Make('gear', 0, '', 0));
  Assert.WillRaise(procedure begin UseIt(FDb, FAdv, LItem) end,
    EInventoryActionError);
  Assert.AreEqual(1, Units(LItem));
end;

procedure TV030ServiceTests.LosingAUnitKeepsFullPotions;
var
  LItem: Int64;
begin
  LItem := AddItem(FStep, 'Potion', 2, TItemMeta.Make('potion', 2, '', 0));
  UseIt(FDb, FAdv, LItem);
  Assert.AreEqual(2, Units(LItem));
  Event(FStep, LItem, 'lose', 1);
  Assert.AreEqual(1, Units(LItem));
  Assert.AreEqual(2, Charges(LItem), 'the opened potion goes first');
end;

procedure TV030ServiceTests.RevertUseRestoresChargeAndStat;
var
  LItem: Int64;
  LSvc: TInventoryActionService;
begin
  LItem := AddItem(FSetup, 'Potion', 1, TItemMeta.Make('potion', 2, 'stamina', 0));
  Change(FSetup, 'stamina', '18', '9', '');
  LSvc := TInventoryActionService.Create(FDb);
  try
    LSvc.RevertEvent(FAdv, LSvc.UseItem(FAdv, LItem).EventId);
  finally
    LSvc.Free;
  end;
  Assert.AreEqual('9', StatValue('stamina'));
  Assert.AreEqual(2, Charges(LItem));
  Assert.AreEqual('0', Scalar('SELECT flag_item+flag_stat FROM steps WHERE id=' +
    IntToStr(FStep)), 'markers are cleared with the last event');
end;

procedure TV030ServiceTests.Fight(AStamina, ALuck: Integer);
var
  LSvc: TCombatService;
  LFight: TFight;
begin
  LFight := Default(TFight);
  LFight.EnemyName := 'Ork';
  LFight.EnemySkill := 6;
  LFight.EnemyStaminaStart := 5;
  LFight.Reason := 'Fight: Ork';
  LSvc := TCombatService.Create(FDb);
  try
    // 'courage' does not exist in this book and must be ignored.
    LSvc.RecordFight(FAdv, LFight, [TStatDelta.Make('stamina', AStamina),
      TStatDelta.Make('luck', ALuck), TStatDelta.Make('courage', -1)]);
  finally
    LSvc.Free;
  end;
end;

procedure TV030ServiceTests.FightStoresOwnLossesOncePerStat;
begin
  Fight(-4, -1);
  Assert.AreEqual('14', StatValue('stamina'));
  Assert.AreEqual('8', StatValue('luck'));
  Assert.AreEqual('10', StatValue('skill'));
  Assert.AreEqual('2', Scalar(Format('SELECT COUNT(*) FROM stat_changes ' +
    'WHERE step_id=%d AND reason=''Fight: Ork''', [FStep])));
  Assert.AreEqual('defeated', Scalar('SELECT outcome FROM combat_records'));
  Assert.AreEqual('2', Scalar(Format(
    'SELECT flag_fight+flag_stat FROM steps WHERE id=%d', [FStep])));
end;

procedure TV030ServiceTests.UndoneFightGivesLossesBack;
begin
  Fight(-4, -1);
  Undo(FStep, True);
  Assert.AreEqual('18', StatValue('stamina'));
  Assert.AreEqual('9', StatValue('luck'));
  Undo(FStep, False);
  Assert.AreEqual('14', StatValue('stamina'));
end;

procedure TV030ServiceTests.FightNeverDropsBelowZero;
begin
  Fight(-50, 0);
  Assert.AreEqual('0', StatValue('stamina'));
end;

procedure TV030ServiceTests.FightWithoutLossesStoresNoChange;
begin
  Fight(0, 0);
  Assert.AreEqual('0', Scalar(Format('SELECT COUNT(*) + ' +
    '(SELECT flag_stat FROM steps WHERE id=%0:d) FROM stat_changes ' +
    'WHERE step_id=%0:d', [FStep])));
end;

procedure TV030ServiceTests.RevertRefusesOlderSteps;
var
  LItem, LEvent: Int64;
  LSvc: TInventoryActionService;
begin
  LItem := AddItem(FStep, 'Fire', 2, TItemMeta.Make('stone', 1, '', 0));
  LSvc := TInventoryActionService.Create(FDb);
  try
    LEvent := LSvc.UseItem(FAdv, LItem).EventId;
    AddStep(20);
    Assert.WillRaise(procedure begin LSvc.RevertEvent(FAdv, LEvent) end,
      EInventoryActionError);
  finally
    LSvc.Free;
  end;
  Assert.AreEqual(1, Units(LItem));
end;

procedure TV030ServiceTests.StepChangesAreNetted;
var
  LRope, LRing: Int64;
begin
  LRing := AddItem(FStep, 'Ring', 1, TItemMeta.Make('treasure', 0, '', 0));
  FStep := AddStep(20);
  Change(FStep, 'stamina', '18', '16', 'Ork');
  Change(FStep, 'stamina', '16', '14', 'Ork');
  Change(FStep, 'luck', '9', '8', '');
  Change(FStep, 'luck', '8', '9', '');
  LRope := AddItem(FStep, 'Rope', 1, TItemMeta.Make('gear', 0, '', 0));
  Event(FStep, LRope, 'lose', 1);
  Event(FStep, LRing, 'modify', 0);
  Assert.AreEqual('-1 Ring|stamina 18>14 Ork', Chips(FStep));
end;

procedure TV030ServiceTests.SetupStartValuesAreNoChanges;
begin
  Assert.AreEqual('', Chips(FSetup));
  Change(FSetup, 'skill', '10', '11', '');
  Assert.AreEqual('skill 10>11 ', Chips(FSetup));
end;

procedure TV030ServiceTests.UndoneStepDoesNotInfluenceLaterSteps;
var
  LUndone, LLast: Int64;
begin
  LUndone := AddStep(20);
  Change(LUndone, 'stamina', '18', '10', '');
  Undo(LUndone, True);
  LLast := AddStep(30);
  Change(LLast, 'stamina', '18', '17', '');
  Assert.AreEqual('stamina 18>10 ', Chips(LUndone));
  Assert.AreEqual('stamina 18>17 ', Chips(LLast));
end;

procedure TV030ServiceTests.ForeignStatsAreCarriedByNameAndComeBack;
var
  LSvc: TBookSwitchService;
begin
  Change(FStep, 'stamina', '18', '12', '');
  Change(FStep, 'magic', '7', '5', '');
  LSvc := TBookSwitchService.Create(FDb);
  try
    LSvc.SwitchBook(FAdv, FForest, nil);
    Assert.AreEqual('12', StatValue('stamina'));
    Assert.AreEqual('10', StatValue('skill'));
    Assert.AreEqual('(missing)', StatValue('magic'));
    Assert.AreEqual('stamina 18>12 ', Chips(FStep));
    LSvc.SwitchBook(FAdv, FCitadel, nil);
    Assert.AreEqual('12', StatValue('stamina'));
    Assert.AreEqual('5', StatValue('magic'));
  finally
    LSvc.Free;
  end;
end;

procedure TV030ServiceTests.SwitchMovesOnlyChosenNotes;
var
  LNotes: TBookNotesRepo;
  LSvc: TBookSwitchService;
  LMove: Int64;
begin
  LNotes := TBookNotesRepo.Create(FDb);
  LSvc := TBookSwitchService.Create(FDb);
  try
    LMove := LNotes.Insert(FUser, FCitadel, False, 0, 'move');
    LNotes.Insert(FUser, FCitadel, False, 0, 'stay');
    LSvc.SwitchBook(FAdv, FForest, [LMove]);
    Assert.AreEqual<Integer>(1, Length(LNotes.ListByBook(FUser, FForest)));
    Assert.AreEqual('stay', LNotes.ListByBook(FUser, FCitadel)[0].Body);
  finally
    LSvc.Free;
    LNotes.Free;
  end;
end;

procedure TV030ServiceTests.SwitchPreviewListsHiddenStats;
var
  LSvc: TBookSwitchService;
  LPreview: TBookSwitchPreview;
begin
  LSvc := TBookSwitchService.Create(FDb);
  try
    LPreview := LSvc.Preview(FAdv, FForest, 'de', 'de');
  finally
    LSvc.Free;
  end;
  Assert.AreEqual<Integer>(3, Length(LPreview.Carried));
  Assert.AreEqual('magic', string.Join(',', LPreview.Hidden));
  Assert.IsFalse(LPreview.HidesSpells);
end;

procedure TV030ServiceTests.MigrationUpgradesV020Schema;
var
  LSword, LRing: Int64;
begin
  LSword := AddItem(FSetup, 'Sword', 1, TItemMeta.Make('', 0, '', 0));
  LRing := AddItem(FStep, 'Ring', 1, TItemMeta.Make('', 0, '', 0));
  // Rebuild the v0.2.0 shape by dropping everything v0.3.0 added.
  Exec('ALTER TABLE books DROP COLUMN dice');
  Exec('ALTER TABLE book_starting_items DROP COLUMN category');
  Exec('ALTER TABLE inventory_items DROP COLUMN category');
  Exec('ALTER TABLE inventory_items DROP COLUMN charges');
  Exec('ALTER TABLE inventory_items DROP COLUMN effect_stat');
  Exec('ALTER TABLE inventory_items DROP COLUMN effect_bonus');
  Exec('ALTER TABLE inventory_events DROP COLUMN charges_used');
  Exec('ALTER TABLE inventory_events DROP COLUMN stat_change_id');
  Exec('DROP TABLE book_item_template_titles');
  Exec('DROP TABLE book_item_templates');

  TMigrationRunner.RunOnConnection(FDb);
  TMigrationRunner.RunOnConnection(FDb);

  Assert.AreEqual(1, Units(LSword));
  Assert.AreEqual(1, Units(LRing));
  Assert.AreEqual('gear', Scalar('SELECT category FROM inventory_items WHERE id=' +
    IntToStr(LSword)));
  Assert.AreEqual('other', Scalar('SELECT category FROM inventory_items WHERE id=' +
    IntToStr(LRing)));
  Assert.AreEqual('18', StatValue('stamina'));
end;

initialization
  TDUnitX.RegisterTestFixture(TDiceSpecTests);
  TDUnitX.RegisterTestFixture(TV030ServiceTests);

end.
