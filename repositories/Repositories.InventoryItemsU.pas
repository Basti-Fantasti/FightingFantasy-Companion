{*******************************************************************************
  Unit Name: Repositories.InventoryItemsU
  Purpose: FireDAC repository for the inventory_items identity/metadata table

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Owns item identity for an adventure: name (unique per adventure, case
    insensitive) and a player-authored description. Quantities live in
    inventory_events; this table is pure metadata, edited directly and never
    part of the undo timeline.

  Dependencies:
    - FireDAC.Comp.Client
*******************************************************************************}

unit Repositories.InventoryItemsU;

interface

uses
  System.SysUtils,
  Models.ItemTemplateU;

type
  /// <summary>Raised when a rename collides with an existing item name.</summary>
  EItemNameTaken = class(Exception);

  /// <summary>Raised when GetById is called with an id that does not exist
  ///   in the adventure (a programming-error guard).</summary>
  EInventoryItemNotFound = class(Exception);

  /// <summary>One inventory_items row.</summary>
  TInventoryItemRow = record
    Id: Int64;
    AdventureId: Int64;
    Name: string;
    Description: string;
    /// <summary>Category, charges and effect.</summary>
    Meta: TItemMeta;
  end;

  /// <summary>Read/write access to the inventory_items table.</summary>
  TInventoryItemsRepo = class
  private
    FConn: string;
  public
    constructor Create(const AConnectionName: string);

    /// <summary>Returns the id of the item with this name (case-insensitive),
    ///   creating it (empty description) if absent.</summary>
    function FindOrCreate(AAdvId: Int64; const AName: string): Int64;

    /// <summary>Loads one item by id within the adventure.</summary>
    function GetById(AAdvId, AItemId: Int64): TInventoryItemRow;

    /// <summary>Lists all items of an adventure (any order).</summary>
    function ListByAdventure(AAdvId: Int64): TArray<TInventoryItemRow>;

    /// <summary>Renames an item. Raises EItemNameTaken when another item in
    ///   the same adventure already uses the target name (case-insensitive).</summary>
    procedure Rename(AAdvId, AItemId: Int64; const ANewName: string);

    /// <summary>Sets the item's free-text description.</summary>
    procedure SetDescription(AAdvId, AItemId: Int64; const AText: string);

    /// <summary>Sets category, charges and effect of an item.</summary>
    procedure SetMeta(AAdvId, AItemId: Int64; const AMeta: TItemMeta);

    /// <summary>
    ///   Like FindOrCreate, but applies the metadata to a new item. An existing
    ///   item without charges gets it too when it has no category yet or when
    ///   the metadata adds charges (e.g. a hand-made potion entry).
    /// </summary>
    function FindOrCreateWithMeta(AAdvId: Int64; const AName: string;
      const AMeta: TItemMeta): Int64;
  end;

implementation

uses
  FireDAC.Comp.Client;

function NewConn(const AName: string): TFDConnection;
begin
  Result := TFDConnection.Create(nil);
  Result.ConnectionDefName := AName;
  Result.Open;
end;

function ReadItemRow(AQ: TFDQuery): TInventoryItemRow;
begin
  Result.Id          := AQ.FieldByName('id').AsLargeInt;
  Result.AdventureId := AQ.FieldByName('adventure_id').AsLargeInt;
  Result.Name        := AQ.FieldByName('name').AsString;
  Result.Description := AQ.FieldByName('description').AsString;
  Result.Meta := TItemMeta.Make(AQ.FieldByName('category').AsString,
    AQ.FieldByName('charges').AsInteger,
    AQ.FieldByName('effect_stat').AsString,
    AQ.FieldByName('effect_bonus').AsInteger);
end;

constructor TInventoryItemsRepo.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TInventoryItemsRepo.FindOrCreate(AAdvId: Int64;
  const AName: string): Int64;
var
  LC: TFDConnection;
