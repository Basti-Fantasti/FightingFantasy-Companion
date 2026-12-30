{*******************************************************************************
  Unit Name: Controllers.AdventuresU
  Purpose: HTTP controller for the adventure dashboard and play view

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TAdventuresController, the controller hosting the authenticated
    adventure flows:
      GET  /                         - dashboard (active + archived adventures)
      GET  /adventures/:id           - play view (panels + timeline + step form)
      POST /adventures/:id/status    - change status (completed | abandoned)

    Creating adventures lives in Controllers.AdventureCreateU; the view models
    are built by Controllers.PlayViewU and Controllers.TimelineViewU.

    Ownership: Play and PostStatus verify the adventure's UserId matches the
    current session user; otherwise the request is rejected with 404 (unknown
    or not visible) to avoid leaking adventure ids.

  Dependencies:
    - DMVCFramework (MVCFramework, MVCFramework.Commons)
    - Controllers.BaseU (TBaseController, RequireLogin, L10n)
    - Repositories.AdventuresU (TAdventuresRepo)
    - Services.AdventureStateU (TAdventureStateService)
*******************************************************************************}

unit Controllers.AdventuresU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Controllers.BaseU;

type
  /// <summary>
  ///   Controller exposing the authenticated adventure endpoints. Mounted at
  ///   the application root because the dashboard lives at "/"; the
  ///   adventure-scoped routes use the /adventures prefix on their action
  ///   attributes.
  /// </summary>
  [MVCPath('')]
  TAdventuresController = class(TBaseController)
  public
    /// <summary>
    ///   Dashboard at /. Lists the current user's adventures split into
    ///   active and archived (completed + abandoned) sections.
    /// </summary>
    [MVCPath('')]
    [MVCPath('/')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure Index;

    /// <summary>
    ///   Play view for a single adventure. Verifies ownership before
    ///   rendering the panels + timeline / graph + step-form skeleton.
    /// </summary>
    [MVCPath('/adventures/($Id)')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure Play(Id: Int64);

    /// <summary>
    ///   Changes the status of an adventure to 'completed' or 'abandoned'
    ///   and redirects back to the dashboard. Any other status value is
    ///   rejected with 400.
    /// </summary>
    [MVCPath('/adventures/($Id)/status')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    procedure PostStatus(Id: Int64;
      [MVCFromContentField('status', '')] ANewStatus: string);

    /// <summary>
    ///   Returns the timeline partial fragment for the adventure. Used by the
    ///   HTMX step-logged listener in app.js to refresh #timeline-area after
    ///   a new step is logged. The fragment includes undone steps so the UI
    ///   can apply is-undone styling; ownership is verified before rendering.
    /// </summary>
    [MVCPath('/adventures/($Id)/timeline')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure Timeline(Id: Int64);

    /// <summary>
    ///   HTMX fragment: what previous runs of this book did at the current
    ///   section (decisions, fights, section notes). Auto-refreshed by the
    ///   #prior-decisions panel on load and step-logged.
    /// </summary>
    [MVCPath('/adventures/($Id)/prior-decisions')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetPriorDecisions(Id: Int64);

    /// <summary>
    ///   JSON map of section -> [step seq numbers] for the non-undone,
    ///   non-setup steps of this adventure. Consumed by app.js to highlight
    ///   the next-step field when the player re-enters a visited section.
    /// </summary>
    [MVCPath('/adventures/($Id)/visited-sections.json')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.APPLICATION_JSON)]
    procedure VisitedSections(Id: Int64);
  end;

implementation

uses
  System.SysUtils,
  JsonDataObjects,
  AppConfigU,
  Models.AdventureU, Models.StepU, Models.DiceRollU,
  Repositories.AdventuresU, Repositories.StepsU, Repositories.DiceRollsU,
  Services.AdventureStateU,
  Services.PriorDecisionsU,
  Controllers.PlayViewU,
  Controllers.TimelineViewU;

const
  CMainConnection = 'FFMain';
  CStatusActive    = 'active';
  CStatusCompleted = 'completed';
  CStatusAbandoned = 'abandoned';
  CISODateFmt      = 'yyyy-mm-dd';

resourcestring
  SInvalidStatus  = 'Invalid status value.';
  SAdventureGone  = 'Adventure not found.';

{ TAdventuresController }

/// <summary>
///   Builds a view-model JsonObject for one adventure row including the
///   localised book title and an ISO-formatted started_at date.
/// </summary>
function BuildAdventureRow(const AAdv: TAdventure;
  const ABookTitle, AStatusLabel: string): TJsonObject;
begin
  Result := TJsonObject.Create;
  Result.L['id']         := AAdv.Id;
  Result.S['title']      := AAdv.Title;
  Result.S['book_title'] := ABookTitle;
  Result.S['status']     := AStatusLabel;
  if AAdv.StartedAt = 0 then
    Result.S['started_at'] := ''
  else
    Result.S['started_at'] := FormatDateTime(CISODateFmt, AAdv.StartedAt);
end;

procedure TAdventuresController.Index;
var
  LAdvRepo: TAdventuresRepo;
  LAll: TArray<TAdventure>;
  LAdv: TAdventure;
  LActive, LArchived: TJsonArray;
  LCurrentLang, LDefaultLang, LBookTitle: string;
begin
  RequireLogin;
  LCurrentLang := ViewData['current_lang'].AsString;
  LDefaultLang := TAppConfig.DefaultLanguage;

  LActive   := TJsonArray.Create;
  LArchived := TJsonArray.Create;
  // ViewData takes ownership of both arrays and frees them on request end.

  LAdvRepo := TAdventuresRepo.Create(CMainConnection);
  try
    LAll := LAdvRepo.ListForUser(CurrentUserId, []);
  finally
    LAdvRepo.Free;
  end;
  for LAdv in LAll do
  begin
    LBookTitle := PickBookTitle(LAdv.BookId, LCurrentLang, LDefaultLang, '');
    if SameText(LAdv.Status, CStatusActive) then
      LActive.Add(BuildAdventureRow(LAdv, LBookTitle,
        L10n('adv_status_' + LAdv.Status)))
    else
      LArchived.Add(BuildAdventureRow(LAdv, LBookTitle,
        L10n('adv_status_' + LAdv.Status)));
  end;

  ViewData['active']   := LActive;
  ViewData['archived'] := LArchived;
  Render(RenderView('pages/adventures/list'));
end;

procedure TAdventuresController.Play(Id: Int64);
const
  PAGE_SIZE = 20;
  ROLL_HISTORY = 3;
  SEARCH_THRESHOLD = 10;
var
  LStepsRepo: TStepsRepo;
  LDiceRepo: TDiceRollsRepo;
  LStateSvc: TAdventureStateService;
  LAdv: TAdventure;
  LStepList: TArray<TStep>;
  LRolls: TArray<TDiceRoll>;
  LRoll: TDiceRoll;
  LRollArr, LAvailable, LConsumed: TJsonArray;
  LRollObj: TJsonObject;
  LCurrentLang, LDefaultLang: string;
  LTotal, LItemCount: Integer;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(Id, LAdv) then
    Exit;
  LCurrentLang := ViewData['current_lang'].AsString;
  LDefaultLang := TAppConfig.DefaultLanguage;

  LStateSvc := TAdventureStateService.Create(CMainConnection);
  try
    ViewData['current_section'] := IntToStr(LStateSvc.GetCurrentSection(LAdv.Id));
  finally
    LStateSvc.Free;
  end;

  // First timeline page, newest first, including undone steps so the partial
  // can grey them out.
  LStepsRepo := TStepsRepo.Create(CMainConnection);
  try
    LStepList := LStepsRepo.ListByAdventurePaged(LAdv.Id, True, PAGE_SIZE, 0);
    LTotal := LStepsRepo.CountByAdventure(LAdv.Id, True);
  finally
    LStepsRepo.Free;
  end;

  // Without rolls both keys stay unset and the panel shows no history.
  LDiceRepo := TDiceRollsRepo.Create(CMainConnection);
  try
    LRolls := LDiceRepo.LastN(LAdv.Id, ROLL_HISTORY);
  finally
    LDiceRepo.Free;
  end;
  if Length(LRolls) > 0 then
  begin
    LRollObj := TJsonObject.Create;
    LRollObj.S['expression'] := DiceLabel(LRolls[0].Expression, L10n);
    LRollObj.I['result']     := LRolls[0].Rolled;
    ViewData['last_roll'] := LRollObj;
    LRollArr := TJsonArray.Create;
    for LRoll in LRolls do
    begin
      LRollObj := LRollArr.AddObject;
      LRollObj.S['expression'] := DiceLabel(LRoll.Expression, L10n);
      LRollObj.I['result']     := LRoll.Rolled;
    end;
    ViewData['recent_rolls'] := LRollArr;
  end;

  ViewData['spells_panel_visible'] := BuildSpellsJson(LAdv.Id, LCurrentLang,
    LAvailable, LConsumed);
  ViewData['spells_available']      := LAvailable;
  ViewData['spells_consumed']       := LConsumed;
  ViewData['spells_available_none'] := LAvailable.Count = 0;
  ViewData['spells_consumed_any']   := LConsumed.Count > 0;

  ViewData['adventure']    := BuildAdventureJson(LAdv);
  ViewData['adventure_id'] := IntToStr(LAdv.Id);
  ViewData['status_label'] := L10n('adv_status_' + LAdv.Status);
  ViewData['book_title']   := PickBookTitle(LAdv.BookId, LCurrentLang,
    LDefaultLang, '');
  ViewData['stats']        := BuildStatsJson(LAdv.Id, LCurrentLang, LDefaultLang);
  ViewData['inventory']    := BuildInventoryJson(LAdv.Id, L10n, LItemCount);
  ViewData['inventory_search'] := LItemCount >= SEARCH_THRESHOLD;
  ViewData['inventory_empty']  := LItemCount = 0;
  ViewData['dice']         := BuildDiceJson(LAdv.BookId, L10n);
  ViewData['steps']        := BuildTimelineJson(LAdv.Id, LStepList,
    LCurrentLang, LDefaultLang, L10n);
  ViewData['has_more']     := LTotal > PAGE_SIZE;
  ViewData['next_offset']  := IntToStr(PAGE_SIZE);
  ViewData['page_limit']   := IntToStr(PAGE_SIZE);

  Render(RenderView('pages/adventures/play'));
end;

procedure TAdventuresController.PostStatus(Id: Int64; ANewStatus: string);
var
  LAdvRepo: TAdventuresRepo;
  LAdv: TAdventure;
begin
  RequireLogin;

  if (ANewStatus <> CStatusCompleted) and (ANewStatus <> CStatusAbandoned) then
  begin
    Context.Response.StatusCode := HTTP_STATUS.BadRequest;
    Render(SInvalidStatus);
    Exit;
  end;

  LAdvRepo := TAdventuresRepo.Create(CMainConnection);
  try
    if not LAdvRepo.TryGetById(Id, LAdv) then
    begin
      Context.Response.StatusCode := HTTP_STATUS.NotFound;
      Render(SAdventureGone);
      Exit;
    end;
    if LAdv.UserId <> CurrentUserId then
    begin
      Context.Response.StatusCode := HTTP_STATUS.NotFound;
      Render(SAdventureGone);
      Exit;
    end;
    LAdvRepo.UpdateStatus(Id, ANewStatus);
  finally
    LAdvRepo.Free;
  end;

  Flash('success', L10n('flash_saved'));
  Redirect('/');
end;

procedure TAdventuresController.Timeline(Id: Int64);
var
  LStepsRepo: TStepsRepo;
  LAdv: TAdventure;
  LStepList: TArray<TStep>;
  LLimit, LOffset, LTotal: Integer;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(Id, LAdv) then
    Exit;

  LLimit := StrToIntDef(Context.Request.QueryStringParam('limit'), 20);
  if LLimit < 1 then LLimit := 20;
  if LLimit > 200 then LLimit := 200;        // clamp oversized client values
  LOffset := StrToIntDef(Context.Request.QueryStringParam('offset'), 0);
  if LOffset < 0 then LOffset := 0;

  LStepsRepo := TStepsRepo.Create(CMainConnection);
  try
    LStepList := LStepsRepo.ListByAdventurePaged(Id, True, LLimit, LOffset);
    LTotal := LStepsRepo.CountByAdventure(Id, True);
  finally
    LStepsRepo.Free;
  end;

  ViewData['adventure'] := BuildAdventureJson(LAdv);
  ViewData['steps'] := BuildTimelineJson(Id, LStepList,
    ViewData['current_lang'].AsString, TAppConfig.DefaultLanguage, L10n);

  ViewData['has_more']    := LOffset + LLimit < LTotal;
  ViewData['next_offset'] := IntToStr(LOffset + LLimit);
  ViewData['page_limit']  := IntToStr(LLimit);

  // offset 0 = a full (re)render of #timeline-area; offset > 0 = a "load more"
  // batch appended in place of the previous button.
  if LOffset > 0 then
    Render(RenderView('partials/_timeline_more'))
  else
    Render(RenderView('partials/_timeline'));
end;

procedure TAdventuresController.GetPriorDecisions(Id: Int64);
var
  LStateSvc: TAdventureStateService;
  LPriorSvc: TPriorDecisionsService;
  LAdv: TAdventure;
  LSection: Integer;
  LInsight: TPriorInsight;
  LDec: TPriorDecision;
  LFight: TPriorFight;
  LNote: string;
  LDecArr, LFightArr, LNotesArr: TJsonArray;
  LObj: TJsonObject;
begin
  RequireLogin;

  if not TryLoadOwnedAdventure(Id, LAdv) then
    Exit;

  LStateSvc := TAdventureStateService.Create(CMainConnection);
  try
    LSection := LStateSvc.GetCurrentSection(LAdv.Id);
  finally
    LStateSvc.Free;
  end;

  LPriorSvc := TPriorDecisionsService.Create(CMainConnection);
  try
    LInsight := LPriorSvc.Build(LAdv.UserId, LAdv.BookId, LAdv.Id, LSection);
  finally
    LPriorSvc.Free;
  end;

  LDecArr := TJsonArray.Create;
  for LDec in LInsight.Decisions do
  begin
    LObj := LDecArr.AddObject;
    LObj.S['run_title']   := LDec.RunTitle;
    LObj.I['to_section']  := LDec.ToSection;
    LObj.S['note']        := LDec.Note;
    LObj.B['is_this_run'] := LDec.IsThisRun;
  end;

  LFightArr := TJsonArray.Create;
  for LFight in LInsight.Fights do
  begin
    LObj := LFightArr.AddObject;
    LObj.S['run_title']   := LFight.RunTitle;
    LObj.S['enemy_name']  := LFight.EnemyName;
    if SameText(LFight.Outcome, 'defeated') then
      LObj.S['outcome_display'] := L10n('combat_defeated_chip')
    else
      LObj.S['outcome_display'] := L10n('combat_fled_chip');
    LObj.B['is_this_run'] := LFight.IsThisRun;
  end;

  LNotesArr := TJsonArray.Create;
  for LNote in LInsight.SectionNotes do
    LNotesArr.AddObject.S['body'] := LNote;

  ViewData['section']           := IntToStr(LInsight.Section);
  ViewData['has_any']           := LInsight.HasAny;
  ViewData['has_decisions']     := LDecArr.Count > 0;
  ViewData['has_fights']        := LFightArr.Count > 0;
  ViewData['has_section_notes'] := LNotesArr.Count > 0;
  ViewData['decisions']         := LDecArr;
  ViewData['fights']            := LFightArr;
  ViewData['section_notes']     := LNotesArr;

  Render(RenderView('partials/_prior_decisions'));
end;

procedure TAdventuresController.VisitedSections(Id: Int64);
var
  LStepsRepo: TStepsRepo;
  LAdv: TAdventure;
  LSteps: TArray<TStep>;
  LStep: TStep;
  LPayload: TJsonObject;
begin
  RequireLogin;

  if not TryLoadOwnedAdventure(Id, LAdv) then
    Exit;

  LStepsRepo := TStepsRepo.Create(CMainConnection);
  try
    LSteps := LStepsRepo.ListByAdventureAsc(Id, False);
  finally
    LStepsRepo.Free;
  end;

  LPayload := TJsonObject.Create;
  try
    for LStep in LSteps do
    begin
      if SameText(LStep.Kind, 'setup') or (LStep.ToSection <= 0) then
        Continue;
      // JsonDataObjects' A[key] getter auto-creates the array on first access,
      // so repeated to_section values accumulate their seqs under one key.
      LPayload.A[IntToStr(LStep.ToSection)].Add(LStep.Seq);
    end;
    Context.Response.ContentType := TMVCMediaType.APPLICATION_JSON;
    Render(LPayload.ToJSON);
  finally
    LPayload.Free;
  end;
end;

end.
