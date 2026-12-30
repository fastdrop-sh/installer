#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALLER="$ROOT_DIR/install.sh"

WORK_DIR="$(mktemp -d)"
SERVER_PID=""
cleanup() {
    if [[ -n "$SERVER_PID" ]]; then
        kill "$SERVER_PID" 2>/dev/null || true
        wait "$SERVER_PID" 2>/dev/null || true
    fi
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

# Build mock HTTP fixture tree
SRV_DIR="$WORK_DIR/www"
mkdir -p "$SRV_DIR/v0.1.0" "$SRV_DIR/v0.1.0-bad"
printf 'v0.1.0\n' > "$SRV_DIR/latest.txt"

# Mock macOS .app.zip
MAC_STAGE="$WORK_DIR/mac-stage"
mkdir -p "$MAC_STAGE/Fastdrop.app/Contents/Resources/bin"
cat > "$MAC_STAGE/Fastdrop.app/Contents/Resources/bin/fastdrop" <<'EOF'
#!/bin/sh
echo "fastdrop 0.1.0"
EOF
chmod +x "$MAC_STAGE/Fastdrop.app/Contents/Resources/bin/fastdrop"
(cd "$MAC_STAGE" && zip -qr "$SRV_DIR/v0.1.0/Fastdrop-0.1.0-aarch64-apple-darwin.app.zip" Fastdrop.app)

# Mock Windows .zip
WIN_STAGE="$WORK_DIR/win-stage"
mkdir -p "$WIN_STAGE"
cat > "$WIN_STAGE/fastdrop.exe" <<'EOF'
#!/bin/sh
echo "fastdrop 0.1.0"
EOF
cat > "$WIN_STAGE/fastdrop-gui.exe" <<'EOF'
#!/bin/sh
echo "fastdrop-gui 0.1.0"
EOF
chmod +x "$WIN_STAGE/fastdrop.exe" "$WIN_STAGE/fastdrop-gui.exe"
(cd "$WIN_STAGE" && zip -qr "$SRV_DIR/v0.1.0/fastdrop-0.1.0-x86_64-pc-windows-msvc.zip" fastdrop.exe fastdrop-gui.exe)

# Mock Linux packages
printf 'mock deb package\n' > "$SRV_DIR/v0.1.0/fastdrop_0.1.0_amd64.deb"
printf 'mock rpm package\n' > "$SRV_DIR/v0.1.0/fastdrop-0.1.0-1.x86_64.rpm"
printf 'mock arch package\n' > "$SRV_DIR/v0.1.0/fastdrop-0.1.0-1-x86_64.pkg.tar.zst"

# Generate valid SHA256SUMS.txt
python3 - "$SRV_DIR/v0.1.0" <<'PY'
import hashlib
import sys
from pathlib import Path

d = Path(sys.argv[1])
lines = []
for p in sorted(d.iterdir()):
    if p.name == "SHA256SUMS.txt" or not p.is_file():
        continue
    h = hashlib.sha256(p.read_bytes()).hexdigest()
    lines.append(f"{h}  {p.name}\n")
(d / "SHA256SUMS.txt").write_text("".join(lines), encoding="utf-8")
PY

# Tampered SHA256SUMS.txt fixture
cp "$SRV_DIR/v0.1.0/Fastdrop-0.1.0-aarch64-apple-darwin.app.zip" "$SRV_DIR/v0.1.0-bad/Fastdrop-0.1.0-bad-aarch64-apple-darwin.app.zip"
printf '0000000000000000000000000000000000000000000000000000000000000000  Fastdrop-0.1.0-bad-aarch64-apple-darwin.app.zip\n' \
    > "$SRV_DIR/v0.1.0-bad/SHA256SUMS.txt"

# Start local HTTP server on an ephemeral port
PORT_FILE="$WORK_DIR/port"
python3 - "$SRV_DIR" "$PORT_FILE" <<'PY' &
import http.server
import os
import socketserver
import sys

os.chdir(sys.argv[1])
port_file = sys.argv[2]

class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, format, *args):
        pass

with socketserver.TCPServer(("127.0.0.1", 0), QuietHandler) as httpd:
    port = httpd.server_address[1]
    with open(port_file, "w") as f:
        f.write(str(port))
    httpd.serve_forever()
PY
SERVER_PID=$!

for _ in $(seq 1 50); do
    [[ -s "$PORT_FILE" ]] && break
    sleep 0.1
done
PORT="$(cat "$PORT_FILE")"
BASE_URL="http://127.0.0.1:${PORT}"

# 1. --help
out="$(sh "$INSTALLER" --help)"
assert_contains "--help prints usage" "Fastdrop installer" "$out"

