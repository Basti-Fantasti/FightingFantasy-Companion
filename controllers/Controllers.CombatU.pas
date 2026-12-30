{*******************************************************************************
  Unit Name: Controllers.CombatU
  Purpose: HTTP controller for the touch-friendly combat ("Kampf") modal

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TCombatController, mounted under /adventures/:adv_id/combat:

      GET  /adventures/:id/combat/modal - GetModal   (open the Kampf modal)
      POST /adventures/:id/combat       - PostCommit (persist the fight)

    The modal shows the player's own values next to the enemy's. Hits are
    counted in the browser (static/js/app.js, "Combat counters") and reach the
    server as differences when the fight is confirmed. PostCommit stores
    everything on the current step and fires HX-Trigger close-modal +
    step-logged + stats-changed, so the modal closes and the timeline and the
    character sheet refresh.

  Dependencies:
    - DMVCFramework
    - Controllers.BaseU
    - Services.AdventureStateU, Services.CombatU
*******************************************************************************}

unit Controllers.CombatU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Controllers.BaseU;

type
  /// <summary>
  ///   Controller backing the in-place Kampf (combat) modal on the play view.
  ///   Both actions verify the adventure belongs to the current user and
  ///   return 404 on mismatch to avoid leaking adventure ids.
  /// </summary>
  [MVCPath('/adventures/($AdvId)/combat')]
  TCombatController = class(TBaseController)
  public
    /// <summary>
    ///   Returns the Kampf modal fragment with the player's current values and
    ///   empty enemy fields. Renders partials/_combat_modal.html.
    /// </summary>
    [MVCPath('/modal')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetModal(AdvId: Int64);

    /// <summary>
    ///   Stores the fight and the player's losses on the current step. Returns
    ///   an empty body; the HX-Trigger header closes the modal.
    /// </summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostCommit(AdvId: Int64;
      [MVCFromContentField('enemy_name', '')] AEnemyName: string;
      [MVCFromContentField('enemy_skill', '')] AEnemySkill: string;
      [MVCFromContentField('enemy_stamina_start', '')] AStaminaStart: string;
      [MVCFromContentField('enemy_delta', '')] AEnemyDelta: string;
      [MVCFromContentField('own_stamina', '')] AOwnStamina: string;
      [MVCFromContentField('own_luck', '')] AOwnLuck: string;
      [MVCFromContentField('last_step_id', '')] ALastStepRaw: string);
  end;

implementation

uses
  System.SysUtils, System.Math, System.Generics.Collections,
  JsonDataObjects,
  AppConfigU,
  Models.AdventureU,
  Services.AdventureStateU,
  Services.CombatU;

const
  CMainConnection = 'FFMain';
  CTriggerRecorded =
    '{"close-modal":{},"step-logged":{},"stats-changed":{}}';

/// <summary>Reads a signed counter value; empty or invalid text counts as 0.</summary>
function ParseCount(const AText: string): Integer;
begin
  Result := StrToIntDef(Trim(AText), 0);
end;

{ TCombatController }

procedure TCombatController.GetModal(AdvId: Int64);
var
  LAdv: TAdventure;
  LState: TAdventureStateService;
  LStats: TList<TStatSnapshot>;
  LStat: TStatSnapshot;
  LOwn, LObj: TJsonObject;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  // Enemy labels use the book's stat names; custom books may lack a stat.
  ViewData['skill_label'] := 'skill';
  ViewData['stamina_label'] := 'stamina';
  LOwn := TJsonObject.Create;
  ViewData['own'] := LOwn;
  LOwn.B['has_skill'] := False;
  LOwn.B['has_stamina'] := False;
  LOwn.B['has_luck'] := False;
  LState := TAdventureStateService.Create(CMainConnection);
  try
    LStats := LState.GetStatsHistory(LAdv.Id,
      ViewData['current_lang'].AsString, TAppConfig.DefaultLanguage);
    try
      for LStat in LStats do
      begin
        if not SameText(LStat.Kind, 'integer') then
          Continue;
        if SameText(LStat.Name, 'skill') or SameText(LStat.Name, 'stamina') then
          ViewData[LowerCase(LStat.Name) + '_label'] := LStat.DisplayName;
        LOwn.B['has_' + LowerCase(LStat.Name)] := True;
        LObj := LOwn.O[LowerCase(LStat.Name)];
        LObj.S['label'] := LStat.DisplayName;
        LObj.S['value'] := IntToStr(StrToIntDef(LStat.Value, 0));
      end;
    finally
      LStats.Free;
    end;
  finally
    LState.Free;
  end;

  ViewData['commit_url'] := '/adventures/' + IntToStr(LAdv.Id) + '/combat';
  ViewData['roll_url'] := '/adventures/' + IntToStr(LAdv.Id) + '/roll';
  ViewData['last_step_id'] := IntToStr(LAdv.LastStepId);
  Render(RenderView('partials/_combat_modal'));
end;

procedure TCombatController.PostCommit(AdvId: Int64;
  AEnemyName, AEnemySkill, AStaminaStart, AEnemyDelta, AOwnStamina, AOwnLuck,
  ALastStepRaw: string);
var
  LAdv: TAdventure;
  LFight: TFight;
  LSvc: TCombatService;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  // Optimistic concurrency: another tab logged a step between render and
  // submit. Reject with the same Bulma fragment shape as the stat editor.
  if StrToInt64Def(Trim(ALastStepRaw), 0) <> LAdv.LastStepId then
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

  LFight.EnemyName := Trim(AEnemyName);
  LFight.EnemySkill := ParseCount(AEnemySkill);
  LFight.EnemyStaminaStart := ParseCount(AStaminaStart);
  LFight.EnemyStaminaEnd :=
    Max(0, LFight.EnemyStaminaStart + ParseCount(AEnemyDelta));
  LFight.Reason := Format(L10n('combat_reason_fmt'), [LFight.EnemyName]);

  LSvc := TCombatService.Create(CMainConnection);
  try
    LSvc.RecordFight(LAdv.Id, LFight,
      [TStatDelta.Make('stamina', ParseCount(AOwnStamina)),
       TStatDelta.Make('luck', ParseCount(AOwnLuck))]);
  finally
    LSvc.Free;
  end;

  Context.Response.SetCustomHeader('HX-Trigger', CTriggerRecorded);
  Render('');
end;

end.
