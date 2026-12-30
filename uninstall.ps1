# Fastdrop Windows uninstaller for PowerShell.
# Usage:
#   irm https://fastdrop.sh/uninstall.ps1 | iex
#   .\uninstall.ps1 -Yes
#   .\uninstall.ps1 -Yes -DeleteData

[CmdletBinding()]
param(
    [Alias('y')]
    [switch]$Yes,
    [switch]$DeleteData,
    [switch]$KeepData,
    [switch]$DryRun,
    [string]$InstallDir = "",
    [string]$DataDir = "",
    [Alias('h')]
    [switch]$Help,
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$ExtraArgs = @()
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Show-Usage {
    @"
Fastdrop uninstaller for Windows PowerShell

Usage:
  irm https://fastdrop.sh/uninstall.ps1 | iex
  .\uninstall.ps1 [OPTIONS]

Options:
  -Yes, --yes, -y            Skip the application removal prompt (also FASTDROP_YES=1)
  -DeleteData, --delete-data Also delete the application data directory (also FASTDROP_DELETE_DATA=1)
  -KeepData, --keep-data     Keep the application data directory without prompting
  -DryRun, --dry-run         Print detected installations and data directory without making changes
  -InstallDir <DIR>          Include a custom portable install directory in detection
  -DataDir <DIR>             Override the Fastdrop application data directory (also FASTDROP_DATA_DIR)
  -Help, --help, -h          Print this help message
"@ | Write-Host
}

for ($i = 0; $i -lt $ExtraArgs.Count; $i++) {
    $arg = $ExtraArgs[$i]
    switch -Regex ($arg) {
        '^(--yes|-y)$' { $Yes = $true }
        '^--delete-data$' { $DeleteData = $true }
        '^--keep-data$' { $KeepData = $true }
        '^--dry-run$' { $DryRun = $true }
        '^(--help|-h)$' { $Help = $true }
        '^(--install-dir|--bin-dir)$' {
            if ($i + 1 -ge $ExtraArgs.Count) { throw "$arg requires a value" }
            $i++
            $InstallDir = $ExtraArgs[$i]
        }
        '^(--install-dir|--bin-dir)=(.+)$' { $InstallDir = $Matches[2] }
        '^--data-dir$' {
            if ($i + 1 -ge $ExtraArgs.Count) { throw "--data-dir requires a value" }
            $i++
            $DataDir = $ExtraArgs[$i]
        }
        '^--data-dir=(.+)$' { $DataDir = $Matches[1] }
        default { throw "Unknown option: $arg (run with --help for usage)" }
    }
}

if ($Help) {
    Show-Usage
    return
}

if (-not $Yes -and ($env:FASTDROP_YES -eq '1' -or $env:FASTDROP_YES -eq 'true')) { $Yes = $true }
if (-not $DeleteData -and ($env:FASTDROP_DELETE_DATA -eq '1' -or $env:FASTDROP_DELETE_DATA -eq 'true')) { $DeleteData = $true }
if (-not $KeepData -and ($env:FASTDROP_KEEP_DATA -eq '1' -or $env:FASTDROP_KEEP_DATA -eq 'true')) { $KeepData = $true }
if (-not $DryRun -and ($env:FASTDROP_DRY_RUN -eq '1' -or $env:FASTDROP_DRY_RUN -eq 'true')) { $DryRun = $true }

if ($DeleteData -and $KeepData) {
    throw "Cannot combine -DeleteData and -KeepData."
}

if ([string]::IsNullOrWhiteSpace($InstallDir)) {
    if (-not [string]::IsNullOrWhiteSpace($env:FASTDROP_INSTALL_DIR)) {
        $InstallDir = $env:FASTDROP_INSTALL_DIR
    } elseif (-not [string]::IsNullOrWhiteSpace($env:FASTDROP_BIN_DIR)) {
        $InstallDir = $env:FASTDROP_BIN_DIR
    }
}
if ([string]::IsNullOrWhiteSpace($DataDir) -and -not [string]::IsNullOrWhiteSpace($env:FASTDROP_DATA_DIR)) {
    $DataDir = $env:FASTDROP_DATA_DIR
}

function Normalize-PathKey {
    param([string]$Path)
    try {
        return [System.IO.Path]::GetFullPath($Path).TrimEnd('\').ToLowerInvariant()
    } catch {
        return $Path.TrimEnd('\').ToLowerInvariant()
    }
}

function Test-ScoopPath {
    param([string]$Path)
    $norm = Normalize-PathKey $Path
    return ($norm -like '*\scoop\shims') -or
           ($norm -like '*\scoop\shims\*') -or
           ($norm -like '*\scoop\apps\fastdrop') -or
           ($norm -like '*\scoop\apps\fastdrop\*')
}

function Test-DedicatedFastdropDir {
    param([string]$Path)
    $leaf = Split-Path -Leaf ($Path.TrimEnd('\'))
    if ($leaf -ieq "Fastdrop") {
        return $true
    }
    $items = @(Get-ChildItem -LiteralPath $Path -Force -ErrorAction SilentlyContinue)
    foreach ($item in $items) {
        if ($item.Name -notmatch '^(?i)(fastdrop(\.exe)?|fastdrop-gui(\.exe)?|license(\.txt)?|readme(\.md)?)$') {
            return $false
        }
    }
    return $true
}

function Get-ExeVersion {
    param([string]$ExePath)
    try {
        if (Test-Path -LiteralPath $ExePath -PathType Leaf) {
            $out = (& $ExePath --version 2>$null | Out-String).Trim()
            if (-not [string]::IsNullOrWhiteSpace($out)) {
                $parts = $out -split '\s+'
                return $parts[-1]
            }
        }
    } catch {
        # Ignore version probe errors.
    }
    return ""
}

function Remove-UserPathEntry {
    param([string]$DirPath)
    $targetKey = Normalize-PathKey $DirPath
    $userPath = [Environment]::GetEnvironmentVariable("Path", "User")
    if (-not [string]::IsNullOrWhiteSpace($userPath)) {
        $kept = @(
            $userPath -split ';' |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Normalize-PathKey $_) -ne $targetKey }
        )
        [Environment]::SetEnvironmentVariable("Path", ($kept -join ';'), "User")
    }
    if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
        $keptProc = @(
            $env:PATH -split ';' |
            Where-Object { -not [string]::IsNullOrWhiteSpace($_) -and (Normalize-PathKey $_) -ne $targetKey }
        )
        $env:PATH = $keptProc -join ';'
    }
}

$installations = New-Object System.Collections.Generic.List[object]

# 1. Detect Scoop installation
if (Get-Command scoop -ErrorAction SilentlyContinue) {
    $scoopFound = $false
    $scoopVersion = ""
    try {
        $listOut = (& scoop list fastdrop 2>$null | Out-String)
        $global:LASTEXITCODE = 0
        if ($listOut -match '(?im)^\s*fastdrop\s+([^\s]+)') {
            $scoopFound = $true
            $scoopVersion = $Matches[1]
        } elseif ($listOut -match '(?i)\bfastdrop\b') {
            $scoopFound = $true
        }
    } catch {
        $global:LASTEXITCODE = 0
        $scoopFound = $false
    }

    if ($scoopFound) {
        $installations.Add([pscustomobject]@{
            Kind    = "scoop"
            Target  = "fastdrop"
            Version = $scoopVersion
            Mode    = "scoop"
            Label   = if ($scoopVersion) { "Scoop package: fastdrop ($scoopVersion)" } else { "Scoop package: fastdrop" }
            Action  = "scoop uninstall fastdrop"
        })
    }
}

# 2. Detect portable .zip installations
$candidateDirs = New-Object System.Collections.Generic.List[string]
if (-not [string]::IsNullOrWhiteSpace($InstallDir)) {
    $candidateDirs.Add($InstallDir)
}
if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
    $candidateDirs.Add((Join-Path $env:LOCALAPPDATA "Fastdrop"))
}

$userPathRaw = [Environment]::GetEnvironmentVariable("Path", "User")
if (-not [string]::IsNullOrWhiteSpace($userPathRaw)) {
    foreach ($entry in ($userPathRaw -split ';')) {
        if (-not [string]::IsNullOrWhiteSpace($entry)) {
            $candidateDirs.Add($entry)
        }
    }
}
if (-not [string]::IsNullOrWhiteSpace($env:PATH)) {
    foreach ($entry in ($env:PATH -split ';')) {
        if (-not [string]::IsNullOrWhiteSpace($entry)) {
            $candidateDirs.Add($entry)
        }
    }
}

$seenDirs = @{}
$winDirKey = if ($env:WINDIR) { Normalize-PathKey $env:WINDIR } else { "" }

foreach ($rawDir in $candidateDirs) {
    $trimmed = $rawDir.Trim().TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($trimmed)) { continue }
    $key = Normalize-PathKey $trimmed
    if ($seenDirs.ContainsKey($key)) { continue }
    $seenDirs[$key] = $true

    if ($winDirKey -and ($key -eq $winDirKey -or $key.StartsWith("$winDirKey\"))) { continue }
    if (Test-ScoopPath $trimmed) { continue }
    if (-not (Test-Path -LiteralPath $trimmed -PathType Container)) { continue }

    $cliPath = Join-Path $trimmed "fastdrop.exe"
    $guiPath = Join-Path $trimmed "fastdrop-gui.exe"
    if ((Test-Path -LiteralPath $cliPath -PathType Leaf) -or (Test-Path -LiteralPath $guiPath -PathType Leaf)) {
        $ver = Get-ExeVersion $cliPath
        $verSuffix = if ($ver) { " ($ver)" } else { "" }
        if (Test-DedicatedFastdropDir $trimmed) {
            $installations.Add([pscustomobject]@{
                Kind    = "portable_dir"
                Target  = $trimmed
                Version = $ver
                Mode    = "dir"
                Label   = "Portable Windows directory: $trimmed$verSuffix"
                Action  = "remove $trimmed and prune from User PATH"
            })
        } else {
            $installations.Add([pscustomobject]@{
                Kind    = "portable_files"
                Target  = $trimmed
                Version = $ver
                Mode    = "files"
                Label   = "Portable Windows binaries in shared folder: $trimmed$verSuffix"
                Action  = "remove fastdrop.exe and fastdrop-gui.exe from $trimmed"
            })
        }
    }
}

# 3. Detect Start Menu shortcut created by portable install
$programsDir = [Environment]::GetFolderPath("Programs")
if (-not [string]::IsNullOrWhiteSpace($programsDir)) {
    $shortcutPath = Join-Path $programsDir "Fastdrop.lnk"
    if (Test-Path -LiteralPath $shortcutPath -PathType Leaf) {
        $installations.Add([pscustomobject]@{
            Kind    = "shortcut"
            Target  = $shortcutPath
            Version = ""
            Mode    = "file"
            Label   = "Windows Start Menu shortcut: $shortcutPath"
            Action  = "remove $shortcutPath"
        })
    }
}

# Resolve application data directory
$dataDirSource = "OS default"
$dataDirParentCleanup = ""
if (-not [string]::IsNullOrWhiteSpace($DataDir)) {
    $dataDirPath = $DataDir.Trim().TrimEnd('\')
    $dataDirSource = "FASTDROP_DATA_DIR"
} else {
    $appDataRoot = if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        $env:APPDATA
    } else {
        Join-Path $env:USERPROFILE "AppData\Roaming"
    }
    $dataDirParentCleanup = Join-Path $appDataRoot "sh.fastdrop"
    $dataDirPath = Join-Path $dataDirParentCleanup "data"
}

# Print plan
if ($installations.Count -eq 0) {
    Write-Host "No Fastdrop application installations were found."
} else {
    if ($installations.Count -eq 1) {
        Write-Host "Found 1 Fastdrop installation:"
    } else {
        Write-Host "Found $($installations.Count) Fastdrop installations:"
    }
    for ($idx = 0; $idx -lt $installations.Count; $idx++) {
        $inst = $installations[$idx]
        Write-Host "  $($idx + 1). $($inst.Label)"
        Write-Host "     Action: $($inst.Action)"
    }
}

if ($DryRun) {
    Write-Host ""
    Write-Host "Application data directory ($dataDirSource):"
    if (Test-Path -LiteralPath $dataDirPath -PathType Container) {
        Write-Host "  $dataDirPath (exists; would prompt separately)"
    } else {
        Write-Host "  $dataDirPath (not found)"
    }
    Write-Host ""
    Write-Host "Dry run complete; no changes were made."
    return
}

# Stage 1: Single confirmation prompt for removing all detected installations
if ($installations.Count -gt 0) {
    $proceedApps = $Yes
    if (-not $proceedApps) {
        $promptText = if ($installations.Count -gt 1) {
            "Remove all $($installations.Count) Fastdrop installations? [Y/n]"
        } else {
            "Remove Fastdrop? [Y/n]"
        }
        Write-Host ""
        $reply = Read-Host $promptText
        if ([string]::IsNullOrWhiteSpace($reply) -or $reply.Trim() -match '^(y|yes)$') {
            $proceedApps = $true
        }
    }

    if (-not $proceedApps) {
        Write-Host "Uninstall cancelled."
        return
    }

    Write-Host ""
    foreach ($inst in $installations) {
        switch ($inst.Kind) {
            "scoop" {
                Write-Host "Uninstalling Scoop package $($inst.Target)..."
                & scoop uninstall $inst.Target
                if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
            }
            "portable_dir" {
                Write-Host "Removing $($inst.Target)..."
                Remove-Item -LiteralPath $inst.Target -Recurse -Force
                Remove-UserPathEntry $inst.Target
            }
            "portable_files" {
                Write-Host "Removing Fastdrop binaries from $($inst.Target)..."
                foreach ($bin in @("fastdrop.exe", "fastdrop-gui.exe")) {
                    $p = Join-Path $inst.Target $bin
                    if (Test-Path -LiteralPath $p -PathType Leaf) {
                        Remove-Item -LiteralPath $p -Force
                    }
                }
            }
            "shortcut" {
                Write-Host "Removing $($inst.Target)..."
                Remove-Item -LiteralPath $inst.Target -Force
            }
        }
    }

    Write-Host ""
    Write-Host "Fastdrop application removal complete."
}

# Stage 2: Separate confirmation prompt for deleting the application data directory
if (-not (Test-Path -LiteralPath $dataDirPath -PathType Container)) {
    Write-Host ""
    Write-Host "Application data directory not found ($dataDirPath); nothing to delete."
    return
}

Write-Host ""
Write-Host "Application data directory ($dataDirSource):"
Write-Host "  $dataDirPath"
Write-Host "  Deleting this directory removes Fastdrop device metadata, transfer history, settings and logs."
Write-Host "  Received files in your Downloads folder are not deleted."

$shouldDeleteData = $false
if ($KeepData) {
    Write-Host "Keeping application data directory ($dataDirPath)."
} elseif ($DeleteData) {
    $shouldDeleteData = $true
} elseif ($Yes) {
    Write-Host ""
    Write-Host "Keeping application data directory: $dataDirPath"
    Write-Host "Re-run with -DeleteData (or FASTDROP_DELETE_DATA=1) to delete it."
} else {
    Write-Host ""
    $dataReply = Read-Host "Delete application data directory ($dataDirPath)? [y/N]"
    if (-not [string]::IsNullOrWhiteSpace($dataReply) -and $dataReply.Trim() -match '^(y|yes)$') {
        $shouldDeleteData = $true
    } else {
        Write-Host "Keeping application data directory ($dataDirPath)."
    }
}

if ($shouldDeleteData) {
    Write-Host "Removing $dataDirPath..."
    Remove-Item -LiteralPath $dataDirPath -Recurse -Force
    if (-not [string]::IsNullOrWhiteSpace($dataDirParentCleanup) -and (Test-Path -LiteralPath $dataDirParentCleanup -PathType Container)) {
        $remaining = @(Get-ChildItem -LiteralPath $dataDirParentCleanup -Force -ErrorAction SilentlyContinue)
        if ($remaining.Count -eq 0) {
            Remove-Item -LiteralPath $dataDirParentCleanup -Force -ErrorAction SilentlyContinue
        }
    }
    Write-Host "Deleted application data directory."
}
