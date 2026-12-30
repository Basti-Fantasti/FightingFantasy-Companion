{*******************************************************************************
  Unit Name: Services.BookSwitchU
  Purpose: Moves a running adventure to another book

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Stats are matched by name (skill, stamina, luck, ...) and keep their whole
    history. Values without a counterpart stay in the database under the old
    book, so they are back after switching back. Book notes belong to a book;
    the player picks the ones that should move along.
*******************************************************************************}

unit Services.BookSwitchU;

interface

type
  /// <summary>What a switch would do to the stats.</summary>
  TBookSwitchPreview = record
    /// <summary>Localised stats that are carried over.</summary>
    Carried: TArray<string>;
    /// <summary>Localised stats the new book does not have.</summary>
    Hidden: TArray<string>;
    /// <summary>Localised stats only the new book has.</summary>
    Added: TArray<string>;
    /// <summary>True when the adventure has spells the new book lacks.</summary>
    HidesSpells: Boolean;
  end;

  /// <summary>Service behind "switch book".</summary>
  TBookSwitchService = class
  private
    FConn: string;
  public
    /// <summary>Constructs the service bound to a FireDAC connection def.</summary>
    constructor Create(const AConnectionName: string);
    /// <summary>Describes the effect without changing anything.</summary>
    function Preview(AAdvId, ANewBookId: Int64;
      const ACurrentLang, ADefaultLang: string): TBookSwitchPreview;
    /// <summary>
    ///   Switches the book in one transaction and moves the given notes of the
    ///   adventure's owner. The caller checks ownership of both books.
    /// </summary>
    procedure SwitchBook(AAdvId, ANewBookId: Int64;
      const ANoteIds: TArray<Int64>);
  end;

implementation

uses
  System.SysUtils, System.Generics.Collections,
  FireDAC.Comp.Client,
  Models.AdventureU, Models.StatDefU,
  Repositories.AdventuresU, Repositories.BooksU,
  Services.LocalizedTitleU;

constructor TBookSwitchService.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function HasStat(const ADefs: TArray<TStatDef>; const AName: string): Boolean;
var
  LDef: TStatDef;
begin
  for LDef in ADefs do
    if SameText(LDef.Name, AName) then
      Exit(True);
  Result := False;
end;

function TBookSwitchService.Preview(AAdvId, ANewBookId: Int64;
  const ACurrentLang, ADefaultLang: string): TBookSwitchPreview;
var
  LBooks: TBooksRepo;
  LAdvs: TAdventuresRepo;
  LAdv: TAdventure;
  LOld, LNew: TArray<TStatDef>;
  LDef: TStatDef;
  LC: TFDConnection;

  function DisplayName(const ADef: TStatDef): string;
  var
    LDict: TDictionary<string, string>;
    LTitle: TStatDefTitle;
  begin
    LDict := TDictionary<string, string>.Create;
    try
      for LTitle in LBooks.GetStatDefTitles(ADef.Id) do
        LDict.AddOrSetValue(LTitle.Lang, LTitle.DisplayName);
      Result := TLocalizedTitleService.Pick(LDict, ACurrentLang, ADefaultLang,
        ADef.Name);
    finally
      LDict.Free;
    end;
  end;

begin
  Result := Default(TBookSwitchPreview);
  LBooks := TBooksRepo.Create(FConn);
  LAdvs := TAdventuresRepo.Create(FConn);
  LC := TFDConnection.Create(nil);
  try
    LAdv := LAdvs.GetById(AAdvId);
    LOld := LBooks.GetStatDefs(LAdv.BookId);
    LNew := LBooks.GetStatDefs(ANewBookId);
    for LDef in LOld do
      if HasStat(LNew, LDef.Name) then
        Result.Carried := Result.Carried + [DisplayName(LDef)]
      else
        Result.Hidden := Result.Hidden + [DisplayName(LDef)];
    for LDef in LNew do
      if not HasStat(LOld, LDef.Name) then
        Result.Added := Result.Added + [DisplayName(LDef)];
    LC.ConnectionDefName := FConn;
    LC.Open;
    Result.HidesSpells := Integer(LC.ExecSQLScalar(
      'SELECT COUNT(*) FROM adventure_spells s ' +
      'JOIN spell_defs d ON d.id=s.spell_def_id ' +
      'WHERE s.adventure_id=:a AND d.book_id=:b', [AAdvId, LAdv.BookId])) > 0;
  finally
    LC.Free;
    LAdvs.Free;
    LBooks.Free;
  end;
end;

procedure TBookSwitchService.SwitchBook(AAdvId, ANewBookId: Int64;
  const ANoteIds: TArray<Int64>);
const
  // New book's definition with the same name as the change's current one.
  SQL_TARGET =
    'SELECT n.id FROM stat_defs o JOIN stat_defs n ' +
    'ON n.name=o.name COLLATE NOCASE AND n.book_id=:b ' +
    'WHERE o.id=stat_changes.stat_def_id';
var
  LAdvs: TAdventuresRepo;
  LAdv: TAdventure;
  LC: TFDConnection;
  LNoteId: Int64;
begin
  LAdvs := TAdventuresRepo.Create(FConn);
  try
    LAdv := LAdvs.GetById(AAdvId);
  finally
    LAdvs.Free;
  end;
  if LAdv.BookId = ANewBookId then
    Exit;

  LC := TFDConnection.Create(nil);
  try
    LC.ConnectionDefName := FConn;
    LC.Open;
    LC.StartTransaction;
    try
      LC.ExecSQL(
        'UPDATE stat_changes SET stat_def_id=COALESCE((' + SQL_TARGET +
        '), stat_def_id) ' +
        'WHERE step_id IN (SELECT id FROM steps WHERE adventure_id=:a)',
        [ANewBookId, AAdvId]);
      LC.ExecSQL('UPDATE adventures SET book_id=:b WHERE id=:a',
        [ANewBookId, AAdvId]);
      for LNoteId in ANoteIds do
        LC.ExecSQL('UPDATE book_notes SET book_id=:n ' +
          'WHERE id=:i AND user_id=:u AND book_id=:o',
          [ANewBookId, LNoteId, LAdv.UserId, LAdv.BookId]);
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
