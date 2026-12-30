#!/bin/sh
# Fastdrop cross-platform uninstaller for macOS, Linux and Windows (Git Bash / MSYS2).
# Usage:
#   curl -fsSL https://fastdrop.sh/uninstall.sh | sh
#   curl -fsSL https://fastdrop.sh/uninstall.sh | sh -s -- --yes
#   curl -fsSL https://fastdrop.sh/uninstall.sh | sh -s -- --yes --delete-data
set -eu

main() {
    ASSUME_YES="${FASTDROP_YES:-0}"
    DELETE_DATA="${FASTDROP_DELETE_DATA:-0}"
    KEEP_DATA="${FASTDROP_KEEP_DATA:-0}"
    DRY_RUN="${FASTDROP_DRY_RUN:-0}"
    APP_DIR_OVERRIDE="${FASTDROP_APP_DIR:-}"
    BIN_DIR_OVERRIDE="${FASTDROP_BIN_DIR:-${FASTDROP_INSTALL_DIR:-}}"
    DATA_DIR_OVERRIDE="${FASTDROP_DATA_DIR:-}"

    TAB="$(printf '\t')"
    FOUND_COUNT=0
    FOUND_LIST=""
    BREW_CASK_INSTALLED=0
    DATA_DIR_PATH=""
    DATA_DIR_SOURCE="default"
    DATA_DIR_PARENT_CLEANUP=""

    parse_args "$@"
    detect_platform

    case "$OS_KIND" in
        macos)
            detect_macos_installations
            ;;
        linux)
            detect_linux_installations
            ;;
        windows)
            detect_windows_installations
            ;;
        *)
            die "Unsupported operating system: ${OS_RAW}"
            ;;
    esac

    resolve_data_dir
    print_plan

    if [ "$DRY_RUN" = "1" ] || [ "$DRY_RUN" = "true" ]; then
        log ""
        log "Dry run complete; no changes were made."
        exit 0
    fi

    if [ "$FOUND_COUNT" -gt 0 ]; then
        if ! confirm_remove_apps; then
            log "Uninstall cancelled."
            exit 0
        fi
        execute_removals
    fi

    handle_data_dir
}

usage() {
    cat <<'EOF'
Fastdrop uninstaller (macOS, Linux and Windows Git Bash)

Usage:
  uninstall.sh [OPTIONS]
  curl -fsSL https://fastdrop.sh/uninstall.sh | sh -s -- [OPTIONS]

Options:
  -y, --yes               Skip the application removal confirmation prompt (also FASTDROP_YES=1)
      --delete-data       Also delete the Fastdrop application data directory (also FASTDROP_DELETE_DATA=1)
      --keep-data         Keep the Fastdrop application data directory without prompting
      --dry-run           Print detected installations and data directory without making changes
      --app-dir <DIR>     Include a custom macOS .app directory in detection (also FASTDROP_APP_DIR)
      --bin-dir <DIR>     Include a custom CLI or Windows install directory (also FASTDROP_BIN_DIR)
      --data-dir <DIR>    Override the Fastdrop application data directory (also FASTDROP_DATA_DIR)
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

parse_args() {
    while [ "$#" -gt 0 ]; do
        case "$1" in
            -y|--yes)
                ASSUME_YES=1
                shift
                ;;
            --delete-data)
                DELETE_DATA=1
                shift
                ;;
            --keep-data)
                KEEP_DATA=1
                shift
                ;;
            --dry-run)
                DRY_RUN=1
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
            --bin-dir|--install-dir)
                [ "$#" -ge 2 ] || die "$1 requires a value"
                BIN_DIR_OVERRIDE="$2"
                shift 2
                ;;
            --bin-dir=*)
                BIN_DIR_OVERRIDE="${1#--bin-dir=}"
                shift
                ;;
            --install-dir=*)
                BIN_DIR_OVERRIDE="${1#--install-dir=}"
                shift
                ;;
            --data-dir)
                [ "$#" -ge 2 ] || die "--data-dir requires a value"
                DATA_DIR_OVERRIDE="$2"
                shift 2
                ;;
            --data-dir=*)
                DATA_DIR_OVERRIDE="${1#--data-dir=}"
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

    if [ "$DELETE_DATA" = "1" ] && [ "$KEEP_DATA" = "1" ]; then
        die "Cannot combine --delete-data and --keep-data."
    fi
}

