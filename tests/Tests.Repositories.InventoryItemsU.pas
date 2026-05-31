{*******************************************************************************
  Unit Name: Tests.Repositories.InventoryItemsU
  Purpose: DUnitX fixtures for TInventoryItemsRepo (identity + metadata)

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH
*******************************************************************************}

unit Tests.Repositories.InventoryItemsU;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TInventoryItemsRepoTests = class
  public
    [Test] procedure FindOrCreateMergesCaseInsensitively;
    [Test] procedure GetByIdMissingRaisesNotFound;
    [Test] procedure RenameChangesNameInPlace;
    [Test] procedure RenameToExistingNameRaisesItemNameTaken;
    [Test] procedure SetDescriptionRoundTrips;
  end;

implementation

uses
  System.SysUtils,
  Repositories.UsersU, Repositories.BooksU, Repositories.AdventuresU,
  Repositories.InventoryItemsU,
  TestHelpers.DbU;

function MakeAdventure(const ADb: string): Int64;
var
  LUsers: TUsersRepo; LBooks: TBooksRepo; LAdvs: TAdventuresRepo;
  LUserId, LBookId: Int64;
begin
  LUsers := TUsersRepo.Create(ADb);
  LBooks := TBooksRepo.Create(ADb);
  LAdvs  := TAdventuresRepo.Create(ADb);
  try
    LUserId := LUsers.Insert('alice', 'hash');
    LBookId := LBooks.UpsertCustomBook(LUserId, 'b', 'T');
    Result  := LAdvs.Create(LUserId, LBookId, 'run');
  finally
    LAdvs.Free; LBooks.Free; LUsers.Free;
  end;
end;

procedure TInventoryItemsRepoTests.FindOrCreateMergesCaseInsensitively;
var
  LDb: string; LRepo: TInventoryItemsRepo; LAdvId, LId1, LId2: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TInventoryItemsRepo.Create(LDb);
  try
    LAdvId := MakeAdventure(LDb);
    LId1 := LRepo.FindOrCreate(LAdvId, 'Sword');
    LId2 := LRepo.FindOrCreate(LAdvId, 'sword');
    Assert.AreEqual<Int64>(LId1, LId2,
      'same name (case-insensitive) must return the same item id');
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TInventoryItemsRepoTests.GetByIdMissingRaisesNotFound;
var
  LDb: string; LRepo: TInventoryItemsRepo; LAdvId: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TInventoryItemsRepo.Create(LDb);
  try
    LAdvId := MakeAdventure(LDb);
    Assert.WillRaise(
      procedure begin LRepo.GetById(LAdvId, 999999); end,
      EInventoryItemNotFound);
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TInventoryItemsRepoTests.RenameChangesNameInPlace;
var
  LDb: string; LRepo: TInventoryItemsRepo; LAdvId, LId: Int64; LItem: TInventoryItemRow;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TInventoryItemsRepo.Create(LDb);
  try
    LAdvId := MakeAdventure(LDb);
    LId := LRepo.FindOrCreate(LAdvId, 'Swrod');
    LRepo.Rename(LAdvId, LId, 'Sword');
    LItem := LRepo.GetById(LAdvId, LId);
    Assert.AreEqual('Sword', LItem.Name);
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TInventoryItemsRepoTests.RenameToExistingNameRaisesItemNameTaken;
var
  LDb: string; LRepo: TInventoryItemsRepo; LAdvId, LSword, LShield: Int64;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TInventoryItemsRepo.Create(LDb);
  try
    LAdvId := MakeAdventure(LDb);
    LSword  := LRepo.FindOrCreate(LAdvId, 'Sword');
    LShield := LRepo.FindOrCreate(LAdvId, 'Shield');
    Assert.AreEqual<Boolean>(True, LSword <> LShield, 'distinct items');
    Assert.WillRaise(
      procedure begin LRepo.Rename(LAdvId, LShield, 'sword'); end,
      EItemNameTaken);
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

procedure TInventoryItemsRepoTests.SetDescriptionRoundTrips;
var
  LDb: string; LRepo: TInventoryItemsRepo; LAdvId, LId: Int64; LItem: TInventoryItemRow;
begin
  LDb := TDbHelper.NewMemoryDb;
  LRepo := TInventoryItemsRepo.Create(LDb);
  try
    LAdvId := MakeAdventure(LDb);
    LId := LRepo.FindOrCreate(LAdvId, 'Lantern');
    LRepo.SetDescription(LAdvId, LId, 'Casts light in dark passages.');
    LItem := LRepo.GetById(LAdvId, LId);
    Assert.AreEqual('Casts light in dark passages.', LItem.Description);
  finally
    LRepo.Free; TDbHelper.Drop(LDb);
  end;
end;

initialization
  TDUnitX.RegisterTestFixture(TInventoryItemsRepoTests);

end.
