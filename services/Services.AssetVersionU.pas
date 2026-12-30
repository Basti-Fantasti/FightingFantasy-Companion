{*******************************************************************************
  Unit Name: Services.AssetVersionU
  Purpose: Content-based version of the static files

  Author: Bastian Teufel
  Created: 2026-12-30

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Templates append this version to every static URL (app.css?v=...). The URL
    changes as soon as any static file changes, so a browser never combines
    the HTML of a new release with a cached stylesheet of an older one.

  Dependencies:
    - System.Hash
    - AppConfigU

  Usage Example:
    ViewData['asset_version'] := TAssetVersion.Current;
*******************************************************************************}

unit Services.AssetVersionU;

interface

uses
  System.SyncObjs;

type
  /// <summary>Computes the version of the static files from their content.</summary>
  TAssetVersion = class
  private
    class var FLock: TCriticalSection;
    class var FCurrent: string;
    class constructor Create;
    class destructor Destroy;
  public
    /// <summary>
    ///   Returns the version of the application's static folder. Computed on
    ///   the first call and kept until the application stops.
    /// </summary>
    /// <returns>12 hex digits, or an empty string without a static folder.</returns>
    class function Current: string;

    /// <summary>Computes the version of all files below a folder.</summary>
    /// <param name="ADirectory">Folder that is scanned including subfolders.</param>
    /// <returns>12 hex digits, or an empty string if the folder is missing or
    /// holds no files.</returns>
    class function ForDirectory(const ADirectory: string): string;
  end;

implementation

uses
  System.SysUtils, System.Classes, System.IOUtils, System.Hash,
  AppConfigU;

const
  VersionLength = 12;

class constructor TAssetVersion.Create;
begin
  FLock := TCriticalSection.Create;
end;

class destructor TAssetVersion.Destroy;
begin
  FLock.Free;
end;

class function TAssetVersion.Current: string;
begin
  FLock.Enter;
  try
    if FCurrent.IsEmpty then
      FCurrent := ForDirectory(TPath.Combine(TAppConfig.AppPath, 'static'));
    Result := FCurrent;
  finally
    FLock.Leave;
  end;
end;

class function TAssetVersion.ForDirectory(const ADirectory: string): string;
var
  LLines: TStringList;
  LFile: string;
begin
  Result := '';
  if not TDirectory.Exists(ADirectory) then
    Exit;
  LLines := TStringList.Create;
  try
    for LFile in TDirectory.GetFiles(ADirectory, '*', TSearchOption.soAllDirectories) do
      LLines.Add(LFile.Substring(ADirectory.Length).Replace('\', '/') + ' '
        + THashSHA2.GetHashStringFromFile(LFile));
    if LLines.Count = 0 then
      Exit;
    // The order in which the file system lists files is not defined.
    LLines.UseLocale := False;
    LLines.Sort;
    Result := THashSHA2.GetHashString(LLines.Text).Substring(0, VersionLength);
  finally
    LLines.Free;
  end;
end;

end.
