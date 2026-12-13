#!/bin/sh
# YAHK OTA Updater
# Checks GitHub or Gitea Releases for a newer app bundle and installs it.
# Honors the device's updateSource toggle in hub_config.json (github | gitea).
# Called by yahk-updater.timer (systemd) on boot and daily.

set -e

BUNDLE_DIR="${YAHK_BUNDLE_DIR:-/opt/yahk/bundle}"
STAGING_DIR="/opt/yahk/bundle.staging"
PREV_DIR="/opt/yahk/bundle.prev"
VERSION_FILE="/etc/yahk-version"
LOG_TAG="yahk-updater"

# Release API endpoints, mirroring lib/services/update_service.dart.
GITHUB_RELEASE_URL="https://api.github.com/repos/chrisuthe/yahk/releases/latest"
GITEA_RELEASE_URL="https://registry.home.chrisuthe.com/api/v1/repos/chris/yahk/releases?limit=1"

log() {
    logger -t "$LOG_TAG" "$1"
}

current_version() {
    cat "$VERSION_FILE" 2>/dev/null || echo ""
}

auto_update_enabled() {
    [ -n "$CONFIG_FILE" ] || return 0
    grep -q '"autoUpdate":false' "$CONFIG_FILE" && return 1
    return 0
}

# Developer OTA override: when devBundleEnabled is true the updater installs
# devBundleUrl directly, bypassing the release API. Set from the web portal.
dev_bundle_enabled() {
    [ -n "$CONFIG_FILE" ] || return 1
    grep -q '"devBundleEnabled":true' "$CONFIG_FILE"
}

# Read a string value for a JSON key from hub_config.json. Matches the compact
# format Flutter's jsonEncode writes ("key":"value"); empty if unset/missing.
config_value() {
    [ -n "$CONFIG_FILE" ] || return 0
    grep -o "\"$1\":\"[^\"]*\"" "$CONFIG_FILE" | head -1 | sed 's/^[^:]*:"//; s/"$//'
}

# wget wrapper that attaches the Gitea auth header when one is set (the Gitea
# API rejects unauthenticated reads; GitHub needs no header).
fetch() {
    if [ -n "$AUTH_HEADER" ]; then
        wget -q --header="$AUTH_HEADER" "$@"
    else
        wget -q "$@"
    fi
}

# Root-side install paths. YAHK_SYSROOT is empty on a device; tests point it
# at a scratch directory.
SYSROOT="${YAHK_SYSROOT:-}"
LAUNCHER="$SYSROOT/usr/local/bin/yahk-launch"
UNIT_FILE="$SYSROOT/etc/systemd/system/yahk.service"
LAUNCHER_DROPIN="$SYSROOT/etc/systemd/system/yahk.service.d/10-launcher.conf"
RESTART_SUDOERS="$SYSROOT/etc/sudoers.d/yahk-restart"
HOSTNAME_HELPER="$SYSROOT/usr/local/bin/yahk-set-hostname"
HOSTNAME_SUDOERS="$SYSROOT/etc/sudoers.d/yahk-hostname"

# Install $1 (already written) over $2 only when the content differs, via an
# atomic mv so a reader never sees a partial file. Returns 1 if nothing changed.
install_if_changed() {
    if cmp -s "$1" "$2"; then
        rm -f "$1"
        return 1
    fi
    chmod "$3" "$1" && mv -f "$1" "$2"
}

# Install the one-line sudoers rule $2 as $1, only once visudo has passed it.
# The temp name starts with a dot so sudo ignores it until then.
install_sudoers() {
    tmp="$(dirname "$1")/.$(basename "$1").new.$$"
    echo "$2" > "$tmp" || return 1
    if cmp -s "$tmp" "$1"; then
        rm -f "$tmp"
    elif visudo -cf "$tmp" >/dev/null 2>&1; then
        install_if_changed "$tmp" "$1" 440 \
            && log "Installed sudoers rule $(basename "$1")"
    else
        rm -f "$tmp"
        log "Sudoers rule $(basename "$1") failed validation, not installed"
        return 1
    fi
    return 0
}

