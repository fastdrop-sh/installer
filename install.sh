#!/bin/sh
# Fastdrop cross-platform installer for macOS, Linux and Windows (Git Bash / MSYS2).
# Usage:
#   curl -fsSL https://fastdrop.sh/install.sh | sh
#   curl -fsSL https://fastdrop.sh/install.sh | sh -s -- --yes
#   curl -fsSL https://fastdrop.sh/install.sh | sh -s -- --version 0.1.0
set -eu

main() {
    DOWNLOAD_BASE="${FASTDROP_DOWNLOAD_BASE_URL:-https://downloads.fastdrop.sh}"
    DOWNLOAD_BASE="${DOWNLOAD_BASE%/}"
    GITHUB_REPO="${FASTDROP_GITHUB_REPO:-fastdrop-sh/fastdrop}"
    HOMEBREW_TAP="fastdrop-sh/tap"
    HOMEBREW_CASK="fastdrop-sh/tap/fastdrop"
    SCOOP_BUCKET_URL="https://github.com/fastdrop-sh/scoop-bucket"

    ASSUME_YES="${FASTDROP_YES:-0}"
    DRY_RUN="${FASTDROP_DRY_RUN:-0}"
    NO_BREW="${FASTDROP_NO_BREW:-0}"
    NO_SCOOP="${FASTDROP_NO_SCOOP:-0}"
    REQ_VERSION="${FASTDROP_VERSION:-}"
    APP_DIR_OVERRIDE="${FASTDROP_APP_DIR:-}"
    BIN_DIR_OVERRIDE="${FASTDROP_BIN_DIR:-}"
    DISTRO_OVERRIDE="${FASTDROP_DISTRO:-}"
    TMP_DIR=""

    parse_args "$@"

    detect_platform
    resolve_version

    case "$OS_KIND" in
        macos)
            install_macos
            ;;
        linux)
            install_linux
            ;;
        windows)
            install_windows
            ;;
        *)
            die "Unsupported operating system: ${OS_RAW}"
            ;;
    esac
}

usage() {
    cat <<'EOF'
Fastdrop installer (macOS, Linux and Windows Git Bash)

Usage:
  install.sh [OPTIONS]
  curl -fsSL https://fastdrop.sh/install.sh | sh -s -- [OPTIONS]

Options:
  -y, --yes               Skip the confirmation prompt (also FASTDROP_YES=1)
      --version <VER>     Install a specific version, e.g. 0.1.0 or v0.1.0
      --dry-run           Print the installation plan and exit without making changes
      --no-brew           On macOS, install from .app.zip instead of Homebrew
      --no-scoop          On Windows, install from .zip instead of Scoop
      --app-dir <DIR>     Override macOS .app install directory (default: /Applications)
      --bin-dir <DIR>     Override CLI symlink or Windows install directory
      --base-url <URL>    Override download base URL (default: https://downloads.fastdrop.sh)
  -h, --help              Print this help message
EOF
}

log() {
    printf '%s\n' "$*"
}

warn() {
    printf 'warning: %s\n' "$*" >&2
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

cleanup() {
    if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
        rm -rf "$TMP_DIR"
    fi
}

make_tmp_dir() {
    TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/fastdrop-install.XXXXXX")"
    # Allow package managers (such as apt's _apt sandbox user) to read downloaded files.
    chmod 755 "$TMP_DIR"
    trap cleanup EXIT INT TERM HUP
}

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            -y|--yes)
                ASSUME_YES=1
                shift
                ;;
            --dry-run)
                DRY_RUN=1
                shift
                ;;
            --no-brew)
                NO_BREW=1
                shift
                ;;
            --no-scoop)
                NO_SCOOP=1
                shift
                ;;
            --version)
                [ "$#" -ge 2 ] || die "--version requires a value"
                REQ_VERSION="$2"
                shift 2
                ;;
            --version=*)
                REQ_VERSION="${1#--version=}"
                shift
                ;;
            --app-dir)
                [ "$#" -ge 2 ] || die "--app-dir requires a value"
                APP_DIR_OVERRIDE="$2"
                shift 2
                ;;
            --app-dir=*)
                APP_DIR_OVERRIDE="${1#--app-dir=}"
                shift
                ;;
            --bin-dir)
                [ "$#" -ge 2 ] || die "--bin-dir requires a value"
                BIN_DIR_OVERRIDE="$2"
                shift 2
                ;;
            --bin-dir=*)
                BIN_DIR_OVERRIDE="${1#--bin-dir=}"
                shift
                ;;
            --base-url)
                [ "$#" -ge 2 ] || die "--base-url requires a value"
                DOWNLOAD_BASE="${2%/}"
                shift 2
                ;;
            --base-url=*)
                DOWNLOAD_BASE="${1#--base-url=}"
                DOWNLOAD_BASE="${DOWNLOAD_BASE%/}"
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                die "Unknown option: $1 (run with --help for usage)"
                ;;
        esac
    done
}

