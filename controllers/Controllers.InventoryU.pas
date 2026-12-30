{*******************************************************************************
  Unit Name: Controllers.InventoryU
  Purpose: HTTP controller for the inventory panel and item dialogs

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Mounted under /adventures/:adv_id/inventory:

      GET  /                       - current panel (after undo/redo)
      POST /                       - gain, lose or set a quantity
      POST /preview                - quantity sub-fragment, never writes
      GET  /items/:id/modal        - item details
      POST /items/:id/details      - name, description, category, charges
      POST /items/:id/use          - consume a charge and apply the effect
      POST /events/:id/revert      - take back the latest item event
      GET  /add/modal              - add dialog with the book's templates

    Every change is stored as an event on the current step. Responses carry
    the refreshed panel plus client events for timeline, stats and the undo
    offer.
*******************************************************************************}

unit Controllers.InventoryU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  JsonDataObjects,
  Models.AdventureU, Models.ItemTemplateU,
  Controllers.BaseU;

type
  /// <summary>Controller backing the inventory panel and item dialogs.</summary>
  [MVCPath('/adventures/($AdvId)/inventory')]
  TInventoryController = class(TBaseController)
  strict private
    /// <summary>Renders the inventory panel fragment.</summary>
    procedure RenderInventoryPanel(const AAdv: TAdventure);
    /// <summary>
    ///   Rejects writes from a stale page (409) or without a step (400).
    /// </summary>
    function CheckStep(const AAdv: TAdventure;
      const ALastStepRaw: string): Boolean;
    /// <summary>Reads category, charges and effect from the form.</summary>
    function MetaFromForm: TItemMeta;
    /// <summary>
    ///   Resolves the item of a PostEvent request: by id, by book template or
    ///   by name (created on demand). Returns 0 after sending an error.
    /// </summary>
    function ResolveItem(const AAdv: TAdventure; AItemId: Int64;
      const AItemName: string; out AName: string): Int64;
    /// <summary>Adds the "undo" offer for an event to the client events.</summary>
    procedure OfferUndo(ATriggers: TJsonObject; AAdvId, AEventId: Int64;
      const AText: string);
  public
    /// <summary>Returns the current inventory panel.</summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetPanel(AdvId: Int64);

    /// <summary>
    ///   Stores a 'gain', 'lose' or 'modify' event on the current step and
    ///   returns the refreshed panel.
    /// </summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostEvent(AdvId: Int64;
      [MVCFromContentField('kind', 'gain')] AKind: string;
      [MVCFromContentField('item_id', '0')] AItemIdRaw: string;
      [MVCFromContentField('item_name', '')] AItemName: string;
      [MVCFromContentField('quantity', '1')] AQuantityRaw: string;
      [MVCFromContentField('description', '')] ADescription: string;
      [MVCFromContentField('last_step_id', '')] ALastStepRaw: string);

    /// <summary>
    ///   Stateless re-render of the quantity sub-fragment with an updated
    ///   working quantity and delta display. Never writes.
    /// </summary>
    [MVCPath('/preview')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostPreview(AdvId: Int64;
      [MVCFromContentField('item_id', '0')] AItemIdRaw: string;
      [MVCFromContentField('original', '')] AOriginalRaw: string;
      [MVCFromContentField('working', '')] AWorkingRaw: string;
      [MVCFromContentField('delta', '0')] ADeltaRaw: string);

    /// <summary>Renders the item details dialog.</summary>
    [MVCPath('/items/($ItemId)/modal')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetItemModal(AdvId, ItemId: Int64);

    /// <summary>Saves an item's metadata; not a timeline event.</summary>
    [MVCPath('/items/($ItemId)/details')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostDetails(AdvId, ItemId: Int64;
      [MVCFromContentField('name', '')] AName: string;
      [MVCFromContentField('description', '')] ADescription: string);

    /// <summary>Consumes one charge and applies the item's effect.</summary>
    [MVCPath('/items/($ItemId)/use')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostUse(AdvId, ItemId: Int64;
      [MVCFromContentField('last_step_id', '')] ALastStepRaw: string);

    /// <summary>Takes back the latest event of an item.</summary>
    [MVCPath('/events/($EventId)/revert')]
    [MVCHTTPMethod([httpPOST])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure PostRevert(AdvId, EventId: Int64);

    /// <summary>Renders the add-item dialog.</summary>
    [MVCPath('/add/modal')]
    [MVCHTTPMethod([httpGET])]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure GetAddModal(AdvId: Int64);
  end;

implementation

uses
  System.SysUtils, System.Generics.Collections,
  AppConfigU,
  Repositories.StepsU,
  Repositories.InventoryEventsU,
  Repositories.InventoryItemsU,
  Repositories.ItemTemplatesU,
  Services.AdventureStateU,
  Services.InventoryActionsU,
  Controllers.PlayViewU;

const
  CMainConnection = 'FFMain';
  CKindGain   = 'gain';
  CKindLose   = 'lose';
  CKindModify = 'modify';
  // From this number of items on the panel shows a search field.
  CSearchThreshold = 10;

resourcestring
  SItemGone      = 'Item not found.';
  SInvalidKind   = 'Invalid inventory event kind.';
  SInvalidQty    = 'Quantity must be a non-negative integer.';
  SItemNameReq   = 'Item name is required.';

/// <summary>
///   Formats a signed integer delta as "+N", "-N", or "±0" for display in
///   the modal's "Δ ..." hint line. Mirrors the stats controller helper.
/// </summary>
function FormatDelta(ADelta: Integer): string;
begin
  if ADelta = 0 then
    Result := #$00B1 + '0'   // ±0
  else if ADelta > 0 then
    Result := '+' + IntToStr(ADelta)
  else
    Result := IntToStr(ADelta);
end;

/// <summary>Units of an item left in the current inventory.</summary>
function CurrentQuantity(AAdvId, AItemId: Int64): Integer;
var
  LState: TAdventureStateService;
  LItems: TList<TInventoryItem>;
  LItem: TInventoryItem;
begin
  Result := 0;
  LState := TAdventureStateService.Create(CMainConnection);
  try
    LItems := LState.GetCurrentInventory(AAdvId);
    try
      for LItem in LItems do
        if LItem.Id = AItemId then
          Result := LItem.Quantity;
    finally
      LItems.Free;
    end;
  finally
    LState.Free;
  end;
end;

/// <summary>Base URL of the inventory endpoints.</summary>
function InventoryUrl(AAdvId: Int64): string;
begin
  Result := '/adventures/' + IntToStr(AAdvId) + '/inventory';
end;

{ TInventoryController }

procedure TInventoryController.RenderInventoryPanel(const AAdv: TAdventure);
var
  LCount: Integer;
begin
  ViewData['adventure'] := BuildAdventureJson(AAdv);
  ViewData['inventory'] := BuildInventoryJson(AAdv.Id, L10n, LCount);
  ViewData['inventory_search'] := LCount >= CSearchThreshold;
  ViewData['inventory_empty'] := LCount = 0;
  Render(RenderView('partials/_inventory_panel'));
end;

function TInventoryController.CheckStep(const AAdv: TAdventure;
  const ALastStepRaw: string): Boolean;
begin
  Result := False;
  if StrToInt64Def(Trim(ALastStepRaw), 0) <> AAdv.LastStepId then
    RenderError(HTTP_STATUS.Conflict, L10n('flash_concurrency'))
  else if AAdv.LastStepId = 0 then
    RenderError(HTTP_STATUS.BadRequest, L10n('flash_no_current_step'))
  else
    Result := True;
end;

function TInventoryController.MetaFromForm: TItemMeta;
begin
  Result := TItemMeta.Make(
    Context.Request.ContentParam('category'),
    StrToIntDef(Trim(Context.Request.ContentParam('charges')), 0),
    Context.Request.ContentParam('effect_stat'),
    StrToIntDef(Trim(Context.Request.ContentParam('effect_bonus')), 0));
end;

procedure TInventoryController.OfferUndo(ATriggers: TJsonObject;
  AAdvId, AEventId: Int64; const AText: string);
var
  LOffer: TJsonObject;
begin
  LOffer := ATriggers.O['offer-undo'];
  LOffer.S['url']  := InventoryUrl(AAdvId) + '/events/' + IntToStr(AEventId) +
    '/revert';
  LOffer.S['text'] := AText;
  LOffer.S['label'] := L10n('btn_undo');
end;

function TInventoryController.ResolveItem(const AAdv: TAdventure;
  AItemId: Int64; const AItemName: string; out AName: string): Int64;
var
  LItems: TInventoryItemsRepo;
  LTemplates: TItemTemplatesRepo;
  LTemplate: TItemTemplate;
  LTemplateId: Int64;
begin
  Result := 0;
  LTemplateId := StrToInt64Def(Context.Request.ContentParam('template_id'), 0);
  LItems := TInventoryItemsRepo.Create(CMainConnection);
  LTemplates := TItemTemplatesRepo.Create(CMainConnection);
  try
    if AItemId > 0 then
    try
      AName := LItems.GetById(AAdv.Id, AItemId).Name;
      Result := AItemId;
    except
      on EInventoryItemNotFound do
        RenderError(HTTP_STATUS.NotFound, SItemGone);
    end
    else if LTemplateId > 0 then
    begin
      if LTemplates.TryGet(AAdv.BookId, LTemplateId,
        ViewData['current_lang'].AsString, LTemplate) then
      begin
        AName := LTemplate.DisplayName;
        Result := LItems.FindOrCreateWithMeta(AAdv.Id, AName, LTemplate.Meta);
      end
      else
        RenderError(HTTP_STATUS.NotFound, SItemGone);
    end
    else
    begin
      AName := Trim(AItemName);
      if AName = '' then
        RenderError(HTTP_STATUS.BadRequest, SItemNameReq)
      else
        Result := LItems.FindOrCreateWithMeta(AAdv.Id, AName, MetaFromForm);
    end;
  finally
    LTemplates.Free;
    LItems.Free;
  end;
end;

procedure TInventoryController.GetPanel(AdvId: Int64);
var
  LAdv: TAdventure;
begin
  RequireLogin;
  if TryLoadOwnedAdventure(AdvId, LAdv) then
    RenderInventoryPanel(LAdv);
end;

procedure TInventoryController.PostEvent(AdvId: Int64;
  AKind, AItemIdRaw, AItemName, AQuantityRaw, ADescription,
  ALastStepRaw: string);
var
  LAdv: TAdventure;
  LQuantity: Integer;
  LItemId, LEventId: Int64;
  LName: string;
  LEvents: TInventoryEventsRepo;
  LItems: TInventoryItemsRepo;
  LSteps: TStepsRepo;
  LTriggers: TJsonObject;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  AKind := LowerCase(Trim(AKind));
  if (AKind <> CKindGain) and (AKind <> CKindLose) and (AKind <> CKindModify) then
  begin
    RenderError(HTTP_STATUS.BadRequest, SInvalidKind);
    Exit;
  end;
  // 0 is only useful for 'modify' (remove the item).
  if not TryStrToInt(Trim(AQuantityRaw), LQuantity) or (LQuantity < 0) then
  begin
    RenderError(HTTP_STATUS.BadRequest, SInvalidQty);
    Exit;
  end;
  if not CheckStep(LAdv, ALastStepRaw) then
    Exit;
  LItemId := ResolveItem(LAdv, StrToInt64Def(Trim(AItemIdRaw), 0), AItemName,
    LName);
  if LItemId = 0 then
    Exit;

  LEvents := TInventoryEventsRepo.Create(CMainConnection);
  LItems := TInventoryItemsRepo.Create(CMainConnection);
  LSteps := TStepsRepo.Create(CMainConnection);
  try
    if Trim(ADescription) <> '' then
      LItems.SetDescription(LAdv.Id, LItemId, Trim(ADescription));
    LEventId := LEvents.Insert(LAdv.LastStepId, LItemId, AKind, LName,
      LQuantity, '');
    LSteps.SetFlagItem(LAdv.LastStepId, True);
  finally
    LSteps.Free;
    LItems.Free;
    LEvents.Free;
  end;

  LTriggers := TJsonObject.Create;
  try
    LTriggers.O['timeline-changed'].Clear;
    if Context.Request.ContentParam('keep_open') <> '' then
      LTriggers.O['item-added'].S['text'] := Format('+ %d ', [LQuantity]) + LName
    else
      LTriggers.O['close-modal'].Clear;
    if (AKind <> CKindGain) and (CurrentQuantity(LAdv.Id, LItemId) = 0) then
      OfferUndo(LTriggers, LAdv.Id, LEventId,
        StringReplace(L10n('inv_removed_fmt'), '%s', LName, []));
    SendTriggers(LTriggers.ToJSON);
  finally
    LTriggers.Free;
  end;
  RenderInventoryPanel(LAdv);
end;

procedure TInventoryController.PostUse(AdvId, ItemId: Int64;
  ALastStepRaw: string);
var
  LAdv: TAdventure;
  LSvc: TInventoryActionService;
  LResult: TItemUseResult;
  LTriggers: TJsonObject;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv)
    or not CheckStep(LAdv, ALastStepRaw) then
    Exit;

  LSvc := TInventoryActionService.Create(CMainConnection);
  try
    try
      LResult := LSvc.UseItem(LAdv.Id, ItemId);
    except
      on EInventoryActionError do
      begin
        RenderError(HTTP_STATUS.Conflict, L10n('inv_no_charges'));
        Exit;
      end;
    end;
  finally
    LSvc.Free;
  end;

  LTriggers := TJsonObject.Create;
  try
    LTriggers.O['timeline-changed'].Clear;
    if LResult.StatChanged then
      LTriggers.O['stats-changed'].Clear;
    OfferUndo(LTriggers, LAdv.Id, LResult.EventId,
      StringReplace(L10n('chip_used'), '%s', LResult.ItemName, []));
    SendTriggers(LTriggers.ToJSON);
  finally
    LTriggers.Free;
  end;
  RenderInventoryPanel(LAdv);
end;

procedure TInventoryController.PostRevert(AdvId, EventId: Int64);
var
  LAdv: TAdventure;
  LSvc: TInventoryActionService;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;
  LSvc := TInventoryActionService.Create(CMainConnection);
  try
    try
      LSvc.RevertEvent(LAdv.Id, EventId);
    except
      on EInventoryActionError do
      begin
        RenderError(HTTP_STATUS.Conflict, L10n('inv_not_revertible'));
        Exit;
      end;
    end;
  finally
    LSvc.Free;
  end;
  SendTriggers('{"timeline-changed":{},"stats-changed":{}}');
  RenderInventoryPanel(LAdv);
end;

procedure TInventoryController.PostPreview(AdvId: Int64;
  AItemIdRaw, AOriginalRaw, AWorkingRaw, ADeltaRaw: string);
var
  LAdv: TAdventure;
  LOriginal, LWorking: Integer;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  LOriginal := StrToIntDef(Trim(AOriginalRaw), 0);
  LWorking := StrToIntDef(Trim(AWorkingRaw), 0) +
    StrToIntDef(Trim(ADeltaRaw), 0);
  if LWorking < 0 then
    LWorking := 0;

  ViewData['item_id']       := IntToStr(StrToInt64Def(Trim(AItemIdRaw), 0));
  ViewData['working']       := IntToStr(LWorking);
  ViewData['original']      := IntToStr(LOriginal);
  ViewData['delta_display'] := FormatDelta(LWorking - LOriginal);
  ViewData['commit_url']    := InventoryUrl(LAdv.Id);
  ViewData['preview_url']   := InventoryUrl(LAdv.Id) + '/preview';
  ViewData['last_step_id']  := IntToStr(LAdv.LastStepId);
  Render(RenderView('partials/_item_qty'));
end;

procedure TInventoryController.GetItemModal(AdvId, ItemId: Int64);
var
  LAdv: TAdventure;
  LItems: TInventoryItemsRepo;
  LRow: TInventoryItemRow;
  LQuantity: string;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;

  LItems := TInventoryItemsRepo.Create(CMainConnection);
  try
    try
      LRow := LItems.GetById(LAdv.Id, ItemId);
    except
      on EInventoryItemNotFound do
      begin
        RenderError(HTTP_STATUS.NotFound, SItemGone);
        Exit;
      end;
    end;
  finally
    LItems.Free;
  end;

  LQuantity := IntToStr(CurrentQuantity(LAdv.Id, ItemId));
  ViewData['item_id']       := IntToStr(ItemId);
  ViewData['item_name']     := LRow.Name;
  ViewData['description']   := LRow.Description;
  ViewData['categories']    := BuildCategoryOptions(LRow.Meta.Category, L10n);
  ViewData['charges']       := IntToStr(LRow.Meta.Charges);
  ViewData['effects']       := BuildEffectOptions(LAdv.BookId,
    LRow.Meta.EffectStat, ViewData['current_lang'].AsString,
    TAppConfig.DefaultLanguage);
  ViewData['effect_bonus']  := IntToStr(LRow.Meta.EffectBonus);
  ViewData['working']       := LQuantity;
  ViewData['original']      := LQuantity;
  ViewData['delta_display'] := FormatDelta(0);
  ViewData['preview_url']   := InventoryUrl(LAdv.Id) + '/preview';
  ViewData['commit_url']    := InventoryUrl(LAdv.Id);
  ViewData['details_url']   := InventoryUrl(LAdv.Id) + '/items/' +
    IntToStr(ItemId) + '/details';
  ViewData['last_step_id']  := IntToStr(LAdv.LastStepId);
  Render(RenderView('partials/_item_modal'));
end;

procedure TInventoryController.GetAddModal(AdvId: Int64);
var
  LAdv: TAdventure;
  LTemplates: TJsonArray;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;
  LTemplates := BuildTemplateGroups(LAdv.BookId, False,
    ViewData['current_lang'].AsString, L10n);
  ViewData['templates']     := LTemplates;
  ViewData['has_templates'] := LTemplates.Count > 0;
  ViewData['categories']    := BuildCategoryOptions(CATEGORY_OTHER, L10n);
  ViewData['charges']       := '0';
  ViewData['effects']       := BuildEffectOptions(LAdv.BookId, '',
    ViewData['current_lang'].AsString, TAppConfig.DefaultLanguage);
  ViewData['effect_bonus']  := '0';
  ViewData['commit_url']    := InventoryUrl(LAdv.Id);
  ViewData['last_step_id']  := IntToStr(LAdv.LastStepId);
  Render(RenderView('partials/_add_item_modal'));
end;

procedure TInventoryController.PostDetails(AdvId, ItemId: Int64;
  AName, ADescription: string);
var
  LAdv: TAdventure;
  LItems: TInventoryItemsRepo;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;
  AName := Trim(AName);
  if AName = '' then
  begin
    RenderError(HTTP_STATUS.BadRequest, SItemNameReq);
    Exit;
  end;
  LItems := TInventoryItemsRepo.Create(CMainConnection);
  try
    try
      LItems.GetById(LAdv.Id, ItemId);
      LItems.Rename(LAdv.Id, ItemId, AName);
      LItems.SetDescription(LAdv.Id, ItemId, Trim(ADescription));
      LItems.SetMeta(LAdv.Id, ItemId, MetaFromForm);
    except
      on EInventoryItemNotFound do
      begin
        RenderError(HTTP_STATUS.NotFound, SItemGone);
        Exit;
      end;
      on EItemNameTaken do
      begin
        RenderError(HTTP_STATUS.Conflict, L10n('err_item_name_taken'));
        Exit;
      end;
    end;
  finally
    LItems.Free;
  end;
  SendTriggers('{"close-modal":{},"timeline-changed":{}}');
  RenderInventoryPanel(LAdv);
end;

end.