detect_platform() {
    OS_RAW="${FASTDROP_OS:-$(uname -s)}"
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

read_confirm_reply() {
    _prompt="$1"
    printf '\n%s ' "$_prompt"
    CONFIRM_REPLY=""
    if [ "${FASTDROP_STDIN_CONFIRM:-0}" = "1" ]; then
        if ! IFS= read -r CONFIRM_REPLY; then
            CONFIRM_REPLY=""
        fi
    elif [ -r /dev/tty ]; then
        if ! IFS= read -r CONFIRM_REPLY </dev/tty; then
            CONFIRM_REPLY=""
        fi
    elif [ -t 0 ]; then
        if ! IFS= read -r CONFIRM_REPLY; then
            CONFIRM_REPLY=""
        fi
    else
        printf '\n' >&2
        return 1
    fi
    return 0
}

confirm_remove_apps() {
    if [ "$ASSUME_YES" = "1" ] || [ "$ASSUME_YES" = "true" ]; then
        return 0
    fi

    if [ "$FOUND_COUNT" -gt 1 ]; then
        _q="Remove all ${FOUND_COUNT} Fastdrop installations? [Y/n]"
    else
        _q="Remove Fastdrop? [Y/n]"
    fi

    if ! read_confirm_reply "$_q"; then
        die "No interactive terminal available for confirmation. Re-run with --yes (or FASTDROP_YES=1)."
    fi

    case "$CONFIRM_REPLY" in
        ""|y|Y|yes|YES|Yes)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

confirm_delete_data() {
    if [ "$KEEP_DATA" = "1" ] || [ "$KEEP_DATA" = "true" ]; then
        log "Keeping application data directory (${DATA_DIR_PATH})."
        return 1
    fi

    if [ "$DELETE_DATA" = "1" ] || [ "$DELETE_DATA" = "true" ]; then
        return 0
    fi

    if [ "$ASSUME_YES" = "1" ] || [ "$ASSUME_YES" = "true" ]; then
        log ""
        log "Keeping application data directory: ${DATA_DIR_PATH}"
        log "Re-run with --delete-data (or FASTDROP_DELETE_DATA=1) to delete it."
        return 1
    fi

    if ! read_confirm_reply "Delete application data directory (${DATA_DIR_PATH})? [y/N]"; then
        log "Keeping application data directory (${DATA_DIR_PATH}); no interactive terminal available."
        return 1
    fi

    case "$CONFIRM_REPLY" in
        y|Y|yes|YES|Yes)
            return 0
            ;;
        *)
            log "Keeping application data directory (${DATA_DIR_PATH})."
            return 1
            ;;
    esac
}

add_installation() {
    _kind="$1"
    _target="$2"
    _version="$3"
    _extra="$4"
    _entry="${_kind}${TAB}${_target}${TAB}${_version}${TAB}${_extra}"

    if [ -n "$FOUND_LIST" ]; then
        _dup=0
        while IFS="$TAB" read -r _ek _et _; do
            if [ "$_ek" = "$_kind" ] && [ "$_et" = "$_target" ]; then
                _dup=1
                break
            fi
        done <<EOF
$FOUND_LIST
EOF
        if [ "$_dup" -eq 1 ]; then
            return 0
        fi
        FOUND_LIST="${FOUND_LIST}
${_entry}"
    else
        FOUND_LIST="$_entry"
    fi
    FOUND_COUNT=$((FOUND_COUNT + 1))
}

