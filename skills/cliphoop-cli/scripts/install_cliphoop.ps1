<#
.SYNOPSIS
  One-click installer for single-file ClipHoop CLI (Windows x64) with strict SHA-256 verification.
.EXAMPLE
  powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1
  powershell -ExecutionPolicy Bypass -File scripts/install_cliphoop.ps1 -Version cliphoop-v0.1.0
#>
[CmdletBinding()]
param(
    [string]$Version = $(if ($env:CLIPHOOP_VERSION) { $env:CLIPHOOP_VERSION } else { "latest" }),
    [string]$Repo = $(if ($env:CLIPHOOP_GITHUB_REPO) { $env:CLIPHOOP_GITHUB_REPO } else { "griftt/HighlightMoment" }),
    [string]$ReleaseBaseUrl = $(if ($env:CLIPHOOP_RELEASE_BASE_URL) { $env:CLIPHOOP_RELEASE_BASE_URL } else { "" }),
    [string]$InstallDir = $(if ($env:CLIPHOOP_INSTALL_DIR) { $env:CLIPHOOP_INSTALL_DIR } else { Join-Path $env:LOCALAPPDATA "cliphoop\bin" }),
    [switch]$SkipPathUpdate
)

$ErrorActionPreference = "Stop"

if (-not [Environment]::Is64BitOperatingSystem) {
    throw "Prebuilt Windows ClipHoop CLI requires 64-bit Windows (x64)."
}

$assetName = "cliphoop-windows-x64.zip"
$shaName = "$assetName.sha256"

if ($ReleaseBaseUrl -and $ReleaseBaseUrl.Trim() -ne "") {
    $baseUrl = $ReleaseBaseUrl.TrimEnd("/")
} elseif ($Version -eq "latest") {
    $baseUrl = "https://github.com/$Repo/releases/latest/download"
} else {
    $baseUrl = "https://github.com/$Repo/releases/download/$Version"
}

$archiveUrl = "$baseUrl/$assetName"
$shaUrl = "$baseUrl/$shaName"

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("cliphoop_install_" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $tmpDir | Out-Null

try {
    $archivePath = Join-Path $tmpDir $assetName
    $shaPath = Join-Path $tmpDir $shaName

    Write-Host "[cliphoop-install] Downloading $archiveUrl"
    Invoke-WebRequest -Uri $archiveUrl -OutFile $archivePath -UseBasicParsing

    Write-Host "[cliphoop-install] Downloading $shaUrl"
    Invoke-WebRequest -Uri $shaUrl -OutFile $shaPath -UseBasicParsing

    $shaLine = (Get-Content -Path $shaPath -Raw).Trim()
    $expectedSha = ($shaLine -split "\s+")[0].ToLowerInvariant()
    if ($expectedSha -notmatch "^[0-9a-f]{64}$") {
        throw "Invalid SHA-256 file format in ${shaName}: '$expectedSha'"
    }

    $actualSha = (Get-FileHash -Path $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha -ne $expectedSha) {
        throw "SHA-256 mismatch for ${assetName}! expected=$expectedSha actual=$actualSha"
    }
    Write-Host "[cliphoop-install] SHA-256 verified ($actualSha)"

    $extractDir = Join-Path $tmpDir "extract"
    Expand-Archive -Path $archivePath -DestinationPath $extractDir -Force

    $exeSrc = Join-Path $extractDir "cliphoop.exe"
    if (-not (Test-Path $exeSrc)) {
        throw "Extracted archive does not contain cliphoop.exe"
    }

    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    Copy-Item -Path $exeSrc -Destination (Join-Path $InstallDir "cliphoop.exe") -Force
    Get-ChildItem -Path $extractDir -Filter "*.dll" -ErrorAction SilentlyContinue | ForEach-Object {
        Copy-Item -Path $_.FullName -Destination $InstallDir -Force
    }

    Write-Host "[cliphoop-install] Installed to $(Join-Path $InstallDir 'cliphoop.exe')"

    if (-not $SkipPathUpdate) {
        $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
        $parts = @()
        if ($userPath) {
            $parts = $userPath -split ";" | Where-Object { $_ -and $_.Trim() -ne "" }
        }
        $alreadyInPath = $parts | Where-Object { $_.TrimEnd("\").ToLowerInvariant() -eq $InstallDir.TrimEnd("\").ToLowerInvariant() }
        if (-not $alreadyInPath) {
            $newUserPath = if ($userPath) { "$userPath;$InstallDir" } else { $InstallDir }
            [Environment]::SetEnvironmentVariable("Path", $newUserPath, "User")
            Write-Host "[cliphoop-install] Added $InstallDir to User PATH (restart terminal to pick up)."
        }
    }

    & (Join-Path $InstallDir "cliphoop.exe") doctor --json
    Write-Host "[cliphoop-install] Ready! Next step: cliphoop models download --json"
} finally {
    if (Test-Path $tmpDir) {
        Remove-Item -Path $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
