{*******************************************************************************
  Unit Name: Controllers.NotesU
  Purpose: HTTP controller for per-book persistent notes (Notizen tab)

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TNotesController, mounted under /adventures/:adv_id/notes. Notes
    are scoped per (user_id, book_id) and so persist across every run of a
    book. The adventure id in the path is used only to resolve+authorize the
    owning user and book; the notes themselves are not adventure-specific.

      GET  /adventures/:id/notes                 - GetTab    (list + add form)
      POST /adventures/:id/notes                 - PostAdd
      POST /adventures/:id/notes/:note_id        - PostEdit
      POST /adventures/:id/notes/:note_id/delete - PostDelete

    All mutations re-render the whole _notes_tab fragment (#notes-area).

  Dependencies:
    - DMVCFramework
    - Controllers.BaseU
    - Repositories.AdventuresU, Repositories.BookNotesU
*******************************************************************************}

unit Controllers.NotesU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Models.AdventureU,
  Controllers.BaseU;

type
  [MVCPath('/adventures/($AdvId)/notes')]
  TNotesController = class(TBaseController)
  strict private
    function TryLoadOwnedAdventure(AAdvId: Int64;
      out AAdv: TAdventure): Boolean;
    procedure RenderNotesTab(const AAdv: TAdventure);
  public
    [MVCPath('')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetTab(AdvId: Int64);

    [MVCPath('')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostAdd(AdvId: Int64;
      [MVCFromContentField('body', '')] ABody: string;
      [MVCFromContentField('section', '')] ASection: string);

    [MVCPath('/($NoteId)')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostEdit(AdvId, NoteId: Int64;
      [MVCFromContentField('body', '')] ABody: string;
      [MVCFromContentField('section', '')] ASection: string);

    [MVCPath('/($NoteId)/delete')]
    [MVCHTTPMethod([httpPOST])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostDelete(AdvId, NoteId: Int64);
  end;

implementation

uses
  System.SysUtils,
  JsonDataObjects,
  Repositories.AdventuresU,
  Repositories.BookNotesU,
  Models.BookNoteU;

const
  CMainConnection = 'FFMain';

resourcestring
  SAdventureGone = 'Adventure not found.';

{ TNotesController }

function TNotesController.TryLoadOwnedAdventure(AAdvId: Int64;
  out AAdv: TAdventure): Boolean;
var
  LRepo: TAdventuresRepo;
begin
  Result := False;
  LRepo := TAdventuresRepo.Create(CMainConnection);
  try
    if not LRepo.TryGetById(AAdvId, AAdv) then
    begin
      Context.Response.StatusCode := HTTP_STATUS.NotFound;
      Render(SAdventureGone);
      Exit;
    end;
    if AAdv.UserId <> CurrentUserId then
    begin
      Context.Response.StatusCode := HTTP_STATUS.NotFound;
      Render(SAdventureGone);
      Exit;
    end;
  finally
    LRepo.Free;
  end;
  Result := True;
end;

procedure TNotesController.RenderNotesTab(const AAdv: TAdventure);
var
  LRepo: TBookNotesRepo;
  LNotes: TArray<TBookNote>;
  LNote: TBookNote;
  LArr: TJsonArray;
  LObj: TJsonObject;
begin
  LRepo := TBookNotesRepo.Create(CMainConnection);
  try
    LNotes := LRepo.ListByBook(AAdv.UserId, AAdv.BookId);
  finally
    LRepo.Free;
  end;

  LArr := TJsonArray.Create;
  for LNote in LNotes do
  begin
    LObj := LArr.AddObject;
    LObj.L['id']          := LNote.Id;
    LObj.S['body']        := LNote.Body;
    LObj.B['has_section'] := LNote.HasSection;
    LObj.I['section']     := LNote.Section;
    if LNote.HasSection then
      LObj.S['section_val'] := IntToStr(LNote.Section)
    else
      LObj.S['section_val'] := '';
  end;

  ViewData['adventure_id'] := IntToStr(AAdv.Id);
  ViewData['notes']        := LArr;
  ViewData['has_notes']    := LArr.Count > 0;

  Render(RenderView('partials/_notes_tab'));
end;

procedure TNotesController.GetTab(AdvId: Int64);
var
  LAdv: TAdventure;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then Exit;
  RenderNotesTab(LAdv);
end;

procedure TNotesController.PostAdd(AdvId: Int64; ABody, ASection: string);
var
  LAdv: TAdventure;
  LRepo: TBookNotesRepo;
  LHasSection: Boolean;
  LSection: Integer;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then Exit;

  if Trim(ABody) <> '' then
  begin
    LHasSection := Trim(ASection) <> '';
    LSection := StrToIntDef(Trim(ASection), 0);
    LRepo := TBookNotesRepo.Create(CMainConnection);
    try
      LRepo.Insert(LAdv.UserId, LAdv.BookId, LHasSection, LSection, Trim(ABody));
    finally
      LRepo.Free;
    end;
  end;
  RenderNotesTab(LAdv);
end;

procedure TNotesController.PostEdit(AdvId, NoteId: Int64; ABody, ASection: string);
var
  LAdv: TAdventure;
  LRepo: TBookNotesRepo;
  LHasSection: Boolean;
  LSection: Integer;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then Exit;

  if Trim(ABody) <> '' then
  begin
    LHasSection := Trim(ASection) <> '';
    LSection := StrToIntDef(Trim(ASection), 0);
    LRepo := TBookNotesRepo.Create(CMainConnection);
    try
      LRepo.Update(NoteId, LAdv.UserId, LAdv.BookId, LHasSection, LSection, Trim(ABody));
    finally
      LRepo.Free;
    end;
  end;
  RenderNotesTab(LAdv);
end;

procedure TNotesController.PostDelete(AdvId, NoteId: Int64);
var
  LAdv: TAdventure;
  LRepo: TBookNotesRepo;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then Exit;

  LRepo := TBookNotesRepo.Create(CMainConnection);
  try
    LRepo.Delete(NoteId, LAdv.UserId, LAdv.BookId);
  finally
    LRepo.Free;
  end;
  RenderNotesTab(LAdv);
end;

end.
