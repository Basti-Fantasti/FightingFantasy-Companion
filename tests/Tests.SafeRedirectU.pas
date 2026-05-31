{*******************************************************************************
  Unit Name: Tests.SafeRedirectU
  Purpose: DUnitX fixtures for SanitizeNextUrl and PathFromUrl

  Author: Bastian Teufel
  Created: 2026-05-31

  Copyright (c) 1984-2026 GTR mbH

  Description:
    Exercises the open-redirect / XSS whitelist (SanitizeNextUrl) and the
    absolute-URL path extractor (PathFromUrl) used to build the post-login
    return target.
*******************************************************************************}

unit Tests.SafeRedirectU;

interface

uses
  DUnitX.TestFramework;

type
  /// <summary>DUnitX fixture for the SafeRedirectU helpers.</summary>
  [TestFixture]
  TSafeRedirectTests = class
  public
    [Test] procedure AcceptsRelativePath;
    [Test] procedure RejectsProtocolRelative;
    [Test] procedure RejectsAbsoluteUrl;
    [Test] procedure RejectsBackslash;
    [Test] procedure RejectsScriptInjection;
    [Test] procedure EmptyFallsBackToRoot;
    [Test] procedure PathFromAbsoluteUrl;
    [Test] procedure PathFromRelativeUrlUnchanged;
    [Test] procedure RejectsCRLF;
    [Test] procedure RejectsEmbeddedScheme;
    [Test] procedure AcceptsPathWithQuery;
  end;

implementation

uses
  SafeRedirectU;

procedure TSafeRedirectTests.AcceptsRelativePath;
begin
  Assert.AreEqual('/adventures/1', SanitizeNextUrl('/adventures/1'));
end;

procedure TSafeRedirectTests.RejectsProtocolRelative;
begin
  Assert.AreEqual('/', SanitizeNextUrl('//evil.com'));
end;

procedure TSafeRedirectTests.RejectsAbsoluteUrl;
begin
  Assert.AreEqual('/', SanitizeNextUrl('https://evil.com/x'));
end;

procedure TSafeRedirectTests.RejectsBackslash;
begin
  Assert.AreEqual('/', SanitizeNextUrl('/a\b'));
end;

procedure TSafeRedirectTests.RejectsScriptInjection;
begin
  Assert.AreEqual('/', SanitizeNextUrl('/"><script>'));
end;

procedure TSafeRedirectTests.EmptyFallsBackToRoot;
begin
  Assert.AreEqual('/', SanitizeNextUrl(''));
end;

procedure TSafeRedirectTests.PathFromAbsoluteUrl;
begin
  Assert.AreEqual('/adventures/1', PathFromUrl('http://127.0.0.1:8080/adventures/1'));
end;

procedure TSafeRedirectTests.PathFromRelativeUrlUnchanged;
begin
  Assert.AreEqual('/adventures/1', PathFromUrl('/adventures/1'));
end;

procedure TSafeRedirectTests.RejectsCRLF;
begin
  Assert.AreEqual('/', SanitizeNextUrl('/path'#13#10'X-Injected: 1'));
end;

procedure TSafeRedirectTests.RejectsEmbeddedScheme;
begin
  Assert.AreEqual('/', SanitizeNextUrl('/https://evil.com'));
end;

procedure TSafeRedirectTests.AcceptsPathWithQuery;
begin
  Assert.AreEqual('/adventures/1?tab=inventory', SanitizeNextUrl('/adventures/1?tab=inventory'));
end;

initialization
  TDUnitX.RegisterTestFixture(TSafeRedirectTests);

end.
