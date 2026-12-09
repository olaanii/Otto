[CmdletBinding()]
param(
    [switch]$SkipTests
)

$ErrorActionPreference = "Stop"

if ([string]::IsNullOrWhiteSpace($env:GOPATH)) { $env:GOPATH = "D:\go-work" }
if ([string]::IsNullOrWhiteSpace($env:GOMODCACHE)) { $env:GOMODCACHE = "D:\go-work\pkg\mod" }
if ([string]::IsNullOrWhiteSpace($env:GOCACHE)) { $env:GOCACHE = "D:\go-work\cache" }
if ([string]::IsNullOrWhiteSpace($env:npm_config_cache)) { $env:npm_config_cache = "D:\npm-cache" }
if ([string]::IsNullOrWhiteSpace($env:PUB_CACHE)) { $env:PUB_CACHE = "D:\pub-cache" }

if (-not (Get-Command go -ErrorAction SilentlyContinue) -and (Test-Path "D:\Programs\Go\bin\go.exe")) {
    $env:PATH = "D:\Programs\Go\bin;$env:PATH"
}
if (-not (Get-Command gcc -ErrorAction SilentlyContinue)) {
    foreach ($gccDir in @("D:\Programs\mingw64\mingw64\bin", "D:\Programs\mingw64\bin", "C:\msys64\mingw64\bin", "C:\mingw64\bin")) {
        if (Test-Path (Join-Path $gccDir "gcc.exe")) {
            $env:PATH = "$gccDir;$env:PATH"
            break
        }
    }
}

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Invoke-Step {
    param(
        [Parameter(Mandatory = $true)][string]$Label,
        [Parameter(Mandatory = $true)][scriptblock]$Command
    )
    Write-Host "==> $Label" -ForegroundColor Cyan
    $global:LASTEXITCODE = 0
    & $Command
    if ($LASTEXITCODE -ne 0) {
        throw "$Label failed with exit code $LASTEXITCODE."
    }
}

function Add-ZipTextEntry {
    param(
        [Parameter(Mandatory = $true)][System.IO.Compression.ZipArchive]$Archive,
        [Parameter(Mandatory = $true)][string]$EntryName,
        [Parameter(Mandatory = $true)][string]$Content
    )
    $entry = $Archive.CreateEntry($EntryName, [System.IO.Compression.CompressionLevel]::Optimal)
    $writer = New-Object System.IO.StreamWriter($entry.Open(), [System.Text.UTF8Encoding]::new($false))
    try {
        $writer.Write($Content)
    } finally {
        $writer.Dispose()
    }
}

