{*******************************************************************************
  Unit Name: Repositories.BookNotesU
  Purpose: FireDAC repository for the book_notes table

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Per-user, per-book notes. All mutations are scoped by (id, user_id,
    book_id) in the WHERE clause so a forged id cannot touch another user's
    or book's note. Each method opens its own short-lived TFDConnection.

  Dependencies:
    - Models.BookNoteU
    - FireDAC.Comp.Client
*******************************************************************************}

unit Repositories.BookNotesU;

interface

uses
  System.SysUtils,
  Models.BookNoteU;

type
  /// <summary>Read/write access to the book_notes table.</summary>
  TBookNotesRepo = class
  private
    FConn: string;
  public
    constructor Create(const AConnectionName: string);

    /// <summary>Inserts a note. When AHasSection is False the section column
    ///   is stored as NULL. Returns the new row id.</summary>
    function Insert(AUserId, ABookId: Int64; AHasSection: Boolean;
      ASection: Integer; const ABody: string): Int64;

    /// <summary>Updates body + section of a note, scoped to (id, user, book).
    ///   A non-matching owner is a silent no-op.</summary>
    procedure Update(AId, AUserId, ABookId: Int64; AHasSection: Boolean;
      ASection: Integer; const ABody: string);

    /// <summary>Deletes a note, scoped to (id, user, book).</summary>
    procedure Delete(AId, AUserId, ABookId: Int64);

    /// <summary>Lists all notes for (user, book), newest first.</summary>
    function ListByBook(AUserId, ABookId: Int64): TArray<TBookNote>;

    /// <summary>Lists section-tagged notes for (user, book, section),
    ///   newest first.</summary>
    function ListBySection(AUserId, ABookId: Int64;
      ASection: Integer): TArray<TBookNote>;
  end;

implementation

uses
  System.DateUtils,
  Data.DB,
  FireDAC.Comp.Client;

const
  ISO_FMT = 'yyyy-mm-dd"T"hh:nn:ss';

function ParseIsoDateTime(const AValue: string): TDateTime;
begin
  if AValue = '' then Exit(0);
  try Result := ISO8601ToDate(AValue, False); except Result := 0; end;
end;

function NewConn(const AName: string): TFDConnection;
begin
  Result := TFDConnection.Create(nil);
  Result.ConnectionDefName := AName;
  Result.Open;
end;

procedure ReadRow(AQ: TFDQuery; out ANote: TBookNote);
var
  LSection: TField;
begin
  ANote.Id        := AQ.FieldByName('id').AsLargeInt;
  ANote.UserId    := AQ.FieldByName('user_id').AsLargeInt;
  ANote.BookId    := AQ.FieldByName('book_id').AsLargeInt;
  LSection := AQ.FieldByName('section');
  ANote.HasSection := not LSection.IsNull;
  if ANote.HasSection then ANote.Section := LSection.AsInteger
  else ANote.Section := 0;
  ANote.Body      := AQ.FieldByName('body').AsString;
  ANote.CreatedAt := ParseIsoDateTime(AQ.FieldByName('created_at').AsString);
  ANote.UpdatedAt := ParseIsoDateTime(AQ.FieldByName('updated_at').AsString);
end;

constructor TBookNotesRepo.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TBookNotesRepo.Insert(AUserId, ABookId: Int64; AHasSection: Boolean;
  ASection: Integer; const ABody: string): Int64;
var
  LC: TFDConnection;
  LNow: string;
begin
  LC := NewConn(FConn);
  try
    LNow := FormatDateTime(ISO_FMT, Now);
    if AHasSection then
      LC.ExecSQL('INSERT INTO book_notes(user_id,book_id,section,body,created_at,updated_at) ' +
        'VALUES (:u,:b,:s,:body,:ca,:ua)', [AUserId, ABookId, ASection, ABody, LNow, LNow])
    else
      LC.ExecSQL('INSERT INTO book_notes(user_id,book_id,section,body,created_at,updated_at) ' +
        'VALUES (:u,:b,NULL,:body,:ca,:ua)', [AUserId, ABookId, ABody, LNow, LNow]);
    Result := LC.ExecSQLScalar('SELECT last_insert_rowid()');
  finally
    LC.Free;
  end;
end;

procedure TBookNotesRepo.Update(AId, AUserId, ABookId: Int64;
  AHasSection: Boolean; ASection: Integer; const ABody: string);
var
  LC: TFDConnection;
  LNow: string;
begin
  LC := NewConn(FConn);
  try
    LNow := FormatDateTime(ISO_FMT, Now);
    if AHasSection then
      LC.ExecSQL('UPDATE book_notes SET section=:s, body=:body, updated_at=:ua ' +
        'WHERE id=:i AND user_id=:u AND book_id=:b',
        [ASection, ABody, LNow, AId, AUserId, ABookId])
    else
      LC.ExecSQL('UPDATE book_notes SET section=NULL, body=:body, updated_at=:ua ' +
        'WHERE id=:i AND user_id=:u AND book_id=:b',
        [ABody, LNow, AId, AUserId, ABookId]);
  finally
    LC.Free;
  end;
end;

procedure TBookNotesRepo.Delete(AId, AUserId, ABookId: Int64);
var
  LC: TFDConnection;
begin
  LC := NewConn(FConn);
  try
    LC.ExecSQL('DELETE FROM book_notes WHERE id=:i AND user_id=:u AND book_id=:b',
      [AId, AUserId, ABookId]);
  finally
    LC.Free;
  end;
end;

function TBookNotesRepo.ListByBook(AUserId, ABookId: Int64): TArray<TBookNote>;
var
  LC: TFDConnection;
  LQ: TFDQuery;
  LNote: TBookNote;
begin
  Result := nil;
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open('SELECT id, user_id, book_id, section, body, created_at, updated_at ' +
      'FROM book_notes WHERE user_id=:u AND book_id=:b ORDER BY id DESC',
      [AUserId, ABookId]);
    while not LQ.Eof do
    begin
      ReadRow(LQ, LNote);
      Result := Result + [LNote];
      LQ.Next;
    end;
  finally
    LQ.Free;
    LC.Free;
  end;
end;

function TBookNotesRepo.ListBySection(AUserId, ABookId: Int64;
  ASection: Integer): TArray<TBookNote>;
var
  LC: TFDConnection;
  LQ: TFDQuery;
  LNote: TBookNote;
begin
  Result := nil;
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open('SELECT id, user_id, book_id, section, body, created_at, updated_at ' +
      'FROM book_notes WHERE user_id=:u AND book_id=:b AND section=:s ORDER BY id DESC',
      [AUserId, ABookId, ASection]);
    while not LQ.Eof do
    begin
      ReadRow(LQ, LNote);
      Result := Result + [LNote];
      LQ.Next;
    end;
  finally
    LQ.Free;
    LC.Free;
  end;
end;

end.
