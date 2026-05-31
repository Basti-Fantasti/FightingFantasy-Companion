{*******************************************************************************
  Unit Name: Services.RememberTokenU
  Purpose: Persistent "remember me" token lifecycle backed by the sessions table

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Issues, resolves, rotates, revokes and purges long-lived remember-me
    tokens. A token is 256 bits of CSPRNG output, hex-encoded; only its
    SHA-256 hash is persisted (as the sessions.token primary key), so a
    database leak does not expose usable tokens. Resolve enforces the stored
    expiry; Renew implements sliding expiry with rotation (old token deleted,
    fresh token issued). The raw token lives only in the client cookie.

  Dependencies:
    - Models.SessionU, Repositories.SessionsU
    - System.Hash (SHA-256)
    - Platform CSPRNG: bcrypt.dll (Windows) / /dev/urandom (POSIX)
*******************************************************************************}

unit Services.RememberTokenU;

interface

uses
  System.SysUtils;

type
  /// <summary>Raised when the platform CSPRNG cannot produce random bytes.</summary>
  ERememberTokenError = class(Exception);

  /// <summary>
  ///   Coordinates persistent remember-me tokens against the sessions table.
  /// </summary>
  TRememberTokenService = class
  private
    FConn: string;
  public
    /// <summary>Constructs the service bound to a FireDAC connection name.</summary>
    constructor Create(const AConnectionName: string);

    /// <summary>
    ///   Issues a new token for the user: generates a random raw token, stores
    ///   its hash with a 30-day expiry, and returns the raw token for the cookie.
    /// </summary>
    function Issue(AUserId: Int64): string;

    /// <summary>
    ///   Resolves a raw token to its user id when present and not expired.
    /// </summary>
    /// <returns>True and AUserId when valid; False otherwise.</returns>
    function Resolve(const ARawToken: string; out AUserId: Int64): Boolean;

    /// <summary>
    ///   Rotates a valid token: deletes the old row and issues a fresh token
    ///   with a new 30-day expiry. Returns '' when the input is invalid.
    /// </summary>
    function Renew(const ARawToken: string): string;

    /// <summary>Deletes the row for the given raw token, if any.</summary>
    procedure Revoke(const ARawToken: string);

    /// <summary>Deletes all expired tokens. Returns the number removed.</summary>
    function PurgeExpired: Integer;

    /// <summary>
    ///   Returns the SHA-256 (lowercase hex) hash used as the stored key for a
    ///   raw token. Public so tests and callers can reason about storage.
    /// </summary>
    class function HashToken(const ARaw: string): string; static;
  end;

implementation

uses
  System.Classes, System.DateUtils, System.Hash,
  Repositories.SessionsU, Models.SessionU;

const
  TOKEN_TTL_DAYS = 30;
  TOKEN_BYTES    = 32;   // 256-bit token

{$IF Defined(MSWINDOWS)}
const
  BCRYPT_USE_SYSTEM_PREFERRED_RNG = $00000002;

function BCryptGenRandom(hAlgorithm: Pointer; pbBuffer: PByte;
  cbBuffer: Cardinal; dwFlags: Cardinal): Integer; stdcall;
  external 'bcrypt.dll' name 'BCryptGenRandom';
{$ENDIF}

function SecureRandomBytes(ACount: Integer): TBytes;
{$IF Defined(LINUX) or Defined(ANDROID) or Defined(MACOS)}
var
  LStream: TFileStream;
{$ENDIF}
begin
  SetLength(Result, ACount);
{$IF Defined(MSWINDOWS)}
  if BCryptGenRandom(nil, PByte(Result), ACount,
       BCRYPT_USE_SYSTEM_PREFERRED_RNG) <> 0 then
    raise ERememberTokenError.Create('BCryptGenRandom failed');
{$ELSEIF Defined(LINUX) or Defined(ANDROID) or Defined(MACOS)}
  LStream := TFileStream.Create('/dev/urandom', fmOpenRead);
  try
    LStream.ReadBuffer(Result[0], ACount);
  finally
    LStream.Free;
  end;
{$ELSE}
  {$MESSAGE ERROR 'No CSPRNG implementation for this platform'}
{$ENDIF}
end;

function BytesToHex(const ABytes: TBytes): string;
const
  HEX: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
begin
  SetLength(Result, Length(ABytes) * 2);
  for I := 0 to High(ABytes) do
  begin
    Result[I * 2 + 1] := HEX[ABytes[I] shr 4];
    Result[I * 2 + 2] := HEX[ABytes[I] and $0F];
  end;
end;

function GenerateRawToken: string;
begin
  Result := BytesToHex(SecureRandomBytes(TOKEN_BYTES));
end;

{ TRememberTokenService }

constructor TRememberTokenService.Create(const AConnectionName: string);
begin
  inherited Create;
  FConn := AConnectionName;
end;

class function TRememberTokenService.HashToken(const ARaw: string): string;
begin
  Result := THashSHA2.GetHashString(ARaw, THashSHA2.TSHA2Version.SHA256);
end;

function TRememberTokenService.Issue(AUserId: Int64): string;
var
  LRepo: TSessionsRepo;
begin
  Result := GenerateRawToken;
  LRepo := TSessionsRepo.Create(FConn);
  try
    LRepo.Insert(HashToken(Result), AUserId, IncDay(Now, TOKEN_TTL_DAYS));
  finally
    LRepo.Free;
  end;
end;

function TRememberTokenService.Resolve(const ARawToken: string;
  out AUserId: Int64): Boolean;
var
  LRepo: TSessionsRepo;
  LSession: TSession;
begin
  Result := False;
  AUserId := 0;
  if ARawToken = '' then
    Exit;
  LRepo := TSessionsRepo.Create(FConn);
  try
    if LRepo.FindByToken(HashToken(ARawToken), LSession) then
      if LSession.ExpiresAt > Now then
      begin
        AUserId := LSession.UserId;
        Result := True;
      end;
  finally
    LRepo.Free;
  end;
end;

// Non-atomic by design: Resolve -> Revoke -> Issue run as separate statements.
// If Issue raises after Revoke succeeds, the old token is already deleted and
// '' is returned; callers must treat '' as a soft session expiry (redirect to
// login), not as an error.
function TRememberTokenService.Renew(const ARawToken: string): string;
var
  LUserId: Int64;
begin
  Result := '';
  if Resolve(ARawToken, LUserId) then
  begin
    Revoke(ARawToken);
    Result := Issue(LUserId);
  end;
end;

procedure TRememberTokenService.Revoke(const ARawToken: string);
var
  LRepo: TSessionsRepo;
begin
  if ARawToken = '' then
    Exit;
  LRepo := TSessionsRepo.Create(FConn);
  try
    LRepo.DeleteByToken(HashToken(ARawToken));
  finally
    LRepo.Free;
  end;
end;

function TRememberTokenService.PurgeExpired: Integer;
var
  LRepo: TSessionsRepo;
begin
  LRepo := TSessionsRepo.Create(FConn);
  try
    Result := LRepo.DeleteExpired(Now);
  finally
    LRepo.Free;
  end;
end;

end.