function Add-ZipFileEntry {
    param(
        [Parameter(Mandatory = $true)][System.IO.Compression.ZipArchive]$Archive,
        [Parameter(Mandatory = $true)][string]$SourcePath,
        [Parameter(Mandatory = $true)][string]$EntryName
    )
    $normalized = $EntryName.Replace('\', '/')
    [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $Archive,
        $SourcePath,
        $normalized,
        [System.IO.Compression.CompressionLevel]::Optimal
    ) | Out-Null
}

function New-VsixPackage {
    param(
        [Parameter(Mandatory = $true)][string]$ExtensionDir,
        [Parameter(Mandatory = $true)][string]$OutputVsixPath
    )

    if (Test-Path $OutputVsixPath) {
        Remove-Item -Path $OutputVsixPath -Force
    }

    $vsce = Get-Command vsce -ErrorAction SilentlyContinue
    if ($vsce) {
        Push-Location $ExtensionDir
        try {
            Invoke-Step "Package IDE extension via vsce" {
                & $vsce.Source package --out $OutputVsixPath
            }
            return
        } finally {
            Pop-Location
        }
    }

    $prebuiltVsix = Join-Path $ExtensionDir "otto-ide-extension.vsix"
    $manifestPath = Join-Path $ExtensionDir "package.json"
    $pkg = Get-Content -Path $manifestPath -Raw -Encoding UTF8 | ConvertFrom-Json

    $esc = {
        param([string]$Value)
        if ($null -eq $Value) { return "" }
        return [System.Security.SecurityElement]::Escape($Value)
    }

    $categories = if ($pkg.categories) { ($pkg.categories -join ",") } else { "Other" }
    $tags = if ($pkg.keywords) { ($pkg.keywords -join ",") } else { "" }

    $contentTypesXml = @'
<?xml version="1.0" encoding="utf-8"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension=".json" ContentType="application/json" />
  <Default Extension=".js" ContentType="application/javascript" />
  <Default Extension=".map" ContentType="application/json" />
  <Default Extension=".md" ContentType="text/markdown" />
  <Default Extension=".png" ContentType="image/png" />
  <Default Extension=".txt" ContentType="text/plain" />
  <Default Extension=".vsixmanifest" ContentType="text/xml" />
</Types>
'@

    $readmeAsset = ""
    $readmePath = Join-Path $ExtensionDir "README.md"
    if (Test-Path $readmePath) {
        $readmeAsset = '    <Asset Type="Microsoft.VisualStudio.Services.Content.Details" Path="extension/README.md" Addressable="true" />'
    }

    $vsixManifestXml = @"
<?xml version="1.0" encoding="utf-8"?>
<PackageManifest Version="2.0.0" xmlns="http://schemas.microsoft.com/developer/vsx-schema/2011">
  <Metadata>
    <Identity Language="en-US" Id="$(& $esc $pkg.name)" Version="$(& $esc $pkg.version)" Publisher="$(& $esc $pkg.publisher)" />
    <DisplayName>$(& $esc $pkg.displayName)</DisplayName>
    <Description xml:space="preserve">$(& $esc $pkg.description)</Description>
    <Tags>$(& $esc $tags)</Tags>
    <Categories>$(& $esc $categories)</Categories>
  </Metadata>
  <Installation>
    <InstallationTarget Id="Microsoft.VisualStudio.Code" />
  </Installation>
  <Dependencies />
  <Assets>
    <Asset Type="Microsoft.VisualStudio.Code.Manifest" Path="extension/package.json" Addressable="true" />
$readmeAsset
  </Assets>
</PackageManifest>
"@

    $archive = [System.IO.Compression.ZipFile]::Open($OutputVsixPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        Add-ZipTextEntry -Archive $archive -EntryName "[Content_Types].xml" -Content $contentTypesXml
        Add-ZipTextEntry -Archive $archive -EntryName "extension.vsixmanifest" -Content $vsixManifestXml
        Add-ZipFileEntry -Archive $archive -SourcePath $manifestPath -EntryName "extension/package.json"

        if (Test-Path $readmePath) {
            Add-ZipFileEntry -Archive $archive -SourcePath $readmePath -EntryName "extension/README.md"
        }

        foreach ($subDir in @("out", "media")) {
            $fullSubDir = Join-Path $ExtensionDir $subDir
            if (Test-Path $fullSubDir) {
                $files = Get-ChildItem -Path $fullSubDir -File -Recurse
                foreach ($file in $files) {
                    $relPath = $file.FullName.Substring($ExtensionDir.Length).TrimStart('\', '/')
                    Add-ZipFileEntry -Archive $archive -SourcePath $file.FullName -EntryName "extension/$relPath"
                }
            }
        }
    } finally {
        $archive.Dispose()
    }

    if ($prebuiltVsix -ne $OutputVsixPath) {
        Copy-Item -Path $OutputVsixPath -Destination $prebuiltVsix -Force
    }
}

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$BuildWindowsDir = Join-Path $RepoRoot "build\windows"
$DaemonDllPath = Join-Path $BuildWindowsDir "otto_daemon.dll"
$VsixPath = Join-Path $BuildWindowsDir "otto-ide-extension.vsix"
$PortableZipPath = Join-Path $BuildWindowsDir "Otto-Windows-Portable.zip"
$DaemonDistDir = Join-Path $RepoRoot "cmd\daemon\dist"
$RootDistDir = Join-Path $RepoRoot "dist"
$IdeExtensionDir = Join-Path $RepoRoot "ide_extension"
$FlutterDir = Join-Path $RepoRoot "frontend_flutter"
$FlutterReleaseDir = Join-Path $FlutterDir "build\windows\x64\runner\Release"
$PubspecPath = Join-Path $FlutterDir "pubspec.yaml"

$AppVersion = "1.0.0"
if (Test-Path $PubspecPath) {
    $verLine = Select-String -Path $PubspecPath -Pattern '^\s*version:\s*([^\s+#]+)' | Select-Object -First 1
    if ($verLine) {
        $AppVersion = ($verLine.Matches[0].Groups[1].Value -split '\+')[0].Trim()
    }
}
$InstallerExePath = Join-Path $BuildWindowsDir "Otto-Setup-$AppVersion.exe"
$LatestManifestPath = Join-Path $BuildWindowsDir "latest.json"

New-Item -ItemType Directory -Force -Path $BuildWindowsDir | Out-Null

$createdDaemonDist = $false

Push-Location $RepoRoot
try {
    # 1. Root Web UI lint, test, and Vite build
    if (-not (Test-Path (Join-Path $RepoRoot "node_modules"))) {
        if (Test-Path (Join-Path $RepoRoot "package-lock.json")) {
            Invoke-Step "Install root Node dependencies (npm ci)" { npm ci }
        } else {
            Invoke-Step "Install root Node dependencies (npm install)" { npm install }
        }
    }
    if (-not $SkipTests) {
        Invoke-Step "Root TypeScript lint" { npm run lint }
        Invoke-Step "Root unit tests" { npm run test }
    }
    Invoke-Step "Root Vite production build" { npm run build }

    # 2. Go Daemon embed staging, tests, and Windows GUI build
    if (-not (Test-Path $RootDistDir)) {
        throw "Expected Vite build output at '$RootDistDir' was not found."
    }
    $createdDaemonDist = -not (Test-Path $DaemonDistDir)
    if (Test-Path $DaemonDistDir) {
        Remove-Item -Path $DaemonDistDir -Recurse -Force
    }
    Copy-Item -Path $RootDistDir -Destination $DaemonDistDir -Recurse -Force

    if (-not $SkipTests) {
        Invoke-Step "Go test suite" { go test -tags embed_ui -count=1 ./... }
    }
    Invoke-Step "Go daemon DLL build (otto_daemon.dll v$AppVersion)" {
        $env:CGO_ENABLED = "1"
        go build -tags embed_ui -buildmode=c-shared -ldflags="-s -w -X main.appVersion=$AppVersion" -o $DaemonDllPath ./cmd/daemon
    }

    # 3. VS Code / IDE extension compile, test, and OPC .vsix packaging
    Push-Location $IdeExtensionDir
    try {
        if (-not (Test-Path (Join-Path $IdeExtensionDir "node_modules"))) {
            if (Test-Path (Join-Path $IdeExtensionDir "package-lock.json")) {
                Invoke-Step "Install IDE extension dependencies (npm ci)" { npm ci }
            } else {
                Invoke-Step "Install IDE extension dependencies (npm install)" { npm install }
            }
        }
        Invoke-Step "Compile IDE extension" { npm run compile }
        if (-not $SkipTests) {
            Invoke-Step "IDE extension unit tests" { node --test out/daemonClient.test.js }
        }
    } finally {
        Pop-Location
    }
    Write-Host "==> Package IDE extension (.vsix)" -ForegroundColor Cyan
    New-VsixPackage -ExtensionDir $IdeExtensionDir -OutputVsixPath $VsixPath

    # 4. Flutter Windows release build & portable bundle
    Push-Location $FlutterDir
    try {
        Invoke-Step "Flutter pub get" { flutter pub get }
        if (-not $SkipTests) {
            Invoke-Step "Flutter analyze" { flutter analyze --no-fatal-warnings --no-fatal-infos }
            Invoke-Step "Flutter test" { flutter test }
        }
        Invoke-Step "Flutter Windows release build" { flutter build windows --release }
    } finally {
        Pop-Location
    }

    if (-not (Test-Path $FlutterReleaseDir)) {
        throw "Flutter release output directory '$FlutterReleaseDir' not found."
    }

    Copy-Item -Path $DaemonDllPath -Destination (Join-Path $FlutterReleaseDir "otto_daemon.dll") -Force
    Copy-Item -Path $VsixPath -Destination (Join-Path $FlutterReleaseDir "otto-ide-extension.vsix") -Force
    $staleDaemonExe = Join-Path $FlutterReleaseDir "otto-daemon.exe"
    if (Test-Path $staleDaemonExe) { Remove-Item -Path $staleDaemonExe -Force }

    Write-Host "==> Create portable ZIP ($PortableZipPath)" -ForegroundColor Cyan
    if (Test-Path $PortableZipPath) {
        Remove-Item -Path $PortableZipPath -Force
    }
    [System.IO.Compression.ZipFile]::CreateFromDirectory(
        $FlutterReleaseDir,
        $PortableZipPath,
        [System.IO.Compression.CompressionLevel]::Optimal,
        $false
    )

    $isccCmd = Get-Command iscc -ErrorAction SilentlyContinue
    $isccPath = if ($isccCmd) { $isccCmd.Source } else { $null }
    if (-not $isccPath) {
        foreach ($candidate in @(
            "D:\Programs\Inno Setup 6\ISCC.exe",
            "C:\Program Files (x86)\Inno Setup 6\ISCC.exe",
            "C:\Program Files\Inno Setup 6\ISCC.exe"
        )) {
            if (Test-Path $candidate) {
                $isccPath = $candidate
                break
            }
        }
    }
    if (-not $isccPath) {
        throw "Inno Setup 6 (ISCC.exe) not found. Install it into D:\Programs\Inno Setup 6 or add ISCC.exe to PATH."
    }

    $IssPath = Join-Path $RepoRoot "installer\otto-setup.iss"
    Invoke-Step "Build Inno Setup 6 installer (Otto-Setup-$AppVersion.exe)" {
        & $isccPath "/DMyAppVersion=$AppVersion" $IssPath
    }

    $sha256 = (Get-FileHash -Path $InstallerExePath -Algorithm SHA256).Hash.ToLowerInvariant()
    $manifestObj = [ordered]@{
        version      = $AppVersion
        fileName     = "Otto-Setup-$AppVersion.exe"
        installerUrl = "https://github.com/olaanii/Otto/releases/download/v$AppVersion/Otto-Setup-$AppVersion.exe"
        sha256       = $sha256
        releasedAt   = (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    }
    $manifestObj | ConvertTo-Json -Depth 3 | Set-Content -Path $LatestManifestPath -Encoding UTF8

    Write-Host "Build completed successfully:" -ForegroundColor Green
    Write-Host "  Version:   $AppVersion"
    Write-Host "  DaemonDLL: $DaemonDllPath"
    Write-Host "  VSIX:      $VsixPath"
    Write-Host "  Release:   $FlutterReleaseDir"
    Write-Host "  Portable:  $PortableZipPath"
    Write-Host "  Installer: $InstallerExePath"
    Write-Host "  Manifest:  $LatestManifestPath"
} finally {
    if ($createdDaemonDist -and (Test-Path $DaemonDistDir)) {
        Remove-Item -Path $DaemonDistDir -Recurse -Force -ErrorAction SilentlyContinue
    }
    Pop-Location
}
