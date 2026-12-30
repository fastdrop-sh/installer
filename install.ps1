# Fastdrop Windows installer for PowerShell.
# Usage:
#   irm https://fastdrop.sh/install.ps1 | iex
#   .\install.ps1 -Yes
#   .\install.ps1 --yes --version 0.1.0

[CmdletBinding()]
param(
    [Alias('y')]
    [switch]$Yes,
    [string]$Version = "",
    [switch]$DryRun,
    [switch]$NoScoop,
    [string]$InstallDir = "",
    [string]$BaseUrl = "",
    [Alias('h')]
    [switch]$Help,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Show-Usage {
    @"
Fastdrop installer for Windows PowerShell

Usage:
  irm https://fastdrop.sh/install.ps1 | iex
  .\install.ps1 [OPTIONS]

Options:
  -Yes, --yes, -y            Skip the confirmation prompt (also FASTDROP_YES=1)
  -Version, --version <VER>  Install a specific version, e.g. 0.1.0 or v0.1.0
  -DryRun, --dry-run         Print the installation plan and exit without making changes
  -NoScoop, --no-scoop       Install from .zip instead of Scoop (also FASTDROP_NO_SCOOP=1)
  -InstallDir <DIR>          Override .zip install directory (default: %LOCALAPPDATA%\Fastdrop)
  -BaseUrl <URL>             Override download base URL (default: https://downloads.fastdrop.sh)
  -Help, --help, -h          Print this help message
"@ | Write-Host
}

# Support POSIX-style flags (e.g. --yes, --version 0.1.0) in addition to PowerShell switches.
for ($i = 0; $i -lt $ExtraArgs.Count; $i++) {
    $arg = $ExtraArgs[$i]
    switch -Regex ($arg) {
        '^(--yes|-y)$' { $Yes = $true }
        '^--dry-run$' { $DryRun = $true }
        '^--no-scoop$' { $NoScoop = $true }
        '^(--help|-h)$' { $Help = $true }
        '^--version$' {
            if ($i + 1 -ge $ExtraArgs.Count) { throw "--version requires a value" }
            $i++
            $Version = $ExtraArgs[$i]
        }
        '^--version=(.+)$' { $Version = $Matches[1] }
        '^--install-dir$' {
            if ($i + 1 -ge $ExtraArgs.Count) { throw "--install-dir requires a value" }
            $i++
            $InstallDir = $ExtraArgs[$i]
        }
        '^--install-dir=(.+)$' { $InstallDir = $Matches[1] }
        '^--base-url$' {
            if ($i + 1 -ge $ExtraArgs.Count) { throw "--base-url requires a value" }
            $i++
            $BaseUrl = $ExtraArgs[$i]
        }
        '^--base-url=(.+)$' { $BaseUrl = $Matches[1] }
        default { throw "Unknown option: $arg (run with --help for usage)" }
    }
}

if ($Help) {
    Show-Usage
    return
}

if (-not $Yes -and ($env:FASTDROP_YES -eq '1' -or $env:FASTDROP_YES -eq 'true')) { $Yes = $true }
if (-not $DryRun -and ($env:FASTDROP_DRY_RUN -eq '1' -or $env:FASTDROP_DRY_RUN -eq 'true')) { $DryRun = $true }
if (-not $NoScoop -and ($env:FASTDROP_NO_SCOOP -eq '1' -or $env:FASTDROP_NO_SCOOP -eq 'true')) { $NoScoop = $true }
if ([string]::IsNullOrWhiteSpace($Version) -and -not [string]::IsNullOrWhiteSpace($env:FASTDROP_VERSION)) {
    $Version = $env:FASTDROP_VERSION
}
if ([string]::IsNullOrWhiteSpace($InstallDir) -and -not [string]::IsNullOrWhiteSpace($env:FASTDROP_INSTALL_DIR)) {
    $InstallDir = $env:FASTDROP_INSTALL_DIR
}
if ([string]::IsNullOrWhiteSpace($BaseUrl)) {
    if (-not [string]::IsNullOrWhiteSpace($env:FASTDROP_DOWNLOAD_BASE_URL)) {
        $BaseUrl = $env:FASTDROP_DOWNLOAD_BASE_URL
    } else {
        $BaseUrl = "https://downloads.fastdrop.sh"
    }
}
$BaseUrl = $BaseUrl.TrimEnd('/')

$GitHubRepo = if ($env:FASTDROP_GITHUB_REPO) { $env:FASTDROP_GITHUB_REPO } else { "fastdrop-sh/fastdrop" }
$ScoopBucketUrl = "https://github.com/fastdrop-sh/scoop-bucket"

if (-not [Environment]::Is64BitOperatingSystem) {
    throw "Prebuilt Windows packages target 64-bit x86_64 Windows."
}
if ($env:PROCESSOR_ARCHITECTURE -and $env:PROCESSOR_ARCHITECTURE -notin @("AMD64", "EM64T")) {
    Write-Warning "Detected architecture '$env:PROCESSOR_ARCHITECTURE'; Fastdrop Windows builds target x86_64 (AMD64)."
}

try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
    # PowerShell 7+ manages TLS automatically.
}

function Resolve-FastdropVersion {
    param([string]$Requested, [string]$DownloadBase, [string]$Repo)

    $resolved = $Requested.Trim()
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        try {
            $ProgressPreference = 'SilentlyContinue'
            $raw = Invoke-RestMethod -Uri "$DownloadBase/latest.txt" -UseBasicParsing
            $resolved = ("$raw" -split "`r?`n")[0].Trim()
        } catch {
            $resolved = ""
        }
    }
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        try {
            $ProgressPreference = 'SilentlyContinue'
            $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers @{ "User-Agent" = "fastdrop-installer" }
            $resolved = "$($rel.tag_name)".Trim()
        } catch {
            $resolved = ""
        }
    }
    $resolved = $resolved.TrimStart('v')
    if ([string]::IsNullOrWhiteSpace($resolved)) {
        throw "Could not determine the latest Fastdrop version from $DownloadBase/latest.txt or GitHub Releases. Pass -Version <version>."
    }
    return $resolved
}

