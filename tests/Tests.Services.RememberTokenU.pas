{*******************************************************************************
  Unit Name: Tests.Services.RememberTokenU
  Purpose: DUnitX fixtures for TRememberTokenService

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Verifies the remember-me token lifecycle against a fresh per-test SQLite
    database: issue/resolve roundtrip, hash-at-rest (raw token is never a key),
    rejection of expired tokens, rotation via Renew, revocation, and purge.
*******************************************************************************}

unit Tests.Services.RememberTokenU;

interface

uses
  DUnitX.TestFramework;

type
  /// <summary>DUnitX fixture exercising TRememberTokenService end-to-end.</summary>
  [TestFixture]
  TRememberTokenServiceTests = class
  public
    [Test] procedure IssueThenResolveReturnsUser;
    [Test] procedure StoresHashNotRawToken;
    [Test] procedure ResolveRejectsExpiredToken;
    [Test] procedure RenewRotatesAndInvalidatesOld;
    [Test] procedure RevokeDeletesToken;
    [Test] procedure PurgeRemovesExpired;
    [Test] procedure RenewOnInvalidTokenReturnsEmpty;
    [Test] procedure ResolveRejectsEmptyToken;
  end;

implementation

uses
  System.SysUtils, System.DateUtils,
  Models.SessionU,
  Repositories.SessionsU,
  Services.AuthU,
  Services.RememberTokenU,
  TestHelpers.DbU;

// Seeds a user via TAuthService and returns the assigned user id.
function SeedUser(const ADb, AUsername: string): Int64;
var
  LSvc: TAuthService;
  LErr: string;
begin
  LSvc := TAuthService.Create(ADb);
  try
    if not LSvc.Signup(AUsername, 'password123', Result, LErr) then
      raise Exception.CreateFmt('SeedUser failed for %s: %s', [AUsername, LErr]);
  finally
    LSvc.Free;
  end;
end;

procedure TRememberTokenServiceTests.IssueThenResolveReturnsUser;
var
  LSvc: TRememberTokenService;
  LRaw: string;
  LUid: Int64;
  LDb: string;
  LSeedId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSeedId := SeedUser(LDb, 'alice');
  LSvc := TRememberTokenService.Create(LDb);
  try
    LRaw := LSvc.Issue(LSeedId);
    Assert.IsTrue(LSvc.Resolve(LRaw, LUid));
    Assert.AreEqual<Int64>(LSeedId, LUid);
  finally
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TRememberTokenServiceTests.StoresHashNotRawToken;
var
  LSvc: TRememberTokenService;
  LRepo: TSessionsRepo;
  LRaw: string;
  LSession: TSession;
  LDb: string;
  LSeedId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSeedId := SeedUser(LDb, 'alice');
  LSvc := TRememberTokenService.Create(LDb);
  LRepo := TSessionsRepo.Create(LDb);
  try
    LRaw := LSvc.Issue(LSeedId);
    Assert.IsFalse(LRepo.FindByToken(LRaw, LSession), 'raw token stored as key');
    Assert.IsTrue(LRepo.FindByToken(TRememberTokenService.HashToken(LRaw), LSession));
  finally
    LRepo.Free;
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TRememberTokenServiceTests.ResolveRejectsExpiredToken;
var
  LSvc: TRememberTokenService;
  LRepo: TSessionsRepo;
  LUid: Int64;
  LDb: string;
  LSeedId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSeedId := SeedUser(LDb, 'bob');
  LSvc := TRememberTokenService.Create(LDb);
  LRepo := TSessionsRepo.Create(LDb);
  try
    LRepo.Insert(TRememberTokenService.HashToken('rawX'), LSeedId, IncDay(Now, -1));
    Assert.IsFalse(LSvc.Resolve('rawX', LUid));
  finally
    LRepo.Free;
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TRememberTokenServiceTests.RenewRotatesAndInvalidatesOld;
var
  LSvc: TRememberTokenService;
  LRaw, LNew: string;
  LUid: Int64;
  LDb: string;
  LSeedId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSeedId := SeedUser(LDb, 'alice');
  LSvc := TRememberTokenService.Create(LDb);
  try
    LRaw := LSvc.Issue(LSeedId);
    LNew := LSvc.Renew(LRaw);
    Assert.AreNotEqual(LRaw, LNew);
    Assert.IsFalse(LSvc.Resolve(LRaw, LUid), 'old token still valid');
    Assert.IsTrue(LSvc.Resolve(LNew, LUid));
    Assert.AreEqual<Int64>(LSeedId, LUid);
  finally
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TRememberTokenServiceTests.RevokeDeletesToken;
var
  LSvc: TRememberTokenService;
  LRaw: string;
  LUid: Int64;
  LDb: string;
  LSeedId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSeedId := SeedUser(LDb, 'alice');
  LSvc := TRememberTokenService.Create(LDb);
  try
    LRaw := LSvc.Issue(LSeedId);
    LSvc.Revoke(LRaw);
    Assert.IsFalse(LSvc.Resolve(LRaw, LUid));
  finally
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TRememberTokenServiceTests.PurgeRemovesExpired;
var
  LSvc: TRememberTokenService;
  LRepo: TSessionsRepo;
  LDb: string;
  LSeedId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSeedId := SeedUser(LDb, 'carol');
  LSvc := TRememberTokenService.Create(LDb);
  LRepo := TSessionsRepo.Create(LDb);
  try
    LRepo.Insert(TRememberTokenService.HashToken('old'), LSeedId, IncDay(Now, -1));
    LRepo.Insert(TRememberTokenService.HashToken('new'), LSeedId, IncDay(Now, +1));
    Assert.AreEqual(1, LSvc.PurgeExpired);
  finally
    LRepo.Free;
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TRememberTokenServiceTests.RenewOnInvalidTokenReturnsEmpty;
var
  LSvc: TRememberTokenService;
  LDb: string;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSvc := TRememberTokenService.Create(LDb);
  try
    Assert.AreEqual('', LSvc.Renew('not-a-real-token'));
  finally
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TRememberTokenServiceTests.ResolveRejectsEmptyToken;
var
  LSvc: TRememberTokenService;
  LUid: Int64;
  LDb: string;
begin
  LDb := TDbHelper.NewMemoryDb;
  LSvc := TRememberTokenService.Create(LDb);
  try
    Assert.IsFalse(LSvc.Resolve('', LUid));
  finally
    LSvc.Free;
    TDbHelper.Drop(LDb);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TRememberTokenServiceTests);

end.