fetch_text() {
    _url="$1"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$_url"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO- "$_url"
    else
        die "Either curl or wget is required to download Fastdrop."
    fi
}

fetch_to_file() {
    _url="$1"
    _dest="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL "$_url" -o "$_dest"
    elif command -v wget >/dev/null 2>&1; then
        wget -qO "$_dest" "$_url"
    else
        die "Either curl or wget is required to download Fastdrop."
    fi
}

detect_platform() {
    OS_RAW="${FASTDROP_OS:-$(uname -s)}"
    ARCH_RAW="${FASTDROP_ARCH:-$(uname -m)}"

    case "$OS_RAW" in
        Darwin)
            OS_KIND="macos"
            ;;
        Linux)
            OS_KIND="linux"
            ;;
        MINGW*|MSYS*|CYGWIN*)
            OS_KIND="windows"
            ;;
        *)
            OS_KIND="unknown"
            ;;
    esac

    case "$ARCH_RAW" in
        arm64|aarch64)
            ARCH_NORM="arm64"
            ;;
        x86_64|amd64|AMD64)
            ARCH_NORM="x86_64"
            ;;
        *)
            ARCH_NORM="$ARCH_RAW"
            ;;
    esac
}

resolve_version() {
    _ver=""
    if [ -n "$REQ_VERSION" ]; then
        _ver="$REQ_VERSION"
    else
        _ver="$(fetch_text "${DOWNLOAD_BASE}/latest.txt" 2>/dev/null | head -n 1 | tr -d '\r\n ' || true)"
        if [ -z "$_ver" ]; then
            _api="https://api.github.com/repos/${GITHUB_REPO}/releases/latest"
            _ver="$(fetch_text "$_api" 2>/dev/null | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1 || true)"
        fi
    fi

    _ver="${_ver#v}"
    if [ -z "$_ver" ]; then
        die "Could not determine the latest Fastdrop version from ${DOWNLOAD_BASE}/latest.txt or GitHub Releases. Pass --version <version> to specify one."
    fi
    VERSION="$_ver"
    TAG="v${VERSION}"
}

compute_sha256() {
    _file="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$_file" | awk '{print $1}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$_file" | awk '{print $1}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$_file" | awk '{print $NF}'
    else
        die "No SHA-256 tool found (expected sha256sum, shasum or openssl)."
    fi
}