# 2. Version resolution from latest.txt + --dry-run
out="$(FASTDROP_OS=Darwin FASTDROP_ARCH=arm64 FASTDROP_NO_BREW=1 sh "$INSTALLER" --dry-run --base-url "$BASE_URL")"
assert_contains "resolves latest.txt version" "Version:   v0.1.0" "$out"
assert_contains "dry-run exits cleanly" "Dry run complete" "$out"

# 3. Interactive prompt: 'n' cancels without installing
app_dir="$WORK_DIR/cancel-apps"
bin_dir="$WORK_DIR/cancel-bin"
out="$(printf 'n\n' | FASTDROP_STDIN_CONFIRM=1 FASTDROP_OS=Darwin FASTDROP_ARCH=arm64 FASTDROP_NO_BREW=1 sh "$INSTALLER" --base-url "$BASE_URL" --app-dir "$app_dir" --bin-dir "$bin_dir")"
assert_contains "prompt 'n' cancels install" "Installation cancelled." "$out"
assert_eq "cancelled install did not create Fastdrop.app" "0" "$([[ -d "$app_dir/Fastdrop.app" ]] && echo 1 || echo 0)"

# 4. Interactive prompt: pressing Enter (default Y) proceeds and installs macOS .app.zip
app_dir="$WORK_DIR/enter-apps"
bin_dir="$WORK_DIR/enter-bin"
out="$(printf '\n' | FASTDROP_STDIN_CONFIRM=1 FASTDROP_OS=Darwin FASTDROP_ARCH=arm64 FASTDROP_NO_BREW=1 sh "$INSTALLER" --base-url "$BASE_URL" --app-dir "$app_dir" --bin-dir "$bin_dir")"
assert_contains "Enter default Y verifies sha256" "Verified SHA-256" "$out"
assert_contains "Enter default Y executes linked CLI" "fastdrop 0.1.0" "$out"
assert_eq "macOS fallback creates symlink" "1" "$([[ -L "$bin_dir/fastdrop" ]] && echo 1 || echo 0)"

# 5. Tampered checksum aborts before extraction
bad_app_dir="$WORK_DIR/bad-apps"
bad_bin_dir="$WORK_DIR/bad-bin"
set +e
bad_out="$(FASTDROP_OS=Darwin FASTDROP_ARCH=arm64 FASTDROP_NO_BREW=1 sh "$INSTALLER" --yes --version 0.1.0-bad --base-url "$BASE_URL" --app-dir "$bad_app_dir" --bin-dir "$bad_bin_dir" 2>&1)"
bad_rc=$?
set -e
assert_eq "tampered checksum exits non-zero" "1" "$bad_rc"
assert_contains "tampered checksum reports failure" "SHA-256 verification failed" "$bad_out"
assert_eq "tampered checksum does not create app" "0" "$([[ -d "$bad_app_dir/Fastdrop.app" ]] && echo 1 || echo 0)"

# 6. macOS Homebrew branch (with stubbed brew)
stub_brew_dir="$WORK_DIR/stub-brew"
brew_log="$WORK_DIR/brew.log"
mkdir -p "$stub_brew_dir"
cat > "$stub_brew_dir/brew" <<EOF
#!/bin/sh
if [ "\$1" = "list" ]; then
    exit 1
fi
printf '%s\n' "\$*" >> "$brew_log"
EOF
chmod +x "$stub_brew_dir/brew"
out="$(PATH="${stub_brew_dir}:${PATH}" FASTDROP_OS=Darwin FASTDROP_ARCH=arm64 sh "$INSTALLER" --yes --base-url "$BASE_URL")"
assert_contains "macOS brew branch announces Homebrew" "Method:    Homebrew Cask" "$out"
assert_contains "macOS brew branch runs brew install" "install --cask fastdrop-sh/tap/fastdrop" "$(cat "$brew_log")"

# 7. Linux distro detection across Debian/Ubuntu, Red Hat/SUSE and Arch derivatives
check_linux_distro() {
    local name="$1" os_release_body="$2" expected_asset="$3"
    local os_file="$WORK_DIR/os-release-${name}"
    printf '%s\n' "$os_release_body" > "$os_file"
    local res
    res="$(FASTDROP_OS=Linux FASTDROP_ARCH=x86_64 FASTDROP_OS_RELEASE="$os_file" sh "$INSTALLER" --dry-run --version 0.1.0 --base-url "$BASE_URL")"
    assert_contains "Linux distro ${name} selects ${expected_asset}" "$expected_asset" "$res"
}

