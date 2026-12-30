{*******************************************************************************
  Unit Name: Services.InventoryFoldU
  Purpose: Replays inventory events of one item into units and charges

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    One unit holds TItemMeta.Charges charges. Using a charge is stored as an
    event with ChargesUsed > 0; every other event changes whole units. Losing a
    unit removes the opened one first, so full units are kept.
*******************************************************************************}

unit Services.InventoryFoldU;

interface

uses
  Models.InventoryEventU;

type
  /// <summary>Running state of one inventory item during a replay.</summary>
  TItemFold = record
  private
    FCharges: Integer;
    FTotal: Integer;
    function PerUnit: Integer;
  public
    /// <summary>Starts an empty fold for an item.</summary>
    /// <param name="ACharges">Charges per unit; 0 = not usable.</param>
    class function Start(ACharges: Integer): TItemFold; static;
    /// <summary>Applies the next event in chronological order.</summary>
    procedure Apply(const AEvent: TInventoryEvent);
    /// <summary>Units left; an opened unit counts as one.</summary>
    function Units: Integer;
    /// <summary>Charges left across all units (units when not usable).</summary>
    property Total: Integer read FTotal;
  end;

implementation

uses
  System.SysUtils, System.Math;

class function TItemFold.Start(ACharges: Integer): TItemFold;
begin
  Result.FCharges := ACharges;
  Result.FTotal := 0;
end;

function TItemFold.PerUnit: Integer;
begin
  Result := Max(1, FCharges);
end;

function TItemFold.Units: Integer;
begin
  if FTotal <= 0 then
    Result := FTotal
  else
    Result := (FTotal + PerUnit - 1) div PerUnit;
end;

procedure TItemFold.Apply(const AEvent: TInventoryEvent);
var
  LTarget: Integer;
begin
  if AEvent.ChargesUsed > 0 then
  begin
    // An item switched back to "no charges" ignores its earlier uses.
    if FCharges > 0 then
      FTotal := Max(0, FTotal - AEvent.ChargesUsed);
    Exit;
  end;

  if SameText(AEvent.Kind, 'gain') then
    FTotal := FTotal + AEvent.Quantity * PerUnit
  else
  begin
    if SameText(AEvent.Kind, 'lose') then
      LTarget := Units - AEvent.Quantity
    else
      LTarget := AEvent.Quantity;
    if PerUnit = 1 then
      FTotal := LTarget
    else if LTarget > Units then
      FTotal := FTotal + (LTarget - Units) * PerUnit
    else
      FTotal := Max(0, Min(FTotal, LTarget * PerUnit));
  end;
end;

end.
