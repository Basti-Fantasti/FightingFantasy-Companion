{*******************************************************************************
  Unit Name: Models.ItemTemplateU
  Purpose: Item metadata and per-book item template records

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    TItemMeta carries what makes an item more than a name: its category, the
    charges one unit holds and the stat effect of using a charge. It is shared
    by inventory items and by the item templates a book defines in the seed.
*******************************************************************************}

unit Models.ItemTemplateU;

interface

const
  /// <summary>Known item categories in display order.</summary>
  ITEM_CATEGORIES: array[0..5] of string =
    ('gear', 'potion', 'stone', 'provisions', 'treasure', 'other');
  /// <summary>Category used for unknown or missing values.</summary>
  CATEGORY_OTHER = 'other';
  /// <summary>Category of ordinary starting equipment.</summary>
  CATEGORY_GEAR = 'gear';
  /// <summary>Upper bound for charges per unit accepted from user input.</summary>
  MAX_CHARGES = 99;

type
  /// <summary>Category, charges and effect of an item.</summary>
  TItemMeta = record
    /// <summary>One of ITEM_CATEGORIES.</summary>
    Category: string;
    /// <summary>Charges per unit; 0 means the item cannot be "used".</summary>
    Charges: Integer;
    /// <summary>stat_defs.name restored by a use; empty for no effect.</summary>
    EffectStat: string;
    /// <summary>Added to the start value when the effect is applied.</summary>
    EffectBonus: Integer;
    /// <summary>Builds a metadata record with sanitised values.</summary>
    class function Make(const ACategory: string; ACharges: Integer;
      const AEffectStat: string; AEffectBonus: Integer): TItemMeta; static;
  end;

  /// <summary>One item a book offers for quick adding.</summary>
  TItemTemplate = record
    /// <summary>Primary key from book_item_templates.id.</summary>
    Id: Int64;
    /// <summary>Stable slug, unique within the book.</summary>
    Slug: string;
    /// <summary>Optional group key (neutral, good, evil).</summary>
    GroupKey: string;
    /// <summary>True when offered as "choose one" at adventure creation.</summary>
    StartChoice: Boolean;
    /// <summary>Metadata copied to the item on adding.</summary>
    Meta: TItemMeta;
    /// <summary>Localised display name.</summary>
    DisplayName: string;
  end;

  /// <summary>Localised display name of a template.</summary>
  TItemTemplateTitle = record
    Lang: string;
    DisplayName: string;
  end;

/// <summary>Returns True when the value is a known category key.</summary>
function IsItemCategory(const AValue: string): Boolean;

implementation

uses
  System.SysUtils, System.Math;

function IsItemCategory(const AValue: string): Boolean;
var
  LCategory: string;
begin
  for LCategory in ITEM_CATEGORIES do
    if LCategory = AValue then
      Exit(True);
  Result := False;
end;

class function TItemMeta.Make(const ACategory: string; ACharges: Integer;
  const AEffectStat: string; AEffectBonus: Integer): TItemMeta;
begin
  if IsItemCategory(ACategory) then
    Result.Category := ACategory
  else
    Result.Category := CATEGORY_OTHER;
  Result.Charges := EnsureRange(ACharges, 0, MAX_CHARGES);
  Result.EffectStat := Trim(AEffectStat);
  Result.EffectBonus := AEffectBonus;
end;

end.
