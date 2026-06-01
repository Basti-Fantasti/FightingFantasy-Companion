{*******************************************************************************
  Unit Name: Models.BookNoteU
  Purpose: Record type mirroring one book_notes row

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH

  Description:
    A per-user, per-book note. Optionally tagged with a section number
    (HasSection distinguishes a real NULL section from section 0).
*******************************************************************************}

unit Models.BookNoteU;

interface

uses
  System.SysUtils;

type
  /// <summary>Snapshot of a row in the book_notes table.</summary>
  TBookNote = record
    /// <summary>Primary key (autoincrement).</summary>
    Id: Int64;
    /// <summary>Owning user.</summary>
    UserId: Int64;
    /// <summary>Owning book.</summary>
    BookId: Int64;
    /// <summary>Section number when HasSection is True; 0 otherwise.</summary>
    Section: Integer;
    /// <summary>True when the note is tagged with a section (column not NULL).</summary>
    HasSection: Boolean;
    /// <summary>Free-text note body.</summary>
    Body: string;
    /// <summary>ISO-8601 creation timestamp.</summary>
    CreatedAt: TDateTime;
    /// <summary>ISO-8601 last-update timestamp.</summary>
    UpdatedAt: TDateTime;
  end;

implementation

end.
