{*******************************************************************************
  Unit Name: Services.DiceU
  Purpose: Parses, validates and rolls dice expressions such as 2d6

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    A book lists its dice in the seed ("1d6, 2d6, 1d20"). TDiceSpec accepts
    one to four dice with the usual numbers of sides and rejects the rest.
*******************************************************************************}

unit Services.DiceU;

interface

type
  /// <summary>One validated dice expression.</summary>
  TDiceSpec = record
    /// <summary>Number of dice (1-4).</summary>
    Count: Integer;
    /// <summary>Sides per die.</summary>
    Sides: Integer;
    /// <summary>Parses "NdS"; returns False for anything unsupported.</summary>
    class function TryParse(const AText: string;
      out ASpec: TDiceSpec): Boolean; static;
    /// <summary>
    ///   Parses a comma separated list. Returns False when the list is empty
    ///   or any entry is invalid.
    /// </summary>
    class function TryParseList(const AText: string;
      out ASpecs: TArray<TDiceSpec>): Boolean; static;
    /// <summary>Dice of a book; falls back to 1d6 and 2d6.</summary>
    class function ForBook(const ADiceText: string): TArray<TDiceSpec>; static;
    /// <summary>Canonical expression, e.g. "2d6".</summary>
    function Expression: string;
    /// <summary>Display form with a localised letter, e.g. "2W6".</summary>
    function Display(const ALetter: string): string;
    /// <summary>Rolls the dice and returns the value of each die.</summary>
    function Roll: TArray<Integer>;
  end;

implementation

uses
  System.SysUtils;

const
  DEFAULT_DICE = '1d6, 2d6';
  MAX_DICE = 4;

class function TDiceSpec.TryParse(const AText: string;
  out ASpec: TDiceSpec): Boolean;
var
  LParts: TArray<string>;
begin
  ASpec := Default(TDiceSpec);
  LParts := LowerCase(Trim(AText)).Split(['d']);
  Result := (Length(LParts) = 2)
    and TryStrToInt(LParts[0], ASpec.Count)
    and TryStrToInt(LParts[1], ASpec.Sides)
    and (ASpec.Count >= 1) and (ASpec.Count <= MAX_DICE);
  if Result then
    case ASpec.Sides of
      4, 6, 8, 10, 12, 20, 100: ;
    else
      Result := False;
    end;
end;

class function TDiceSpec.TryParseList(const AText: string;
  out ASpecs: TArray<TDiceSpec>): Boolean;
var
  LPart: string;
  LSpec: TDiceSpec;
begin
  ASpecs := nil;
  for LPart in AText.Split([',']) do
  begin
    if not TryParse(LPart, LSpec) then
      Exit(False);
    ASpecs := ASpecs + [LSpec];
  end;
  Result := Length(ASpecs) > 0;
end;

class function TDiceSpec.ForBook(const ADiceText: string): TArray<TDiceSpec>;
begin
  if not TryParseList(ADiceText, Result) then
    TryParseList(DEFAULT_DICE, Result);
end;

function TDiceSpec.Expression: string;
begin
  Result := Display('d');
end;

function TDiceSpec.Display(const ALetter: string): string;
begin
  Result := IntToStr(Count) + ALetter + IntToStr(Sides);
end;

function TDiceSpec.Roll: TArray<Integer>;
var
  I: Integer;
begin
  SetLength(Result, Count);
  for I := 0 to Count - 1 do
    Result[I] := Random(Sides) + 1;
end;

end.
