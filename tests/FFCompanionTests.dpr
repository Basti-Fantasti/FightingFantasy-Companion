{*******************************************************************************
  Program: FFCompanionTests
  Purpose: DUnitX console runner for the FFCompanion test suite

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Boots DUnitX with the console logger, executes every fixture registered in
    the linked test units, and exits with code 1 on any failure. New test
    fixtures must be added to the uses clause to be discovered.
*******************************************************************************}

program FFCompanionTests;

{$APPTYPE CONSOLE}

uses
  System.SysUtils,
  DUnitX.Loggers.Console,
  DUnitX.TestFramework,
  MVCFramework.SQLGenerators.Sqlite,
  Repositories.MigrationU in '..\repositories\Repositories.MigrationU.pas',
  TestHelpers.DbU in 'TestHelpers.DbU.pas',
  Models.UserU in '..\models\Models.UserU.pas',
  Models.SessionU in '..\models\Models.SessionU.pas',
  Repositories.UsersU in '..\repositories\Repositories.UsersU.pas',
  Repositories.SessionsU in '..\repositories\Repositories.SessionsU.pas',
  Services.AuthU in '..\services\Services.AuthU.pas',
  Models.BookU in '..\models\Models.BookU.pas',
  Models.StatDefU in '..\models\Models.StatDefU.pas',
  Repositories.BooksU in '..\repositories\Repositories.BooksU.pas',
  Services.LocalizedTitleU in '..\services\Services.LocalizedTitleU.pas',
  Services.YamlReaderU in '..\services\Services.YamlReaderU.pas',
  Services.BookCatalogU in '..\services\Services.BookCatalogU.pas',
  Models.AdventureU in '..\models\Models.AdventureU.pas',
  Repositories.AdventuresU in '..\repositories\Repositories.AdventuresU.pas',
  Models.StepU in '..\models\Models.StepU.pas',
  Repositories.StepsU in '..\repositories\Repositories.StepsU.pas',
  Models.StatChangeU in '..\models\Models.StatChangeU.pas',
  Repositories.StatChangesU in '..\repositories\Repositories.StatChangesU.pas',
  Models.InventoryEventU in '..\models\Models.InventoryEventU.pas',
  Repositories.InventoryEventsU in '..\repositories\Repositories.InventoryEventsU.pas',
  Repositories.InventoryItemsU in '..\repositories\Repositories.InventoryItemsU.pas',
  Models.BookNoteU in '..\models\Models.BookNoteU.pas',
  Repositories.BookNotesU in '..\repositories\Repositories.BookNotesU.pas',
  Models.SpellDefU in '..\models\Models.SpellDefU.pas',
  Repositories.SpellDefsU in '..\repositories\Repositories.SpellDefsU.pas',
  Models.StartingItemU in '..\models\Models.StartingItemU.pas',
  Repositories.BookStartingItemsU in '..\repositories\Repositories.BookStartingItemsU.pas',
  Repositories.AdventureSpellsU in '..\repositories\Repositories.AdventureSpellsU.pas',
  Models.AdventureSpellU in '..\models\Models.AdventureSpellU.pas',
  Services.AdventureStateU in '..\services\Services.AdventureStateU.pas',
  Services.GraphBuilderU in '..\services\Services.GraphBuilderU.pas',
  Services.SpellU in '..\services\Services.SpellU.pas',
  Services.AdventureCreateU in '..\services\Services.AdventureCreateU.pas',
  Services.RememberTokenU in '..\services\Services.RememberTokenU.pas',
  Tests.L10nU in 'Tests.L10nU.pas',
  Tests.MigrationU in 'Tests.MigrationU.pas',
  Tests.Services.AuthU in 'Tests.Services.AuthU.pas',
  Tests.Services.LocalizedTitleU in 'Tests.Services.LocalizedTitleU.pas',
  Tests.Services.YamlReaderU in 'Tests.Services.YamlReaderU.pas',
  Tests.Services.BookCatalogU in 'Tests.Services.BookCatalogU.pas',
  Tests.Repositories.AdventuresU in 'Tests.Repositories.AdventuresU.pas',
  Tests.Repositories.StepsU in 'Tests.Repositories.StepsU.pas',
  Tests.Repositories.SpellDefsU in 'Tests.Repositories.SpellDefsU.pas',
  Tests.Repositories.BookStartingItemsU in 'Tests.Repositories.BookStartingItemsU.pas',
  Tests.Repositories.AdventureSpellsU in 'Tests.Repositories.AdventureSpellsU.pas',
  Tests.Repositories.UsersU in 'Tests.Repositories.UsersU.pas',
  Tests.Repositories.InventoryItemsU in 'Tests.Repositories.InventoryItemsU.pas',
  Tests.Repositories.CombatRecordsU in 'Tests.Repositories.CombatRecordsU.pas',
  Tests.Repositories.BookNotesU in 'Tests.Repositories.BookNotesU.pas',
  Tests.Services.AdventureStateU in 'Tests.Services.AdventureStateU.pas',
  Tests.Services.AdventureStateU.Inventory in 'Tests.Services.AdventureStateU.Inventory.pas',
  Tests.Services.GraphBuilderU in 'Tests.Services.GraphBuilderU.pas',
  Tests.Services.SpellU in 'Tests.Services.SpellU.pas',
  Tests.Services.AdventureCreateU in 'Tests.Services.AdventureCreateU.pas',
  AppConfigU in '..\config\AppConfigU.pas',
  Controllers.BaseU in '..\controllers\Controllers.BaseU.pas',
  Controllers.AuthU in '..\controllers\Controllers.AuthU.pas',
  Controllers.BooksU in '..\controllers\Controllers.BooksU.pas',
  Controllers.AdventuresU in '..\controllers\Controllers.AdventuresU.pas',
  Controllers.StepsU in '..\controllers\Controllers.StepsU.pas',
  Controllers.StatsU in '..\controllers\Controllers.StatsU.pas',
  Controllers.InventoryU in '..\controllers\Controllers.InventoryU.pas',
  Controllers.DiceU in '..\controllers\Controllers.DiceU.pas',
  Controllers.GraphU in '..\controllers\Controllers.GraphU.pas',
  Controllers.SpellsU in '..\controllers\Controllers.SpellsU.pas',
  Models.DiceRollU in '..\models\Models.DiceRollU.pas',
  Repositories.DiceRollsU in '..\repositories\Repositories.DiceRollsU.pas',
  WebModuleU in '..\webmodule\WebModuleU.pas' {FFWebModule: TWebModule},
  Tests.E2E.BaseU in 'Tests.E2E.BaseU.pas',
  Tests.E2E.PlaythroughU in 'Tests.E2E.PlaythroughU.pas',
  Tests.E2E.V030U in 'Tests.E2E.V030U.pas',
  Tests.SafeRedirectU in 'Tests.SafeRedirectU.pas',
  Tests.Services.RememberTokenU in 'Tests.Services.RememberTokenU.pas',
  Tests.AppConfigU in 'Tests.AppConfigU.pas',
  Tests.Services.V030U in 'Tests.Services.V030U.pas',
  Services.CombatU in '..\services\Services.CombatU.pas',
  Services.AssetVersionU in '..\services\Services.AssetVersionU.pas',
  Tests.Services.AssetVersionU in 'Tests.Services.AssetVersionU.pas';

var
  LRunner: ITestRunner;
  LResults: IRunResults;
  LLogger: ITestLogger;
begin
  try
    // Enables --include:<category> / --exclude:<category> / --run:<name>.
    TDUnitX.CheckCommandLine;
    LRunner := TDUnitX.CreateRunner;
    LRunner.UseRTTI := True;
    LLogger := TDUnitXConsoleLogger.Create(True);
    LRunner.AddLogger(LLogger);
    LResults := LRunner.Execute;
    if not LResults.AllPassed then
      ExitCode := 1;
  except
    on E: Exception do
    begin
      Writeln(E.ClassName, ': ', E.Message);
      ExitCode := 2;
    end;
  end;
end.
