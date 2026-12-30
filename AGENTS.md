# AGENTS.md

## Repository Overview

This repository provides the official one-line install and uninstall scripts for Fastdrop:
- `install.sh` / `uninstall.sh` — POSIX `sh` scripts for macOS, Linux and Windows (Git Bash / MSYS2).
- `install.ps1` / `uninstall.ps1` — PowerShell scripts for Windows.
- `tests/unit-test.sh` — Local unit-test suite covering install logic.
- `tests/uninstall-unit-test.sh` — Uninstall unit-test suite (executed in CI).
- `.github/workflows/ci.yml` & `.github/workflows/release.yml` — Live multi-platform self tests and release publishing.

## Mandatory Sync Rule: Install & Uninstall Parity

- **Keep uninstall logic in sync with every supported installer across all platforms.**
  Whenever you add, rename or modify an installation method, package manager, binary path, symlink or shortcut on any platform (for example, adding `winget` or `choco` support on Windows, Flatpak/Snap/AUR on Linux or a new macOS packaging method), you MUST update all of the following in the same change:
  1. `uninstall.sh` (detection and removal for macOS, Linux and Windows Git Bash).
  2. `uninstall.ps1` (detection and removal for Windows PowerShell, when touching Windows).
  3. `tests/unit-test.sh` and `tests/uninstall-unit-test.sh` (unit tests for both installing and uninstalling the new method, including multi-installation detection).
  4. `.github/workflows/ci.yml` (live end-to-end install and uninstall assertions on the target OS runner).
  5. `README.md` (and the corresponding installation/uninstall documentation in `fastdrop-sh/website`).

## Uninstaller Requirements

- **Detect all installations**: Always scan every supported installation method on the host OS, list every detected installation clearly and remove them all behind a single confirmation prompt (`[Y/n]`, skipped by `--yes` / `-Yes`).
- **Separate data directory prompt**: Deleting the Fastdrop application data directory must always be a separate confirmation prompt (`[y/N]`) and must never run silently under `--yes` / `-Yes` alone (require explicit `--delete-data` / `-DeleteData` or `FASTDROP_DELETE_DATA=1`).
- **Honor `FASTDROP_DATA_DIR`**: Resolve `FASTDROP_DATA_DIR` first; otherwise match `directories::ProjectDirs::from("", "", "sh.fastdrop").data_dir()` on each OS (`~/Library/Application Support/sh.fastdrop` on macOS, `${XDG_DATA_HOME:-~/.local/share}/sh.fastdrop` on Linux and `%APPDATA%\sh.fastdrop\data` on Windows).
- **Never delete shared directories**: When removing portable Windows binaries from a shared bin directory (such as `%USERPROFILE%\.local\bin`), delete only `fastdrop.exe` and `fastdrop-gui.exe` and leave the folder and `PATH` entry intact.

## Portability & Verification

- Keep `install.sh` and `uninstall.sh` strict POSIX `sh` (`sh -n`, `bash -n` and `shellcheck -s sh` clean).
- Keep `install.ps1` and `uninstall.ps1` compatible with Windows PowerShell 5.1 and PowerShell 7+.
- Before finishing any change, verify syntax and ShellCheck (and run uninstall tests in CI rather than against a developer workstation):
  ```sh
  sh -n install.sh uninstall.sh
  bash -n install.sh uninstall.sh
  shellcheck -s sh install.sh uninstall.sh
  shellcheck tests/unit-test.sh tests/uninstall-unit-test.sh
  ./tests/unit-test.sh
  ```
