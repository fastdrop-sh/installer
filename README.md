# Fastdrop Installer

One-line install and uninstall scripts for [Fastdrop](https://fastdrop.sh/) on macOS, Linux and Windows.

## Quick install

### macOS, Linux and Windows (Git Bash)

```sh
curl -fsSL https://fastdrop.sh/install.sh | sh
```

### Windows (PowerShell)

```powershell
irm https://fastdrop.sh/install.ps1 | iex
```

## Quick uninstall

### macOS, Linux and Windows (Git Bash)

```sh
curl -fsSL https://fastdrop.sh/uninstall.sh | sh
```

### Windows (PowerShell)

```powershell
irm https://fastdrop.sh/uninstall.ps1 | iex
```

## How the installer works

Before changing your system, the installer prints a summary of what it will do and asks for confirmation (`Proceed with installation? [Y/n]`). Press Enter to continue or `n` to cancel.

- **macOS (Apple Silicon):** Uses Homebrew (`brew install --cask fastdrop-sh/tap/fastdrop`) when Homebrew is installed. Otherwise downloads `Fastdrop-<version>-aarch64-apple-darwin.app.zip`, verifies its SHA-256 checksum, moves `Fastdrop.app` to `/Applications` (or `~/Applications`) and symlinks `fastdrop` into a user-writable directory on your `PATH`.
- **Linux (`x86_64`):** Detects Arch (`.pkg.tar.zst`), Debian/Ubuntu and derivatives (`.deb`), or Fedora/RHEL/openSUSE (`.rpm`), verifies the SHA-256 checksum and installs the package with your system package manager.
- **Windows (`x86_64`):** Uses Scoop (`fastdrop-sh/scoop-bucket`) when Scoop is installed. Otherwise downloads `fastdrop-<version>-x86_64-pc-windows-msvc.zip`, verifies its SHA-256 checksum, extracts `fastdrop-gui.exe` and `fastdrop.exe` into a user-writable directory and adds it to your User `PATH`.

## How the uninstaller works

The uninstaller scans for every Fastdrop installation on your system (including multiple simultaneous installations such as Homebrew plus a manual `.app` bundle on macOS, or Scoop plus a portable `.zip` folder on Windows), lists all of them and removes them after a single confirmation prompt (`[Y/n]`).

It then checks for the Fastdrop application data directory (honoring `FASTDROP_DATA_DIR` when set, otherwise the OS default) and asks a separate confirmation prompt (`[y/N]`) before deleting application data. Received files in your `Downloads` folder are never deleted.

## Options

### `install.sh`

Pass options after `sh -s --`:

```sh
curl -fsSL https://fastdrop.sh/install.sh | sh -s -- --yes --version 0.1.0
```

| Flag | Environment variable | Purpose |
| --- | --- | --- |
| `-y`, `--yes` | `FASTDROP_YES=1` | Skip the confirmation prompt. |
| `--version <VER>` | `FASTDROP_VERSION` | Install a specific release version. |
| `--dry-run` | `FASTDROP_DRY_RUN=1` | Print the installation plan without changing anything. |
| `--no-brew` | `FASTDROP_NO_BREW=1` | Use the `.app.zip` fallback on macOS. |
| `--no-scoop` | `FASTDROP_NO_SCOOP=1` | Use the `.zip` fallback on Windows. |
| `--app-dir <DIR>` | `FASTDROP_APP_DIR` | Override the macOS `.app` destination directory. |
| `--bin-dir <DIR>` | `FASTDROP_BIN_DIR` | Override the CLI symlink or Windows install directory. |

### `install.ps1`

```powershell
.\install.ps1 -Yes -Version 0.1.0
```

Supports `-Yes` (`--yes`), `-Version` (`--version`), `-DryRun` (`--dry-run`), `-NoScoop` (`--no-scoop`) and `-InstallDir`, as well as the same `FASTDROP_*` environment variables.

### `uninstall.sh`

```sh
curl -fsSL https://fastdrop.sh/uninstall.sh | sh -s -- --yes --delete-data
```

| Flag | Environment variable | Purpose |
| --- | --- | --- |
| `-y`, `--yes` | `FASTDROP_YES=1` | Skip the application removal confirmation prompt (keeps data unless `--delete-data` is set). |
| `--delete-data` | `FASTDROP_DELETE_DATA=1` | Also delete the Fastdrop application data directory. |
| `--keep-data` | `FASTDROP_KEEP_DATA=1` | Keep the application data directory without prompting. |
| `--dry-run` | `FASTDROP_DRY_RUN=1` | Print detected installations and data directory without changing anything. |
| `--app-dir <DIR>` | `FASTDROP_APP_DIR` | Include a custom macOS `.app` directory in detection. |
| `--bin-dir <DIR>` | `FASTDROP_BIN_DIR` | Include a custom CLI or Windows install directory in detection. |
| `--data-dir <DIR>` | `FASTDROP_DATA_DIR` | Override the Fastdrop application data directory. |

### `uninstall.ps1`

```powershell
.\uninstall.ps1 -Yes -DeleteData
```

Supports `-Yes` (`--yes`), `-DeleteData` (`--delete-data`), `-KeepData` (`--keep-data`), `-DryRun` (`--dry-run`), `-InstallDir` and `-DataDir`, as well as the same `FASTDROP_*` environment variables.

## Self tests

Run the local unit-test suite:

```sh
./tests/unit-test.sh
```

GitHub Actions (`.github/workflows/ci.yml`) runs ShellCheck, unit tests and live install + uninstall tests on Ubuntu 22.04, Fedora 41, Arch Linux, macOS (multi-install Homebrew + `.app.zip`) and Windows (PowerShell and Git Bash, multi-install Scoop + `.zip`). Releases (`.github/workflows/release.yml`) run all self tests before publishing `install.sh`, `install.ps1`, `uninstall.sh`, `uninstall.ps1` and `SHA256SUMS.txt`.
