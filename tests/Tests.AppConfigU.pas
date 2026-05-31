{*******************************************************************************
  Unit Name: Tests.AppConfigU
  Purpose: DUnitX tests for TAppConfig version constant and accessor

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Verifies that APP_VERSION is declared as a public constant in AppConfigU
    and that TAppConfig.AppVersion returns it unchanged, and that the value
    conforms to MAJOR.MINOR.PATCH semver shape.
*******************************************************************************}

unit Tests.AppConfigU;

interface

uses
  DUnitX.TestFramework;

type
  [TestFixture]
  TAppConfigTests = class
  public
    [Test] procedure AppVersionMatchesConstant;
    [Test] procedure AppVersionIsSemverShaped;
  end;

implementation

uses
  System.SysUtils, System.RegularExpressions,
  AppConfigU;

procedure TAppConfigTests.AppVersionMatchesConstant;
begin
  Assert.AreEqual(APP_VERSION, TAppConfig.AppVersion,
    'AppVersion accessor must return the APP_VERSION constant');
end;

procedure TAppConfigTests.AppVersionIsSemverShaped;
begin
  Assert.IsTrue(TRegEx.IsMatch(TAppConfig.AppVersion, '^\d+\.\d+\.\d+$'),
    'version should be MAJOR.MINOR.PATCH');
end;

initialization
  TDUnitX.RegisterTestFixture(TAppConfigTests);
end.
