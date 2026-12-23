[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ArtifactDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"
$repositoryRoot = Split-Path -Parent $PSScriptRoot

function Assert-NativeSuccess([string]$Description) {
    if ($LASTEXITCODE -ne 0) {
        throw "$Description failed with exit code $LASTEXITCODE."
    }
}

$artifactRoot = [System.IO.Path]::GetFullPath($ArtifactDirectory)
if (-not (Test-Path -LiteralPath $artifactRoot -PathType Container)) {
    throw "SDK artifact directory does not exist: $artifactRoot"
}

$npmPackage = Get-ChildItem -LiteralPath $artifactRoot -Filter "seetheforest-formami-sdk-*.tgz" -File |
    Sort-Object LastWriteTimeUtc -Descending |
    Select-Object -First 1
$nugetPackage = Get-ChildItem -LiteralPath $artifactRoot -Filter "Pystone.Analytics.*.nupkg" -File |
    Sort-Object LastWriteTimeUtc -Descending |
    Select-Object -First 1
$pythonPackage = Get-ChildItem -LiteralPath $artifactRoot -Filter "pystone_analytics-*.whl" -File |
    Sort-Object LastWriteTimeUtc -Descending |
    Select-Object -First 1

if (-not $npmPackage -or -not $nugetPackage -or -not $pythonPackage) {
    throw "Expected npm, NuGet and Python SDK artifacts in $artifactRoot"
}

$temporaryRoot = [System.IO.Path]::GetFullPath([System.IO.Path]::GetTempPath())
$smokeRoot = [System.IO.Path]::GetFullPath((Join-Path $temporaryRoot "pystone-sdk-smoke-$([Guid]::NewGuid().ToString('N'))"))
if (-not $smokeRoot.StartsWith($temporaryRoot, [System.StringComparison]::OrdinalIgnoreCase)) {
    throw "Refusing to use a smoke-test directory outside the system temporary directory."
}
New-Item -ItemType Directory -Path $smokeRoot | Out-Null
$previousNugetPackages = $env:NUGET_PACKAGES
$env:NUGET_PACKAGES = Join-Path $smokeRoot "nuget-cache"

try {
    $npmVersion = (Get-Content -Raw -LiteralPath (Join-Path $repositoryRoot 'VERSION')).Trim()
    $npmDirectory = Join-Path $smokeRoot "npm"
    New-Item -ItemType Directory -Path $npmDirectory | Out-Null
    Push-Location $npmDirectory
    try {
        npm init --yes | Out-Null
        Assert-NativeSuccess "npm init"
        npm install --ignore-scripts --no-audit --no-fund $npmPackage.FullName | Out-Null
        Assert-NativeSuccess "npm package installation"
        node --input-type=module --eval @"
const nodeSdk = await import('@seetheforest/formami-sdk/node');
const webSdk = await import('@seetheforest/formami-sdk/web');
if (nodeSdk.FormamiHttpTransport !== nodeSdk.UmamiHttpTransport) throw new Error('Legacy transport export was lost');
if (typeof nodeSdk.createNodeAnalytics !== 'function' || typeof webSdk.createWebAnalytics !== 'function') {
  throw new Error('npm package exports are incomplete');
}
const common = {
  endpoint: 'https://formami.example.test',
  websiteId: '123e4567-e89b-42d3-a456-426614174000',
  hostname: 'consumer.example.test',
  product: 'consumer-product',
  environment: 'staging',
  surface: 'node',
  productVersion: '1.0.0',
  initialConsent: 'granted',
};
const batches = [];
const nodeClient = nodeSdk.createNodeAnalytics({
  ...common,
  userAgent: 'Consumer/1.0 PystoneAnalytics/0.1.4',
  flushIntervalMs: 60000,
  transport: { send: async requests => { batches.push(requests); return { kind: 'success' }; } },
});
if (!nodeClient.track('feature_used', { feature: 'smoke' }).accepted) {
  throw new Error('installed Node package rejected a valid event');
}
await nodeClient.flush();
await nodeClient.close();
if (batches.length !== 1) throw new Error('installed Node package did not send its queue');

const { default: assert } = await import('node:assert/strict');
const tracked = [];
let path = '/article';
const webClient = webSdk.createWebAnalytics({
  ...common,
  surface: 'web',
  autoTrack: false,
  performance: true,
  eventPage: () => ({ path }),
  tracker: {
    track: async transform => { tracked.push(transform({})); },
    identify: async () => undefined,
  },
});
const page = { page_id: '123e4567-e89b-42d3-a456-426614174001', synthetic: false };
const diagnostic = {
  ...page, action_id: '123e4567-e89b-42d3-a456-426614174002', kind: 'feature_error', feature: 'copy',
};
assert.ok(webClient.track('feature_used', { feature: 'smoke' }).accepted);
await webClient.flush();
assert.equal(tracked.pop()?.name, 'feature_used');
const start = Date.now();
assert.ok(webClient.page({ path, ...page }).accepted);
assert.ok(webClient.track('blog_diagnostic', diagnostic).accepted);
assert.ok(!webClient.track('blog_diagnostic', { ...diagnostic, message: 'raw' }).accepted);
assert.ok(webClient.track('page_summary', {
  ...page, snapshot_seq: 1, visible_ms: 1000, active_ms: 500, depth_pct: 30,
  page_key: 'zh:article', game_available: false, scrolled: true, entry_channel: 'ai', is_article: true,
}).accepted);
const search = { ...page, action_id: '123e4567-e89b-42d3-a456-426614174003', action: 'search', result_count: 1 };
assert.ok(webClient.track('blog_interaction', { ...search, action_seq: 1 }).accepted);
assert.ok(webClient.track('blog_interaction', {
  ...page, action_id: '123e4567-e89b-42d3-a456-426614174004', action: 'search_click',
  action_seq: 2, target_key: 'zh:notes:introduction', position: 1,
}).accepted);
const end = Date.now();
path = '/next';
assert.equal(tracked.length, 0);
await webClient.flush();
webClient.disable();
assert.deepEqual(tracked.map(p => p.name), [
  undefined, 'blog_diagnostic', 'page_summary', 'blog_interaction', 'blog_interaction',
]);
assert.deepEqual(tracked.slice(-2).map(p => p.data.action_seq), [1, 2]);
for (const payload of tracked) {
  assert.equal(payload.url, '/article');
  assert.equal(payload.data.page_id, page.page_id);
  const captured = payload.timestamp * 1000 + payload.timestampOffsetMs;
  assert.ok(captured >= start && captured <= end);
}
assert.equal(tracked[1].data.sdk_version, '$npmVersion');
assert.equal(tracked[2].data.entry_channel, 'ai');
assert.equal(tracked[2].data.is_article, true);
console.log('Installed npm SDK: Node/Web, manual PV timing, diagnostics, acquisition and action sequence passed.');
"@
        Assert-NativeSuccess "npm package runtime consumer"

        [System.IO.File]::WriteAllText(
            (Join-Path $npmDirectory "consumer.mts"),
            @"
import { createNodeAnalytics, FormamiHttpTransport, UmamiHttpTransport, type FormamiHttpTransportConfig, type UmamiHttpTransportConfig, type AnalyticsTransport } from '@seetheforest/formami-sdk/node';
import type { FormamiRequest, UmamiRequest } from '@seetheforest/formami-sdk/core';
import { createWebAnalytics, type FormamiTracker, type UmamiTracker } from '@seetheforest/formami-sdk/web';
const compatibilityTypes = (request: UmamiRequest, tracker: UmamiTracker, config: UmamiHttpTransportConfig): [FormamiRequest, FormamiTracker, FormamiHttpTransportConfig] => [request, tracker, config];

const transport: AnalyticsTransport = { send: async () => ({ kind: 'success' }) };
const common = {
  endpoint: 'https://formami.example.test',
  websiteId: '123e4567-e89b-42d3-a456-426614174000',
  hostname: 'consumer.example.test',
  product: 'consumer-product',
  environment: 'staging',
  productVersion: '1.0.0',
  initialConsent: 'unknown' as const,
};
createNodeAnalytics({ ...common, surface: 'node', userAgent: 'Consumer/1.0', transport }).disable();
const web = createWebAnalytics({ ...common, surface: 'web', autoTrack: false, performance: true,
  eventPage: () => ({ path: '/article' }) });
web.page({ path: '/article', page_id: '123e4567-e89b-42d3-a456-426614174001', synthetic: false });
web.disable();
"@)
        [System.IO.File]::WriteAllText(
            (Join-Path $npmDirectory "tsconfig.json"),
            '{"compilerOptions":{"target":"ES2022","module":"NodeNext","moduleResolution":"NodeNext","lib":["ES2022","DOM"],"strict":true,"skipLibCheck":false,"noEmit":true},"files":["consumer.mts"]}')
        $typescriptCompiler = Join-Path $repositoryRoot "typescript/node_modules/typescript/bin/tsc"
        node $typescriptCompiler --project (Join-Path $npmDirectory "tsconfig.json")
        Assert-NativeSuccess "npm declaration consumer compilation"
    } finally {
        Pop-Location
    }

    $nugetVersion = $nugetPackage.BaseName.Substring("Pystone.Analytics.".Length)
    $dotnetDirectory = Join-Path $smokeRoot "dotnet"
    New-Item -ItemType Directory -Path $dotnetDirectory | Out-Null
    Push-Location $dotnetDirectory
    try {
        dotnet new console --force | Out-Null
        Assert-NativeSuccess "dotnet project creation"
        dotnet add package Pystone.Analytics --version $nugetVersion --source $artifactRoot | Out-Null
        Assert-NativeSuccess "NuGet package installation"
        [System.IO.File]::WriteAllText(
            (Join-Path $dotnetDirectory "Program.cs"),
            @"
using Pystone.Analytics;
UmamiRequest compatibilityRequest = new FormamiRequest { Type = "event", Payload = new FormamiPayload { Website = "123e4567-e89b-42d3-a456-426614174000" } };
if (compatibilityRequest.Payload.Website.Length == 0) throw new InvalidOperationException("DTO compatibility failed.");
var subject = AnalyticsIdentity.DeriveInstallationSubjectId("smoke-product", "installation");
if (subject.Length != 43) throw new InvalidOperationException("NuGet package API is unavailable.");
await using var client = new AnalyticsClient(new AnalyticsOptions
{
    Endpoint = new Uri("https://formami.example.test"),
    WebsiteId = Guid.Parse("123e4567-e89b-42d3-a456-426614174000"),
    Hostname = "consumer.example.test",
    Product = "consumer-product",
    Environment = "staging",
    Surface = "desktop",
    ProductVersion = "1.0.0",
    UserAgent = "Consumer/1.0 PystoneAnalytics/0.1.4",
});
if (client.Track("product_started").Code != "consent_not_granted")
    throw new InvalidOperationException("NuGet package consent default is unsafe.");
client.Disable();
Console.WriteLine("NuGet SDK smoke test passed.");
"@)
        dotnet run --configuration Release
        Assert-NativeSuccess "NuGet consumer compilation"
    } finally {
        Pop-Location
    }

    $pythonDirectory = Join-Path $smokeRoot "python"
    python -m venv $pythonDirectory
    Assert-NativeSuccess "Python virtual environment creation"
    $pythonExecutable = if ($IsWindows) {
        Join-Path $pythonDirectory "Scripts/python.exe"
    } else {
        Join-Path $pythonDirectory "bin/python"
    }
    & $pythonExecutable -m pip install --disable-pip-version-check --no-deps $pythonPackage.FullName | Out-Null
    Assert-NativeSuccess "Python wheel installation"
    & $pythonExecutable -c @"
from pystone_analytics import AnalyticsClient, AnalyticsConfig, FormamiHttpTransport, UmamiHttpTransport, derive_installation_subject_id
assert FormamiHttpTransport is UmamiHttpTransport
assert len(derive_installation_subject_id('smoke-product', 'installation')) == 43
client = AnalyticsClient(AnalyticsConfig(
    endpoint='https://formami.example.test',
    website_id='123e4567-e89b-42d3-a456-426614174000',
    hostname='consumer.example.test',
    product='consumer-product',
    environment='staging',
    surface='cli',
    product_version='1.0.0',
    user_agent='Consumer/1.0 PystoneAnalytics/0.1.4',
))
assert client.track('product_started').code == 'consent_not_granted'
client.disable()
client.close()
print('Python SDK smoke test passed.')
"@
    Assert-NativeSuccess "Python wheel import"

    Write-Output "SDK package installation smoke tests passed."
} finally {
    $env:NUGET_PACKAGES = $previousNugetPackages
    $resolvedSmokeRoot = [System.IO.Path]::GetFullPath($smokeRoot)
    if ($resolvedSmokeRoot.StartsWith($temporaryRoot, [System.StringComparison]::OrdinalIgnoreCase) -and
        (Test-Path -LiteralPath $resolvedSmokeRoot)) {
        Remove-Item -LiteralPath $resolvedSmokeRoot -Recurse -Force
    }
}
