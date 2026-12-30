{*******************************************************************************
  Unit Name: Tests.Services.AssetVersionU
  Purpose: DUnitX tests for TAssetVersion

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Verifies that the asset version depends only on the names and contents of
    the static files, so it changes with every update of a file and stays the
    same across restarts.
*******************************************************************************}

unit Tests.Services.AssetVersionU;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TAssetVersionTests = class
  private
    FDir: string;
  public
    [Setup] procedure SetUp;
    [TearDown] procedure TearDown;
    [Test] procedure SameContentGivesSameVersion;
    [Test] procedure ChangedContentGivesNewVersion;
    [Test] procedure RenamedFileGivesNewVersion;
    [Test] procedure MissingDirectoryGivesEmptyVersion;
  end;

implementation

uses
  System.SysUtils, System.IOUtils,
  Services.AssetVersionU;

procedure TAssetVersionTests.SetUp;
begin
  FDir := TPath.Combine(TPath.GetTempPath, 'ff-assets-' + TPath.GetRandomFileName);
  TDirectory.CreateDirectory(TPath.Combine(FDir, 'css'));
  TFile.WriteAllText(TPath.Combine(FDir, 'css', 'app.css'), 'a { }');
  TFile.WriteAllText(TPath.Combine(FDir, 'app.js'), 'var a;');
end;

procedure TAssetVersionTests.TearDown;
begin
  TDirectory.Delete(FDir, True);
end;

procedure TAssetVersionTests.SameContentGivesSameVersion;
var
  LVersion: string;
begin
  LVersion := TAssetVersion.ForDirectory(FDir);
  Assert.AreEqual(12, LVersion.Length);
  // A rewritten file gets a new timestamp, which must not matter.
  TFile.WriteAllText(TPath.Combine(FDir, 'css', 'app.css'), 'a { }');
  Assert.AreEqual(LVersion, TAssetVersion.ForDirectory(FDir));
end;

procedure TAssetVersionTests.ChangedContentGivesNewVersion;
var
  LVersion: string;
begin
  LVersion := TAssetVersion.ForDirectory(FDir);
  TFile.WriteAllText(TPath.Combine(FDir, 'css', 'app.css'), 'b { }');
  Assert.AreNotEqual(LVersion, TAssetVersion.ForDirectory(FDir));
end;

procedure TAssetVersionTests.RenamedFileGivesNewVersion;
var
  LVersion: string;
begin
  LVersion := TAssetVersion.ForDirectory(FDir);
  TFile.Move(TPath.Combine(FDir, 'app.js'), TPath.Combine(FDir, 'main.js'));
  Assert.AreNotEqual(LVersion, TAssetVersion.ForDirectory(FDir));
end;

procedure TAssetVersionTests.MissingDirectoryGivesEmptyVersion;
begin
  Assert.AreEqual('', TAssetVersion.ForDirectory(TPath.Combine(FDir, 'none')));
end;

initialization
  TDUnitX.RegisterTestFixture(TAssetVersionTests);
end.
