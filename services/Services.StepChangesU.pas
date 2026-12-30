{*******************************************************************************
  Unit Name: Services.StepChangesU
  Purpose: Derives the net item and stat changes of every step

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Replays the stored events in step order and compares the state before and
    after each step. Changes that cancel out inside a step produce nothing.
    Undone steps are evaluated against the state they were made in but do not
    influence later steps.
*******************************************************************************}

unit Services.StepChangesU;

interface

uses
  System.Generics.Collections;

type
  /// <summary>Kind of a net change.</summary>
  TStepChangeKind = (sckGain, sckLose, sckUse, sckStat);

  /// <summary>One net change caused by a step.</summary>
  TStepChange = record
    Kind: TStepChangeKind;
    /// <summary>Item name or localised stat name.</summary>
    Name: string;
    /// <summary>Units gained or lost, or number of uses.</summary>
    Amount: Integer;
    /// <summary>Charges left after the last use.</summary>
    Remaining: Integer;
    /// <summary>Charges the units held when full; 0 or 1 hides the ratio.</summary>
    Capacity: Integer;
    /// <summary>Stat value before and after the step.</summary>
    OldValue, NewValue: string;
    /// <summary>Distinct reasons entered by the player.</summary>
    Reason: string;
  end;

  /// <summary>Net changes and event presence of one step.</summary>
  TStepChanges = record
    Changes: TArray<TStepChange>;
    /// <summary>True when the step has stored item events.</summary>
    HasItemEvents: Boolean;
    /// <summary>True when the step has stored stat changes.</summary>
    HasStatEvents: Boolean;
  end;

  /// <summary>Read-side service behind the timeline chips.</summary>
  TStepChangesService = class
  private
    FConn: string;
  public
    /// <summary>Constructs the service bound to a FireDAC connection def.</summary>
    constructor Create(const AConnectionName: string);
    /// <summary>
    ///   Returns the changes keyed by step id. Steps without stored events
    ///   are absent. The caller frees the dictionary.
    /// </summary>
    function Build(AAdvId: Int64;
      const ACurrentLang, ADefaultLang: string): TDictionary<Int64, TStepChanges>;
  end;

implementation

uses
  System.SysUtils, System.Math,
  Models.StepU, Models.InventoryEventU, Models.StatChangeU,
  Repositories.StepsU, Repositories.InventoryEventsU,
  Repositories.InventoryItemsU, Repositories.StatChangesU,
  Services.InventoryFoldU, Services.AdventureStateU;

type
  /// <summary>Per-item bookkeeping while one step is replayed.</summary>
  TItemDelta = record
    Units, UseCount, Remaining, Capacity: Integer;
  end;

  /// <summary>Holds the lookups and running state of one Build call.</summary>
  TStepReplay = class
  private
    FItems: TDictionary<Int64, TInventoryItemRow>;
    FStatNames: TDictionary<Int64, string>;
    FFolds: TDictionary<Int64, TItemFold>;
    FValues: TDictionary<Int64, string>;
  public
    constructor Create;
    destructor Destroy; override;
    procedure ReplayItems(const AStep: TStep;
      const AEvents: TArray<TInventoryEvent>; var AIdx: Integer;
      var AResult: TStepChanges);
    procedure ReplayStats(const AStep: TStep;
      const AChanges: TArray<TStatChange>; var AIdx: Integer;
      var AResult: TStepChanges);
  end;

constructor TStepReplay.Create;
begin
  inherited Create;
  FItems := TDictionary<Int64, TInventoryItemRow>.Create;
  FStatNames := TDictionary<Int64, string>.Create;
  FFolds := TDictionary<Int64, TItemFold>.Create;
  FValues := TDictionary<Int64, string>.Create;
end;

destructor TStepReplay.Destroy;
begin
  FValues.Free;
  FFolds.Free;
  FStatNames.Free;
  FItems.Free;
  inherited;
end;