# Move an install onto the launcher that applies the screen orientation
# (scripts/yahk-launch.sh). Idempotent, and ordered so each step only runs
# once the one it depends on is in place: the unit is never pointed at a
# launcher that is not there. Any failure leaves the unit as it was.
migrate_launcher() {
    bundled="$BUNDLE_DIR/yahk-launch.sh"
    if [ -s "$bundled" ]; then
        mkdir -p "$(dirname "$LAUNCHER")" || return 1
        cp "$bundled" "$LAUNCHER.new.$$" || { rm -f "$LAUNCHER.new.$$"; return 1; }
        if install_if_changed "$LAUNCHER.new.$$" "$LAUNCHER" 755; then
            log "Installed launcher $LAUNCHER"
        fi
    fi
    [ -x "$LAUNCHER" ] || { rm -f "$LAUNCHER.new.$$"; return 1; }

    # A drop-in rather than a rewrite: the unit setup-pi.sh wrote stays intact,
    # and deleting the drop-in is a complete undo. Units that already exec the
    # launcher (fresh installs) need nothing.
    if ! grep -q "^ExecStart=/usr/local/bin/yahk-launch\$" "$UNIT_FILE" 2>/dev/null; then
        mkdir -p "$(dirname "$LAUNCHER_DROPIN")" || return 1
        printf '[Service]\nExecStart=\nExecStart=/usr/local/bin/yahk-launch\n' \
            > "$LAUNCHER_DROPIN.new.$$" || return 1
        if install_if_changed "$LAUNCHER_DROPIN.new.$$" "$LAUNCHER_DROPIN" 644; then
            systemctl daemon-reload
            log "yahk.service now starts through the launcher"
        fi
    fi

    # Lets the app restart itself to apply a new orientation.
    install_sudoers "$RESTART_SUDOERS" \
        "yahk ALL=(root) NOPASSWD: /usr/bin/systemctl restart yahk.service"
}

# Install the hostname helper (scripts/yahk-set-hostname.sh) and the sudoers
# rule that lets the app rename the device with it. Only ever installs: the
# updater never changes the hostname itself. The rule goes in only once the
# helper it names is in place.
migrate_hostname_helper() {
    bundled="$BUNDLE_DIR/yahk-set-hostname.sh"
    if [ -s "$bundled" ]; then
        mkdir -p "$(dirname "$HOSTNAME_HELPER")" || return 1
        cp "$bundled" "$HOSTNAME_HELPER.new.$$" || { rm -f "$HOSTNAME_HELPER.new.$$"; return 1; }
        if install_if_changed "$HOSTNAME_HELPER.new.$$" "$HOSTNAME_HELPER" 755; then
            log "Installed hostname helper $HOSTNAME_HELPER"
        fi
    fi
    [ -x "$HOSTNAME_HELPER" ] || return 1
    install_sudoers "$HOSTNAME_SUDOERS" \
        "yahk ALL=(root) NOPASSWD: /usr/local/bin/yahk-set-hostname"
}

# Manual recovery / repair: sudo yahk-updater --migrate-only
if [ "$1" = "--migrate-only" ]; then
    status=0
    migrate_launcher || { log "Launcher migration incomplete"; status=1; }
    migrate_hostname_helper || { log "Hostname helper migration incomplete"; status=1; }
    exit $status
fi

# hub_config.json drives both the auto-update gate and the update source.
CONFIG_FILE=$(find /root /home -name hub_config.json -type f 2>/dev/null | head -1)

if ! auto_update_enabled; then
    log "Auto-update disabled in config, skipping"
    exit 0
fi

DEV_BUNDLE_URL=$(config_value devBundleUrl)

if dev_bundle_enabled && [ -n "$DEV_BUNDLE_URL" ]; then
    # Install the pasted bundle directly — no release lookup, no version gate,
    # no prerelease check. Reinstalls on every run while the toggle is on, so
    # turn it off when done. Arbitrary URLs carry no auth header. The bundle's
    # optional sibling .sha256 is still honored below if present. Writing "dev"
    # as the version guarantees a clean reinstall of a real release afterward.
    BUNDLE_URL="$DEV_BUNDLE_URL"
    LATEST_VERSION="dev"
    AUTH_HEADER=""
    log "Dev bundle override active: $BUNDLE_URL"
else
    # Pick the release source from the device toggle (absent/empty -> github).
    UPDATE_SOURCE=$(config_value updateSource)
    [ -n "$UPDATE_SOURCE" ] || UPDATE_SOURCE="github"

    if [ "$UPDATE_SOURCE" = "gitea" ]; then
        RELEASE_URL="$GITEA_RELEASE_URL"
        GITEA_TOKEN=$(config_value giteaApiToken)
        if [ -n "$GITEA_TOKEN" ]; then
            AUTH_HEADER="Authorization: token $GITEA_TOKEN"
        else
            AUTH_HEADER=""
        fi
    else
        RELEASE_URL="$GITHUB_RELEASE_URL"
        AUTH_HEADER=""
    fi

    log "Checking for updates (source: $UPDATE_SOURCE)..."

    RELEASE_JSON=$(fetch -O - "$RELEASE_URL" 2>/dev/null) || {
        log "Failed to fetch release info"
        exit 1
    }

    LATEST_TAG=$(echo "$RELEASE_JSON" | grep -o '"tag_name": *"[^"]*"' | head -1 | cut -d'"' -f4)
    LATEST_VERSION="${LATEST_TAG#v}"

    IS_PRERELEASE=$(echo "$RELEASE_JSON" | grep -o '"prerelease": *true' | head -1)
    if [ -n "$IS_PRERELEASE" ]; then
        log "Latest release is a pre-release, skipping"
        exit 0
    fi

    CURRENT=$(current_version)
    log "Current: $CURRENT, Latest: $LATEST_VERSION"

    if [ "$CURRENT" = "$LATEST_VERSION" ]; then
        log "Already up to date"
        exit 0
    fi

    if [ -z "$LATEST_VERSION" ]; then
        log "Could not determine latest version"
        exit 1
    fi

    BUNDLE_URL=$(echo "$RELEASE_JSON" | grep -o '"browser_download_url": *"[^"]*yahk-bundle-[^"]*\.tar\.gz"' | head -1 | cut -d'"' -f4)

    if [ -z "$BUNDLE_URL" ]; then
        log "No bundle asset found in release $LATEST_TAG"
        exit 1
    fi
