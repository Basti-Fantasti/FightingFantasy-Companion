{*******************************************************************************
  Unit Name: Repositories.CombatRecordsU
  Purpose: FireDAC repository for the combat_records table

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Thin data-access layer over combat_records. Each method opens its own
    short-lived TFDConnection against the named FireDAC connection definition.
    Records are append-only; they are never edited or deleted (undo of the
    owning step greys the chip in the timeline but leaves the row intact).

  Dependencies:
    - Models.CombatRecordU
    - FireDAC.Comp.Client
*******************************************************************************}

unit Repositories.CombatRecordsU;

interface

uses
  System.SysUtils,
  Models.CombatRecordU;

type
  /// <summary>Read/write access to the combat_records table.</summary>
  TCombatRecordsRepo = class
  private
    FConn: string;
  public
    constructor Create(const AConnectionName: string);

    /// <summary>Inserts one combat record. Returns the new row id.</summary>
    function Insert(AAdventureId, AStepId: Int64; const AEnemyName: string;
      AEnemySkill, AStaminaStart, AStaminaEnd: Integer;
      const AOutcome: string): Int64;

    /// <summary>Lists all combat records for an adventure, oldest first.
    ///   Used by timeline enrichment (grouped by step_id) and Spec C.</summary>
    function ListByAdventure(AAdventureId: Int64): TArray<TCombatRecord>;
  end;

implementation

uses
  System.DateUtils,
  FireDAC.Comp.Client;

const
  ISO_FMT = 'yyyy-mm-dd"T"hh:nn:ss';

function ParseIsoDateTime(const AValue: string): TDateTime;
begin
  if AValue = '' then Exit(0);
  try Result := ISO8601ToDate(AValue, False); except Result := 0; end;
end;

function NewConn(const AName: string): TFDConnection;
begin
  Result := TFDConnection.Create(nil);
  Result.ConnectionDefName := AName;
  Result.Open;
end;

constructor TCombatRecordsRepo.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TCombatRecordsRepo.Insert(AAdventureId, AStepId: Int64;
  const AEnemyName: string; AEnemySkill, AStaminaStart, AStaminaEnd: Integer;
  const AOutcome: string): Int64;
var
  LC: TFDConnection;
begin
  LC := NewConn(FConn);
  try
    LC.ExecSQL(
      'INSERT INTO combat_records (adventure_id, step_id, enemy_name, ' +
      'enemy_skill, enemy_stamina_start, enemy_stamina_end, outcome, created_at) ' +
      'VALUES (:a,:s,:n,:sk,:ss,:se,:o,:c)',
      [AAdventureId, AStepId, AEnemyName, AEnemySkill, AStaminaStart,
       AStaminaEnd, AOutcome, FormatDateTime(ISO_FMT, Now)]);
    Result := LC.ExecSQLScalar('SELECT last_insert_rowid()');
  finally
    LC.Free;
  end;
end;

function TCombatRecordsRepo.ListByAdventure(
  AAdventureId: Int64): TArray<TCombatRecord>;
var
  LC: TFDConnection;
  LQ: TFDQuery;
  LRow: TCombatRecord;
begin
  Result := nil;
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open(
      'SELECT id, adventure_id, step_id, enemy_name, enemy_skill, ' +
      'enemy_stamina_start, enemy_stamina_end, outcome, created_at ' +
      'FROM combat_records WHERE adventure_id=:a ORDER BY id ASC',
      [AAdventureId]);
    while not LQ.Eof do
    begin
      LRow.Id                := LQ.FieldByName('id').AsLargeInt;
      LRow.AdventureId       := LQ.FieldByName('adventure_id').AsLargeInt;
      LRow.StepId            := LQ.FieldByName('step_id').AsLargeInt;
      LRow.EnemyName         := LQ.FieldByName('enemy_name').AsString;
      LRow.EnemySkill        := LQ.FieldByName('enemy_skill').AsInteger;
      LRow.EnemyStaminaStart := LQ.FieldByName('enemy_stamina_start').AsInteger;
      LRow.EnemyStaminaEnd   := LQ.FieldByName('enemy_stamina_end').AsInteger;
      LRow.Outcome           := LQ.FieldByName('outcome').AsString;
      LRow.CreatedAt         := ParseIsoDateTime(LQ.FieldByName('created_at').AsString);
      Result := Result + [LRow];
      LQ.Next;
    end;
  finally
    LQ.Free;
    LC.Free;
  end;
end;

end.
