{*******************************************************************************
  Unit Name: Repositories.ItemTemplatesU
  Purpose: Access to the per-book item templates

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Templates come from data/books_seed.yaml. They are offered in the add-item
    dialog and, when flagged as start choice, on the new-adventure form.
*******************************************************************************}

unit Repositories.ItemTemplatesU;

interface

uses
  Models.ItemTemplateU;

type
  /// <summary>Read/write access to book_item_templates and its titles.</summary>
  TItemTemplatesRepo = class
  private
    FConn: string;
  public
    /// <summary>Constructs the repo bound to a FireDAC connection def.</summary>
    constructor Create(const AConnectionName: string);
    /// <summary>
    ///   Inserts or refreshes a template keyed by (book, slug) and replaces
    ///   its localised titles.
    /// </summary>
    function Upsert(ABookId: Int64; AOrd: Integer;
      const ATemplate: TItemTemplate;
      const ATitles: TArray<TItemTemplateTitle>): Int64;
    /// <summary>Lists a book's templates in seed order.</summary>
    function ListByBook(ABookId: Int64;
      const ALang: string): TArray<TItemTemplate>;
    /// <summary>Loads one template; False when the book does not have it.</summary>
    function TryGet(ABookId, ATemplateId: Int64; const ALang: string;
      out ATemplate: TItemTemplate): Boolean;
  end;

implementation

uses
  System.SysUtils,
  FireDAC.Comp.Client;

function NewConn(const AName: string): TFDConnection;
begin
  Result := TFDConnection.Create(nil);
  Result.ConnectionDefName := AName;
  Result.Open;
end;

constructor TItemTemplatesRepo.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

function TItemTemplatesRepo.Upsert(ABookId: Int64; AOrd: Integer;
  const ATemplate: TItemTemplate;
  const ATitles: TArray<TItemTemplateTitle>): Int64;
var
  LC: TFDConnection;
  LTitle: TItemTemplateTitle;
begin
  LC := NewConn(FConn);
  try
    LC.StartTransaction;
    try
      LC.ExecSQL(
        'INSERT INTO book_item_templates (book_id, slug, ord, group_key, ' +
        'start_choice, category, charges, effect_stat, effect_bonus) ' +
        'VALUES (:b,:s,:o,:g,:sc,:c,:ch,:es,:eb) ' +
        'ON CONFLICT(book_id, slug) DO UPDATE SET ord=excluded.ord, ' +
        'group_key=excluded.group_key, start_choice=excluded.start_choice, ' +
        'category=excluded.category, charges=excluded.charges, ' +
        'effect_stat=excluded.effect_stat, effect_bonus=excluded.effect_bonus',
        [ABookId, ATemplate.Slug, AOrd, ATemplate.GroupKey,
         Ord(ATemplate.StartChoice), ATemplate.Meta.Category,
         ATemplate.Meta.Charges, ATemplate.Meta.EffectStat,
         ATemplate.Meta.EffectBonus]);
      Result := LC.ExecSQLScalar(
        'SELECT id FROM book_item_templates WHERE book_id=:b AND slug=:s',
        [ABookId, ATemplate.Slug]);
      LC.ExecSQL('DELETE FROM book_item_template_titles WHERE template_id=:i',
        [Result]);
      for LTitle in ATitles do
        LC.ExecSQL('INSERT INTO book_item_template_titles ' +
          '(template_id, lang, display_name) VALUES (:i,:l,:n)',
          [Result, LTitle.Lang, LTitle.DisplayName]);
      LC.Commit;
    except
      LC.Rollback;
      raise;
    end;
  finally
    LC.Free;
  end;
end;

function TItemTemplatesRepo.ListByBook(ABookId: Int64;
  const ALang: string): TArray<TItemTemplate>;
var
  LC: TFDConnection;
  LQ: TFDQuery;
  LRow: TItemTemplate;
begin
  Result := nil;
  LC := NewConn(FConn);
  LQ := TFDQuery.Create(nil);
  try
    LQ.Connection := LC;
    LQ.Open(
      'SELECT t.*, COALESCE(' +
      '(SELECT display_name FROM book_item_template_titles ' +
      ' WHERE template_id=t.id AND lang=:l), ' +
      '(SELECT display_name FROM book_item_template_titles ' +
      ' WHERE template_id=t.id ORDER BY lang LIMIT 1), t.slug) AS name ' +
      'FROM book_item_templates t WHERE t.book_id=:b ORDER BY t.ord, t.id',
      [ALang, ABookId]);
    while not LQ.Eof do
    begin
      LRow.Id := LQ.FieldByName('id').AsLargeInt;
      LRow.Slug := LQ.FieldByName('slug').AsString;
      LRow.GroupKey := LQ.FieldByName('group_key').AsString;
      LRow.StartChoice := LQ.FieldByName('start_choice').AsInteger <> 0;
      LRow.Meta := TItemMeta.Make(LQ.FieldByName('category').AsString,
        LQ.FieldByName('charges').AsInteger,
        LQ.FieldByName('effect_stat').AsString,
        LQ.FieldByName('effect_bonus').AsInteger);
      LRow.DisplayName := LQ.FieldByName('name').AsString;
      Result := Result + [LRow];
      LQ.Next;
    end;
  finally
    LQ.Free;
    LC.Free;
  end;
end;

function TItemTemplatesRepo.TryGet(ABookId, ATemplateId: Int64;
  const ALang: string; out ATemplate: TItemTemplate): Boolean;
var
  LRow: TItemTemplate;
begin
  ATemplate := Default(TItemTemplate);
  for LRow in ListByBook(ABookId, ALang) do
    if LRow.Id = ATemplateId then
    begin
      ATemplate := LRow;
      Exit(True);
    end;
  Result := False;
end;

end.
