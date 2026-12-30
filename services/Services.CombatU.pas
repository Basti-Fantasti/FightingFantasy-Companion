{*******************************************************************************
  Unit Name: Services.CombatU
  Purpose: Stores a finished fight including the player's own losses

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    A fight is entered in one dialog and stored in one transaction on the
    adventure's current step: the combat record and one stat change per own
    value that differs after the fight. Undoing the step therefore also takes
    back the losses.

    Own values arrive as differences, not as absolute numbers. A value that
    was changed in another tab during the fight is not overwritten.

  Dependencies:
    - FireDAC
    - Services.AdventureStateU

  Usage Example:
    LSvc.RecordFight(LAdvId, LFight, [TStatDelta.Make('stamina', -4)]);
*******************************************************************************}

unit Services.CombatU;

interface

type
  /// <summary>Result of a fight as entered by the player.</summary>
  TFight = record
    /// <summary>Name of the enemy.</summary>
    EnemyName: string;
    /// <summary>SKILL of the enemy.</summary>
    EnemySkill: Integer;
    /// <summary>STAMINA of the enemy at the start of the fight.</summary>
    EnemyStaminaStart: Integer;
    /// <summary>STAMINA of the enemy at the end; 0 = defeated.</summary>
    EnemyStaminaEnd: Integer;
    /// <summary>Reason stored with the player's stat changes.</summary>
    Reason: string;
  end;

  /// <summary>Change of one of the player's stats during the fight.</summary>
  TStatDelta = record
    /// <summary>Machine name of the stat, e.g. 'stamina'.</summary>
    Name: string;
    /// <summary>Signed difference.</summary>
    Delta: Integer;
    /// <summary>Creates a filled record.</summary>
    class function Make(const AName: string; ADelta: Integer): TStatDelta; static;
  end;

  /// <summary>Write-side service for fights.</summary>
  TCombatService = class
  private
    FConn: string;
  public
    /// <summary>Constructs the service bound to a FireDAC connection def.</summary>
    constructor Create(const AConnectionName: string);
    /// <summary>
    ///   Stores the fight on the adventure's current step. Own values never
    ///   drop below 0; stats the book does not have are ignored.
    /// </summary>
    procedure RecordFight(AAdvId: Int64; const AFight: TFight;
      const ADeltas: TArray<TStatDelta>);
  end;

implementation

uses
  System.SysUtils, System.Math, System.Generics.Collections,
  FireDAC.Comp.Client,
  Repositories.AdventuresU,
  Services.AdventureStateU;

type
  TPendingChange = record
    StatDefId: Int64;
    OldValue: string;
    NewValue: string;
  end;

class function TStatDelta.Make(const AName: string;
  ADelta: Integer): TStatDelta;
begin
  Result.Name := AName;
  Result.Delta := ADelta;
end;

constructor TCombatService.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

/// <summary>Turns the differences into the changes that must be stored.</summary>
function ResolveChanges(const AStats: TList<TStatSnapshot>;
  const ADeltas: TArray<TStatDelta>): TArray<TPendingChange>;
var
  LStat: TStatSnapshot;
  LDelta: TStatDelta;
  LChange: TPendingChange;
  LOld, LNew: Integer;
begin
  Result := nil;
  for LDelta in ADeltas do
    for LStat in AStats do
      if SameText(LStat.Name, LDelta.Name)
        and SameText(LStat.Kind, 'integer') then
      begin
        LOld := StrToIntDef(LStat.Value, 0);
        LNew := Max(0, LOld + LDelta.Delta);
        if (LDelta.Delta = 0) or (LNew = LOld) then
          Continue;
        LChange.StatDefId := LStat.StatDefId;
        LChange.OldValue := LStat.Value;
        LChange.NewValue := IntToStr(LNew);
        Result := Result + [LChange];
      end;
end;

procedure TCombatService.RecordFight(AAdvId: Int64; const AFight: TFight;
  const ADeltas: TArray<TStatDelta>);
var
  LAdvs: TAdventuresRepo;
  LState: TAdventureStateService;
  LStats: TList<TStatSnapshot>;
  LChanges: TArray<TPendingChange>;
  LChange: TPendingChange;
  LStep: Int64;
  LOutcome: string;
  LC: TFDConnection;
begin
  LAdvs := TAdventuresRepo.Create(FConn);
  LState := TAdventureStateService.Create(FConn);
  LStats := nil;
  try
    LStep := LAdvs.GetById(AAdvId).LastStepId;
    LStats := LState.GetStatsHistory(AAdvId, '', '');
    LChanges := ResolveChanges(LStats, ADeltas);
  finally
    LStats.Free;
    LState.Free;
    LAdvs.Free;
  end;

  if (AFight.EnemyStaminaStart > 0) and (AFight.EnemyStaminaEnd <= 0) then
    LOutcome := 'defeated'
  else
    LOutcome := 'fled';

  LC := TFDConnection.Create(nil);
  try
    LC.ConnectionDefName := FConn;
    LC.Open;
    LC.StartTransaction;
    try
      LC.ExecSQL(
        'INSERT INTO combat_records (adventure_id, step_id, enemy_name, ' +
        'enemy_skill, enemy_stamina_start, enemy_stamina_end, outcome, ' +
        'created_at) VALUES (:a,:s,:n,:sk,:ss,:se,:o,:c)',
        [AAdvId, LStep, AFight.EnemyName, AFight.EnemySkill,
         AFight.EnemyStaminaStart, Max(0, AFight.EnemyStaminaEnd), LOutcome,
         FormatDateTime('yyyy-mm-dd"T"hh:nn:ss', Now)]);
      for LChange in LChanges do
        LC.ExecSQL(
          'INSERT INTO stat_changes (step_id, stat_def_id, old_value, ' +
          'new_value, reason) VALUES (:s,:d,:o,:n,:r)',
          [LStep, LChange.StatDefId, LChange.OldValue, LChange.NewValue,
           AFight.Reason]);
      LC.ExecSQL('UPDATE steps SET flag_fight=1 WHERE id=:s', [LStep]);
      if LChanges <> nil then
        LC.ExecSQL('UPDATE steps SET flag_stat=1 WHERE id=:s', [LStep]);
      LC.Commit;
    except
      LC.Rollback;
      raise;
    end;
  finally
    LC.Free;
  end;
end;

end.