needs_sudo_for_path() {
    _p="$1"
    _parent="$(dirname "$_p")"
    if [ "$(id -u)" -eq 0 ]; then
        return 1
    fi
    if [ -w "$_parent" ]; then
        return 1
    fi
    return 0
}

to_posix_path() {
    _raw="$1"
    case "$_raw" in
        [A-Za-z]:\\*|[A-Za-z]:/*)
            if command -v cygpath >/dev/null 2>&1; then
                cygpath -u "$_raw"
                return 0
            fi
            ;;
    esac
    printf '%s\n' "$_raw"
}

strip_trailing_slash() {
    _s="$1"
    while [ "${#_s}" -gt 1 ]; do
        case "$_s" in
            */) _s="${_s%/}" ;;
            *) break ;;
        esac
    done
    printf '%s\n' "$_s"
}

# ---------------------------------------------------------------------------
# macOS detection & removal
# ---------------------------------------------------------------------------

macos_app_version() {
    _app="$1"
    _plist="${_app}/Contents/Info.plist"
    _ver=""
    if [ -f "$_plist" ] && command -v plutil >/dev/null 2>&1; then
        _ver="$(plutil -extract CFBundleShortVersionString raw -o - "$_plist" 2>/dev/null || true)"
    fi
    if [ -z "$_ver" ] && [ -x "${_app}/Contents/Resources/bin/fastdrop" ]; then
        _ver="$("${_app}/Contents/Resources/bin/fastdrop" --version 2>/dev/null | awk '{print $NF}' || true)"
    fi
    printf '%s\n' "$_ver"
}

