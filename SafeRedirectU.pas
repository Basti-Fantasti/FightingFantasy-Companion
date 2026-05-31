{*******************************************************************************
  Unit Name: SafeRedirectU
  Purpose: Whitelisting helpers for safe post-login redirect targets

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH

  Description:
    SanitizeNextUrl reduces an attacker-controllable "next" value to a safe
    site-relative path, rejecting absolute URLs, protocol-relative URLs,
    backslash tricks and characters that could break out of an HTML attribute
    or HTTP header. PathFromUrl extracts the path component of an absolute URL
    (e.g. the HTMX HX-Current-URL header) so it can be fed to SanitizeNextUrl.
*******************************************************************************}

unit SafeRedirectU;

interface

/// <summary>
///   Returns ARaw when it is a safe site-relative path, otherwise '/'.
///   A safe path starts with a single '/', is not protocol-relative ('//'),
///   contains no scheme (':'), no backslash, and no characters that could
///   break out of an HTML attribute or HTTP header.
/// </summary>
function SanitizeNextUrl(const ARaw: string): string;

/// <summary>
///   Extracts the path (and query) component from an absolute URL. A value
///   without a '://' authority is returned unchanged (already relative).
/// </summary>
function PathFromUrl(const AUrl: string): string;

implementation

uses
  System.SysUtils;

const
  DEFAULT_PATH = '/';

function SanitizeNextUrl(const ARaw: string): string;
const
  // Control chars (incl. TAB/CR/LF used for HTTP header injection) are rejected
  // by the Ord(C) < 32 guard below; this set covers HTML-attribute breakout chars.
  FORBIDDEN: set of AnsiChar = ['<', '>', '"', '''', '\', ' '];
var
  I: Integer;
  C: Char;
begin
  Result := DEFAULT_PATH;
  if ARaw = '' then
    Exit;
  if ARaw[Low(ARaw)] <> '/' then
    Exit;                                            // must be site-relative
  if (Length(ARaw) >= 2) and (ARaw[Low(ARaw) + 1] = '/') then
    Exit;                                            // reject //host
  // Index Low(ARaw) is the already-validated leading '/'; start one past it.
  for I := Low(ARaw) + 1 to High(ARaw) do
  begin
    C := ARaw[I];
    if C = ':' then
      Exit;                                          // reject scheme
    if Ord(C) < 32 then
      Exit;                                          // reject control chars
    if (Ord(C) < 128) and (AnsiChar(C) in FORBIDDEN) then
      Exit;                                          // reject breakout chars
  end;
  Result := ARaw;
end;

function PathFromUrl(const AUrl: string): string;
var
  LSchemePos, LSlashPos: Integer;
  LRest: string;
begin
  Result := AUrl;
  LSchemePos := Pos('://', AUrl);
  if LSchemePos > 0 then
  begin
    LRest := Copy(AUrl, LSchemePos + 3, MaxInt);     // host/path?query
    LSlashPos := Pos('/', LRest);
    if LSlashPos > 0 then
      Result := Copy(LRest, LSlashPos, MaxInt)       // /path?query
    else
      Result := DEFAULT_PATH;
  end;
end;

end.
