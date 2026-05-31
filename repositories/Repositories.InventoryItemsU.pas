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
  System.SysUtils;

type
  /// <summary>Raised when a rename collides with an existing item name.</summary>
  EItemNameTaken = class(Exception);

  /// <summary>One inventory_items row.</summary>
  TInventoryItemRow = record
    Id: Int64;
    AdventureId: Int64;
    Name: string;
    Description: string;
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

constructor TInventoryItemsRepo.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TInventoryItemsRepo.FindOrCreate(AAdvId: Int64;
  const AName: string): Int64;
var
  LC: TFDConnection;
  LQ: TFDQuery;
begin
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open('SELECT id FROM inventory_items ' +
      'WHERE adventure_id=:a AND name=:n COLLATE NOCASE', [AAdvId, AName]);
    if not LQ.Eof then
      Exit(LQ.FieldByName('id').AsLargeInt);
    LC.ExecSQL('INSERT INTO inventory_items(adventure_id, name) ' +
      'VALUES (:a, :n)', [AAdvId, AName]);
    Result := LC.ExecSQLScalar('SELECT last_insert_rowid()');
  finally
    LQ.Free;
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
    LQ.Open('SELECT id, adventure_id, name, description FROM inventory_items ' +
      'WHERE id=:i AND adventure_id=:a', [AItemId, AAdvId]);
    if LQ.Eof then
      raise EItemNameTaken.Create('inventory item not found'); // misuse guard
    Result.Id          := LQ.FieldByName('id').AsLargeInt;
    Result.AdventureId := LQ.FieldByName('adventure_id').AsLargeInt;
    Result.Name        := LQ.FieldByName('name').AsString;
    Result.Description := LQ.FieldByName('description').AsString;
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
  LRow: TInventoryItemRow;
begin
  Result := nil;
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open('SELECT id, adventure_id, name, description FROM inventory_items ' +
      'WHERE adventure_id=:a', [AAdvId]);
    while not LQ.Eof do
    begin
      LRow.Id          := LQ.FieldByName('id').AsLargeInt;
      LRow.AdventureId := LQ.FieldByName('adventure_id').AsLargeInt;
      LRow.Name        := LQ.FieldByName('name').AsString;
      LRow.Description  := LQ.FieldByName('description').AsString;
      Result := Result + [LRow];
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

end.