verify_sha256() {
    _file="$1"
    _sums="$2"
    _asset="$3"

    _expected="$(awk -v target="$_asset" '
        {
            name = $2
            sub(/^\*/, "", name)
            sub(/^.*\//, "", name)
            if (name == target) {
                print tolower($1)
                exit
            }
        }
    ' "$_sums")"

    if [ -z "$_expected" ]; then
        die "Checksum for ${_asset} not found in SHA256SUMS.txt."
    fi

    _actual="$(compute_sha256 "$_file" | tr '[:upper:]' '[:lower:]')"
    if [ "$_actual" != "$_expected" ]; then
        die "SHA-256 verification failed for ${_asset} (expected ${_expected}, got ${_actual})."
    fi
    log "Verified SHA-256 for ${_asset}."
}

confirm_install() {
    if [ "$DRY_RUN" = "1" ] || [ "$DRY_RUN" = "true" ]; then
        log ""
        log "Dry run complete; no changes were made."
        exit 0
    fi

    if [ "$ASSUME_YES" = "1" ] || [ "$ASSUME_YES" = "true" ]; then
        return 0
    fi

    printf '\nProceed with installation? [Y/n] '
    _reply=""
    if [ "${FASTDROP_STDIN_CONFIRM:-0}" = "1" ]; then
        if ! IFS= read -r _reply; then
            _reply=""
        fi
    elif [ -r /dev/tty ]; then
        if ! IFS= read -r _reply </dev/tty; then
            _reply=""
        fi
    elif [ -t 0 ]; then
        if ! IFS= read -r _reply; then
            _reply=""
        fi
    else
        printf '\n' >&2
        die "No interactive terminal available for confirmation. Re-run with --yes (or FASTDROP_YES=1)."
    fi

    case "$_reply" in
        ""|y|Y|yes|YES|Yes)
            return 0
            ;;
        *)
            log "Installation cancelled."
            exit 0
            ;;
    esac
}

dir_in_path() {
    _needle="$1"
    case ":${PATH}:" in
        *":${_needle}:"*) return 0 ;;
        *) return 1 ;;
    esac
}

