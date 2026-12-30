{*******************************************************************************
  Unit Name: Controllers.SpellsU
  Purpose: HTTP controller for the spells panel and cast endpoint

  Author: Bastian Teufel
  Created: 2026-05-28

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TSpellsController, mounted under /adventures/:id/spells. Hosts the
    POST /cast endpoint that consumes the oldest available copy of the chosen
    spell against the adventure's current step, then re-renders the spells
    panel partial as an HTMX outerHTML swap. Ownership of the adventure is
    verified before any state change; foreign ids respond 404.

  Dependencies:
    - DMVCFramework (MVCFramework, MVCFramework.Commons)
    - Controllers.BaseU (TBaseController, RequireLogin, CurrentUserId)
    - Services.SpellU (TSpellService)
    - Services.AdventureStateU (TAdventureStateService)
    - Repositories.AdventuresU (TAdventuresRepo)
    - Models.AdventureU, Models.AdventureSpellU
*******************************************************************************}

unit Controllers.SpellsU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Controllers.BaseU;

type
  /// <summary>
  ///   Controller backing the spells panel. POST /adventures/:id/spells/cast
  ///   consumes one copy of the named spell_def and returns the refreshed
  ///   _spells_panel.html fragment.
  /// </summary>
  [MVCPath('')]
  TSpellsController = class(TBaseController)
  strict private
    /// <summary>Renders the spells panel for the adventure.</summary>
    procedure RenderSpellsPanel(AAdvId: Int64);
  public
    /// <summary>Returns the current spells panel; used after undo.</summary>
    [MVCPath('/adventures/($Id)/spells')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetPanel(Id: Int64);

    /// <summary>
    ///   Consumes the oldest unconsumed instance of the spell definition
    ///   identified by spell_def_id for the given adventure. On success
    ///   responds with the refreshed spells panel; on validation failure
    ///   responds with a Bulma error notification fragment.
    /// </summary>
    [MVCPath('/adventures/($Id)/spells/cast')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostCast(Id: Int64;
      [MVCFromContentField('spell_def_id', '0')] ASpellDefId: Int64);
  end;

implementation

uses
  System.SysUtils,
  JsonDataObjects,
  Services.SpellU,
  Models.AdventureU,
  Controllers.PlayViewU;

const
  CMainConnection = 'FFMain';

{ TSpellsController }

procedure TSpellsController.RenderSpellsPanel(AAdvId: Int64);
var
  LAvailable, LConsumed: TJsonArray;
begin
  BuildSpellsJson(AAdvId, ViewData['current_lang'].AsString, LAvailable,
    LConsumed);
  ViewData['adventure_id']          := IntToStr(AAdvId);
  ViewData['spells_available']      := LAvailable;
  ViewData['spells_consumed']       := LConsumed;
  ViewData['spells_available_none'] := LAvailable.Count = 0;
  ViewData['spells_consumed_any']   := LConsumed.Count > 0;
  Render(RenderView('partials/_spells_panel'));
end;

procedure TSpellsController.GetPanel(Id: Int64);
var
  LAdv: TAdventure;
begin
  RequireLogin;
  if TryLoadOwnedAdventure(Id, LAdv) then
    RenderSpellsPanel(LAdv.Id);
end;

procedure TSpellsController.PostCast(Id: Int64; ASpellDefId: Int64);
var
  LSvc: TSpellService;
  LAdv: TAdventure;
  LConsumedId: Int64;
  LErr: string;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(Id, LAdv) then
    Exit;

  // Service-layer cast: verifies the adventure has advanced past setup and
  // consumes the oldest available instance of the spell_def.
  LSvc := TSpellService.Create(CMainConnection);
  try
    if not LSvc.Cast(Id, ASpellDefId, LConsumedId, LErr) then
    begin
      RenderError(HTTP_STATUS.BadRequest, LErr);
      Exit;
    end;
  finally
    LSvc.Free;
  end;
  SendTriggers('{"timeline-changed":{}}');
  RenderSpellsPanel(Id);
end;

end.
