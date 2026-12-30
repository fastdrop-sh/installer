#!/usr/bin/env bash
# Uninstall unit tests for uninstall.sh (intended to run in CI / isolated environments).
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UNINSTALLER="$ROOT_DIR/uninstall.sh"

WORK_DIR="$(mktemp -d)"
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

pass=0
fail=0

assert_eq() {
    local name="$1" expected="$2" actual="$3"
    if [[ "$expected" == "$actual" ]]; then
        echo "PASS: $name"
        pass=$((pass + 1))
    else
        echo "FAIL: $name (expected '$expected', got '$actual')" >&2
        fail=$((fail + 1))
    fi
}

assert_contains() {
    local name="$1" needle="$2" haystack="$3"
    if [[ "$haystack" == *"$needle"* ]]; then
        echo "PASS: $name"
        pass=$((pass + 1))
    else
        echo "FAIL: $name (expected output to contain '$needle')" >&2
        echo "--- output ---" >&2
        echo "$haystack" >&2
        echo "--------------" >&2
        fail=$((fail + 1))
    fi
}

# 1. --help
u_out="$(sh "$UNINSTALLER" --help)"
assert_contains "uninstall --help prints usage" "Fastdrop uninstaller" "$u_out"

# 2. macOS multi-installation detection + --dry-run (Homebrew + standalone .app + CLI symlink + FASTDROP_DATA_DIR)
u_home="$WORK_DIR/u-mac-home"
u_apps="$u_home/Applications"
u_bin="$u_home/.local/bin"
u_data="$WORK_DIR/u-mac-data"
u_brew_dir="$WORK_DIR/u-mac-brew"
u_brew_log="$WORK_DIR/u-mac-brew.log"
mkdir -p "$u_apps/Fastdrop.app/Contents/Resources/bin" "$u_bin" "$u_data" "$u_brew_dir"
cat > "$u_apps/Fastdrop.app/Contents/Resources/bin/fastdrop" <<'EOF'
#!/bin/sh
echo "fastdrop 0.1.0"
EOF
chmod +x "$u_apps/Fastdrop.app/Contents/Resources/bin/fastdrop"
ln -sf "$u_apps/Fastdrop.app/Contents/Resources/bin/fastdrop" "$u_bin/fastdrop"
printf 'db\n' > "$u_data/fastdrop.db"
cat > "$u_brew_dir/brew" <<EOF
#!/bin/sh
if [ "\$1" = "list" ] && [ "\$2" = "--cask" ] && [ "\$3" = "--versions" ]; then
    echo "fastdrop 0.1.0"
    exit 0
fi
if [ "\$1" = "list" ] && [ "\$2" = "--cask" ]; then
    echo "Fastdrop.app"
    exit 0
fi
if [ "\$1" = "--prefix" ]; then
    echo "/opt/homebrew"
    exit 0
fi
printf '%s\n' "\$*" >> "$u_brew_log"
EOF
chmod +x "$u_brew_dir/brew"

u_dry="$(HOME="$u_home" PATH="${u_brew_dir}:/usr/bin:/bin" FASTDROP_OS=Darwin FASTDROP_DATA_DIR="$u_data" sh "$UNINSTALLER" --dry-run)"
assert_contains "macOS multi-install detects count" "Found 3 Fastdrop installations:" "$u_dry"
assert_contains "macOS multi-install lists Homebrew cask" "Homebrew Cask: fastdrop (0.1.0)" "$u_dry"
assert_contains "macOS multi-install lists standalone app" "macOS app bundle: ${u_apps}/Fastdrop.app (0.1.0)" "$u_dry"
assert_contains "macOS multi-install lists CLI symlink" "macOS CLI symlink: ${u_bin}/fastdrop" "$u_dry"
assert_contains "macOS dry-run shows FASTDROP_DATA_DIR" "${u_data} (exists; would prompt separately)" "$u_dry"

