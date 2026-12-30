{*******************************************************************************
  Unit Name: Controllers.StepsU
  Purpose: HTTP controller for logging steps and soft-undo/redo on the timeline

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TStepsController, mounted under /adventures/:adv_id/steps. It owns
    three actions in the play-view flow:

      POST /adventures/:id/steps             - LogStep (HTMX form submission)
      POST /adventures/:id/steps/:sid/undo   - Undo  (soft-undone = 1)
      POST /adventures/:id/steps/:sid/redo   - Redo  (soft-undone = 0)

    All three actions perform the standard FFCompanion ownership check: load
    the adventure, verify UserId matches the session user, and return 404 on
    miss to avoid leaking adventure ids.

    LogStep additionally implements optimistic concurrency: the form posts the
    adventure's last_step_id at render time; if it no longer matches the DB
    value, the request fails with HTTP 409 and a Bulma "is-danger" notification
    fragment rendered inline (concurrency error is unusual enough that a
    dedicated template would be overkill).

    LogStep emits "step-logged" (app.js refreshes the timeline) and
    "graph-changed" (graph tab redraws). Undo/Redo return the refreshed
    timeline and additionally tell the stats, inventory and spells panels to
    reload themselves, because their values depend on the undone step.

  Dependencies:
    - DMVCFramework (MVCFramework, MVCFramework.Commons)
    - Controllers.BaseU (TBaseController, RequireLogin, L10n)
    - Repositories.AdventuresU, Repositories.StepsU
    - Services.AdventureStateU (current section lookup)
*******************************************************************************}

unit Controllers.StepsU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Controllers.BaseU;

