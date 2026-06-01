{*******************************************************************************
  Unit Name: Tests.Repositories.BookNotesU
  Purpose: DUnitX fixtures for TBookNotesRepo

  Author: Bastian Teufel
  Created: 2026-06-01

  Copyright (c) 1984-2026 GTR mbH
*******************************************************************************}

unit Tests.Repositories.BookNotesU;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TBookNotesRepoTests = class
  public
    [Test] procedure InsertWithSectionRoundTrips;
    [Test] procedure InsertWithoutSectionHasNoSection;
    [Test] procedure UpdateIsOwnershipScoped;
    [Test] procedure DeleteIsOwnershipScoped;
    [Test] procedure ListBySectionFilters;
  end;

implementation

uses
  System.SysUtils,
  Repositories.UsersU, Repositories.BooksU,
  Repositories.BookNotesU,
  Models.BookNoteU,
  TestHelpers.DbU;

procedure MakeUserAndBook(const ADb: string; out AUserId, ABookId: Int64;
  const ASuffix: string);
var
  LUsers: TUsersRepo; LBooks: TBooksRepo;
begin
  LUsers := TUsersRepo.Create(ADb);
  LBooks := TBooksRepo.Create(ADb);
  try
    AUserId := LUsers.Insert('user' + ASuffix, 'hash');
    ABookId := LBooks.UpsertCustomBook(AUserId, 'b' + ASuffix, 'T');
  finally
    LBooks.Free; LUsers.Free;
  end;
end;

procedure TBookNotesRepoTests.InsertWithSectionRoundTrips;
var
  LDb: string; LRepo: TBookNotesRepo; LUid, LBid: Int64; LRows: TArray<TBookNote>;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TBookNotesRepo.Create(LDb);
  try
    MakeUserAndBook(LDb, LUid, LBid, '1');
    LRepo.Insert(LUid, LBid, True, 40, 'Avoid the troll.');
    LRows := LRepo.ListByBook(LUid, LBid);
    Assert.AreEqual<Integer>(1, Length(LRows));
    Assert.AreEqual('Avoid the troll.', LRows[0].Body);
    Assert.IsTrue(LRows[0].HasSection, 'section-tagged');
    Assert.AreEqual<Integer>(40, LRows[0].Section);
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TBookNotesRepoTests.InsertWithoutSectionHasNoSection;
var
  LDb: string; LRepo: TBookNotesRepo; LUid, LBid: Int64; LRows: TArray<TBookNote>;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TBookNotesRepo.Create(LDb);
  try
    MakeUserAndBook(LDb, LUid, LBid, '1');
    LRepo.Insert(LUid, LBid, False, 0, 'General strategy note.');
    LRows := LRepo.ListByBook(LUid, LBid);
    Assert.AreEqual<Integer>(1, Length(LRows));
    Assert.IsFalse(LRows[0].HasSection, 'NULL section -> HasSection false');
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TBookNotesRepoTests.UpdateIsOwnershipScoped;
var
  LDb: string; LRepo: TBookNotesRepo; LU1, LB1, LU2, LB2, LId: Int64;
  LRows: TArray<TBookNote>;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TBookNotesRepo.Create(LDb);
  try
    MakeUserAndBook(LDb, LU1, LB1, '1');
    MakeUserAndBook(LDb, LU2, LB2, '2');
    LId := LRepo.Insert(LU1, LB1, True, 10, 'mine');
    LRepo.Update(LId, LU2, LB2, True, 99, 'hacked');
    LRows := LRepo.ListByBook(LU1, LB1);
    Assert.AreEqual('mine', LRows[0].Body, 'foreign update must be a no-op');
    LRepo.Update(LId, LU1, LB1, False, 0, 'edited');
    LRows := LRepo.ListByBook(LU1, LB1);
    Assert.AreEqual('edited', LRows[0].Body);
    Assert.IsFalse(LRows[0].HasSection, 'section cleared on update');
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TBookNotesRepoTests.DeleteIsOwnershipScoped;
var
  LDb: string; LRepo: TBookNotesRepo; LU1, LB1, LU2, LB2, LId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TBookNotesRepo.Create(LDb);
  try
    MakeUserAndBook(LDb, LU1, LB1, '1');
    MakeUserAndBook(LDb, LU2, LB2, '2');
    LId := LRepo.Insert(LU1, LB1, False, 0, 'mine');
    LRepo.Delete(LId, LU2, LB2);
    Assert.AreEqual<Integer>(1, Length(LRepo.ListByBook(LU1, LB1)),
      'foreign delete must be a no-op');
    LRepo.Delete(LId, LU1, LB1);
    Assert.AreEqual<Integer>(0, Length(LRepo.ListByBook(LU1, LB1)));
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TBookNotesRepoTests.ListBySectionFilters;
var
  LDb: string; LRepo: TBookNotesRepo; LUid, LBid: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TBookNotesRepo.Create(LDb);
  try
    MakeUserAndBook(LDb, LUid, LBid, '1');
    LRepo.Insert(LUid, LBid, True, 40, 'at 40');
    LRepo.Insert(LUid, LBid, True, 55, 'at 55');
    LRepo.Insert(LUid, LBid, False, 0, 'general');
    Assert.AreEqual<Integer>(1, Length(LRepo.ListBySection(LUid, LBid, 40)));
    Assert.AreEqual('at 40', LRepo.ListBySection(LUid, LBid, 40)[0].Body);
    Assert.AreEqual<Integer>(0, Length(LRepo.ListBySection(LUid, LBid, 99)));
    Assert.AreEqual<Integer>(0, Length(LRepo.ListBySection(LUid, LBid, 0)),
      'a NULL-section note must not match a numeric section query');
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TBookNotesRepoTests);

end.