detect_macos_installations() {
    _brew_prefix=""
    if command -v brew >/dev/null 2>&1; then
        if brew list --cask fastdrop >/dev/null 2>&1; then
            BREW_CASK_INSTALLED=1
            _brew_ver="$(brew list --cask --versions fastdrop 2>/dev/null | awk '{print $2}' || true)"
            _brew_prefix="$(brew --prefix 2>/dev/null || true)"
            add_installation "macos_brew" "fastdrop" "$_brew_ver" "brew uninstall --cask fastdrop"
        fi
    fi

    # Scan candidate application bundle directories.
    _app_candidates=""
    if [ -n "$APP_DIR_OVERRIDE" ]; then
        _app_candidates="$(strip_trailing_slash "$APP_DIR_OVERRIDE")/Fastdrop.app"
    fi
    # Skip /Applications/Fastdrop.app when owned by the detected Homebrew Cask.
    if [ "$BREW_CASK_INSTALLED" -eq 0 ]; then
        _app_candidates="${_app_candidates}
/Applications/Fastdrop.app"
    fi
    _app_candidates="${_app_candidates}
${HOME}/Applications/Fastdrop.app"

    while IFS= read -r _app; do
        [ -n "$_app" ] || continue
        if [ -d "$_app" ]; then
            _ver="$(macos_app_version "$_app")"
            _sudo_flag=0
            if needs_sudo_for_path "$_app"; then
                _sudo_flag=1
            fi
            add_installation "macos_app" "$_app" "$_ver" "$_sudo_flag"
        fi
    done <<EOF
$_app_candidates
EOF

    # Scan candidate CLI symlinks pointing into a Fastdrop.app bundle.
    _bin_dirs=""
    if [ -n "$BIN_DIR_OVERRIDE" ]; then
        _bin_dirs="$(strip_trailing_slash "$BIN_DIR_OVERRIDE")"
    fi
    _bin_dirs="${_bin_dirs}
/usr/local/bin
/opt/homebrew/bin
${HOME}/.local/bin
${HOME}/bin"

    _old_ifs="$IFS"
    IFS=":"
    for _entry in $PATH; do
        IFS="$_old_ifs"
        [ -n "$_entry" ] || continue
        _bin_dirs="${_bin_dirs}
$(strip_trailing_slash "$_entry")"
    done
    IFS="$_old_ifs"

    while IFS= read -r _bdir; do
        [ -n "$_bdir" ] || continue
        _link="${_bdir}/fastdrop"
        # Skip Homebrew's own managed symlink when Homebrew Cask is uninstalling it.
        if [ "$BREW_CASK_INSTALLED" -eq 1 ]; then
            if [ -n "$_brew_prefix" ] && [ "$_link" = "${_brew_prefix}/bin/fastdrop" ]; then
                continue
            fi
            if [ "$_link" = "/opt/homebrew/bin/fastdrop" ] || [ "$_link" = "/usr/local/bin/fastdrop" ]; then
                if [ -L "$_link" ]; then
                    _lt="$(readlink "$_link" 2>/dev/null || true)"
                    case "$_lt" in
                        */Caskroom/fastdrop/*|/Applications/Fastdrop.app/Contents/Resources/bin/fastdrop)
                            continue
                            ;;
                    esac
                fi
            fi
        fi

        if [ -L "$_link" ]; then
            _target="$(readlink "$_link" 2>/dev/null || true)"
            case "$_target" in
                *Fastdrop.app/Contents/Resources/bin/fastdrop)
                    _sudo_flag=0
                    if needs_sudo_for_path "$_link"; then
                        _sudo_flag=1
                    fi
                    add_installation "macos_symlink" "$_link" "$_target" "$_sudo_flag"
                    ;;
            esac
        elif [ -n "$BIN_DIR_OVERRIDE" ] && [ "$_bdir" = "$(strip_trailing_slash "$BIN_DIR_OVERRIDE")" ] && [ -f "$_link" ]; then
            _sudo_flag=0
            if needs_sudo_for_path "$_link"; then
                _sudo_flag=1
            fi
            add_installation "macos_symlink" "$_link" "binary" "$_sudo_flag"
        fi
    done <<EOF
$_bin_dirs
EOF
}

# ---------------------------------------------------------------------------
# Linux detection & removal
# ---------------------------------------------------------------------------

detect_linux_installations() {
    # 1. Debian / Ubuntu (.deb)
    if command -v dpkg-query >/dev/null 2>&1; then
        for _pkg in fastdrop fastdrop-gui; do
            # shellcheck disable=SC2016
            _dpkg_out="$(dpkg-query -W -f='${Status}\t${Version}\n' "$_pkg" 2>/dev/null || true)"
            case "$_dpkg_out" in
                "install ok installed"*)
                    _ver="$(printf '%s\n' "$_dpkg_out" | awk -F '\t' '{print $2}')"
                    if command -v apt-get >/dev/null 2>&1; then
                        _rem="apt-get"
                    else
                        _rem="dpkg"
                    fi
                    add_installation "linux_deb" "$_pkg" "$_ver" "$_rem"
                    ;;
            esac
        done
    fi

    # 2. Fedora / RHEL / openSUSE (.rpm)
    if command -v rpm >/dev/null 2>&1; then
        for _pkg in fastdrop fastdrop-gui; do
            if rpm -q "$_pkg" >/dev/null 2>&1; then
                _ver="$(rpm -q --qf '%{VERSION}-%{RELEASE}\n' "$_pkg" 2>/dev/null | head -n 1 || true)"
                if command -v dnf >/dev/null 2>&1; then
                    _rem="dnf"
                elif command -v zypper >/dev/null 2>&1; then
                    _rem="zypper"
                elif command -v yum >/dev/null 2>&1; then
                    _rem="yum"
                else
                    _rem="rpm"
                fi
                add_installation "linux_rpm" "$_pkg" "$_ver" "$_rem"
            fi
        done
    fi

    # 3. Arch Linux (.pkg.tar.zst)
    if command -v pacman >/dev/null 2>&1; then
        for _pkg in fastdrop fastdrop-gui; do
            _pac_out="$(pacman -Q "$_pkg" 2>/dev/null || true)"
            if [ -n "$_pac_out" ]; then
                _ver="$(printf '%s\n' "$_pac_out" | awk '{print $2}')"
                add_installation "linux_arch" "$_pkg" "$_ver" "pacman"
            fi
        done
    fi

    # 4. User-local or custom --bin-dir binaries (never touch /usr/bin owned by system packages)
    _linux_dirs="${HOME}/.local/bin
${HOME}/bin"
    if [ -n "$BIN_DIR_OVERRIDE" ]; then
        _linux_dirs="$(strip_trailing_slash "$BIN_DIR_OVERRIDE")
${_linux_dirs}"
    fi

    while IFS= read -r _ldir; do
        [ -n "$_ldir" ] || continue
        [ -d "$_ldir" ] || continue
        for _bin in fastdrop fastdrop-gui; do
            _bpath="${_ldir}/${_bin}"
            if [ -f "$_bpath" ] || [ -L "$_bpath" ]; then
                _sudo_flag=0
                if needs_sudo_for_path "$_bpath"; then
                    _sudo_flag=1
                fi
                add_installation "linux_bin" "$_bpath" "" "$_sudo_flag"
            fi
        done
    done <<EOF
$_linux_dirs
EOF
}

# ---------------------------------------------------------------------------
# Windows (Git Bash / MSYS2 / Cygwin) detection & removal
# ---------------------------------------------------------------------------

is_scoop_path() {
    _lc="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
    case "$_lc" in
        */scoop/shims|*/scoop/shims/*|*/scoop/apps/fastdrop|*/scoop/apps/fastdrop/*)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

is_dedicated_fastdrop_dir() {
    _dir="$1"
    _base="$(basename "$_dir" | tr '[:upper:]' '[:lower:]')"
    if [ "$_base" = "fastdrop" ]; then
        return 0
    fi

    _has_other=0
    for _item in "$_dir"/* "$_dir"/.*; do
        [ -e "$_item" ] || continue
        _name="$(basename "$_item" | tr '[:upper:]' '[:lower:]')"
        case "$_name" in
            .|..|fastdrop.exe|fastdrop-gui.exe|fastdrop|fastdrop-gui|license|license.txt|readme|readme.md)
                ;;
            *)
                _has_other=1
                break
                ;;
        esac
    done
    [ "$_has_other" -eq 0 ]
}

detect_windows_installations() {
    # 1. Scoop
    if command -v scoop >/dev/null 2>&1; then
        _scoop_out="$(scoop list fastdrop 2>/dev/null || true)"
        if printf '%s\n' "$_scoop_out" | grep -qi 'fastdrop'; then
            _scoop_ver="$(printf '%s\n' "$_scoop_out" | awk 'tolower($1) == "fastdrop" { print $2; exit }' || true)"
            add_installation "win_scoop" "fastdrop" "$_scoop_ver" "scoop uninstall fastdrop"
        fi
    fi

    # 2. Portable .zip directories
    _cand_dirs=""
    if [ -n "$BIN_DIR_OVERRIDE" ]; then
        _cand_dirs="$(strip_trailing_slash "$(to_posix_path "$BIN_DIR_OVERRIDE")")"
    fi
    if [ -n "${LOCALAPPDATA:-}" ]; then
        _cand_dirs="${_cand_dirs}
$(strip_trailing_slash "$(to_posix_path "$LOCALAPPDATA")")/Fastdrop"
    fi
    _cand_dirs="${_cand_dirs}
${HOME}/.local/bin
${HOME}/bin"

    _old_ifs="$IFS"
    IFS=":"
    for _entry in $PATH; do
        IFS="$_old_ifs"
        [ -n "$_entry" ] || continue
        case "$_entry" in
            /c/Windows*|/C/Windows*|/usr/bin|/bin|/mingw*)
                continue
                ;;
        esac
        _cand_dirs="${_cand_dirs}
$(strip_trailing_slash "$_entry")"
    done
    IFS="$_old_ifs"

    while IFS= read -r _wdir; do
        [ -n "$_wdir" ] || continue
        [ -d "$_wdir" ] || continue
        if is_scoop_path "$_wdir"; then
            continue
        fi
        if [ -f "${_wdir}/fastdrop.exe" ] || [ -f "${_wdir}/fastdrop-gui.exe" ]; then
            _ver=""
            if [ -x "${_wdir}/fastdrop.exe" ]; then
                _ver="$("${_wdir}/fastdrop.exe" --version 2>/dev/null | awk '{print $NF}' || true)"
            fi
            if is_dedicated_fastdrop_dir "$_wdir"; then
                _mode="dir"
            else
                _mode="files"
            fi
            add_installation "win_zip_dir" "$_wdir" "$_ver" "$_mode"
        fi
    done <<EOF
$_cand_dirs
EOF

    # 3. Start Menu shortcut created by portable install
    if [ -n "${APPDATA:-}" ]; then
        _shortcut="$(strip_trailing_slash "$(to_posix_path "$APPDATA")")/Microsoft/Windows/Start Menu/Programs/Fastdrop.lnk"
        if [ -f "$_shortcut" ]; then
            add_installation "win_shortcut" "$_shortcut" "" ""
        fi
    fi
}

# ---------------------------------------------------------------------------
# Application data directory resolution
# ---------------------------------------------------------------------------

resolve_data_dir() {
    if [ -n "$DATA_DIR_OVERRIDE" ]; then
        DATA_DIR_PATH="$(strip_trailing_slash "$(to_posix_path "$DATA_DIR_OVERRIDE")")"
        DATA_DIR_SOURCE="FASTDROP_DATA_DIR"
        DATA_DIR_PARENT_CLEANUP=""
        return 0
    fi

    DATA_DIR_SOURCE="OS default"
    case "$OS_KIND" in
        macos)
            DATA_DIR_PATH="${HOME}/Library/Application Support/sh.fastdrop"
            ;;
        linux)
            _xdg_data="${XDG_DATA_HOME:-${HOME}/.local/share}"
            DATA_DIR_PATH="$(strip_trailing_slash "$_xdg_data")/sh.fastdrop"
            ;;
        windows)
            if [ -n "${APPDATA:-}" ]; then
                _appdata_posix="$(strip_trailing_slash "$(to_posix_path "$APPDATA")")"
                DATA_DIR_PATH="${_appdata_posix}/sh.fastdrop/data"
                DATA_DIR_PARENT_CLEANUP="${_appdata_posix}/sh.fastdrop"
            else
                DATA_DIR_PATH="${HOME}/AppData/Roaming/sh.fastdrop/data"
                DATA_DIR_PARENT_CLEANUP="${HOME}/AppData/Roaming/sh.fastdrop"
            fi
            ;;
    esac
}

# ---------------------------------------------------------------------------
# Plan display & execution
# ---------------------------------------------------------------------------

print_plan() {
    _sudo_prefix=""
    if [ "$(id -u)" -ne 0 ]; then
        _sudo_prefix="sudo "
    fi

    if [ "$FOUND_COUNT" -eq 0 ]; then
        log "No Fastdrop application installations were found."
    else
        if [ "$FOUND_COUNT" -eq 1 ]; then
            log "Found 1 Fastdrop installation:"
        else
            log "Found ${FOUND_COUNT} Fastdrop installations:"
        fi

        _idx=0
        while IFS="$TAB" read -r _kind _target _ver _extra; do
            [ -n "$_kind" ] || continue
            _idx=$((_idx + 1))
            _ver_suffix=""
            if [ -n "$_ver" ] && [ "$_kind" != "macos_symlink" ]; then
                _ver_suffix=" (${_ver})"
            fi

            case "$_kind" in
                macos_brew)
                    log "  ${_idx}. Homebrew Cask: ${_target}${_ver_suffix}"
                    log "     Action: brew uninstall --cask fastdrop"
                    ;;
                macos_app)
                    log "  ${_idx}. macOS app bundle: ${_target}${_ver_suffix}"
                    if [ "$_extra" = "1" ]; then
                        log "     Action: ${_sudo_prefix}rm -rf ${_target}"
                    else
                        log "     Action: rm -rf ${_target}"
                    fi
                    ;;
                macos_symlink)
                    if [ "$_ver" = "binary" ]; then
                        log "  ${_idx}. macOS CLI binary: ${_target}"
                    else
                        log "  ${_idx}. macOS CLI symlink: ${_target} -> ${_ver}"
                    fi
                    if [ "$_extra" = "1" ]; then
                        log "     Action: ${_sudo_prefix}rm -f ${_target}"
                    else
                        log "     Action: rm -f ${_target}"
                    fi
                    ;;
                linux_deb)
                    log "  ${_idx}. Debian / Ubuntu package: ${_target}${_ver_suffix}"
                    if [ "$_extra" = "apt-get" ]; then
                        log "     Action: ${_sudo_prefix}apt-get remove -y ${_target}"
                    else
                        log "     Action: ${_sudo_prefix}dpkg -r ${_target}"
                    fi
                    ;;
                linux_rpm)
                    log "  ${_idx}. RPM package: ${_target}${_ver_suffix}"
                    case "$_extra" in
                        dnf) log "     Action: ${_sudo_prefix}dnf remove -y ${_target}" ;;
                        zypper) log "     Action: ${_sudo_prefix}zypper --non-interactive remove ${_target}" ;;
                        yum) log "     Action: ${_sudo_prefix}yum remove -y ${_target}" ;;
                        *) log "     Action: ${_sudo_prefix}rpm -e ${_target}" ;;
                    esac
                    ;;
                linux_arch)
                    log "  ${_idx}. Arch Linux package: ${_target}${_ver_suffix}"
                    log "     Action: ${_sudo_prefix}pacman -R --noconfirm ${_target}"
                    ;;
                linux_bin)
                    log "  ${_idx}. Standalone Linux binary: ${_target}"
                    if [ "$_extra" = "1" ]; then
                        log "     Action: ${_sudo_prefix}rm -f ${_target}"
                    else
                        log "     Action: rm -f ${_target}"
                    fi
                    ;;
                win_scoop)
                    log "  ${_idx}. Scoop package: ${_target}${_ver_suffix}"
                    log "     Action: scoop uninstall fastdrop"
                    ;;
                win_zip_dir)
                    if [ "$_extra" = "dir" ]; then
                        log "  ${_idx}. Portable Windows directory: ${_target}${_ver_suffix}"
                        log "     Action: remove ${_target} and prune from User PATH"
                    else
                        log "  ${_idx}. Portable Windows binaries in shared folder: ${_target}${_ver_suffix}"
                        log "     Action: remove fastdrop.exe and fastdrop-gui.exe from ${_target}"
                    fi
                    ;;
                win_shortcut)
                    log "  ${_idx}. Windows Start Menu shortcut: ${_target}"
                    log "     Action: rm -f ${_target}"
                    ;;
            esac
        done <<EOF
$FOUND_LIST
EOF
    fi

    if [ "$DRY_RUN" = "1" ] || [ "$DRY_RUN" = "true" ]; then
        log ""
        if [ -d "$DATA_DIR_PATH" ]; then
            log "Application data directory (${DATA_DIR_SOURCE}):"
            log "  ${DATA_DIR_PATH} (exists; would prompt separately)"
        else
            log "Application data directory (${DATA_DIR_SOURCE}):"
            log "  ${DATA_DIR_PATH} (not found)"
        fi
    fi
}

remove_windows_user_path_entry() {
    _dir_posix="$1"
    command -v powershell.exe >/dev/null 2>&1 || return 0
    _win_dir="$_dir_posix"
    if command -v cygpath >/dev/null 2>&1; then
        _win_dir="$(cygpath -w "$_dir_posix")"
    fi
    powershell.exe -NoLogo -NoProfile -Command "
        \$target = '${_win_dir}'.TrimEnd('\');
        \$p = [Environment]::GetEnvironmentVariable('Path', 'User');
        if (\$p) {
            \$parts = \$p -split ';' | Where-Object { -not [string]::IsNullOrWhiteSpace(\$_) -and (\$_.TrimEnd('\') -ine \$target) };
            [Environment]::SetEnvironmentVariable('Path', (\$parts -join ';'), 'User')
        }
    " >/dev/null 2>&1 || true
}

execute_removals() {
    log ""
    while IFS="$TAB" read -r _kind _target _ _extra; do
        [ -n "$_kind" ] || continue
        case "$_kind" in
            macos_brew)
                log "Uninstalling Homebrew cask ${_target}..."
                brew uninstall --cask "$_target"
                ;;
            macos_app)
                log "Removing ${_target}..."
                if [ "$_extra" = "1" ]; then
                    run_privileged rm -rf "$_target"
                else
                    rm -rf "$_target"
                fi
                ;;
            macos_symlink)
                log "Removing ${_target}..."
                if [ "$_extra" = "1" ]; then
                    run_privileged rm -f "$_target"
                else
                    rm -f "$_target"
                fi
                ;;
            linux_deb)
                log "Removing Debian/Ubuntu package ${_target}..."
                if [ "$_extra" = "apt-get" ]; then
                    run_privileged apt-get remove -y "$_target"
                else
                    run_privileged dpkg -r "$_target"
                fi
                ;;
            linux_rpm)
                log "Removing RPM package ${_target}..."
                case "$_extra" in
                    dnf) run_privileged dnf remove -y "$_target" ;;
                    zypper) run_privileged zypper --non-interactive remove "$_target" ;;
                    yum) run_privileged yum remove -y "$_target" ;;
                    *) run_privileged rpm -e "$_target" ;;
                esac
                ;;
            linux_arch)
                log "Removing Arch Linux package ${_target}..."
                run_privileged pacman -R --noconfirm "$_target"
                ;;
            linux_bin)
                log "Removing ${_target}..."
                if [ "$_extra" = "1" ]; then
                    run_privileged rm -f "$_target"
                else
                    rm -f "$_target"
                fi
                ;;
            win_scoop)
                log "Uninstalling Scoop package ${_target}..."
                scoop uninstall "$_target"
                ;;
            win_zip_dir)
                if [ "$_extra" = "dir" ]; then
                    log "Removing ${_target}..."
                    rm -rf "$_target"
                    remove_windows_user_path_entry "$_target"
                else
                    log "Removing Fastdrop binaries from ${_target}..."
                    rm -f "${_target}/fastdrop.exe" "${_target}/fastdrop-gui.exe"
                fi
                ;;
            win_shortcut)
                log "Removing ${_target}..."
                rm -f "$_target"
                ;;
        esac
    done <<EOF
$FOUND_LIST
EOF
    log ""
    log "Fastdrop application removal complete."
}

handle_data_dir() {
    if [ ! -d "$DATA_DIR_PATH" ]; then
        log ""
        log "Application data directory not found (${DATA_DIR_PATH}); nothing to delete."
        return 0
    fi

    log ""
    log "Application data directory (${DATA_DIR_SOURCE}):"
    log "  ${DATA_DIR_PATH}"
    log "  Deleting this directory removes Fastdrop device metadata, transfer history, settings and logs."
    log "  Received files in your Downloads folder are not deleted."

    if confirm_delete_data; then
        log "Removing ${DATA_DIR_PATH}..."
        rm -rf "$DATA_DIR_PATH"
        if [ -n "$DATA_DIR_PARENT_CLEANUP" ] && [ -d "$DATA_DIR_PARENT_CLEANUP" ]; then
            rmdir "$DATA_DIR_PARENT_CLEANUP" 2>/dev/null || true
        fi
        log "Deleted application data directory."
    fi
}

main "$@"