procedure TStepReplay.ReplayItems(const AStep: TStep;
  const AEvents: TArray<TInventoryEvent>; var AIdx: Integer;
  var AResult: TStepChanges);
var
  LFolds: TDictionary<Int64, TItemFold>;
  LDeltas: TDictionary<Int64, TItemDelta>;
  LOrder: TList<Int64>;
  LEvent: TInventoryEvent;
  LRow: TInventoryItemRow;
  LFold: TItemFold;
  LDelta: TItemDelta;
  LChange: TStepChange;
  LBefore: Integer;
  LId: Int64;
begin
  LFolds := TDictionary<Int64, TItemFold>.Create;
  LDeltas := TDictionary<Int64, TItemDelta>.Create;
  LOrder := TList<Int64>.Create;
  try
    while (AIdx <= High(AEvents)) and (AEvents[AIdx].StepId = AStep.Id) do
    begin
      LEvent := AEvents[AIdx];
      Inc(AIdx);
      AResult.HasItemEvents := True;
      if not FItems.TryGetValue(LEvent.ItemId, LRow) then
        Continue;
      if not LFolds.TryGetValue(LEvent.ItemId, LFold) then
      begin
        if not FFolds.TryGetValue(LEvent.ItemId, LFold) then
          LFold := TItemFold.Start(LRow.Meta.Charges);
        LOrder.Add(LEvent.ItemId);
        LDeltas.Add(LEvent.ItemId, Default(TItemDelta));
      end;
      LDelta := LDeltas[LEvent.ItemId];
      LBefore := Max(0, LFold.Units);
      LFold.Apply(LEvent);
      if LEvent.ChargesUsed > 0 then
      begin
        Inc(LDelta.UseCount, LEvent.ChargesUsed);
        LDelta.Remaining := LFold.Total;
        LDelta.Capacity := LBefore * LRow.Meta.Charges;
        if LRow.Meta.Charges <= 1 then
          LDelta.Capacity := 0;
      end
      else
        Inc(LDelta.Units, Max(0, LFold.Units) - LBefore);
      LFolds.AddOrSetValue(LEvent.ItemId, LFold);
      LDeltas[LEvent.ItemId] := LDelta;
    end;

    for LId in LOrder do
    begin
      LDelta := LDeltas[LId];
      LChange := Default(TStepChange);
      LChange.Name := FItems[LId].Name;
      if LDelta.Units <> 0 then
      begin
        if LDelta.Units > 0 then
          LChange.Kind := sckGain
        else
          LChange.Kind := sckLose;
        LChange.Amount := Abs(LDelta.Units);
        AResult.Changes := AResult.Changes + [LChange];
      end;
      if LDelta.UseCount > 0 then
      begin
        LChange.Kind := sckUse;
        LChange.Amount := LDelta.UseCount;
        LChange.Remaining := LDelta.Remaining;
        LChange.Capacity := LDelta.Capacity;
        AResult.Changes := AResult.Changes + [LChange];
      end;
      if not AStep.Undone then
        FFolds.AddOrSetValue(LId, LFolds[LId]);
    end;
  finally
    LOrder.Free;
    LDeltas.Free;
    LFolds.Free;
  end;
end;

procedure TStepReplay.ReplayStats(const AStep: TStep;
  const AChanges: TArray<TStatChange>; var AIdx: Integer;
  var AResult: TStepChanges);
var
  LNet: TDictionary<Int64, TStepChange>;
  LOrder: TList<Int64>;
  LRow: TStatChange;
  LChange: TStepChange;
  LId: Int64;