# 3. Stage 1 prompt 'n' cancels without removing apps or data
u_cancel="$(printf 'n\n' | HOME="$u_home" PATH="${u_brew_dir}:/usr/bin:/bin" FASTDROP_OS=Darwin FASTDROP_DATA_DIR="$u_data" FASTDROP_STDIN_CONFIRM=1 sh "$UNINSTALLER")"
assert_contains "uninstall Stage 1 'n' cancels" "Uninstall cancelled." "$u_cancel"
assert_eq "cancelled uninstall keeps Fastdrop.app" "1" "$([[ -d "$u_apps/Fastdrop.app" ]] && echo 1 || echo 0)"
assert_eq "cancelled uninstall keeps data dir" "1" "$([[ -d "$u_data" ]] && echo 1 || echo 0)"

# 4. Stage 1 Enter (default Y) + Stage 2 Enter (default N) removes ALL installations, keeps data dir
u_keep="$(printf '\n\n' | HOME="$u_home" PATH="${u_brew_dir}:/usr/bin:/bin" FASTDROP_OS=Darwin FASTDROP_DATA_DIR="$u_data" FASTDROP_STDIN_CONFIRM=1 sh "$UNINSTALLER")"
assert_contains "multi-install single prompt runs brew uninstall" "uninstall --cask fastdrop" "$(cat "$u_brew_log")"
assert_eq "multi-install removes standalone Fastdrop.app" "0" "$([[ -d "$u_apps/Fastdrop.app" ]] && echo 1 || echo 0)"
assert_eq "multi-install removes CLI symlink" "0" "$([[ -L "$u_bin/fastdrop" ]] && echo 1 || echo 0)"
assert_contains "Stage 2 default N keeps data dir" "Keeping application data directory" "$u_keep"
assert_eq "Stage 2 default N leaves data dir intact" "1" "$([[ -d "$u_data" ]] && echo 1 || echo 0)"

# 5. No apps remaining, Stage 2 'y' deletes data directory
u_del_only="$(printf 'y\n' | HOME="$u_home" PATH="/usr/bin:/bin" FASTDROP_OS=Darwin FASTDROP_DATA_DIR="$u_data" FASTDROP_STDIN_CONFIRM=1 sh "$UNINSTALLER")"
assert_contains "no apps remaining still checks data dir" "No Fastdrop application installations were found." "$u_del_only"
assert_contains "Stage 2 'y' deletes data dir" "Deleted application data directory." "$u_del_only"
assert_eq "Stage 2 'y' removed data dir" "0" "$([[ -d "$u_data" ]] && echo 1 || echo 0)"

# 6. --yes keeps data dir; --yes --delete-data removes both app and data dir
u_yes_apps="$WORK_DIR/u-yes-apps"
u_yes_data="$WORK_DIR/u-yes-data"
mkdir -p "$u_yes_apps/Fastdrop.app/Contents" "$u_yes_data"
u_yes_out="$(HOME="$u_home" PATH="/usr/bin:/bin" FASTDROP_OS=Darwin FASTDROP_DATA_DIR="$u_yes_data" sh "$UNINSTALLER" --yes --app-dir "$u_yes_apps")"
assert_eq "--yes removes app" "0" "$([[ -d "$u_yes_apps/Fastdrop.app" ]] && echo 1 || echo 0)"
assert_eq "--yes without --delete-data keeps data dir" "1" "$([[ -d "$u_yes_data" ]] && echo 1 || echo 0)"
assert_contains "--yes explains --delete-data flag" "Re-run with --delete-data" "$u_yes_out"

mkdir -p "$u_yes_apps/Fastdrop.app/Contents"
u_purge_out="$(HOME="$u_home" PATH="/usr/bin:/bin" FASTDROP_OS=Darwin FASTDROP_DATA_DIR="$u_yes_data" sh "$UNINSTALLER" --yes --delete-data --app-dir "$u_yes_apps")"
assert_eq "--yes --delete-data removes app" "0" "$([[ -d "$u_yes_apps/Fastdrop.app" ]] && echo 1 || echo 0)"
assert_eq "--yes --delete-data removes data dir" "0" "$([[ -d "$u_yes_data" ]] && echo 1 || echo 0)"
assert_contains "--yes --delete-data confirms deletion" "Deleted application data directory." "$u_purge_out"

