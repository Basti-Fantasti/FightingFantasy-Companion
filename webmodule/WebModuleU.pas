{*******************************************************************************
  Unit Name: WebModuleU
  Purpose: WebBroker module hosting the DMVCFramework engine for FFCompanion

  Author: Bastian Teufel
  Created: 2026-05-27

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Defines TFFWebModule, the WebBroker TWebModule descendant that creates and
    configures the central TMVCEngine instance: TemplatePro view engine, static
    file middleware, and in-memory session middleware. Controllers are
    registered here in subsequent phases.

    Project naming convention: this project uses the U-SUFFIX style for unit
    names (e.g. WebModuleU, AppConfigU, Controllers.AuthU) to match the
    DMVCFramework sample convention. New units should follow the same pattern.

  Dependencies:
    - DMVCFramework (MVCFramework, MVCFramework.Commons, ...)
    - Web.HTTPApp (WebBroker)
    - AppConfigU
*******************************************************************************}

unit WebModuleU;

interface

uses
  System.SysUtils, System.Classes, Web.HTTPApp,
  MVCFramework;

type
  /// <summary>
  ///   WebBroker module that owns and configures the DMVCFramework engine
  ///   (views, middlewares, controllers) for the FFCompanion application.
  /// </summary>
  TFFWebModule = class(TWebModule)
    procedure WebModuleCreate(Sender: TObject);
    procedure WebModuleDestroy(Sender: TObject);
  private
    FMVC: TMVCEngine;
  end;

var
  /// WebBroker discovery hook: assigned to WebRequestHandler.WebModuleClass on startup.
  WebModuleClass: TComponentClass = TFFWebModule;

implementation

{$R *.dfm}

uses
  System.IOUtils,
  MVCFramework.Commons,
  MVCFramework.View.Renderers.TemplatePro,
  MVCFramework.Middleware.StaticFiles,
  MVCFramework.Middleware.Session,
  AppConfigU,
  Repositories.MigrationU,
  Services.BookCatalogU,
  Controllers.AuthU,
  Controllers.BooksU,
  Controllers.AdventureCreateU,
  Controllers.AdventuresU,
  Controllers.BookSwitchU,
  Controllers.StepsU,
  Controllers.StatsU,
  Controllers.InventoryU,
  Controllers.CombatU,
  Controllers.DiceU,
  Controllers.GraphU,
  Controllers.SpellsU,
  Controllers.NotesU,
  Services.RememberTokenU;

procedure TFFWebModule.WebModuleCreate(Sender: TObject);
var
  LConnName: string;
  LCatalog: TBookCatalogService;
  LRemember: TRememberTokenService;
begin
  // Seed the global RNG once per WebModule so the dice roller (and any other
  // future random consumer) does not return the same sequence on every boot.
  // Cheap and idempotent: re-running on Indy worker spawn is harmless.
  if RandSeed = 0 then
    Randomize;

  // Ensure the SQLite database exists and is migrated before any controller
  // can touch it. Runs once per WebModule (one per worker on Indy).
  LConnName := TMigrationRunner.CreateFileConnection(TAppConfig.DatabasePath);
  TMigrationRunner.RunOnConnection(LConnName);

  // Drop remember-me tokens that have already expired (cheap, idempotent).
  LRemember := TRememberTokenService.Create(LConnName);
  try
    LRemember.PurgeExpired;
  finally
    LRemember.Free;
  end;

  // Load (or refresh) the seed book catalogue. Idempotent: re-running on
  // every boot keeps the database in sync with data/books_seed.yaml.
  LCatalog := TBookCatalogService.Create(LConnName);
  try
    LCatalog.LoadSeed(TAppConfig.SeedYamlPath);
  finally
    LCatalog.Free;
  end;

  FMVC := TMVCEngine.Create(Self,
    procedure(Config: TMVCConfig)
    begin
      Config[TMVCConfigKey.ViewPath] := 'templates';
      Config[TMVCConfigKey.DefaultViewFileExtension] := 'html';
      Config[TMVCConfigKey.DefaultContentType] := TMVCMediaType.TEXT_HTML;
    end);
  FMVC.SetViewEngine(TMVCTemplateProViewEngine);
  // Without Cache-Control a browser guesses how long a file stays valid and can
  // keep an old stylesheet for days. "no-cache" makes it ask first; unchanged
  // files are answered with 304.
  FMVC.AddMiddleware(TMVCStaticFilesMiddleware.Create('/static',
    TPath.Combine(TAppConfig.AppPath, 'static'),
    TMVCStaticFilesDefaults.INDEX_DOCUMENT, True,
    procedure(const AContext: TWebContext; var APathInfo: string;
      var AAllow: Boolean)
    begin
      AContext.Response.SetCustomHeader('Cache-Control', 'no-cache');
    end));
  FMVC.AddMiddleware(UseMemorySessionMiddleware(0));

  FMVC.AddController(TAuthController);
  FMVC.AddController(TBooksController);
  // Before TAdventuresController: /adventures/new must not match ($Id).
  FMVC.AddController(TAdventureCreateController);
  FMVC.AddController(TAdventuresController);
  FMVC.AddController(TBookSwitchController);
  FMVC.AddController(TStepsController);
  FMVC.AddController(TStatsController);
  FMVC.AddController(TInventoryController);
  FMVC.AddController(TCombatController);
  FMVC.AddController(TDiceController);
  FMVC.AddController(TGraphController);
  FMVC.AddController(TSpellsController);
  FMVC.AddController(TNotesController);
end;

procedure TFFWebModule.WebModuleDestroy(Sender: TObject);
begin
  FMVC.Free;
end;

end.