begin
  LNet := TDictionary<Int64, TStepChange>.Create;
  LOrder := TList<Int64>.Create;
  try
    while (AIdx <= High(AChanges)) and (AChanges[AIdx].StepId = AStep.Id) do
    begin
      LRow := AChanges[AIdx];
      Inc(AIdx);
      AResult.HasStatEvents := True;
      if not LNet.TryGetValue(LRow.StatDefId, LChange) then
      begin
        LChange := Default(TStepChange);
        LChange.Kind := sckStat;
        // The first value on the setup step is the start value, not a change.
        if not FValues.TryGetValue(LRow.StatDefId, LChange.OldValue) then
          if SameText(AStep.Kind, 'setup') then
            LChange.OldValue := LRow.NewValue
          else
            LChange.OldValue := LRow.OldValue;
        LOrder.Add(LRow.StatDefId);
      end;
      LChange.NewValue := LRow.NewValue;
      if (Trim(LRow.Reason) <> '')
        and (Pos(Trim(LRow.Reason), LChange.Reason) = 0) then
      begin
        if LChange.Reason <> '' then
          LChange.Reason := LChange.Reason + ', ';
        LChange.Reason := LChange.Reason + Trim(LRow.Reason);
      end;
      LNet.AddOrSetValue(LRow.StatDefId, LChange);
    end;

    for LId in LOrder do
    begin
      LChange := LNet[LId];
      // Stats of another book (after a book switch) have no name here.
      if (LChange.OldValue <> LChange.NewValue)
        and FStatNames.TryGetValue(LId, LChange.Name) then
        AResult.Changes := AResult.Changes + [LChange];
      if not AStep.Undone then
        FValues.AddOrSetValue(LId, LChange.NewValue);
    end;
  finally
    LOrder.Free;
    LNet.Free;
  end;
end;

constructor TStepChangesService.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TStepChangesService.Build(AAdvId: Int64;
  const ACurrentLang, ADefaultLang: string): TDictionary<Int64, TStepChanges>;
var
  LReplay: TStepReplay;
  LStepsRepo: TStepsRepo;
  LEventsRepo: TInventoryEventsRepo;
  LItemsRepo: TInventoryItemsRepo;
  LChangesRepo: TStatChangesRepo;
  LState: TAdventureStateService;
  LStats: TList<TStatSnapshot>;
  LStat: TStatSnapshot;
  LRow: TInventoryItemRow;
  LEvents: TArray<TInventoryEvent>;
  LChanges: TArray<TStatChange>;
  LStep: TStep;
  LEntry: TStepChanges;
  LEventIdx, LChangeIdx: Integer;
begin
  Result := TDictionary<Int64, TStepChanges>.Create;
  LStats := nil;
  LReplay := TStepReplay.Create;
  LStepsRepo := TStepsRepo.Create(FConn);
  LEventsRepo := TInventoryEventsRepo.Create(FConn);
  LItemsRepo := TInventoryItemsRepo.Create(FConn);
  LChangesRepo := TStatChangesRepo.Create(FConn);
  LState := TAdventureStateService.Create(FConn);
  try
    for LRow in LItemsRepo.ListByAdventure(AAdvId) do
      LReplay.FItems.AddOrSetValue(LRow.Id, LRow);
    LStats := LState.GetStatsHistory(AAdvId, ACurrentLang, ADefaultLang);
    for LStat in LStats do
      LReplay.FStatNames.AddOrSetValue(LStat.StatDefId, LStat.DisplayName);

    // Steps, events and changes share the order (seq, id), so one pass with
    // two cursors is enough.
    LEvents := LEventsRepo.ListByAdventure(AAdvId, True);
    LChanges := LChangesRepo.ListByAdventure(AAdvId, True);
    LEventIdx := 0;
    LChangeIdx := 0;
    for LStep in LStepsRepo.ListByAdventureAsc(AAdvId, True) do
    begin
      LEntry := Default(TStepChanges);
      LReplay.ReplayItems(LStep, LEvents, LEventIdx, LEntry);
      LReplay.ReplayStats(LStep, LChanges, LChangeIdx, LEntry);
      if LEntry.HasItemEvents or LEntry.HasStatEvents then
        Result.Add(LStep.Id, LEntry);
    end;
  finally
    LStats.Free;
    LState.Free;
    LChangesRepo.Free;
    LItemsRepo.Free;
    LEventsRepo.Free;
    LStepsRepo.Free;
    LReplay.Free;
  end;
end;

end.
