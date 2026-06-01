{*******************************************************************************
  Unit Name: Controllers.CombatU
  Purpose: HTTP controller for the touch-friendly combat ("Kampf") modal

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TCombatController, mounted under /adventures/:adv_id/combat.
    Mirrors the stat editor pattern:

      GET  /adventures/:id/combat/modal   - GetModal     (open the Kampf modal)
      POST /adventures/:id/combat/preview - PostPreview  (stateless countdown)
      POST /adventures/:id/combat         - PostCommit   (persist the fight)

    The modal tracks only the enemy's STAMINA. PostPreview is stateless: the
    client posts the enemy fields plus the current remaining STAMINA and a
    delta; we recompute remaining (clamped at 0) and re-render. PostCommit
    anchors a combat_records row to the current step (adventures.last_step_id),
    sets the step's flag_fight marker, and fires HX-Trigger close-modal +
    step-logged so the modal closes and the timeline refreshes with the chip.
    The outcome is derived: enemy_stamina_end <= 0 -> 'defeated', else 'fled'.

  Dependencies:
    - DMVCFramework
    - Controllers.BaseU
    - Repositories.AdventuresU, Repositories.StepsU, Repositories.BooksU,
      Repositories.CombatRecordsU
    - Services.LocalizedTitleU
*******************************************************************************}

unit Controllers.CombatU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Models.AdventureU,
  Controllers.BaseU;

