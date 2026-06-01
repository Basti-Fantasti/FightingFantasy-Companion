{*******************************************************************************
  Unit Name: Tests.MigrationU
  Purpose: DUnitX tests for the FFCompanion SQLite migration runner

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Asserts that running the migrations against a fresh in-memory SQLite
    database produces all eleven tables declared in the design spec.
    Each test owns its connection definition and removes it in a finally
    block so parallel runs stay isolated.

  Dependencies:
    - DUnitX.TestFramework
    - FireDAC.Comp.Client
    - TestHelpers.DbU
*******************************************************************************}

unit Tests.MigrationU;

interface

uses
  DUnitX.TestFramework;

type
  /// <summary>Tests that verify SQLite schema migrations produce the expected tables.</summary>
  [TestFixture]
  TMigrationTests = class
  public
    /// <summary>Every table from the design spec exists after running migrations.</summary>
    [Test]
    procedure AllTablesCreated;

    /// <summary>New spell and gear tables are created by the migration.</summary>
    [Test]
    procedure NewSpellAndGearTables_AreCreated;

    /// <summary>steps table has the kind column and to_section is nullable.</summary>
    [Test]
    procedure StepsTable_HasKindColumnAndNullableToSection;

    /// <summary>Backfill maps legacy inventory_events to inventory_items rows.</summary>
    [Test]
    procedure InventoryItemsBackfillMapsLegacyEvents;
  end;

implementation

uses
  System.Classes,
  System.SysUtils,
  FireDAC.Comp.Client,
  Repositories.MigrationU,
  TestHelpers.DbU;

procedure TMigrationTests.AllTablesCreated;
var
  LConn: TFDConnection;
  LExpected: TStringList;
  LName, LFound: string;
  LDb: string;
begin
  LDb := TDbHelper.NewMemoryDb;
  LExpected := TStringList.Create;
  try
    LExpected.CommaText :=
      'users,sessions,books,book_titles,stat_defs,stat_def_titles,' +
      'adventures,steps,stat_changes,inventory_events,dice_rolls,inventory_items,' +
      'combat_records,book_notes';
    LConn := TFDConnection.Create(nil);
    try
      LConn.ConnectionDefName := LDb;
      LConn.Open;
      for LName in LExpected do
      begin
        LFound := LConn.ExecSQLScalar(
          'SELECT name FROM sqlite_master WHERE type=''table'' AND name=:n',
          [LName]);
        Assert.AreEqual(LName, LFound, 'Missing table: ' + LName);
      end;
    finally
      LConn.Free;
    end;
  finally
    LExpected.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TMigrationTests.NewSpellAndGearTables_AreCreated;
var
  LConn: string;
  LExpected: TArray<string>;
  LName: string;
  LDb: TFDConnection;
begin
  LExpected := ['spell_defs', 'spell_def_titles', 'adventure_spells',
                'book_starting_items', 'book_starting_item_titles'];
  LConn := TDbHelper.NewMemoryDb;
  try
    LDb := TFDConnection.Create(nil);
    try
      LDb.ConnectionDefName := LConn;
      LDb.Open;
      for LName in LExpected do
        Assert.AreEqual<Int64>(1,
          LDb.ExecSQLScalar(
            'SELECT COUNT(*) FROM sqlite_master ' +
            'WHERE type=''table'' AND name=:n', [LName]),
          'Missing table: ' + LName);
    finally
      LDb.Free;
    end;
  finally
    TDbHelper.Drop(LConn);
  end;
end;

procedure TMigrationTests.StepsTable_HasKindColumnAndNullableToSection;
var
  LConn: string;
  LDb: TFDConnection;
  LQ: TFDQuery;
  LFoundKind: Boolean;
  LToSectionNotNull: Integer;
begin
  LConn := TDbHelper.NewMemoryDb;
  try
    LDb := TFDConnection.Create(nil);
    LQ := TFDQuery.Create(nil);
    try
      LDb.ConnectionDefName := LConn;
      LDb.Open;
      LQ.Connection := LDb;
      LFoundKind := False;
      LToSectionNotNull := -1;
      LQ.Open('PRAGMA table_info(steps)');
      while not LQ.Eof do
      begin
        if SameText(LQ.FieldByName('name').AsString, 'kind') then
          LFoundKind := True;
        if SameText(LQ.FieldByName('name').AsString, 'to_section') then
          LToSectionNotNull := LQ.FieldByName('notnull').AsInteger;
        LQ.Next;
      end;
      Assert.IsTrue(LFoundKind, 'steps.kind column missing');
      Assert.AreEqual(0, LToSectionNotNull,
        'steps.to_section must be nullable');
    finally
      LQ.Free;
      LDb.Free;
    end;
  finally
    TDbHelper.Drop(LConn);
  end;
end;

procedure TMigrationTests.InventoryItemsBackfillMapsLegacyEvents;
var
  LDb: string;
  LC: TFDConnection;
  LAdvId, LStepId, LItemCount, LMappedItemId: Int64;
begin
  // NewMemoryDb already runs migrations, so inventory_items + item_id exist.
  LDb := TDbHelper.NewMemoryDb;
  LC := TFDConnection.Create(nil);
  try
    LC.ConnectionDefName := LDb;
    LC.Open;
    LC.ExecSQL('PRAGMA foreign_keys = ON');
    // Minimal owning rows so FK constraints hold.
    LC.ExecSQL('INSERT INTO users(id,username,password_hash,created_at) ' +
      'VALUES (1,''u'',''h'',''2026-01-01'')');
    LC.ExecSQL('INSERT INTO books(id,slug,is_seed,created_at) ' +
      'VALUES (1,''b'',1,''2026-01-01'')');
    LC.ExecSQL('INSERT INTO adventures(id,user_id,book_id,title,started_at) ' +
      'VALUES (1,1,1,''run'',''2026-01-01'')');
    LAdvId := 1;
    LC.ExecSQL('INSERT INTO steps(id,adventure_id,seq,to_section,created_at) ' +
      'VALUES (1,1,1,10,''2026-01-01'')');
    LStepId := 1;
    // Two legacy events with the same name in different case, item_id NULL.
    LC.ExecSQL('INSERT INTO inventory_events(step_id,kind,item_name,quantity) ' +
      'VALUES (:s,''gain'',''Sword'',1)', [LStepId]);
    LC.ExecSQL('INSERT INTO inventory_events(step_id,kind,item_name,quantity) ' +
      'VALUES (:s,''gain'',''sword'',1)', [LStepId]);

    // Re-run the migration: it must backfill items + item_id.
    TMigrationRunner.RunOnConnection(LDb);

    // Exactly one item row for (adventure, name NOCASE).
    LItemCount := LC.ExecSQLScalar(
      'SELECT COUNT(*) FROM inventory_items WHERE adventure_id=:a', [LAdvId]);
    Assert.AreEqual<Int64>(1, LItemCount,
      'NOCASE-distinct names must collapse to one inventory_items row');

    // Both events now reference that item; none left NULL.
    LMappedItemId := LC.ExecSQLScalar(
      'SELECT COUNT(*) FROM inventory_events WHERE item_id IS NULL');
    Assert.AreEqual<Int64>(0, LMappedItemId,
      'backfill must set item_id on every legacy event');
  finally
    LC.Free;
    TDbHelper.Drop(LDb);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TMigrationTests);

end.