check_linux_distro "ubuntu" $'ID=ubuntu\nID_LIKE=debian\nPRETTY_NAME="Ubuntu 24.04 LTS"' "fastdrop_0.1.0_amd64.deb"
check_linux_distro "debian" $'ID=debian\nPRETTY_NAME="Debian GNU/Linux 12"' "fastdrop_0.1.0_amd64.deb"
check_linux_distro "mint" $'ID=linuxmint\nID_LIKE="ubuntu debian"\nPRETTY_NAME="Linux Mint 22"' "fastdrop_0.1.0_amd64.deb"
check_linux_distro "pop" $'ID=pop\nID_LIKE="ubuntu debian"\nPRETTY_NAME="Pop!_OS 24.04"' "fastdrop_0.1.0_amd64.deb"
check_linux_distro "fedora" $'ID=fedora\nPRETTY_NAME="Fedora Linux 41"' "fastdrop-0.1.0-1.x86_64.rpm"
check_linux_distro "rocky" $'ID=rocky\nID_LIKE="rhel centos fedora"\nPRETTY_NAME="Rocky Linux 9"' "fastdrop-0.1.0-1.x86_64.rpm"
check_linux_distro "opensuse" $'ID=opensuse-tumbleweed\nID_LIKE="opensuse suse"\nPRETTY_NAME="openSUSE Tumbleweed"' "fastdrop-0.1.0-1.x86_64.rpm"
check_linux_distro "arch" $'ID=arch\nPRETTY_NAME="Arch Linux"' "fastdrop-0.1.0-1-x86_64.pkg.tar.zst"
check_linux_distro "manjaro" $'ID=manjaro\nID_LIKE=arch\nPRETTY_NAME="Manjaro Linux"' "fastdrop-0.1.0-1-x86_64.pkg.tar.zst"
check_linux_distro "endeavouros" $'ID=endeavouros\nID_LIKE=arch\nPRETTY_NAME="EndeavourOS"' "fastdrop-0.1.0-1-x86_64.pkg.tar.zst"
check_linux_distro "cachyos" $'ID=cachyos\nID_LIKE=arch\nPRETTY_NAME="CachyOS"' "fastdrop-0.1.0-1-x86_64.pkg.tar.zst"

# 8. Windows Git Bash Scoop branch (stubbed scoop)
stub_scoop_dir="$WORK_DIR/stub-scoop"
scoop_log="$WORK_DIR/scoop.log"
mkdir -p "$stub_scoop_dir"
cat > "$stub_scoop_dir/scoop" <<EOF
#!/bin/sh
if [ "\$1" = "list" ] || [ "\$1" = "bucket" ] && [ "\${2:-}" = "list" ]; then
    exit 0
fi
printf '%s\n' "\$*" >> "$scoop_log"
EOF
chmod +x "$stub_scoop_dir/scoop"
out="$(PATH="${stub_scoop_dir}:${PATH}" FASTDROP_OS=MINGW64_NT-10.0 FASTDROP_ARCH=x86_64 sh "$INSTALLER" --yes --base-url "$BASE_URL")"
assert_contains "Windows Git Bash Scoop branch announces Scoop" "Method:    Scoop" "$out"
assert_contains "Windows Git Bash Scoop adds bucket" "bucket add fastdrop https://github.com/fastdrop-sh/scoop-bucket" "$(cat "$scoop_log")"
assert_contains "Windows Git Bash Scoop installs fastdrop" "install fastdrop" "$(cat "$scoop_log")"

# 9. Windows Git Bash .zip fallback
win_dest="$WORK_DIR/win-install"
out="$(FASTDROP_OS=MINGW64_NT-10.0 FASTDROP_ARCH=x86_64 FASTDROP_NO_SCOOP=1 sh "$INSTALLER" --yes --base-url "$BASE_URL" --bin-dir "$win_dest")"
assert_contains "Windows .zip fallback verifies sha256" "Verified SHA-256" "$out"
assert_eq "Windows .zip extracts fastdrop.exe" "1" "$([[ -f "$win_dest/fastdrop.exe" ]] && echo 1 || echo 0)"
assert_eq "Windows .zip extracts fastdrop-gui.exe" "1" "$([[ -f "$win_dest/fastdrop-gui.exe" ]] && echo 1 || echo 0)"

# 10. Unsupported architecture fails cleanly
set +e
arch_out="$(FASTDROP_OS=Darwin FASTDROP_ARCH=x86_64 sh "$INSTALLER" --yes --version 0.1.0 2>&1)"
arch_rc=$?
set -e
assert_eq "macOS x86_64 fails cleanly" "1" "$arch_rc"
assert_contains "macOS x86_64 explains arm64 requirement" "Apple Silicon (arm64)" "$arch_out"

echo ""
echo "Unit tests complete: ${pass} passed, ${fail} failed."
[[ "$fail" -eq 0 ]]