# 7. Linux package manager detection (deb including legacy fastdrop-gui, rpm, pacman) + XDG_DATA_HOME default
check_linux_uninstall() {
    local family="$1"
    local stub_dir="$WORK_DIR/u-lin-${family}"
    local stub_log="$WORK_DIR/u-lin-${family}.log"
    local xdg_dir="$WORK_DIR/u-xdg-${family}"
    mkdir -p "$stub_dir" "$xdg_dir/sh.fastdrop"
    cat > "$stub_dir/sudo" <<'EOF'
#!/bin/sh
exec "$@"
EOF
    chmod +x "$stub_dir/sudo"

    case "$family" in
        deb)
            cat > "$stub_dir/dpkg-query" <<'EOF'
#!/bin/sh
case "$4" in
    fastdrop) printf 'install ok installed\t0.1.0\n' ;;
    fastdrop-gui) printf 'install ok installed\t0.0.9\n' ;;
    *) exit 1 ;;
esac
EOF
            cat > "$stub_dir/apt-get" <<EOF
#!/bin/sh
printf 'apt-get %s\n' "\$*" >> "$stub_log"
EOF
            chmod +x "$stub_dir/dpkg-query" "$stub_dir/apt-get"
            ;;
        rpm)
            cat > "$stub_dir/rpm" <<'EOF'
#!/bin/sh
if [ "$1" = "-q" ] && [ "$2" = "fastdrop" ]; then
    echo "fastdrop-0.1.0-1.x86_64"
    exit 0
fi
if [ "$1" = "-q" ] && [ "$2" = "--qf" ] && [ "$4" = "fastdrop" ]; then
    echo "0.1.0-1"
    exit 0
fi
exit 1
EOF
            cat > "$stub_dir/dnf" <<EOF
#!/bin/sh
printf 'dnf %s\n' "\$*" >> "$stub_log"
EOF
            chmod +x "$stub_dir/rpm" "$stub_dir/dnf"
            ;;
        arch)
            cat > "$stub_dir/pacman" <<EOF
#!/bin/sh
if [ "\$1" = "-Q" ] && [ "\$2" = "fastdrop" ]; then
    echo "fastdrop 0.1.0-1"
    exit 0
fi
if [ "\$1" = "-Q" ]; then
    exit 1
fi
printf 'pacman %s\n' "\$*" >> "$stub_log"
EOF
            chmod +x "$stub_dir/pacman"
            ;;
    esac

    local res
    res="$(HOME="$WORK_DIR/u-empty-home" XDG_DATA_HOME="$xdg_dir" FASTDROP_DATA_DIR="" PATH="${stub_dir}:/usr/bin:/bin" FASTDROP_OS=Linux sh "$UNINSTALLER" --yes --delete-data)"
    case "$family" in
        deb)
            assert_contains "Linux deb detects fastdrop and legacy fastdrop-gui" "Found 2 Fastdrop installations:" "$res"
            assert_contains "Linux deb runs apt-get remove fastdrop" "apt-get remove -y fastdrop" "$(cat "$stub_log")"
            assert_contains "Linux deb runs apt-get remove fastdrop-gui" "apt-get remove -y fastdrop-gui" "$(cat "$stub_log")"
            ;;
        rpm)
            assert_contains "Linux rpm runs dnf remove" "dnf remove -y fastdrop" "$(cat "$stub_log")"
            ;;
        arch)
            assert_contains "Linux arch runs pacman -R" "pacman -R --noconfirm fastdrop" "$(cat "$stub_log")"
            ;;
    esac
    assert_eq "Linux ${family} deletes XDG_DATA_HOME/sh.fastdrop" "0" "$([[ -d "$xdg_dir/sh.fastdrop" ]] && echo 1 || echo 0)"
}

check_linux_uninstall deb
check_linux_uninstall rpm
check_linux_uninstall arch

