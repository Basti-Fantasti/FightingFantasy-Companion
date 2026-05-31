{*******************************************************************************
  Unit Name: Tests.Repositories.UsersU
  Purpose: DUnitX fixtures for TUsersRepo.FindById

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Verifies that TUsersRepo.FindById returns the matching user for a known id
    and reports a miss for an unknown id, against a fresh per-test SQLite db.
*******************************************************************************}

unit Tests.Repositories.UsersU;

interface

uses
  DUnitX.TestFramework;

type
  /// <summary>DUnitX fixture exercising TUsersRepo.FindById.</summary>
  [TestFixture]
  TUsersRepoTests = class
  public
    [Test] procedure FindByIdReturnsUser;
    [Test] procedure FindByIdMissReturnsFalse;
  end;

implementation

uses
  System.SysUtils,
  Models.UserU,
  Repositories.UsersU,
  TestHelpers.DbU;

procedure TUsersRepoTests.FindByIdReturnsUser;
var
  LRepo: TUsersRepo;
  LId: Int64;
  LUser: TUser;
  LDb: string;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TUsersRepo.Create(LDb);
  try
    LId := LRepo.Insert('alice', 'hash');
    Assert.IsTrue(LRepo.FindById(LId, LUser));
    Assert.AreEqual('alice', LUser.Username);
    Assert.AreEqual<Int64>(LId, LUser.Id);
  finally
    LRepo.Free;
    TDbHelper.Drop(LDb);
  end;
end;

procedure TUsersRepoTests.FindByIdMissReturnsFalse;
var
  LRepo: TUsersRepo;
  LUser: TUser;
  LDb: string;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TUsersRepo.Create(LDb);
  try
    Assert.IsFalse(LRepo.FindById(999, LUser));
  finally
    LRepo.Free;
    TDbHelper.Drop(LDb);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TUsersRepoTests);

end.
