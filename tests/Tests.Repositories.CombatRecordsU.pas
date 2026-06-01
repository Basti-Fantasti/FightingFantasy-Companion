{*******************************************************************************
  Unit Name: Tests.Repositories.CombatRecordsU
  Purpose: DUnitX fixtures for TCombatRecordsRepo

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH
*******************************************************************************}

unit Tests.Repositories.CombatRecordsU;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TCombatRecordsRepoTests = class
  public
    [Test] procedure InsertThenListByAdventureRoundTrips;
    [Test] procedure ListByAdventureFiltersByAdventure;
  end;

implementation

uses
  System.SysUtils,
  Repositories.UsersU, Repositories.BooksU, Repositories.AdventuresU,
  Repositories.StepsU, Repositories.CombatRecordsU,
  Models.CombatRecordU,
  TestHelpers.DbU;

var
  GUserSuffix: Integer = 0;

function MakeAdventureWithStep(const ADb: string; out AStepId: Int64): Int64;
var
  LUsers: TUsersRepo; LBooks: TBooksRepo; LAdvs: TAdventuresRepo;
  LSteps: TStepsRepo; LUserId, LBookId, LAdvId: Int64;
  LUsername: string;
begin
  Inc(GUserSuffix);
  LUsername := 'user' + IntToStr(GUserSuffix);
  LUsers := TUsersRepo.Create(ADb);
  LBooks := TBooksRepo.Create(ADb);
  LAdvs  := TAdventuresRepo.Create(ADb);
  LSteps := TStepsRepo.Create(ADb);
  try
    LUserId := LUsers.Insert(LUsername, 'hash');
    LBookId := LBooks.UpsertCustomBook(LUserId, 'b' + IntToStr(GUserSuffix), 'T');
    LAdvId  := LAdvs.Create(LUserId, LBookId, 'run');
    AStepId := LSteps.Insert(LAdvId, 0, 10, '', False, False, False);
    Result  := LAdvId;
  finally
    LSteps.Free; LAdvs.Free; LBooks.Free; LUsers.Free;
  end;
end;

procedure TCombatRecordsRepoTests.InsertThenListByAdventureRoundTrips;
var
  LDb: string; LRepo: TCombatRecordsRepo; LAdvId, LStepId: Int64;
  LId: Int64;
  LRows: TArray<TCombatRecord>;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TCombatRecordsRepo.Create(LDb);
  try
    LAdvId := MakeAdventureWithStep(LDb, LStepId);
    LId := LRepo.Insert(LAdvId, LStepId, 'Ork', 7, 6, 0, 'defeated');

    LRows := LRepo.ListByAdventure(LAdvId);
    Assert.AreEqual<Integer>(1, Length(LRows), 'one record');
    Assert.IsTrue(LId > 0, 'Insert must return a positive new row id');
    Assert.AreEqual<Int64>(LId, LRows[0].Id, 'returned id matches stored row');
    Assert.AreEqual('Ork', LRows[0].EnemyName);
    Assert.AreEqual<Integer>(7, LRows[0].EnemySkill);
    Assert.AreEqual<Integer>(6, LRows[0].EnemyStaminaStart);
    Assert.AreEqual<Integer>(0, LRows[0].EnemyStaminaEnd);
    Assert.AreEqual('defeated', LRows[0].Outcome);
    Assert.AreEqual<Int64>(LStepId, LRows[0].StepId);
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TCombatRecordsRepoTests.ListByAdventureFiltersByAdventure;
var
  LDb: string; LRepo: TCombatRecordsRepo;
  LAdv1, LAdv2, LStep1, LStep2: Int64;
  LRows2: TArray<TCombatRecord>;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TCombatRecordsRepo.Create(LDb);
  try
    LAdv1 := MakeAdventureWithStep(LDb, LStep1);
    LAdv2 := MakeAdventureWithStep(LDb, LStep2);
    LRepo.Insert(LAdv1, LStep1, 'Ork', 7, 6, 0, 'defeated');
    LRepo.Insert(LAdv2, LStep2, 'Goblin', 5, 4, 3, 'fled');

    Assert.AreEqual<Integer>(1, Length(LRepo.ListByAdventure(LAdv1)), 'adv1 has one record');
    LRows2 := LRepo.ListByAdventure(LAdv2);
    Assert.AreEqual<Integer>(1, Length(LRows2), 'adv2 has one record');
    Assert.AreEqual('Goblin', LRows2[0].EnemyName);
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TCombatRecordsRepoTests);

end.
