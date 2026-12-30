{*******************************************************************************
  Unit Name: Controllers.BookSwitchU
  Purpose: HTTP controller for moving an adventure to another book

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    GET  /adventures/:id/book  - choose a book, preview effect and notes
    POST /adventures/:id/book  - switch and return to the adventure
*******************************************************************************}

unit Controllers.BookSwitchU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Controllers.BaseU;

type
  /// <summary>Controller behind "switch book".</summary>
  [MVCPath('/adventures/($Id)/book')]
  TBookSwitchController = class(TBaseController)
  public
    /// <summary>
    ///   Shows the form. With ?book_id= it adds the preview for that book.
    /// </summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetForm(Id: Int64);

    /// <summary>Performs the switch and redirects to the play page.</summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    procedure PostSwitch(Id: Int64;
      [MVCFromContentField('book_id', '0')] ABookIdRaw: string);
  end;

implementation

uses
  System.SysUtils,
  JsonDataObjects,
  AppConfigU,
  Models.AdventureU, Models.BookU, Models.BookNoteU,
  Repositories.BooksU, Repositories.BookNotesU,
  Services.BookSwitchU,
  Controllers.PlayViewU;

const
  CMainConnection = 'FFMain';
  CNotePrefix = 'note_';

{ TBookSwitchController }

procedure TBookSwitchController.GetForm(Id: Int64);
var
  LAdv: TAdventure;
  LBooks: TBooksRepo;
  LNotes: TBookNotesRepo;
  LSvc: TBookSwitchService;
  LPreview: TBookSwitchPreview;
  LBook: TBook;
  LNote: TBookNote;
  LBookArr, LNoteArr: TJsonArray;
  LObj: TJsonObject;
  LTarget: Int64;
  LLang, LDefault: string;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(Id, LAdv) then
    Exit;
  LLang := ViewData['current_lang'].AsString;
  LDefault := TAppConfig.DefaultLanguage;
  LTarget := StrToInt64Def(Context.Request.QueryStringParam('book_id'), 0);
  if (LTarget = LAdv.BookId) or not UserCanUseBook(CurrentUserId, LTarget) then
    LTarget := 0;

  LBookArr := TJsonArray.Create;
  LBooks := TBooksRepo.Create(CMainConnection);
  try
    for LBook in LBooks.ListBooksForUser(CurrentUserId) do
      if LBook.Id <> LAdv.BookId then
      begin
        LObj := LBookArr.AddObject;
        LObj.L['id']       := LBook.Id;
        LObj.S['title']    := PickBookTitle(LBook.Id, LLang, LDefault, LBook.Slug);
        LObj.B['selected'] := LBook.Id = LTarget;
      end;
  finally
    LBooks.Free;
  end;

  LNoteArr := TJsonArray.Create;
  if LTarget > 0 then
  begin
    LSvc := TBookSwitchService.Create(CMainConnection);
    LNotes := TBookNotesRepo.Create(CMainConnection);
    try
      LPreview := LSvc.Preview(LAdv.Id, LTarget, LLang, LDefault);
      for LNote in LNotes.ListByBook(CurrentUserId, LAdv.BookId) do
      begin
        LObj := LNoteArr.AddObject;
        LObj.L['id']          := LNote.Id;
        LObj.B['has_section'] := LNote.HasSection;
        LObj.I['section']     := LNote.Section;
        LObj.S['body']        := LNote.Body;
      end;
    finally
      LNotes.Free;
      LSvc.Free;
    end;
    ViewData['carried']      := string.Join(', ', LPreview.Carried);
    ViewData['hidden_stats'] := string.Join(', ', LPreview.Hidden);
    ViewData['added_stats']  := string.Join(', ', LPreview.Added);
    ViewData['hides_spells'] := LPreview.HidesSpells;
  end;

  ViewData['adventure']   := BuildAdventureJson(LAdv);
  ViewData['book_title']  := PickBookTitle(LAdv.BookId, LLang, LDefault, '');
  ViewData['books']       := LBookArr;
  ViewData['has_target']  := LTarget > 0;
  ViewData['target_id']   := IntToStr(LTarget);
  ViewData['notes']       := LNoteArr;
  ViewData['has_notes']   := LNoteArr.Count > 0;
  Render(RenderView('pages/adventures/switch_book'));
end;

procedure TBookSwitchController.PostSwitch(Id: Int64; ABookIdRaw: string);
var
  LAdv: TAdventure;
  LTarget: Int64;
  LSvc: TBookSwitchService;
  LNotes: TBookNotesRepo;
  LNote: TBookNote;
  LMove: TArray<Int64>;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(Id, LAdv) then
    Exit;
  LTarget := StrToInt64Def(Trim(ABookIdRaw), 0);
  if not UserCanUseBook(CurrentUserId, LTarget) then
  begin
    RenderError(HTTP_STATUS.BadRequest, L10n('adv_error_invalid_book'));
    Exit;
  end;

  LMove := nil;
  LNotes := TBookNotesRepo.Create(CMainConnection);
  LSvc := TBookSwitchService.Create(CMainConnection);
  try
    for LNote in LNotes.ListByBook(CurrentUserId, LAdv.BookId) do
      if Context.Request.ContentParam(CNotePrefix + IntToStr(LNote.Id)) <> '' then
        LMove := LMove + [LNote.Id];
    LSvc.SwitchBook(LAdv.Id, LTarget, LMove);
  finally
    LSvc.Free;
    LNotes.Free;
  end;
  Redirect('/adventures/' + IntToStr(LAdv.Id));
end;

end.