begin
  LC := NewConn(FConn);
  try
    LC.ExecSQL('INSERT OR IGNORE INTO inventory_items(adventure_id, name) ' +
      'VALUES (:a, :n)', [AAdvId, AName]);
    Result := LC.ExecSQLScalar(
      'SELECT id FROM inventory_items ' +
      'WHERE adventure_id=:a AND name=:n COLLATE NOCASE', [AAdvId, AName]);
  finally
    LC.Free;
  end;
end;

function TInventoryItemsRepo.GetById(AAdvId, AItemId: Int64): TInventoryItemRow;
var
  LC: TFDConnection;
  LQ: TFDQuery;
begin
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open('SELECT * FROM inventory_items ' +
      'WHERE id=:i AND adventure_id=:a', [AItemId, AAdvId]);
    if LQ.Eof then
      raise EInventoryItemNotFound.Create('inventory item not found');
    Result := ReadItemRow(LQ);
  finally
    LQ.Free;
    LC.Free;
  end;
end;

function TInventoryItemsRepo.ListByAdventure(
  AAdvId: Int64): TArray<TInventoryItemRow>;
var
  LC: TFDConnection;
  LQ: TFDQuery;
begin
  Result := nil;
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open('SELECT * FROM inventory_items ' +
      'WHERE adventure_id=:a', [AAdvId]);
    while not LQ.Eof do
    begin
      Result := Result + [ReadItemRow(LQ)];
      LQ.Next;
    end;
  finally
    LQ.Free;
    LC.Free;
  end;
end;

procedure TInventoryItemsRepo.Rename(AAdvId, AItemId: Int64;
  const ANewName: string);
var
  LC: TFDConnection;
  LClashes: Int64;
begin
  LC := NewConn(FConn);
  try
    LClashes := LC.ExecSQLScalar(
      'SELECT COUNT(*) FROM inventory_items ' +
      'WHERE adventure_id=:a AND name=:n COLLATE NOCASE AND id<>:i',
      [AAdvId, ANewName, AItemId]);
    if LClashes > 0 then
      raise EItemNameTaken.Create('an item with that name already exists');
    LC.ExecSQL('UPDATE inventory_items SET name=:n ' +
      'WHERE id=:i AND adventure_id=:a', [ANewName, AItemId, AAdvId]);
  finally
    LC.Free;
  end;
end;

procedure TInventoryItemsRepo.SetDescription(AAdvId, AItemId: Int64;
  const AText: string);
var
  LC: TFDConnection;
begin
  LC := NewConn(FConn);
  try
    LC.ExecSQL('UPDATE inventory_items SET description=:d ' +
      'WHERE id=:i AND adventure_id=:a', [AText, AItemId, AAdvId]);
  finally
    LC.Free;
  end;
end;

procedure TInventoryItemsRepo.SetMeta(AAdvId, AItemId: Int64;
  const AMeta: TItemMeta);
var
  LC: TFDConnection;
begin
  LC := NewConn(FConn);
  try
    LC.ExecSQL('UPDATE inventory_items SET category=:c, charges=:h, ' +
      'effect_stat=:s, effect_bonus=:b WHERE id=:i AND adventure_id=:a',
      [AMeta.Category, AMeta.Charges, AMeta.EffectStat, AMeta.EffectBonus,
       AItemId, AAdvId]);
  finally
    LC.Free;
  end;
end;

function TInventoryItemsRepo.FindOrCreateWithMeta(AAdvId: Int64;
  const AName: string; const AMeta: TItemMeta): Int64;
var
  LRow: TInventoryItemRow;
begin
  Result := FindOrCreate(AAdvId, AName);
  LRow := GetById(AAdvId, Result);
  if (LRow.Meta.Charges = 0)
    and ((LRow.Meta.Category = CATEGORY_OTHER) or (AMeta.Charges > 0)) then
    SetMeta(AAdvId, Result, AMeta);
end;

end.
