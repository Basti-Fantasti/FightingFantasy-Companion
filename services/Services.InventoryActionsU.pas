{*******************************************************************************
  Unit Name: Services.InventoryActionsU
  Purpose: Uses items with charges and reverts the latest item event

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    UseItem consumes one charge and applies the item's stat effect in a single
    transaction. The effect raises a stat to its start value plus the bonus; a
    stat that is already higher is left alone.
    RevertEvent removes the most recent event of an item while its step is still
    the current one. It backs the "undo" offer after a mistaken tap.
*******************************************************************************}

unit Services.InventoryActionsU;

interface

uses
  System.SysUtils;

type
  /// <summary>Raised when an inventory action is not possible.</summary>
  EInventoryActionError = class(Exception);

  /// <summary>Outcome of using an item.</summary>
  TItemUseResult = record
    /// <summary>Id of the stored inventory event.</summary>
    EventId: Int64;
    /// <summary>Name of the used item.</summary>
    ItemName: string;
    /// <summary>True when a stat value was changed.</summary>
    StatChanged: Boolean;
  end;

  /// <summary>Write-side service for item uses.</summary>
  TInventoryActionService = class
  private
    FConn: string;
  public
    /// <summary>Constructs the service bound to a FireDAC connection def.</summary>
    constructor Create(const AConnectionName: string);
    /// <summary>
    ///   Consumes one charge on the adventure's current step.
    ///   Raises EInventoryActionError when nothing is left to use.
    /// </summary>
    function UseItem(AAdvId, AItemId: Int64): TItemUseResult;
    /// <summary>
    ///   Deletes the event (and the stat change it caused) when it is the
    ///   item's latest event on the current step.
    ///   Raises EInventoryActionError otherwise.
    /// </summary>
    procedure RevertEvent(AAdvId, AEventId: Int64);
  end;

implementation

uses
  System.Generics.Collections,
  FireDAC.Comp.Client,
  Repositories.AdventuresU,
  Repositories.InventoryItemsU,
  Services.AdventureStateU;

resourcestring
  RS_ERR_NOT_USABLE = 'Item has no charges left.';
  RS_ERR_NOT_REVERTIBLE = 'This change can no longer be reverted.';

constructor TInventoryActionService.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TInventoryActionService.UseItem(AAdvId, AItemId: Int64): TItemUseResult;
var
  LState: TAdventureStateService;
  LAdvs: TAdventuresRepo;
  LItems: TList<TInventoryItem>;
  LStats: TList<TStatSnapshot>;
  LItem, LFound: TInventoryItem;
  LStat: TStatSnapshot;
  LStep, LStatDefId, LChangeId: Int64;
  LOldValue: string;
  LStart, LTarget: Integer;
  LC: TFDConnection;
begin
  Result := Default(TItemUseResult);
  LFound := Default(TInventoryItem);
  LStatDefId := 0;
  LTarget := 0;
  LState := TAdventureStateService.Create(FConn);
  LAdvs := TAdventuresRepo.Create(FConn);
  LItems := nil;
  LStats := nil;
  try
    LStep := LAdvs.GetById(AAdvId).LastStepId;
    LItems := LState.GetCurrentInventory(AAdvId);
    for LItem in LItems do
      if LItem.Id = AItemId then
        LFound := LItem;
    if (LStep = 0) or (LFound.Id = 0) or (LFound.Meta.Charges <= 0) then
      raise EInventoryActionError.Create(RS_ERR_NOT_USABLE);

    LStats := LState.GetStatsHistory(AAdvId, '', '');
    for LStat in LStats do
      if (LFound.Meta.EffectStat <> '')
        and SameText(LStat.Name, LFound.Meta.EffectStat)
        and TryStrToInt(LStat.StartValue, LStart) then
      begin
        LTarget := LStart + LFound.Meta.EffectBonus;
        if StrToIntDef(LStat.Value, 0) < LTarget then
        begin
          LStatDefId := LStat.StatDefId;
          LOldValue := LStat.Value;
        end;
      end;
  finally
    LStats.Free;
    LItems.Free;
    LAdvs.Free;
    LState.Free;
  end;

  LC := TFDConnection.Create(nil);
  try
    LC.ConnectionDefName := FConn;
    LC.Open;
    LC.StartTransaction;
    try
      LChangeId := 0;
      if LStatDefId > 0 then
      begin
        LC.ExecSQL('INSERT INTO stat_changes (step_id, stat_def_id, ' +
          'old_value, new_value, reason) VALUES (:s,:d,:o,:n,'''')',
          [LStep, LStatDefId, LOldValue, IntToStr(LTarget)]);
        LChangeId := LC.ExecSQLScalar('SELECT last_insert_rowid()');
      end;
      LC.ExecSQL('INSERT INTO inventory_events (step_id, item_id, kind, ' +
        'item_name, quantity, note, charges_used, stat_change_id) ' +
        'VALUES (:s,:i,''lose'',:n,0,'''',1,:c)',
        [LStep, AItemId, LFound.Name, LChangeId]);
      Result.EventId := LC.ExecSQLScalar('SELECT last_insert_rowid()');
      LC.ExecSQL('UPDATE steps SET flag_item=1 WHERE id=:s', [LStep]);
      if LChangeId > 0 then
        LC.ExecSQL('UPDATE steps SET flag_stat=1 WHERE id=:s', [LStep]);
      LC.Commit;
    except
      LC.Rollback;
      raise;
    end;
  finally
    LC.Free;
  end;
  Result.ItemName := LFound.Name;
  Result.StatChanged := LStatDefId > 0;
end;

procedure TInventoryActionService.RevertEvent(AAdvId, AEventId: Int64);
var
  LC: TFDConnection;
  LQ: TFDQuery;
  LStep, LChange: Int64;
begin
  LC := TFDConnection.Create(nil);
  LQ := TFDQuery.Create(nil);
  try
    LC.ConnectionDefName := FConn;
    LC.Open;
    LQ.Connection := LC;
    LC.StartTransaction;
    try
      LQ.Open(
        'SELECT e.step_id, e.stat_change_id FROM inventory_events e ' +
        'JOIN steps s ON s.id=e.step_id ' +
        'JOIN adventures a ON a.id=s.adventure_id AND a.last_step_id=s.id ' +
        'WHERE e.id=:e AND a.id=:a AND s.undone=0 AND NOT EXISTS (' +
        '  SELECT 1 FROM inventory_events n ' +
        '  WHERE n.item_id=e.item_id AND n.id>e.id)', [AEventId, AAdvId]);
      if LQ.Eof then
        raise EInventoryActionError.Create(RS_ERR_NOT_REVERTIBLE);
      LStep := LQ.FieldByName('step_id').AsLargeInt;
      LChange := LQ.FieldByName('stat_change_id').AsLargeInt;
      LQ.Close;
      LC.ExecSQL('DELETE FROM inventory_events WHERE id=:e', [AEventId]);
      LC.ExecSQL('DELETE FROM stat_changes WHERE id=:c', [LChange]);
      // Drop the markers when nothing is left, otherwise the step would show
      // them as manually set flags.
      LC.ExecSQL('UPDATE steps SET flag_item=EXISTS(' +
        'SELECT 1 FROM inventory_events WHERE step_id=steps.id), ' +
        'flag_stat=EXISTS(SELECT 1 FROM stat_changes WHERE step_id=steps.id) ' +
        'WHERE id=:s', [LStep]);
      LC.Commit;
    except
      LC.Rollback;
      raise;
    end;
  finally
    LQ.Free;
    LC.Free;
  end;
end;

end.