pick_writable_bin_dir() {
    _default_fallback="$1"
    NEEDS_PATH_NOTE=0

    if [ -n "$BIN_DIR_OVERRIDE" ]; then
        SELECTED_BIN_DIR="$BIN_DIR_OVERRIDE"
        if ! dir_in_path "$SELECTED_BIN_DIR"; then
            NEEDS_PATH_NOTE=1
        fi
        return 0
    fi

    # 1. Prefer standard user-writable directories already in PATH.
    for _cand in "/usr/local/bin" "/opt/homebrew/bin" "${HOME}/.local/bin" "${HOME}/bin"; do
        if dir_in_path "$_cand" && [ -d "$_cand" ] && [ -w "$_cand" ]; then
            SELECTED_BIN_DIR="$_cand"
            return 0
        fi
    done

    # 2. Scan remaining PATH entries for an existing user-writable directory.
    _old_ifs="$IFS"
    IFS=":"
    for _entry in $PATH; do
        IFS="$_old_ifs"
        [ -n "$_entry" ] || continue
        case "$_entry" in
            .|..|/tmp|/tmp/*|/var/tmp|/var/tmp/*|/c/Windows*|/C/Windows*|/usr/bin|/bin|/sbin|/usr/sbin|/mingw*)
                continue
                ;;
        esac
        if [ -d "$_entry" ] && [ -w "$_entry" ]; then
            SELECTED_BIN_DIR="$_entry"
            return 0
        fi
    done
    IFS="$_old_ifs"

    # 3. Fall back to a user-owned directory and notify/configure PATH.
    SELECTED_BIN_DIR="$_default_fallback"
    if ! dir_in_path "$SELECTED_BIN_DIR"; then
        NEEDS_PATH_NOTE=1
    fi
}

run_privileged() {
    if [ "$(id -u)" -eq 0 ]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    else
        die "Root privileges are required to run: $* (sudo not found)."
    fi
}

# ---------------------------------------------------------------------------
# macOS
# ---------------------------------------------------------------------------

install_macos() {
    if [ "$ARCH_NORM" != "arm64" ]; then
        die "Prebuilt macOS packages target Apple Silicon (arm64); detected ${ARCH_RAW}."
    fi

    if [ "$NO_BREW" != "1" ] && [ "$NO_BREW" != "true" ] && command -v brew >/dev/null 2>&1; then
        install_macos_brew
    else
        install_macos_zip
    fi
}

install_macos_brew() {
    _brew_action="install"
    _brew_cmd="brew install --cask ${HOMEBREW_CASK}"
    if brew list --cask fastdrop >/dev/null 2>&1; then
        _brew_action="upgrade"
        _brew_cmd="brew upgrade --cask fastdrop"
    fi

    log "Fastdrop installation plan:"
    log "  Platform:  macOS (Apple Silicon)"
    log "  Method:    Homebrew Cask (${HOMEBREW_TAP})"
    log "  Action:    ${_brew_cmd}"
    log "  Installs:  /Applications/Fastdrop.app and fastdrop CLI on PATH"

    confirm_install

    if [ "$_brew_action" = "upgrade" ]; then
        brew update
        brew upgrade --cask fastdrop
    else
        brew install --cask "$HOMEBREW_CASK"
    fi

    log ""
    log "Fastdrop installed via Homebrew."
    if command -v fastdrop >/dev/null 2>&1; then
        fastdrop --version || true
    fi
}

install_macos_zip() {
    _asset="Fastdrop-${VERSION}-aarch64-apple-darwin.app.zip"
    _url="${DOWNLOAD_BASE}/${TAG}/${_asset}"
    _sums_url="${DOWNLOAD_BASE}/${TAG}/SHA256SUMS.txt"

    _use_sudo_app=0
    if [ -n "$APP_DIR_OVERRIDE" ]; then
        _app_dir="$APP_DIR_OVERRIDE"
    elif [ -d "/Applications" ] && [ -w "/Applications" ]; then
        _app_dir="/Applications"
    elif [ -d "/Applications" ] && command -v sudo >/dev/null 2>&1; then
        _app_dir="/Applications"
        _use_sudo_app=1
    else
        _app_dir="${HOME}/Applications"
    fi

    pick_writable_bin_dir "${HOME}/.local/bin"
    _bin_dir="$SELECTED_BIN_DIR"
    _symlink="${_bin_dir}/fastdrop"
    _launcher="${_app_dir}/Fastdrop.app/Contents/Resources/bin/fastdrop"

    log "Fastdrop installation plan:"
    log "  Platform:  macOS (Apple Silicon)"
    log "  Version:   ${TAG}"
    log "  Method:    Direct .app.zip archive (Homebrew not used)"
    log "  Download:  ${_url}"
    log "  Verify:    SHA-256 against ${_sums_url}"
    if [ "$_use_sudo_app" -eq 1 ]; then
        log "  App path:  ${_app_dir}/Fastdrop.app (requires sudo)"
    else
        log "  App path:  ${_app_dir}/Fastdrop.app"
    fi
    log "  CLI link:  ${_symlink} -> ${_launcher}"
    if [ "$NEEDS_PATH_NOTE" -eq 1 ]; then
        log "  PATH note: ${_bin_dir} is not currently on PATH"
    fi

    confirm_install

    make_tmp_dir
    _archive="${TMP_DIR}/${_asset}"
    _sums="${TMP_DIR}/SHA256SUMS.txt"
    _extract="${TMP_DIR}/extract"
    mkdir -p "$_extract"

    log "Downloading ${_asset}..."
    fetch_to_file "$_url" "$_archive"
    fetch_to_file "$_sums_url" "$_sums"
    verify_sha256 "$_archive" "$_sums" "$_asset"

    log "Extracting Fastdrop.app..."
    if command -v ditto >/dev/null 2>&1; then
        ditto -x -k "$_archive" "$_extract"
    else
        unzip -qo "$_archive" -d "$_extract"
    fi

    [ -d "${_extract}/Fastdrop.app" ] || die "Expected Fastdrop.app inside ${_asset}."

    if [ "$_use_sudo_app" -eq 1 ]; then
        run_privileged mkdir -p "$_app_dir"
        run_privileged rm -rf "${_app_dir}/Fastdrop.app"
        run_privileged mv "${_extract}/Fastdrop.app" "${_app_dir}/Fastdrop.app"
    else
        mkdir -p "$_app_dir"
        rm -rf "${_app_dir}/Fastdrop.app"
        mv "${_extract}/Fastdrop.app" "${_app_dir}/Fastdrop.app"
    fi

    mkdir -p "$_bin_dir"
    ln -sf "$_launcher" "$_symlink"

    log ""
    log "Fastdrop ${TAG} installed to ${_app_dir}/Fastdrop.app."
    log "CLI linked at ${_symlink}."
    if [ "$NEEDS_PATH_NOTE" -eq 1 ]; then
        log "Add ${_bin_dir} to your PATH:"
        log "  export PATH=\"${_bin_dir}:\$PATH\""
    fi
    "$_symlink" --version || true
}

# ---------------------------------------------------------------------------
# Linux
# ---------------------------------------------------------------------------

detect_linux_distro() {
    if [ -n "$DISTRO_OVERRIDE" ]; then
        LINUX_FAMILY="$DISTRO_OVERRIDE"
        LINUX_DISTRO_NAME="$DISTRO_OVERRIDE"
        return 0
    fi

    _os_release="${FASTDROP_OS_RELEASE:-/etc/os-release}"
    _id=""
    _id_like=""
    _pretty=""
    if [ -r "$_os_release" ]; then
        _id="$(sed -n 's/^ID=//p' "$_os_release" | head -n 1 | tr -d '"' | tr '[:upper:]' '[:lower:]')"
        _id_like="$(sed -n 's/^ID_LIKE=//p' "$_os_release" | head -n 1 | tr -d '"' | tr '[:upper:]' '[:lower:]')"
        _pretty="$(sed -n 's/^PRETTY_NAME=//p' "$_os_release" | head -n 1 | tr -d '"')"
    fi
    LINUX_DISTRO_NAME="${_pretty:-${_id:-Linux}}"
    LINUX_FAMILY=""

    for _tok in $_id $_id_like; do
        case "$_tok" in
            arch|archlinux|manjaro|endeavouros|cachyos|garuda|artix|steamos)
                LINUX_FAMILY="arch"
                break
                ;;
            debian|ubuntu|linuxmint|pop|elementary|zorin|kali|raspbian|neon|mx|devuan)
                LINUX_FAMILY="deb"
                break
                ;;
            fedora|rhel|centos|rocky|almalinux|ol|nobara|bazzite|opensuse*|suse|sles|sled)
                LINUX_FAMILY="rpm"
                break
                ;;
        esac
    done

    if [ -z "$LINUX_FAMILY" ]; then
        if command -v pacman >/dev/null 2>&1; then
            LINUX_FAMILY="arch"
        elif command -v apt-get >/dev/null 2>&1 || command -v dpkg >/dev/null 2>&1; then
            LINUX_FAMILY="deb"
        elif command -v dnf >/dev/null 2>&1 || command -v zypper >/dev/null 2>&1 || command -v yum >/dev/null 2>&1 || command -v rpm >/dev/null 2>&1; then
            LINUX_FAMILY="rpm"
        else
            die "Could not detect a supported Linux package manager (Arch pacman, Debian/Ubuntu apt/dpkg or Red Hat/SUSE dnf/zypper/rpm). See https://fastdrop.sh/docs/installation."
        fi
    fi
}

install_linux() {
    if [ "$ARCH_NORM" != "x86_64" ]; then
        die "Prebuilt Linux packages target x86_64; detected ${ARCH_RAW}."
    fi

    detect_linux_distro

    _sudo_prefix=""
    if [ "$(id -u)" -ne 0 ]; then
        _sudo_prefix="sudo "
    fi

    case "$LINUX_FAMILY" in
        arch)
            _asset="fastdrop-${VERSION}-1-x86_64.pkg.tar.zst"
            _pkg_desc="Arch Linux package (.pkg.tar.zst)"
            _install_desc="${_sudo_prefix}pacman -U --noconfirm ${_asset}"
            ;;
        deb)
            _asset="fastdrop_${VERSION}_amd64.deb"
            _pkg_desc="Debian / Ubuntu package (.deb)"
            if command -v apt-get >/dev/null 2>&1; then
                _install_desc="${_sudo_prefix}apt-get update && ${_sudo_prefix}apt-get install -y ./${_asset}"
            else
                _install_desc="${_sudo_prefix}dpkg -i ./${_asset}"
            fi
            ;;
        rpm)
            _asset="fastdrop-${VERSION}-1.x86_64.rpm"
            _pkg_desc="Red Hat / Fedora / SUSE package (.rpm)"
            if command -v dnf >/dev/null 2>&1; then
                _install_desc="${_sudo_prefix}dnf install -y ./${_asset}"
            elif command -v zypper >/dev/null 2>&1; then
                _install_desc="${_sudo_prefix}zypper --non-interactive install --allow-unsigned-rpm ./${_asset}"
            elif command -v yum >/dev/null 2>&1; then
                _install_desc="${_sudo_prefix}yum install -y ./${_asset}"
            else
                _install_desc="${_sudo_prefix}rpm -Uvh ./${_asset}"
            fi
            ;;
        *)
            die "Unsupported Linux distribution family: ${LINUX_FAMILY}"
            ;;
    esac

    _url="${DOWNLOAD_BASE}/${TAG}/${_asset}"
    _sums_url="${DOWNLOAD_BASE}/${TAG}/SHA256SUMS.txt"

    log "Fastdrop installation plan:"
    log "  Platform:  Linux (${LINUX_DISTRO_NAME}, x86_64)"
    log "  Version:   ${TAG}"
    log "  Package:   ${_pkg_desc}"
    log "  Download:  ${_url}"
    log "  Verify:    SHA-256 against ${_sums_url}"
    log "  Command:   ${_install_desc}"
    log "  Installs:  /usr/bin/fastdrop-gui and /usr/bin/fastdrop"

    confirm_install

    make_tmp_dir
    _pkg="${TMP_DIR}/${_asset}"
    _sums="${TMP_DIR}/SHA256SUMS.txt"

    log "Downloading ${_asset}..."
    fetch_to_file "$_url" "$_pkg"
    fetch_to_file "$_sums_url" "$_sums"
    chmod 644 "$_pkg"
    verify_sha256 "$_pkg" "$_sums" "$_asset"

    log "Installing ${_asset}..."
    case "$LINUX_FAMILY" in
        arch)
            run_privileged pacman -U --noconfirm "$_pkg"
            ;;
        deb)
            if command -v apt-get >/dev/null 2>&1; then
                run_privileged apt-get update
                if ! run_privileged apt-get install -y "$_pkg"; then
                    run_privileged dpkg -i "$_pkg" || true
                    run_privileged apt-get install -f -y
                fi
            else
                run_privileged dpkg -i "$_pkg"
            fi
            ;;
        rpm)
            if command -v dnf >/dev/null 2>&1; then
                run_privileged dnf install -y "$_pkg"
            elif command -v zypper >/dev/null 2>&1; then
                run_privileged zypper --non-interactive install --allow-unsigned-rpm "$_pkg"
            elif command -v yum >/dev/null 2>&1; then
                run_privileged yum install -y "$_pkg"
            else
                run_privileged rpm -Uvh "$_pkg"
            fi
            ;;
    esac

    log ""
    log "Fastdrop ${TAG} installed."
    if command -v fastdrop >/dev/null 2>&1; then
        fastdrop --version || true
    fi
}

# ---------------------------------------------------------------------------
# Windows (Git Bash / MSYS2 / Cygwin)
# ---------------------------------------------------------------------------

install_windows() {
    if [ "$ARCH_NORM" != "x86_64" ]; then
        die "Prebuilt Windows packages target x86_64; detected ${ARCH_RAW}."
    fi

    if [ "$NO_SCOOP" != "1" ] && [ "$NO_SCOOP" != "true" ] && command -v scoop >/dev/null 2>&1; then
        install_windows_scoop
    else
        install_windows_zip
    fi
}

install_windows_scoop() {
    _scoop_action="install"
    if scoop list fastdrop 2>/dev/null | grep -qi 'fastdrop'; then
        _scoop_action="update"
    fi

    log "Fastdrop installation plan:"
    log "  Platform:  Windows (x86_64, Git Bash)"
    log "  Method:    Scoop (${SCOOP_BUCKET_URL})"
    if [ "$_scoop_action" = "update" ]; then
        log "  Action:    scoop update fastdrop"
    else
        log "  Action:    scoop bucket add fastdrop ${SCOOP_BUCKET_URL} && scoop install fastdrop"
    fi
    log "  Installs:  fastdrop-gui.exe (Start Menu shortcut) and fastdrop.exe on PATH"

    confirm_install

    if [ "$_scoop_action" = "update" ]; then
        scoop update fastdrop
    else
        if ! scoop bucket list 2>/dev/null | grep -qi '^fastdrop'; then
            scoop bucket add fastdrop "$SCOOP_BUCKET_URL"
        fi
        scoop install fastdrop
    fi

    log ""
    log "Fastdrop installed via Scoop."
    if command -v fastdrop >/dev/null 2>&1; then
        fastdrop --version || true
    fi
}

install_windows_zip() {
    _asset="fastdrop-${VERSION}-x86_64-pc-windows-msvc.zip"
    _url="${DOWNLOAD_BASE}/${TAG}/${_asset}"
    _sums_url="${DOWNLOAD_BASE}/${TAG}/SHA256SUMS.txt"

    _win_default_dir="${HOME}/.local/bin"
    if [ -n "${LOCALAPPDATA:-}" ]; then
        if command -v cygpath >/dev/null 2>&1; then
            _win_default_dir="$(cygpath -u "$LOCALAPPDATA")/Fastdrop"
        else
            _win_default_dir="${LOCALAPPDATA}/Fastdrop"
        fi
    fi

    pick_writable_bin_dir "$_win_default_dir"
    _dest_dir="$SELECTED_BIN_DIR"

    log "Fastdrop installation plan:"
    log "  Platform:  Windows (x86_64, Git Bash)"
    log "  Version:   ${TAG}"
    log "  Method:    Portable .zip archive (Scoop not used)"
    log "  Download:  ${_url}"
    log "  Verify:    SHA-256 against ${_sums_url}"
    log "  Extract:   ${_dest_dir} (fastdrop-gui.exe and fastdrop.exe)"
    if [ "$NEEDS_PATH_NOTE" -eq 1 ]; then
        log "  PATH:      Add ${_dest_dir} to User PATH (if powershell.exe is available)"
    fi

    confirm_install

    make_tmp_dir
    _archive="${TMP_DIR}/${_asset}"
    _sums="${TMP_DIR}/SHA256SUMS.txt"

    log "Downloading ${_asset}..."
    fetch_to_file "$_url" "$_archive"
    fetch_to_file "$_sums_url" "$_sums"
    verify_sha256 "$_archive" "$_sums" "$_asset"

    mkdir -p "$_dest_dir"
    log "Extracting ${_asset} to ${_dest_dir}..."
    if command -v unzip >/dev/null 2>&1; then
        unzip -oq "$_archive" -d "$_dest_dir"
    elif command -v powershell.exe >/dev/null 2>&1; then
        _win_archive="$_archive"
        _win_dest="$_dest_dir"
        if command -v cygpath >/dev/null 2>&1; then
            _win_archive="$(cygpath -w "$_archive")"
            _win_dest="$(cygpath -w "$_dest_dir")"
        fi
        powershell.exe -NoLogo -NoProfile -Command "Expand-Archive -Path '${_win_archive}' -DestinationPath '${_win_dest}' -Force"
    else
        die "Either unzip or powershell.exe is required to extract ${_asset}."
    fi

    if [ "$NEEDS_PATH_NOTE" -eq 1 ] && command -v powershell.exe >/dev/null 2>&1; then
        _win_dest="$_dest_dir"
        if command -v cygpath >/dev/null 2>&1; then
            _win_dest="$(cygpath -w "$_dest_dir")"
        fi
        powershell.exe -NoLogo -NoProfile -Command "
            \$dir = '${_win_dest}';
            \$p = [Environment]::GetEnvironmentVariable('Path', 'User');
            \$parts = @();
            if (\$p) { \$parts = \$p -split ';' | Where-Object { \$_ -ne '' } }
            if (\$parts -notcontains \$dir) {
                [Environment]::SetEnvironmentVariable('Path', ((\$parts + \$dir) -join ';'), 'User')
            }
        " || true
    fi

    log ""
    log "Fastdrop ${TAG} extracted to ${_dest_dir}."
    if [ "$NEEDS_PATH_NOTE" -eq 1 ]; then
        log "Restart your shell (or add ${_dest_dir} to PATH) to run 'fastdrop'."
    fi
    if [ -x "${_dest_dir}/fastdrop.exe" ]; then
        "${_dest_dir}/fastdrop.exe" --version || true
    fi
}

main "$@"
