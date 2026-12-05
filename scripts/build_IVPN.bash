#!/usr/bin/env bash
# Objective: Check local IVPN state vs upstream GitHub CHANGELOG.md, build native openSUSE Tumbleweed RPMs if newer, and request HitL install.
set -euo pipefail

# 1. Enforce your standardized git repository directory structure
WORKSPACE="/home/mdevine/github.com/ivpn/desktop-app"
mkdir -p "$(dirname "$WORKSPACE")"

echo "Checking system environment state..."

# 2. Interrogate local system to see which version is currently installed
if command -v ivpn &> /dev/null; then
    # Extracts the version token (e.g., "3.14.2") from the local binary output
    LOCAL_VER=$(ivpn version | awk '/IVPN CLI/ {print $4}' | sed 's/v//')
    echo "-> Local IVPN version detected: v${LOCAL_VER}"
else
    LOCAL_VER="0.0.0"
    echo "-> No local IVPN installation found on this system."
fi

# 3. Scrape the latest production release token from the upstream GitHub repo
echo "Querying upstream project targets..."
UPSTREAM_CHANGELOG=$(curl -s https://raw.githubusercontent.com/ivpn/desktop-app/master/CHANGELOG.md)
LATEST_VER=$(echo "$UPSTREAM_CHANGELOG" | grep -E "^## Version" | head -n 1 | awk '{ print $3 }' | sed 's/v//')

echo "-> Upstream production version available: v${LATEST_VER}"

# 4. State evaluation logic
if [ "$LOCAL_VER" == "$LATEST_VER" ]; then
    echo "--------------------------------------------------------"
    echo "System is up to date (v${LOCAL_VER}). No compilation needed."
    echo "--------------------------------------------------------"
    exit 0
fi

echo "Newer version detected (v${LOCAL_VER} -> v${LATEST_VER}). Initiating build pipeline..."

# 5. Sync source tree to your tracking workspace
if [ ! -d "$WORKSPACE" ]; then
    git clone https://github.com/ivpn/desktop-app.git "$WORKSPACE"
fi
cd "$WORKSPACE"
git fetch --all
git checkout master
git pull origin master

# 6. Ensure native openSUSE toolchain layers and packaging utilities are populated
echo "Verifying local compilation toolchain and packaging utilities..."
sudo zypper in -y go git nodejs npm gcc make rpm-build libiw-devel ruby ruby-devel rubygems

if ! command -v fpm &> /dev/null; then
    echo "Installing Effing Package Manager (FPM)..."
    sudo gem install fpm
fi

if [ ! -L /usr/bin/fpm ] && [ -f /usr/bin/fpm.ruby4.0 ]; then
    echo "Linking openSUSE native Ruby bin wrapper..."
    sudo ln -sf /usr/bin/fpm.ruby4.0 /usr/bin/fpm
fi

# 7. Execute the native Linux compilation matrix (Suppressing GLIBC prompts globally)
echo "Compiling Base Daemon & CLI..."
export IVPN_BUILD_SKIP_GLIBC_VER_CHECK=true
export IVPN_BUILD_SKIP_GLIBC_VER_CHECK=1

./cli/References/Linux/build.sh -v "${LATEST_VER}"

echo "Compiling Electron GUI..."
./ui/References/Linux/build.sh -v "${LATEST_VER}"

# 8. Post-build HitL package: BEFORE snapshot, deploy commands (printed only), verify commands
RPM_CLI="${WORKSPACE}/cli/References/Linux/_out_bin/amd64/ivpn-${LATEST_VER}-1.x86_64.rpm"
RPM_UI="${WORKSPACE}/ui/References/Linux/_out_bin/amd64/ivpn-ui-${LATEST_VER}-1.x86_64.rpm"

echo "--------------------------------------------------------"
echo "Compilation Complete. RPM artifacts generated in:"
echo "Daemon: ${WORKSPACE}/cli/References/Linux/_out_bin/"
echo "GUI:    ${WORKSPACE}/ui/References/Linux/_out_bin/"
echo "--------------------------------------------------------"

# Read-only commands, but they must never abort the script under
# set -euo pipefail (e.g. rpm -ql fails if a package is absent).
set +e

echo ""
echo "=== BEFORE: installed packages ==="
zypper search --installed-only --match-exact ivpn ivpn-ui
echo ""
echo "=== BEFORE: ivpn file timestamps ==="
rpm -ql ivpn | xargs ls -log
echo ""
echo "=== BEFORE: ivpn-ui file timestamps ==="
rpm -ql ivpn-ui | xargs ls -log

echo ""
echo "=== DEPLOY (copy/paste; NOT executed by this script) ==="
echo "sudo rpm -Uvh ${RPM_CLI}"
echo "sudo rpm -Uvh ${RPM_UI}"

echo ""
echo "=== VERIFY after install (copy/paste; NOT executed by this script) ==="
echo "rpm -ql ivpn | xargs ls -log"
echo "rpm -ql ivpn-ui | xargs ls -log"
