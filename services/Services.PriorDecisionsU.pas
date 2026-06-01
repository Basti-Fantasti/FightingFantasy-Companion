{*******************************************************************************
  Unit Name: Services.PriorDecisionsU
  Purpose: Cross-adventure read service for the "previous runs here" panel

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    For a given (user, book) and a section X, gathers what every run of the
    book did at X: the decisions made FROM X (next chapter + note), the fights
    that happened AT X (the anchored step's to_section = X), and section-tagged
    book notes. Rows belonging to the current adventure are flagged IsThisRun.
    Read-only; plain joins over the shared connection, mirroring
    TAdventureStateService.

  Dependencies:
    - FireDAC.Comp.Client
*******************************************************************************}

unit Services.PriorDecisionsU;

interface

uses
  System.SysUtils;

type
  TPriorDecision = record
    RunTitle: string;
    ToSection: Integer;
    Note: string;
    IsThisRun: Boolean;
  end;

  TPriorFight = record
    RunTitle: string;
    EnemyName: string;
    Outcome: string;       // 'defeated' | 'fled'
    IsThisRun: Boolean;
  end;

  TPriorInsight = record
    Section: Integer;
    Decisions: TArray<TPriorDecision>;
    Fights: TArray<TPriorFight>;
    SectionNotes: TArray<string>;
    HasAny: Boolean;
  end;

  TPriorDecisionsService = class
  private
    FConn: string;
  public
    constructor Create(const AConnectionName: string);
    /// <summary>Assembles the insight for (user, book) at section ASection.
    ///   ACurrentAdvId flags this-run rows. Returns empty arrays when ASection
    ///   is 0 or nothing matches.</summary>
    function Build(AUserId, ABookId, ACurrentAdvId: Int64;
      ASection: Integer): TPriorInsight;
  end;

implementation

uses
  FireDAC.Comp.Client;

constructor TPriorDecisionsService.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TPriorDecisionsService.Build(AUserId, ABookId, ACurrentAdvId: Int64;
  ASection: Integer): TPriorInsight;
var
  LC: TFDConnection;
  LQ: TFDQuery;
  LDec: TPriorDecision;
  LFight: TPriorFight;
begin
  Result := Default(TPriorInsight);
  Result.Section := ASection;
  if ASection <= 0 then
    Exit;

  LC := TFDConnection.Create(nil);
  LQ := TFDQuery.Create(nil);
  try
    LC.ConnectionDefName := FConn;
    LC.Open;
    LQ.Connection := LC;

    // Decisions made FROM this section, across all runs of the book.
    LQ.Open(
      'SELECT a.id AS adv_id, a.title AS title, s.to_section AS to_section, ' +
      '       s.note AS note ' +
      'FROM steps s JOIN adventures a ON a.id = s.adventure_id ' +
      'WHERE a.user_id=:u AND a.book_id=:b AND s.undone=0 ' +
      '  AND s.kind<>''setup'' AND s.from_section=:sec ' +
      'ORDER BY CASE WHEN a.id=:cur THEN 0 ELSE 1 END, a.id, s.seq',
      [AUserId, ABookId, ASection, ACurrentAdvId]);
    while not LQ.Eof do
    begin
      LDec.RunTitle  := LQ.FieldByName('title').AsString;
      LDec.ToSection := LQ.FieldByName('to_section').AsInteger;
      LDec.Note      := LQ.FieldByName('note').AsString;
      LDec.IsThisRun := LQ.FieldByName('adv_id').AsLargeInt = ACurrentAdvId;
      Result.Decisions := Result.Decisions + [LDec];
      LQ.Next;
    end;

    // Fights that happened AT this section (the arrival step's to_section = X).
    LQ.Close;
    LQ.Open(
      'SELECT a.id AS adv_id, a.title AS title, c.enemy_name AS enemy_name, ' +
      '       c.outcome AS outcome ' +
      'FROM combat_records c ' +
      'JOIN steps s ON s.id = c.step_id ' +
      'JOIN adventures a ON a.id = c.adventure_id ' +
      'WHERE a.user_id=:u AND a.book_id=:b AND s.undone=0 AND s.to_section=:sec ' +
      'ORDER BY CASE WHEN a.id=:cur THEN 0 ELSE 1 END, c.id',
      [AUserId, ABookId, ASection, ACurrentAdvId]);
    while not LQ.Eof do
    begin
      LFight.RunTitle  := LQ.FieldByName('title').AsString;
      LFight.EnemyName := LQ.FieldByName('enemy_name').AsString;
      LFight.Outcome   := LQ.FieldByName('outcome').AsString;
      LFight.IsThisRun := LQ.FieldByName('adv_id').AsLargeInt = ACurrentAdvId;
      Result.Fights := Result.Fights + [LFight];
      LQ.Next;
    end;

    // Section-tagged book notes for (user, book).
    LQ.Close;
    LQ.Open(
      'SELECT body FROM book_notes ' +
      'WHERE user_id=:u AND book_id=:b AND section=:sec ORDER BY id DESC',
      [AUserId, ABookId, ASection]);
    while not LQ.Eof do
    begin
      Result.SectionNotes := Result.SectionNotes + [LQ.FieldByName('body').AsString];
      LQ.Next;
    end;
  finally
    LQ.Free;
    LC.Free;
  end;

  Result.HasAny := (Length(Result.Decisions) > 0)
                or (Length(Result.Fights) > 0)
                or (Length(Result.SectionNotes) > 0);
end;

end.