type
  /// <summary>
  ///   Controller for step lifecycle actions tied to a single adventure:
  ///   logging a new step, soft-undoing a previous step, and redoing one.
  /// </summary>
  [MVCPath('/adventures/($AdvId)/steps')]
  TStepsController = class(TBaseController)
  strict private
    /// <summary>
    ///   Shared body for Undo and Redo. Verifies ownership of the step and
    ///   the adventure, flips steps.undone to AUndone, re-fetches the full
    ///   timeline (including undone rows so the UI can grey them), and
    ///   renders the timeline partial. Emits graph-changed so the graph
    ///   view stays in sync.
    /// </summary>
    procedure SetStepUndoneAndRespond(AAdvId, ASId: Int64; AUndone: Boolean);
  public
    /// <summary>
    ///   Logs a new step for the adventure. Performs ownership + optimistic
    ///   concurrency checks, computes the from_section via the adventure
    ///   state service, inserts the row, updates adventures.last_step_id,
    ///   re-renders the step form fragment, and triggers the step-logged +
    ///   graph-changed HTMX events.
    /// </summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure LogStep(AdvId: Int64;
      [MVCFromContentField('to_section', '')] AToRaw: string;
      [MVCFromContentField('note', '')] ANote: string;
      [MVCFromContentField('last_step_id', '')] ALastStepRaw: string);

    /// <summary>
    ///   Soft-undoes a step (sets undone=1) without removing the row. The
    ///   refreshed timeline fragment is returned so HTMX can swap the
    ///   #timeline-area in place; graph-changed is fired so the graph view
    ///   refreshes too.
    /// </summary>
    [MVCPath('/($SId)/undo')]
    [MVCHTTPMethod([httpPOST])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure Undo(AdvId, SId: Int64);

    /// <summary>
    ///   Reverses a previous Undo (sets undone=0). Same response shape as
    ///   Undo: refreshed timeline fragment + graph-changed trigger.
    /// </summary>
    [MVCPath('/($SId)/redo')]
    [MVCHTTPMethod([httpPOST])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure Redo(AdvId, SId: Int64);
  end;

implementation

uses
  System.SysUtils,
  AppConfigU,
  Models.AdventureU, Models.StepU,
  Repositories.AdventuresU,
  Repositories.StepsU,
  Services.AdventureStateU,
  Services.SpellU,
  Controllers.PlayViewU,
  Controllers.TimelineViewU;

const
  CMainConnection = 'FFMain';
  CTriggerLogged = '{"step-logged":{},"graph-changed":{}}';
  CTriggerUndone = '{"graph-changed":{},"stats-changed":{},' +
    '"inventory-changed":{},"spells-changed":{}}';

resourcestring
  SStepGone = 'Step not found.';

/// <summary>Section the player is at after folding all surviving steps.</summary>
function CurrentSection(AAdvId: Int64): Integer;
var
  LState: TAdventureStateService;
begin
  LState := TAdventureStateService.Create(CMainConnection);
  try
    Result := LState.GetCurrentSection(AAdvId);
  finally
    LState.Free;
  end;
end;

{ TStepsController }

procedure TStepsController.LogStep(AdvId: Int64;
  AToRaw, ANote, ALastStepRaw: string);
var
  LAdvRepo: TAdventuresRepo;
  LStepsRepo: TStepsRepo;
  LAdv: TAdventure;
  LToSection: Integer;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  // Optimistic concurrency: the form carries the last_step_id it was rendered
  // with. A mismatch means another tab was faster.
  if StrToInt64Def(Trim(ALastStepRaw), 0) <> LAdv.LastStepId then
  begin
    RenderError(HTTP_STATUS.Conflict, L10n('flash_concurrency'));
    Exit;
  end;

  LToSection := StrToIntDef(Trim(AToRaw), 0);
  if LToSection <= 0 then
  begin
    // Re-render the form with current data so the user can correct input.
    Context.Response.StatusCode := HTTP_STATUS.BadRequest;
    ViewData['current_section'] := IntToStr(CurrentSection(LAdv.Id));
    ViewData['adventure'] := BuildAdventureJson(LAdv);
    Render(RenderView('partials/_step_form'));
    Exit;
  end;

  LStepsRepo := TStepsRepo.Create(CMainConnection);
  LAdvRepo := TAdventuresRepo.Create(CMainConnection);
  try
    // The flags are set later by the events that belong to the step.
    LAdvRepo.UpdateLastStep(LAdv.Id, LStepsRepo.Insert(LAdv.Id,
      CurrentSection(LAdv.Id), LToSection, ANote, False, False, False));
    LAdv := LAdvRepo.GetById(LAdv.Id);
  finally
    LAdvRepo.Free;
    LStepsRepo.Free;
  end;

  ViewData['adventure']       := BuildAdventureJson(LAdv);
  ViewData['current_section'] := IntToStr(LToSection);
  SendTriggers(CTriggerLogged);
  Render(RenderView('partials/_step_form'));
end;

procedure TStepsController.Undo(AdvId, SId: Int64);
begin
  SetStepUndoneAndRespond(AdvId, SId, True);
end;

procedure TStepsController.Redo(AdvId, SId: Int64);
begin
  SetStepUndoneAndRespond(AdvId, SId, False);
end;

procedure TStepsController.SetStepUndoneAndRespond(AAdvId, ASId: Int64;
  AUndone: Boolean);
var
  LAdvRepo: TAdventuresRepo;
  LStepsRepo: TStepsRepo;
  LSpellSvc: TSpellService;
  LAdv: TAdventure;
  LSteps: TArray<TStep>;
  LFound: Boolean;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AAdvId, LAdv) then
    Exit;

  LStepsRepo := TStepsRepo.Create(CMainConnection);
  try
    try
      LFound := LStepsRepo.GetById(ASId).AdventureId = AAdvId;
    except
      on EStepNotFound do
        LFound := False;
    end;
    if not LFound then
    begin
      Context.Response.StatusCode := HTTP_STATUS.NotFound;
      Render(SStepGone);
      Exit;
    end;

    LStepsRepo.SetUndone(ASId, AUndone);

    // Revert any spell consumption attributed to this step when undoing.
    // Redo intentionally does NOT auto-re-consume: the user re-casts manually.
    if AUndone then
    begin
      LSpellSvc := TSpellService.Create(CMainConnection);
      try
        LSpellSvc.UndoForStep(ASId);
      finally
        LSpellSvc.Free;
      end;
    end;
    LSteps := LStepsRepo.ListByAdventure(AAdvId, True);
  finally
    LStepsRepo.Free;
  end;

  // Re-anchor the adventure to its latest surviving step. Without this, stat
  // and inventory changes made after an undo would attach to the undone step
  // and disappear. Reload so the step form carries the fresh last_step_id.
  LAdvRepo := TAdventuresRepo.Create(CMainConnection);
  try
    LAdvRepo.SyncLastStep(AAdvId);
    LAdv := LAdvRepo.GetById(AAdvId);
  finally
    LAdvRepo.Free;
  end;

  ViewData['adventure'] := BuildAdventureJson(LAdv);
  ViewData['steps'] := BuildTimelineJson(AAdvId, LSteps,
    ViewData['current_lang'].AsString, TAppConfig.DefaultLanguage, L10n);
  ViewData['current_section'] := IntToStr(CurrentSection(AAdvId));
  // Undo/redo re-render every visible step; no pagination here, so suppress
  // the load-more control. A subsequent logged step refreshes back to page 1.
  ViewData['has_more']    := False;
  ViewData['next_offset'] := '0';
  ViewData['page_limit']  := '20';
  // Render the step form as an out-of-band swap so its "from" field updates
  // live: undo/redo target #timeline-area, but the form lives outside it.
  ViewData['oob'] := True;

  SendTriggers(CTriggerUndone);
  Render(RenderView('partials/_timeline') + RenderView('partials/_step_form'));
end;

end.
