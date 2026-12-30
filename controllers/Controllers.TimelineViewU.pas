{*******************************************************************************
  Unit Name: Controllers.TimelineViewU
  Purpose: Builds the timeline view model with its change chips

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Collects item and stat changes, spell casts and fights of an adventure
    and turns them into one JSON object per step. Used by the play page, the
    paginated timeline and the undo/redo response.
*******************************************************************************}

unit Controllers.TimelineViewU;

interface

uses
  JsonDataObjects,
  Models.StepU,
  Controllers.PlayViewU;

/// <summary>
///   Builds the array consumed by partials/_timeline.html, in the order of
///   ASteps. The caller owns the result (ViewData takes it over).
/// </summary>
function BuildTimelineJson(AAdvId: Int64; const ASteps: TArray<TStep>;
  const ACurrentLang, ADefaultLang: string;
  const AL10n: TL10nFunc): TJsonArray;

implementation

uses
  System.SysUtils, System.Generics.Collections,
  Models.CombatRecordU,
  Repositories.CombatRecordsU,
  Services.AdventureStateU, Services.StepChangesU;

const
  CMainConnection = 'FFMain';
  CDisplayDateFmt = 'yyyy-mm-dd hh:nn';
  CMinusSign = #$2212;
  CArrow = #$2192;
  CTimes = #$00D7;

/// <summary>Text of one change chip.</summary>
function ChipText(const AChange: TStepChange; const AL10n: TL10nFunc): string;
var
  LName: string;
begin
  LName := AChange.Name;
  if (AChange.Amount > 1) and (AChange.Kind in [sckGain, sckLose]) then
    LName := IntToStr(AChange.Amount) + ' ' + LName;
  case AChange.Kind of
    sckGain:
      Result := '+ ' + LName;
    sckLose:
      Result := CMinusSign + ' ' + LName;
    sckUse:
      begin
        // Replace instead of Format: item names may contain a percent sign.
        Result := StringReplace(AL10n('chip_used'), '%s', LName, []);
        if AChange.Amount > 1 then
          Result := Result + ' ' + CTimes + IntToStr(AChange.Amount);
        if AChange.Capacity > 0 then
          Result := Result + ' (' + IntToStr(AChange.Remaining) + '/' +
            IntToStr(AChange.Capacity) + ')';
      end;
  else
    Result := LName + ' ' + AChange.OldValue + ' ' + CArrow + ' ' +
      AChange.NewValue;
    if AChange.Reason <> '' then
      Result := Result + ' (' + AChange.Reason + ')';
  end;
end;

function BuildTimelineJson(AAdvId: Int64; const ASteps: TArray<TStep>;
  const ACurrentLang, ADefaultLang: string;
  const AL10n: TL10nFunc): TJsonArray;
const
  CHIP_CLASS: array[TStepChangeKind] of string =
    ('is-success', 'is-danger', 'is-info', 'is-warning');
var
  LChangesSvc: TStepChangesService;
  LState: TAdventureStateService;
  LCombatRepo: TCombatRecordsRepo;
  LAllChanges: TDictionary<Int64, TStepChanges>;
  LCasts: TDictionary<Int64, TArray<string>>;
  LCombats: TArray<TCombatRecord>;
  LCombat: TCombatRecord;
  LStep: TStep;
  LEntry: TStepChanges;
  LChange: TStepChange;
  LNames: TArray<string>;
  LName: string;
  LObj, LChild: TJsonObject;
begin
  Result := TJsonArray.Create;
  LAllChanges := nil;
  LCasts := nil;
  LChangesSvc := TStepChangesService.Create(CMainConnection);
  LState := TAdventureStateService.Create(CMainConnection);
  LCombatRepo := TCombatRecordsRepo.Create(CMainConnection);
  try
    LAllChanges := LChangesSvc.Build(AAdvId, ACurrentLang, ADefaultLang);
    LCasts := LState.GetSpellCastsByStep(AAdvId, ACurrentLang);
    LCombats := LCombatRepo.ListByAdventure(AAdvId);

    for LStep in ASteps do
    begin
      LObj := Result.AddObject;
      LObj.L['id']           := LStep.Id;
      LObj.I['seq']          := LStep.Seq;
      LObj.I['from_section'] := LStep.FromSection;
      LObj.I['to_section']   := LStep.ToSection;
      LObj.S['note']         := LStep.Note;
      LObj.B['undone']       := LStep.Undone;
      LObj.B['is_setup']     := SameText(LStep.Kind, 'setup');
      if LStep.CreatedAt = 0 then
        LObj.S['created_at_display'] := ''
      else
        LObj.S['created_at_display'] :=
          FormatDateTime(CDisplayDateFmt, LStep.CreatedAt);

      if not LAllChanges.TryGetValue(LStep.Id, LEntry) then
        LEntry := Default(TStepChanges);
      LObj.A['chips'].Clear;  // the template iterates it even when empty
      for LChange in LEntry.Changes do
      begin
        LChild := LObj.A['chips'].AddObject;
        LChild.S['css']  := CHIP_CLASS[LChange.Kind];
        LChild.S['text'] := ChipText(LChange, AL10n);
      end;

      LObj.A['spells_cast'].Clear;
      if LCasts.TryGetValue(LStep.Id, LNames) then
        for LName in LNames do
          LObj.A['spells_cast'].AddObject.S['display_name'] := LName;

      LObj.A['combats'].Clear;
      for LCombat in LCombats do
        if LCombat.StepId = LStep.Id then
        begin
          LChild := LObj.A['combats'].AddObject;
          LChild.S['enemy_name'] := LCombat.EnemyName;
          LChild.B['defeated']   := SameText(LCombat.Outcome, 'defeated');
          LChild.I['remaining']  := LCombat.EnemyStaminaEnd;
        end;

      // Up to v0.2.0 players ticked these flags by hand. They stay visible
      // where no stored event explains them.
      LObj.B['flag_fight'] := LStep.FlagFight and (LObj.A['combats'].Count = 0);
      LObj.B['flag_item']  := LStep.FlagItem and not LEntry.HasItemEvents;
      LObj.B['flag_stat']  := LStep.FlagStat and not LEntry.HasStatEvents;
    end;
  finally
    LCasts.Free;
    LAllChanges.Free;
    LCombatRepo.Free;
    LState.Free;
    LChangesSvc.Free;
  end;
end;

end.
