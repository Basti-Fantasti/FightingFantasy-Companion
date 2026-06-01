{*******************************************************************************
  Unit Name: Models.CombatRecordU
  Purpose: Record type mirroring one combat_records row

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    A single resolved fight, anchored to a step. Tracks the enemy's name and
    SKILL/STAMINA, the final remaining STAMINA, and a derived outcome
    ('defeated' when STAMINA reached 0, otherwise 'fled').
*******************************************************************************}

unit Models.CombatRecordU;

interface

uses
  System.SysUtils;

type
  /// <summary>Snapshot of a row in the combat_records table.</summary>
  TCombatRecord = record
    /// <summary>Primary key (autoincrement).</summary>
    Id: Int64;
    /// <summary>Owning adventure.</summary>
    AdventureId: Int64;
    /// <summary>Step the fight is anchored to.</summary>
    StepId: Int64;
    /// <summary>Enemy display name as entered by the player.</summary>
    EnemyName: string;
    /// <summary>Enemy SKILL (stored for the record; not auto-used in v1).</summary>
    EnemySkill: Integer;
    /// <summary>Enemy STAMINA at the start of the fight.</summary>
    EnemyStaminaStart: Integer;
    /// <summary>Enemy STAMINA when the fight was recorded (0 = defeated).</summary>
    EnemyStaminaEnd: Integer;
    /// <summary>'defeated' or 'fled', derived at commit time.</summary>
    Outcome: string;
    /// <summary>ISO-8601 creation timestamp.</summary>
    CreatedAt: TDateTime;
  end;

implementation

end.