# 8. Windows Git Bash multi-install (Scoop + dedicated Fastdrop dir + shared bin dir safety + Start Menu shortcut + default APPDATA)
w_home="$WORK_DIR/u-win-home"
w_local="$WORK_DIR/u-win-local"
w_appdata="$WORK_DIR/u-win-appdata"
w_shared="$w_home/.local/bin"
w_scoop_dir="$WORK_DIR/u-win-scoop"
w_scoop_log="$WORK_DIR/u-win-scoop.log"
mkdir -p \
    "$w_local/Fastdrop" \
    "$w_shared" \
    "$w_appdata/Microsoft/Windows/Start Menu/Programs" \
    "$w_appdata/sh.fastdrop/data" \
    "$w_scoop_dir"

printf '#!/bin/sh\necho "fastdrop 0.1.0"\n' > "$w_local/Fastdrop/fastdrop.exe"
printf 'gui\n' > "$w_local/Fastdrop/fastdrop-gui.exe"
chmod +x "$w_local/Fastdrop/fastdrop.exe"

printf '#!/bin/sh\necho "fastdrop 0.1.0"\n' > "$w_shared/fastdrop.exe"
printf 'gui\n' > "$w_shared/fastdrop-gui.exe"
printf 'sibling\n' > "$w_shared/keep-me.exe"
chmod +x "$w_shared/fastdrop.exe"

printf 'lnk\n' > "$w_appdata/Microsoft/Windows/Start Menu/Programs/Fastdrop.lnk"
printf 'db\n' > "$w_appdata/sh.fastdrop/data/fastdrop.db"

cat > "$w_scoop_dir/scoop" <<EOF
#!/bin/sh
if [ "\$1" = "list" ]; then
    printf 'Name     Version Source\n----     ------- ------\nfastdrop 0.1.0   fastdrop\n'
    exit 0
fi
printf '%s\n' "\$*" >> "$w_scoop_log"
EOF
chmod +x "$w_scoop_dir/scoop"

w_out="$(HOME="$w_home" LOCALAPPDATA="$w_local" APPDATA="$w_appdata" FASTDROP_DATA_DIR="" PATH="${w_scoop_dir}:/usr/bin:/bin" FASTDROP_OS=MINGW64_NT-10.0 sh "$UNINSTALLER" --yes --delete-data)"
assert_contains "Windows multi-install detects all 4 items" "Found 4 Fastdrop installations:" "$w_out"
assert_contains "Windows Scoop uninstalls fastdrop" "uninstall fastdrop" "$(cat "$w_scoop_log")"
assert_eq "Windows dedicated Fastdrop dir removed" "0" "$([[ -d "$w_local/Fastdrop" ]] && echo 1 || echo 0)"
assert_eq "Windows shared bin dir preserved" "1" "$([[ -d "$w_shared" ]] && echo 1 || echo 0)"
assert_eq "Windows shared bin sibling file preserved" "1" "$([[ -f "$w_shared/keep-me.exe" ]] && echo 1 || echo 0)"
assert_eq "Windows shared bin fastdrop.exe removed" "0" "$([[ -f "$w_shared/fastdrop.exe" ]] && echo 1 || echo 0)"
assert_eq "Windows shared bin fastdrop-gui.exe removed" "0" "$([[ -f "$w_shared/fastdrop-gui.exe" ]] && echo 1 || echo 0)"
assert_eq "Windows Start Menu shortcut removed" "0" "$([[ -f "$w_appdata/Microsoft/Windows/Start Menu/Programs/Fastdrop.lnk" ]] && echo 1 || echo 0)"
assert_eq "Windows default APPDATA data dir removed" "0" "$([[ -d "$w_appdata/sh.fastdrop/data" ]] && echo 1 || echo 0)"
assert_eq "Windows empty APPDATA parent sh.fastdrop removed" "0" "$([[ -d "$w_appdata/sh.fastdrop" ]] && echo 1 || echo 0)"

echo ""
echo "Uninstall unit tests complete: ${pass} passed, ${fail} failed."
[[ "$fail" -eq 0 ]]