fi

log "Downloading $BUNDLE_URL ..."

rm -rf "$STAGING_DIR"
mkdir -p "$STAGING_DIR"

# Preserve the bundle's versioned filename locally — the release's .sha256
# file references the exact asset name (e.g. "yahk-bundle-1.4.7.tar.gz"),
# so `sha256sum -c` needs to find the file under that name.
BUNDLE_FILENAME=$(basename "$BUNDLE_URL")
LOCAL_BUNDLE="/tmp/${BUNDLE_FILENAME}"

fetch -O "$LOCAL_BUNDLE" "$BUNDLE_URL" || {
    log "Download failed"
    rm -f "$LOCAL_BUNDLE"
    rm -rf "$STAGING_DIR"
    exit 1
}

CHECKSUM_URL="${BUNDLE_URL%.tar.gz}.sha256"
CHECKSUM_FILENAME=$(basename "$CHECKSUM_URL")
LOCAL_CHECKSUM="/tmp/${CHECKSUM_FILENAME}"

# Download checksum (delete on failure so the -s check below skips it)
fetch -O "$LOCAL_CHECKSUM" "$CHECKSUM_URL" || {
    rm -f "$LOCAL_CHECKSUM"
    log "Checksum file not found, skipping verification"
}

if [ -f "$LOCAL_CHECKSUM" ] && [ -s "$LOCAL_CHECKSUM" ]; then
    cd /tmp && sha256sum -c "$CHECKSUM_FILENAME" || {
        log "Checksum verification failed — aborting update"
        rm -f "$LOCAL_BUNDLE" "$LOCAL_CHECKSUM"
        exit 1
    }
fi

tar xzf "$LOCAL_BUNDLE" -C "$STAGING_DIR" || {
    log "Extract failed"
    rm -rf "$STAGING_DIR"
    rm -f "$LOCAL_BUNDLE" "$LOCAL_CHECKSUM"
    exit 1
}
rm -f "$LOCAL_BUNDLE" "$LOCAL_CHECKSUM"

rm -rf "$PREV_DIR"
if [ -d "$BUNDLE_DIR" ]; then
    mv "$BUNDLE_DIR" "$PREV_DIR"
fi
mv "$STAGING_DIR" "$BUNDLE_DIR"

# Ensure bundle is owned by yahk user (service runs as non-root)
chown -R yahk:yahk "$BUNDLE_DIR" 2>/dev/null || true

cp /etc/yahk-version /etc/yahk-version.prev 2>/dev/null
echo "$LATEST_VERSION" > "$VERSION_FILE"

# Self-refresh the updater for the NEXT run. The bundle now ships its own copy
# of this script, so install it over /usr/bin/yahk-updater when it differs.
# Do not re-exec mid-run. Write to a temp file and atomically mv into place so a
# partial copy can never truncate the running updater (the file systemd execs
# next run); a missing/empty bundled script or a failed copy leaves it intact.
BUNDLED_UPDATER="$BUNDLE_DIR/yahk-updater.sh"
SELF="/usr/bin/yahk-updater"
if [ -s "$BUNDLED_UPDATER" ] && ! cmp -s "$BUNDLED_UPDATER" "$SELF"; then
    TMP="$SELF.new.$$"
    if err=$(cp "$BUNDLED_UPDATER" "$TMP" 2>&1) && chmod +x "$TMP" && mv -f "$TMP" "$SELF"; then
        log "Updater self-updated (effective next run)"
    else
        rm -f "$TMP"
        log "Updater self-update failed, kept existing $SELF: $err"
    fi
fi

# Runs from the updater installed by the previous release, so an existing
# install gains screen rotation one update after the release that ships it.
migrate_launcher || log "Launcher migration incomplete, yahk.service unchanged"
migrate_hostname_helper || log "Hostname helper migration incomplete, rename unavailable"

log "Updated to $LATEST_VERSION, restarting yahk.service"
systemctl restart yahk.service