type
  /// <summary>
  ///   Controller backing the in-place Kampf (combat) modal on the play view.
  ///   All three actions verify the adventure belongs to the current user and
  ///   return 404 on mismatch to avoid leaking adventure ids.
  /// </summary>
  [MVCPath('/adventures/($AdvId)/combat')]
  TCombatController = class(TBaseController)
  strict private
    /// <summary>
    ///   Loads the adventure and verifies it belongs to the current user.
    ///   On miss writes a 404 response and returns False; the caller must
    ///   Exit without touching the response further.
    /// </summary>
    function TryLoadOwnedAdventure(AAdvId: Int64;
      out AAdv: TAdventure): Boolean;

    /// <summary>
    ///   Populates the ViewData keys shared by GetModal, PostPreview, and
    ///   PostCommit: the two labelled stat headers, the preview/commit/roll
    ///   URLs, and last_step_id.
    /// </summary>
    procedure SeedCommonViewData(const AAdv: TAdventure);
  public
    /// <summary>
    ///   Returns the Kampf modal fragment seeded with empty fields. Renders
    ///   partials/_combat_modal.html.
    /// </summary>
    [MVCPath('/modal')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetModal(AdvId: Int64);

    /// <summary>
    ///   Stateless re-render of the modal with an updated remaining-stamina
    ///   value. Computes new_working = working + delta (or start on reset),
    ///   clamped at 0, and re-renders the same partial.
    /// </summary>
    [MVCPath('/preview')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostPreview(AdvId: Int64;
      [MVCFromContentField('enemy_name', '')] AEnemyName: string;
      [MVCFromContentField('enemy_skill', '')] AEnemySkill: string;
      [MVCFromContentField('enemy_stamina_start', '')] AStaminaStart: string;
      [MVCFromContentField('working', '')] AWorking: string;
      [MVCFromContentField('delta', '0')] ADelta: string;
      [MVCFromContentField('reset', '')] AReset: string);

    /// <summary>
    ///   Persists a combat_records row against the current step, sets the
    ///   step's flag_fight marker, and returns an empty body with HX-Trigger
    ///   close-modal + step-logged so the modal closes and the timeline chip
    ///   appears.
    /// </summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostCommit(AdvId: Int64;
      [MVCFromContentField('enemy_name', '')] AEnemyName: string;
      [MVCFromContentField('enemy_skill', '')] AEnemySkill: string;
      [MVCFromContentField('enemy_stamina_start', '')] AStaminaStart: string;
      [MVCFromContentField('working', '')] AWorking: string;
      [MVCFromContentField('last_step_id', '')] ALastStepRaw: string);
  end;

implementation

uses
  System.SysUtils, System.Generics.Collections,
  AppConfigU,
  Models.StatDefU,
  Repositories.AdventuresU,
  Repositories.StepsU,
  Repositories.BooksU,
  Repositories.CombatRecordsU,
  Services.LocalizedTitleU;

const
  CMainConnection = 'FFMain';
  CTriggerCloseAndStep = '{"close-modal":{},"step-logged":{}}';

resourcestring
  SAdventureGone = 'Adventure not found.';

{ --- unit-level helpers --- }

/// <summary>
///   Returns the localised display name of a stat (e.g. 'skill' ->
///   'Geschick' for de / 'Skill' for en) by walking the stat_defs and
///   stat_def_titles tables via the provided <c>ABooks</c> repo.
///   Falls back to <c>AStatName</c> when no translation is found.
/// </summary>
function ResolveStatName(ABooks: TBooksRepo; ABookId: Int64;
  const AStatName, ACurrentLang, ADefaultLang: string): string;
var
  LDefs: TArray<TStatDef>;
  LDef: TStatDef;
  LTitles: TArray<TStatDefTitle>;
  LTitle: TStatDefTitle;
  LDict: TDictionary<string, string>;
  LDefId: Int64;
begin
  Result := AStatName;
  LDefId := 0;
  LDefs := ABooks.GetStatDefs(ABookId);
  for LDef in LDefs do
    if SameText(LDef.Name, AStatName) then
    begin
      LDefId := LDef.Id;
      Break;
    end;
  if LDefId = 0 then
    Exit;
  LDict := TDictionary<string, string>.Create;
  try
    LTitles := ABooks.GetStatDefTitles(LDefId);
    for LTitle in LTitles do
      LDict.AddOrSetValue(LTitle.Lang, LTitle.DisplayName);
    Result := TLocalizedTitleService.Pick(LDict, ACurrentLang, ADefaultLang,
      AStatName);
  finally
    LDict.Free;
  end;
end;

{ TCombatController }

function TCombatController.TryLoadOwnedAdventure(AAdvId: Int64;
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

procedure TCombatController.SeedCommonViewData(const AAdv: TAdventure);
var
  LBooks: TBooksRepo;
  LCurrentLang: string;
begin
  LCurrentLang := ViewData['current_lang'].AsString;
  LBooks := TBooksRepo.Create(CMainConnection);
  try
    ViewData['enemy_skill_label'] :=
      Format(L10n('combat_enemy_stat_fmt'),
        [ResolveStatName(LBooks, AAdv.BookId, 'skill',
          LCurrentLang, TAppConfig.DefaultLanguage)]);
    ViewData['enemy_stamina_label'] :=
      Format(L10n('combat_enemy_stat_fmt'),
        [ResolveStatName(LBooks, AAdv.BookId, 'stamina',
          LCurrentLang, TAppConfig.DefaultLanguage)]);
  finally
    LBooks.Free;
  end;
  ViewData['preview_url'] := '/adventures/' + IntToStr(AAdv.Id) + '/combat/preview';
  ViewData['commit_url']  := '/adventures/' + IntToStr(AAdv.Id) + '/combat';
  ViewData['roll_url']    := '/adventures/' + IntToStr(AAdv.Id) + '/roll';
  ViewData['last_step_id'] := IntToStr(AAdv.LastStepId);
end;

procedure TCombatController.GetModal(AdvId: Int64);
var
  LAdv: TAdventure;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  SeedCommonViewData(LAdv);
  ViewData['enemy_name']          := '';
  ViewData['enemy_skill']         := '';
  ViewData['enemy_stamina_start'] := '';
  ViewData['working']             := '';
  ViewData['remaining_display']   := #$2014;  // em dash, nothing entered yet
  ViewData['defeated']            := False;

  Render(RenderView('partials/_combat_modal'));
end;

procedure TCombatController.PostPreview(AdvId: Int64;
  AEnemyName, AEnemySkill, AStaminaStart, AWorking, ADelta, AReset: string);
var
  LAdv: TAdventure;
  LStart, LCur, LNew: Integer;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  LStart := StrToIntDef(Trim(AStaminaStart), 0);
  if Trim(AReset) <> '' then
    LNew := LStart
  else
  begin
    if Trim(AWorking) = '' then
      LCur := LStart
    else
      LCur := StrToIntDef(Trim(AWorking), 0);
    LNew := LCur + StrToIntDef(Trim(ADelta), 0);
  end;
  if LNew < 0 then LNew := 0;

  SeedCommonViewData(LAdv);
  ViewData['enemy_name']          := Trim(AEnemyName);
  ViewData['enemy_skill']         := Trim(AEnemySkill);
  ViewData['enemy_stamina_start'] := Trim(AStaminaStart);
  ViewData['working']             := IntToStr(LNew);
  ViewData['remaining_display']   := IntToStr(LNew);
  ViewData['defeated']            := (LStart > 0) and (LNew = 0);

  Render(RenderView('partials/_combat_modal'));
end;

procedure TCombatController.PostCommit(AdvId: Int64;
  AEnemyName, AEnemySkill, AStaminaStart, AWorking, ALastStepRaw: string);
var
  LAdv: TAdventure;
  LClientLastStep: Int64;
  LStart, LEnd, LSkill: Integer;
  LOutcome: string;
  LCombatRepo: TCombatRecordsRepo;
  LStepsRepo: TStepsRepo;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  LClientLastStep := StrToInt64Def(Trim(ALastStepRaw), 0);

  // Optimistic concurrency: another tab logged a step between render and
  // submit. Reject with the same Bulma fragment shape as the stat editor.
  if LClientLastStep <> LAdv.LastStepId then
  begin
    Context.Response.StatusCode := HTTP_STATUS.Conflict;
    Render(Format('<div class="notification is-danger">%s</div>',
      [L10n('flash_concurrency')]));
    Exit;
  end;

  // No step -> no anchor for the combat record. Refuse orphan rows.
  if LAdv.LastStepId = 0 then
  begin
    Context.Response.StatusCode := HTTP_STATUS.BadRequest;
    Render(Format('<div class="notification is-danger">%s</div>',
      [L10n('flash_no_current_step')]));
    Exit;
  end;

  LStart := StrToIntDef(Trim(AStaminaStart), 0);
  LSkill := StrToIntDef(Trim(AEnemySkill), 0);
  if Trim(AWorking) = '' then
    LEnd := LStart
  else
    LEnd := StrToIntDef(Trim(AWorking), 0);
  if LEnd < 0 then LEnd := 0;
  if (LStart > 0) and (LEnd <= 0) then
    LOutcome := 'defeated'
  else
    LOutcome := 'fled';

  LCombatRepo := TCombatRecordsRepo.Create(CMainConnection);
  try
    LCombatRepo.Insert(LAdv.Id, LAdv.LastStepId, Trim(AEnemyName),
      LSkill, LStart, LEnd, LOutcome);
  finally
    LCombatRepo.Free;
  end;

  LStepsRepo := TStepsRepo.Create(CMainConnection);
  try
    LStepsRepo.SetFlagFight(LAdv.LastStepId, True);
  finally
    LStepsRepo.Free;
  end;

  Context.Response.SetCustomHeader('HX-Trigger', CTriggerCloseAndStep);
  Render('');
end;

end.
