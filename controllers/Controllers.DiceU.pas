{*******************************************************************************
  Unit Name: Controllers.DiceU
  Purpose: HTTP controller backing the dice roller panel

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TDiceController, mounted under /adventures/:adv_id/roll. Accepts a
    single POST that rolls the requested dice expression ('2d6' or '1d6') and
    re-renders the dice panel fragment with the latest result and a short
    history of recent rolls. Each roll persists a row in dice_rolls; rolls
    made before any step is logged are attached with step_id NULL.

    Ownership is verified before any read/write. Foreign adventure ids return
    404 to avoid leaking existence. Unsupported expressions are rejected with
    400 and a small Bulma error fragment so HTMX can swap it into the panel.

  Dependencies:
    - DMVCFramework (MVCFramework, MVCFramework.Commons)
    - Controllers.BaseU
    - Repositories.AdventuresU, Repositories.DiceRollsU
*******************************************************************************}

unit Controllers.DiceU;

interface

uses
  MVCFramework, MVCFramework.Commons,
  Controllers.BaseU;

type
  /// <summary>
  ///   Controller exposing the single POST endpoint that rolls dice for an
  ///   adventure and returns the refreshed dice panel fragment.
  /// </summary>
  [MVCPath('/adventures/($AdvId)/roll')]
  TDiceController = class(TBaseController)
  public
    /// <summary>
    ///   Rolls one of the book's dice, persists the result against the
    ///   adventure (attached to the current step if any), and returns the
    ///   refreshed _dice_panel.html fragment. The combat dialog (compact=1)
    ///   may always roll 1d6 and 2d6 because the combat rules need them.
    /// </summary>
    [MVCPath('')]
    [MVCHTTPMethod([httpPOST])]
    [MVCConsumes(TMVCMediaType.APPLICATION_FORM_URLENCODED)]
    [MVCProduces(TMVCMediaType.TEXT_HTML)]
    procedure Roll(AdvId: Int64;
      [MVCFromContentField('expression', '2d6')] AExpression: string;
      [MVCFromContentField('compact', '')] ACompact: string);
  end;

implementation

uses
  System.SysUtils, System.Math,
  JsonDataObjects,
  Models.AdventureU, Models.DiceRollU,
  Repositories.BooksU, Repositories.DiceRollsU,
  Services.DiceU,
  Controllers.PlayViewU;

const
  CMainConnection = 'FFMain';
  CHistoryLimit = 3;

resourcestring
  SInvalidExpr = 'Unsupported dice expression.';

/// <summary>Looks for an expression in the dice of a book.</summary>
function FindDice(ABookId: Int64; ACombat: Boolean; const AExpression: string;
  out ASpec: TDiceSpec): Boolean;
var
  LBooks: TBooksRepo;
  LDice: string;
  LAllowed: TDiceSpec;
begin
  LDice := '';
  if not ACombat then
  begin
    LBooks := TBooksRepo.Create(CMainConnection);
    try
      LDice := LBooks.GetDice(ABookId);
    finally
      LBooks.Free;
    end;
  end;
  Result := False;
  if TDiceSpec.TryParse(AExpression, ASpec) then
    for LAllowed in TDiceSpec.ForBook(LDice) do
      if LAllowed.Expression = ASpec.Expression then
        Exit(True);
end;

{ TDiceController }

procedure TDiceController.Roll(AdvId: Int64; AExpression: string;
  ACompact: string);
var
  LDiceRepo: TDiceRollsRepo;
  LAdv: TAdventure;
  LSpec: TDiceSpec;
  LFaces: TArray<Integer>;
  LFace, LResult: Integer;
  LRecent: TArray<TDiceRoll>;
  LRoll: TDiceRoll;
  LLastRoll, LObj: TJsonObject;
  LRecentArr: TJsonArray;
begin
  RequireLogin;
  if not TryLoadOwnedAdventure(AdvId, LAdv) then
    Exit;
  if not FindDice(LAdv.BookId, Trim(ACompact) <> '', AExpression, LSpec) then
  begin
    RenderError(HTTP_STATUS.BadRequest, SInvalidExpr);
    Exit;
  end;

  LFaces := LSpec.Roll;
  LResult := SumInt(LFaces);
  LDiceRepo := TDiceRollsRepo.Create(CMainConnection);
  try
    // LastStepId is 0 when no step has been logged yet; the repo writes NULL.
    LDiceRepo.Insert(LAdv.Id, LAdv.LastStepId, LSpec.Expression, LResult);
    LRecent := LDiceRepo.LastN(LAdv.Id, CHistoryLimit);
  finally
    LDiceRepo.Free;
  end;

  LLastRoll := TJsonObject.Create;
  LLastRoll.S['expression'] := DiceLabel(LSpec.Expression, L10n);
  LLastRoll.I['result']     := LResult;
  // Single values for the animated dice of the combat dialog.
  for LFace in LFaces do
    LLastRoll.A['faces'].AddObject.I['value'] := LFace;

  LRecentArr := TJsonArray.Create;
  for LRoll in LRecent do
  begin
    LObj := LRecentArr.AddObject;
    LObj.S['expression'] := DiceLabel(LRoll.Expression, L10n);
    LObj.I['result']     := LRoll.Rolled;
  end;

  ViewData['adventure']    := BuildAdventureJson(LAdv);
  ViewData['dice']         := BuildDiceJson(LAdv.BookId, L10n);
  ViewData['last_roll']    := LLastRoll;
  ViewData['recent_rolls'] := LRecentArr;

  // The combat modal swaps a small inline fragment into #combat-dice; the
  // sidebar dice panel uses the default full render.
  if Trim(ACompact) <> '' then
    Render(RenderView('partials/_dice_roll_inline'))
  else
    Render(RenderView('partials/_dice_panel'));
end;

end.