function Confirm-FastdropInstall {
    param([bool]$IsDryRun, [bool]$SkipPrompt)

    if ($IsDryRun) {
        Write-Host ""
        Write-Host "Dry run complete; no changes were made."
        return $false
    }
    if ($SkipPrompt) {
        return $true
    }

    Write-Host ""
    $reply = Read-Host "Proceed with installation? [Y/n]"
    if ([string]::IsNullOrWhiteSpace($reply) -or $reply.Trim() -match '^(y|yes)$') {
        return $true
    }
    Write-Host "Installation cancelled."
    return $false
}

function Test-DirectoryWritable {
    param([string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Container)) { return $false }
        $probe = Join-Path $Path (".fastdrop-write-test-" + [guid]::NewGuid().ToString("N"))
        New-Item -ItemType File -Path $probe -Force | Out-Null
        Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
        return $true
    } catch {
        return $false
    }
}

function Select-WindowsInstallDir {
    param([string]$Override)
    if (-not [string]::IsNullOrWhiteSpace($Override)) {
        return $Override
    }

    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    $entries = @()
    if ($userPath) {
        $entries = $userPath -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
    }

    # Prefer an existing Fastdrop directory or dedicated user bin folder already in User PATH.
    foreach ($entry in $entries) {
        $trimmed = $entry.TrimEnd('\')
        if ($trimmed -match '(?i)(\\Fastdrop|\\\.local\\bin|\\bin)$' -and (Test-DirectoryWritable $trimmed)) {
            return $trimmed
        }
    }

    return (Join-Path $env:LOCALAPPDATA "Fastdrop")
}

function Get-ExpectedSha256 {
    param([string]$ChecksumsPath, [string]$AssetName)
    foreach ($line in Get-Content -LiteralPath $ChecksumsPath) {
        $trimmed = $line.Trim()
        if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
        $parts = $trimmed -split '\s+', 2
        if ($parts.Count -eq 2) {
            $name = Split-Path -Leaf ($parts[1].TrimStart('*'))
            if ($name -eq $AssetName) {
                return $parts[0].ToLowerInvariant()
            }
        }
    }
    throw "Checksum for $AssetName not found in SHA256SUMS.txt."
}

$resolvedVersion = Resolve-FastdropVersion -Requested $Version -DownloadBase $BaseUrl -Repo $GitHubRepo
$tag = "v$resolvedVersion"

$hasScoop = (-not $NoScoop) -and [bool](Get-Command scoop -ErrorAction SilentlyContinue)

if ($hasScoop) {
    $alreadyInstalled = $false
    try {
        $listOut = & scoop list fastdrop 2>$null | Out-String
        $global:LASTEXITCODE = 0
        if ($listOut -match '(?i)\bfastdrop\b') {
            $alreadyInstalled = $true
        }
    } catch {
        $global:LASTEXITCODE = 0
        $alreadyInstalled = $false
    }

    Write-Host "Fastdrop installation plan:"
    Write-Host "  Platform:  Windows (x86_64, PowerShell)"
    Write-Host "  Method:    Scoop ($ScoopBucketUrl)"
    if ($alreadyInstalled) {
        Write-Host "  Action:    scoop update fastdrop"
    } else {
        Write-Host "  Action:    scoop bucket add fastdrop $ScoopBucketUrl; scoop install fastdrop"
    }
    Write-Host "  Installs:  fastdrop-gui.exe (Start Menu shortcut) and fastdrop.exe on PATH"

    if (-not (Confirm-FastdropInstall -IsDryRun:$DryRun -SkipPrompt:$Yes)) {
        return
    }

    if ($alreadyInstalled) {
        & scoop update fastdrop
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    } else {
        $buckets = (& scoop bucket list 2>$null | Out-String)
        if ($buckets -notmatch '(?im)^\s*fastdrop\b') {
            & scoop bucket add fastdrop $ScoopBucketUrl
            if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
        }
        & scoop install fastdrop
        if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
    }

    Write-Host ""
    Write-Host "Fastdrop installed via Scoop."
    if (Get-Command fastdrop -ErrorAction SilentlyContinue) {
        & fastdrop --version
    }
    return
}

$asset = "fastdrop-$resolvedVersion-x86_64-pc-windows-msvc.zip"
$zipUrl = "$BaseUrl/$tag/$asset"
$sumsUrl = "$BaseUrl/$tag/SHA256SUMS.txt"
$destDir = Select-WindowsInstallDir -Override $InstallDir

$userPathRaw = [Environment]::GetEnvironmentVariable("Path", "User")
$userPathEntries = @()
if ($userPathRaw) {
    $userPathEntries = $userPathRaw -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }
}
$needsPathUpdate = -not ($userPathEntries | Where-Object { $_.TrimEnd('\') -ieq $destDir.TrimEnd('\') })

Write-Host "Fastdrop installation plan:"
Write-Host "  Platform:  Windows (x86_64, PowerShell)"
Write-Host "  Version:   $tag"
Write-Host "  Method:    Portable .zip archive (Scoop not used)"
Write-Host "  Download:  $zipUrl"
Write-Host "  Verify:    SHA-256 against $sumsUrl"
Write-Host "  Extract:   $destDir (fastdrop-gui.exe and fastdrop.exe)"
if ($needsPathUpdate) {
    Write-Host "  PATH:      Add $destDir to User PATH"
}
Write-Host "  Shortcut:  Start Menu shortcut for Fastdrop"

if (-not (Confirm-FastdropInstall -IsDryRun:$DryRun -SkipPrompt:$Yes)) {
    return
}

$tmpDir = Join-Path ([System.IO.Path]::GetTempPath()) ("fastdrop-install-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmpDir -Force | Out-Null

try {
    $zipPath = Join-Path $tmpDir $asset
    $sumsPath = Join-Path $tmpDir "SHA256SUMS.txt"
    $ProgressPreference = 'SilentlyContinue'

    Write-Host "Downloading $asset..."
    Invoke-WebRequest -Uri $zipUrl -OutFile $zipPath -UseBasicParsing
    Invoke-WebRequest -Uri $sumsUrl -OutFile $sumsPath -UseBasicParsing

    $expectedSha = Get-ExpectedSha256 -ChecksumsPath $sumsPath -AssetName $asset
    $actualSha = (Get-FileHash -LiteralPath $zipPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actualSha -ne $expectedSha) {
        throw "SHA-256 verification failed for $asset (expected $expectedSha, got $actualSha)."
    }
    Write-Host "Verified SHA-256 for $asset."

    New-Item -ItemType Directory -Path $destDir -Force | Out-Null
    Write-Host "Extracting $asset to $destDir..."
    Expand-Archive -LiteralPath $zipPath -DestinationPath $destDir -Force

    if ($needsPathUpdate) {
        $newPath = (($userPathEntries + $destDir) -join ';')
        [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
        if ($env:PATH -notlike "*$destDir*") {
            $env:PATH = "$destDir;$env:PATH"
        }
    }

    try {
        $programsDir = [Environment]::GetFolderPath("Programs")
        if (-not [string]::IsNullOrWhiteSpace($programsDir) -and (Test-Path -LiteralPath $programsDir)) {
            $shortcutPath = Join-Path $programsDir "Fastdrop.lnk"
            $wsh = New-Object -ComObject WScript.Shell
            $sc = $wsh.CreateShortcut($shortcutPath)
            $sc.TargetPath = Join-Path $destDir "fastdrop-gui.exe"
            $sc.WorkingDirectory = $destDir
            $sc.Description = "Fastdrop peer-to-peer file and clipboard sharing"
            $sc.Save()
        }
    } catch {
        Write-Warning "Could not create Start Menu shortcut: $_"
    }

    Write-Host ""
    Write-Host "Fastdrop $tag installed to $destDir."
    if ($needsPathUpdate) {
        Write-Host "Added $destDir to your User PATH (open a new terminal if 'fastdrop' is not immediately found)."
    }
    $cliExe = Join-Path $destDir "fastdrop.exe"
    if (Test-Path -LiteralPath $cliExe) {
        & $cliExe --version
    }
} finally {
    Remove-Item -LiteralPath $tmpDir -Recurse -Force -ErrorAction SilentlyContinue
}
