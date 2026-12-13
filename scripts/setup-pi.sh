#!/bin/bash
# YAHK Pi Setup Script
# Run on a fresh Raspberry Pi OS Lite (64-bit) installation, or re-run
# to upgrade an existing installation (idempotent).
#
# Usage: curl -sL https://raw.githubusercontent.com/chrisuthe/yahk/main/scripts/setup-pi.sh | sudo bash
#
# Hostname: a Pi still on a stock name (raspberrypi, yahk, hearth, ...) becomes
# yahk-<4 hex digits of its serial>; any other name is kept. To choose one:
#   curl -sL .../setup-pi.sh | sudo YAHK_HOSTNAME=kitchen bash
#
# Prerequisites:
# - Raspberry Pi OS Lite 64-bit flashed and booted
# - Network connected (ethernet or WiFi configured via Pi Imager)
# - SSH enabled (via Pi Imager)

set -e

echo "=== YAHK Pi Setup ==="

# --- Dependencies ---
echo "Installing dependencies..."
sudo apt-get update -qq
sudo apt-get install -y -qq \
    cmake libgl1-mesa-dev libgles2-mesa-dev libegl1-mesa-dev \
    libdrm-dev libgbm-dev libinput-dev libudev-dev libsystemd-dev \
    libxkbcommon-dev libvulkan-dev \
    libasound2 \
    libffi-dev libssl-dev python3-dev python3-venv \
    libmpv2 pulseaudio-utils \
    pipewire pipewire-pulse pipewire-alsa wireplumber \
    gstreamer1.0-plugins-base gstreamer1.0-plugins-good \
    gstreamer1.0-plugins-bad gstreamer1.0-alsa \
    gstreamer1.0-libav gstreamer1.0-tools \
    gstreamer1.0-wpe libwpewebkit-2.0-1 libwpebackend-fdo-1.0-1 \
    libwpewebkit-2.0-dev \
    ffmpeg \
    network-manager avahi-daemon \
    git wget

# --- YAHK user ---
if ! id yahk &>/dev/null; then
    sudo useradd -r -m -s /usr/sbin/nologin yahk
    echo "Created yahk user"
fi
sudo usermod -aG video,input,render,audio,netdev,systemd-journal yahk

# --- PipeWire under the yahk user ---
# Enable lingering so the yahk user's systemd --user instance survives
# without an active session. The pipewire/pipewire-pulse/wireplumber
# packages install user-default wants symlinks, so once the user instance
# is up the daemons auto-start. We also force-start them here for the
# already-running session that triggered this script.
sudo loginctl enable-linger yahk
sudo -u yahk XDG_RUNTIME_DIR=/run/user/$(id -u yahk) \
    systemctl --user enable --now pipewire pipewire-pulse wireplumber 2>&1 | head -3 || true

# Pin the HDMI sink and USB mic as defaults. WirePlumber's auto-selection
# can pick the snd-aloop loopback or the USB device's headphone jack as
# default, neither of which is what we want on a kiosk. wpctl set-default
# writes to ~/.local/state/wireplumber/default-nodes with stable node
# names that survive reboots and device-id renumbering.
sleep 2  # Let WirePlumber finish initial enumeration
HDMI_SINK=$(sudo -u yahk XDG_RUNTIME_DIR=/run/user/$(id -u yahk) \
    wpctl status 2>/dev/null | awk '/Sinks:/,/Sources:/' \
    | grep -i "hdmi" | head -1 | grep -oE '[0-9]+' | head -1)
USB_SOURCE=$(sudo -u yahk XDG_RUNTIME_DIR=/run/user/$(id -u yahk) \
    wpctl status 2>/dev/null | awk '/Sources:/,/Filters:/' \
    | grep -iE "usb|pdp|audio device" | head -1 | grep -oE '[0-9]+' | head -1)
if [ -n "$HDMI_SINK" ]; then
    sudo -u yahk XDG_RUNTIME_DIR=/run/user/$(id -u yahk) \
        wpctl set-default "$HDMI_SINK"
    echo "PipeWire default sink -> HDMI (id $HDMI_SINK)"
fi
if [ -n "$USB_SOURCE" ]; then
    sudo -u yahk XDG_RUNTIME_DIR=/run/user/$(id -u yahk) \
        wpctl set-default "$USB_SOURCE"
    echo "PipeWire default source -> USB mic (id $USB_SOURCE)"
fi

# --- flutter-pi (YAHK fork) ---
# Patches live as commits on the `hearth` branch of the fork. See
# UPSTREAM_PIN in the fork repo for which upstream commit it tracks.
# Primary: Gitea (private, home network). Fallback: GitHub mirror.
#
# Pinned to a tag, not `hearth`: a branch clone means two Pis provisioned a
# week apart run different binaries with no record of which. Renovate bumps
# this tag under review (never automerged) — see
# docs/specs/2026-08-12-dependency-maintenance-process-design.md.
FORK_TAG="v1.0.0"
FORK_GITEA="https://registry.home.chrisuthe.com/chris/flutter-pi-hearth.git"
FORK_GITHUB="https://github.com/chrisuthe/flutter-pi-hearth.git"
echo "Building flutter-pi from YAHK fork (${FORK_TAG})..."
cd /tmp
rm -rf flutter-pi
if ! git clone --depth 1 -b "$FORK_TAG" "$FORK_GITEA" flutter-pi 2>/dev/null; then
    echo "Gitea unreachable, falling back to GitHub mirror..."
    git clone --depth 1 -b "$FORK_TAG" "$FORK_GITHUB" flutter-pi
fi
cd flutter-pi

mkdir -p build && cd build
cmake ..
make -j$(nproc)
sudo make install
cd /tmp && rm -rf flutter-pi
echo "flutter-pi installed to /usr/local/bin/flutter-pi"

# --- Bundle directory ---
sudo mkdir -p /opt/yahk/bundle
sudo chown -R yahk:yahk /opt/yahk

# --- Config directory ---
# New installs use /home/yahk/.local/share/io.yahk.app/
# Migrate from old root-based config if it exists
NEW_CONFIG_DIR="/home/yahk/.local/share/io.yahk.app"
sudo mkdir -p "$NEW_CONFIG_DIR"

# Migrate existing config from any previous location
if [ ! -f "$NEW_CONFIG_DIR/hub_config.json" ]; then
    FOUND_CONFIG=$(sudo find /root /home -name hub_config.json -path "*/io.yahk.app/*" -type f 2>/dev/null | head -1)
    if [ -n "$FOUND_CONFIG" ]; then
        echo "Migrating config from $FOUND_CONFIG..."
        sudo cp "$FOUND_CONFIG" "$NEW_CONFIG_DIR/hub_config.json"
        echo "Config migrated."
    fi
fi

sudo chown -R yahk:yahk /home/yahk/.local
sudo chmod 700 "$NEW_CONFIG_DIR"

# --- Download latest bundle ---
# Stop service if running (safe to fail if not installed yet)
sudo systemctl stop yahk.service 2>/dev/null || true

BUNDLE_URL="${1:-}"
if [ -z "$BUNDLE_URL" ]; then
    echo "Downloading latest bundle from GitHub..."
    RELEASE_JSON=$(wget -qO- "https://api.github.com/repos/chrisuthe/yahk/releases/latest" 2>/dev/null || true)
    BUNDLE_URL=$(echo "$RELEASE_JSON" | grep -o '"browser_download_url": *"[^"]*yahk-bundle-[^"]*\.tar\.gz"' | head -1 | cut -d'"' -f4)
fi

if [ -n "$BUNDLE_URL" ]; then
    # Extract version from release JSON (same as OTA updater)
    LATEST_TAG=$(echo "$RELEASE_JSON" | grep -o '"tag_name": *"[^"]*"' | head -1 | cut -d'"' -f4)
    LATEST_VERSION="${LATEST_TAG#v}"

    echo "Downloading bundle from: $BUNDLE_URL"
    wget -qO /tmp/yahk-bundle.tar.gz "$BUNDLE_URL"
    # Extract to staging dir, then swap (preserves running state if service restarts)
    sudo rm -rf /opt/yahk/bundle.staging
    sudo mkdir -p /opt/yahk/bundle.staging
    sudo tar xzf /tmp/yahk-bundle.tar.gz -C /opt/yahk/bundle.staging/
    sudo chmod +x /opt/yahk/bundle.staging/flutter-pi 2>/dev/null || true
    # Atomic swap
    sudo rm -rf /opt/yahk/bundle.prev
    [ -d /opt/yahk/bundle ] && sudo mv /opt/yahk/bundle /opt/yahk/bundle.prev
    sudo mv /opt/yahk/bundle.staging /opt/yahk/bundle
    sudo chown -R yahk:yahk /opt/yahk
    rm -f /tmp/yahk-bundle.tar.gz
    # Write version so OTA updater knows what's installed
    if [ -n "$LATEST_VERSION" ]; then
        cp /etc/yahk-version /etc/yahk-version.prev 2>/dev/null
        echo "$LATEST_VERSION" > /etc/yahk-version
    fi
    echo "Bundle installed (${LATEST_VERSION:-unknown})."
else
    echo "No bundle found. Copy the bundle manually to /opt/yahk/bundle/"
fi

# --- Launcher ---
# yahk.service starts flutter-pi through this so the screen orientation set
# in Settings is applied at launch. Root-owned and outside the bundle: an OTA
# rollback swaps the bundle, and must not take the unit's ExecStart with it.
echo "Installing launcher..."
LAUNCH_TMP=$(mktemp)
if [ -s /opt/yahk/bundle/yahk-launch.sh ]; then
    cp /opt/yahk/bundle/yahk-launch.sh "$LAUNCH_TMP"
else
    # || true: under set -e a failed fetch would exit here, before the check
    # below can say what went wrong.
    wget -qO "$LAUNCH_TMP" https://raw.githubusercontent.com/chrisuthe/yahk/main/scripts/yahk-launch.sh || true
fi
if [ ! -s "$LAUNCH_TMP" ]; then
    echo "ERROR: could not fetch yahk-launch.sh"
    exit 1
fi
sudo install -o root -g root -m 755 "$LAUNCH_TMP" /usr/local/bin/yahk-launch
rm -f "$LAUNCH_TMP"

# --- Hostname ---
# Every Pi used to be named yahk, so a second one came up as yahk-2.local while
# the app still pointed at yahk.local. The helper gives each Pi its own name and
# is also what Settings uses to rename it; it keeps /etc/hosts in step, so sudo
# keeps resolving the host. Set before the services start.
echo "Installing hostname helper..."
HOSTNAME_TMP=$(mktemp)
if [ -s /opt/yahk/bundle/yahk-set-hostname.sh ]; then
    cp /opt/yahk/bundle/yahk-set-hostname.sh "$HOSTNAME_TMP"
else
    wget -qO "$HOSTNAME_TMP" https://raw.githubusercontent.com/chrisuthe/yahk/main/scripts/yahk-set-hostname.sh || true
fi
if [ ! -s "$HOSTNAME_TMP" ]; then
    echo "ERROR: could not fetch yahk-set-hostname.sh"
    exit 1
fi
sudo install -o root -g root -m 755 "$HOSTNAME_TMP" /usr/local/bin/yahk-set-hostname
rm -f "$HOSTNAME_TMP"
if [ -n "${YAHK_HOSTNAME:-}" ]; then
    if ! sudo /usr/local/bin/yahk-set-hostname "$YAHK_HOSTNAME"; then
        echo "ERROR: YAHK_HOSTNAME=$YAHK_HOSTNAME is not a usable hostname"
        exit 1
    fi
else
    sudo /usr/local/bin/yahk-set-hostname --default
fi

# --- Systemd services ---

# Main YAHK service (runs as yahk user)
sudo tee /etc/systemd/system/yahk.service > /dev/null << 'EOF'
[Unit]
Description=YAHK Smart Home Kiosk
After=network-online.target systemd-modules-load.service
Wants=network-online.target
# getty@tty1 grabs DRM master on tty1 and prevents flutter-pi from
# acquiring the display. Conflicting with it tells systemd to stop
# getty whenever yahk starts (including after reboot).
Conflicts=getty@tty1.service
OnFailure=yahk-rollback.service

[Service]
Type=simple
User=yahk
Group=yahk
RuntimeDirectory=yahk
Environment=XDG_RUNTIME_DIR=/run/yahk
# PipeWire's daemon socket lives at /run/user/999/pipewire-0 (where the
# yahk user's per-user systemd manager runs PipeWire under linger).
# flutter-pi's libasound otherwise looks at \$XDG_RUNTIME_DIR/pipewire-0
# which doesn't exist, and the connection silently fails — clients open
# default, get no errors, but never register with the daemon.
Environment=PIPEWIRE_RUNTIME_DIR=/run/user/999
ExecStart=/usr/local/bin/yahk-launch
Environment=LD_LIBRARY_PATH=/opt/yahk/bundle
Environment=YAHK_NO_MEDIAKIT=1
# Never autoplug GStreamer's AV1 parser/decoder: gstav1parse has an assertion
# that abort()s (core-dumps flutter-pi) during decodebin autoplug on some
# streams, which then trips the rollback loop. The Pi can't play AV1 anyway,
# and Plex transcodes to H.264, so disabling AV1 elements only removes a crash.
Environment=GST_PLUGIN_FEATURE_RANK=av1parse:NONE,av1dec:NONE
Restart=on-failure
RestartSec=5
StartLimitIntervalSec=60
StartLimitBurst=3

[Install]
WantedBy=multi-user.target
EOF

# Rollback service (runs as root to swap bundles)
sudo tee /etc/systemd/system/yahk-rollback.service > /dev/null << 'EOF'
[Unit]
Description=YAHK rollback on repeated failures
After=yahk.service

[Service]
Type=oneshot
ExecStart=/bin/sh -c '\
  if [ -d /opt/yahk/bundle.prev ]; then \
    rm -rf /opt/yahk/bundle && \
    mv /opt/yahk/bundle.prev /opt/yahk/bundle && \
    cp /etc/yahk-version.prev /etc/yahk-version 2>/dev/null; \
    chown -R yahk:yahk /opt/yahk; \
    logger -t yahk-rollback "Rolled back to previous bundle"; \
    systemctl reset-failed yahk.service; \
    systemctl start yahk.service; \
  else \
    logger -t yahk-rollback "No previous bundle to roll back to"; \
  fi'
EOF

# OTA updater service (runs as root for privileged file operations)
echo "Installing OTA updater..."
sudo wget -qO /usr/bin/yahk-updater https://raw.githubusercontent.com/chrisuthe/yahk/main/scripts/yahk-updater.sh
sudo chmod +x /usr/bin/yahk-updater

sudo tee /etc/systemd/system/yahk-updater.service > /dev/null << 'EOF'
[Unit]
Description=YAHK OTA App Updater
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/bin/yahk-updater
EOF

sudo tee /etc/systemd/system/yahk-updater.timer > /dev/null << 'EOF'
[Unit]
Description=Daily YAHK update check

[Timer]
OnBootSec=2min
OnCalendar=daily
Persistent=true

[Install]
WantedBy=timers.target
EOF

# Audio routing: PipeWire owns HDMI; OBS streaming captures from the
# HDMI sink's auto-generated .monitor port (see lib/services/stream_service.dart).
# No /etc/asound.conf or snd-aloop loopback needed — every PipeWire sink
# carries everything mixed to it on its monitor port regardless of source.

# --- Linux Voice Assistant ---
# OHF's voice satellite (replaced wyoming-satellite in 2026-04 migration —
# see docs/specs/2026-04-26-linux-voice-assistant-migration-design.md).
# Talks to HA via the ESPHome protocol (port 6053, mDNS auto-discovered).
# Bundles openWakeWord with `okay_nabu` as the default. Uses PipeWire's
# pulse-compat socket directly — no aplay/arecord subprocesses.
echo "Installing Linux Voice Assistant..."
sudo install -d -o yahk -g yahk /opt/lva
if [ ! -d /opt/lva/linux-voice-assistant ]; then
    sudo -u yahk git clone --depth 1 \
        https://github.com/OHF-Voice/linux-voice-assistant.git \
        /opt/lva/linux-voice-assistant
fi
(cd /opt/lva/linux-voice-assistant && \
    sudo -u yahk git pull --ff-only 2>/dev/null || true)
(cd /opt/lva/linux-voice-assistant && sudo -u yahk ./script/setup --dev)

sudo tee /etc/systemd/system/linux-voice-assistant.service > /dev/null << 'LVAEOF'
[Unit]
Description=Linux Voice Assistant (YAHK)
After=network.target user@999.service

[Service]
Type=simple
User=yahk
Group=yahk
WorkingDirectory=/opt/lva/linux-voice-assistant
# LVA's docker-entrypoint.sh expects PULSE_SERVER / XDG_RUNTIME_DIR
# directly (not the LVA_-prefixed Docker variants). PULSE_COOKIE=DISABLED
# skips its cookie-creation block, which defaults to /run/user/1000 and
# fails under our yahk (uid 999) user. PREFERENCES_FILE is set to a
# writable location since LVA defaults to /app/configuration (Docker-only).
Environment=PULSE_SERVER=unix:/run/user/999/pulse/native
Environment=XDG_RUNTIME_DIR=/run/user/999
Environment=PULSE_COOKIE=DISABLED
Environment=PREFERENCES_FILE=/opt/lva/preferences.json
Environment=PORT=6053
Environment=WAKE_MODEL=okay_nabu
# The Pi's hostname (yahk-xxxx by default), so two kiosks never announce the
# same satellite name. Home Assistant matches the device by MAC, so a changed
# name keeps its entry. systemd resolves %H when the unit loads.
Environment=CLIENT_NAME=%H
ExecStart=/opt/lva/linux-voice-assistant/docker-entrypoint.sh
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
LVAEOF

sudo systemctl daemon-reload
sudo systemctl enable linux-voice-assistant.service
sudo systemctl restart linux-voice-assistant.service

# --- Permissions ---

# Allow yahk user to trigger OTA updates without password
echo "yahk ALL=(root) NOPASSWD: /usr/bin/systemctl start yahk-updater.service" | sudo tee /etc/sudoers.d/yahk-updater > /dev/null
echo "yahk ALL=(root) NOPASSWD: /usr/bin/gst-launch-1.0" | sudo tee /etc/sudoers.d/yahk-gstreamer > /dev/null
# ffmpeg is used by the screen capture feature for kmsgrab, which
# requires CAP_SYS_ADMIN to read DRM plane resources.
echo "yahk ALL=(root) NOPASSWD: /usr/bin/ffmpeg" | sudo tee /etc/sudoers.d/yahk-ffmpeg > /dev/null
# Timezone changes from Settings require writing /etc/localtime — gate the
# exact timedatectl invocation so YAHK can apply the configured zone.
echo "yahk ALL=(root) NOPASSWD: /usr/bin/timedatectl set-timezone *" | sudo tee /etc/sudoers.d/yahk-timezone > /dev/null
# Changing the screen orientation needs flutter-pi relaunched — allow exactly
# that restart, nothing else under systemctl.
echo "yahk ALL=(root) NOPASSWD: /usr/bin/systemctl restart yahk.service" | sudo tee /etc/sudoers.d/yahk-restart > /dev/null
# Renaming the device from Settings. The helper validates the name itself.
echo "yahk ALL=(root) NOPASSWD: /usr/local/bin/yahk-set-hostname" | sudo tee /etc/sudoers.d/yahk-hostname > /dev/null
sudo chmod 440 /etc/sudoers.d/yahk-updater /etc/sudoers.d/yahk-gstreamer /etc/sudoers.d/yahk-ffmpeg /etc/sudoers.d/yahk-timezone /etc/sudoers.d/yahk-restart /etc/sudoers.d/yahk-hostname

# Allow yahk user (netdev group) to manage WiFi via nmcli
sudo mkdir -p /etc/polkit-1/rules.d
sudo tee /etc/polkit-1/rules.d/50-yahk-network.rules > /dev/null << 'EOF'
polkit.addRule(function(action, subject) {
    if (action.id.indexOf("org.freedesktop.NetworkManager.") == 0 &&
        subject.isInGroup("netdev")) {
        return polkit.Result.YES;
    }
});
EOF

# Version file writable by yahk user
sudo touch /etc/yahk-version
sudo chown yahk:yahk /etc/yahk-version
sudo touch /etc/yahk-version.prev
sudo chown yahk:yahk /etc/yahk-version.prev

# --- Avahi mDNS ---
# No host-name: avahi publishes the system hostname, so a rename from Settings
# is what <name>.local answers to.
sudo tee /etc/avahi/avahi-daemon.conf > /dev/null << 'EOF'
[server]
domain-name=local
use-ipv4=yes
use-ipv6=yes
[publish]
publish-addresses=yes
publish-hinfo=yes
publish-workstation=no
[reflector]
[rlimits]
EOF

# --- Enable and start ---
sudo systemctl daemon-reload
sudo systemctl enable yahk.service
sudo systemctl enable yahk-updater.timer
sudo systemctl enable avahi-daemon
sudo systemctl restart avahi-daemon

echo ""
echo "=== YAHK setup complete ==="
echo ""
sudo systemctl start yahk.service
echo "YAHK service started."
echo "Web portal: http://$(hostname).local:8090"
echo ""
echo "The PIN to access the web portal is shown on the kiosk display."
echo ""
echo "Linux Voice Assistant is running on 0.0.0.0:6053 (ESPHome protocol)."
echo "Home Assistant should auto-discover it via mDNS — check Settings > Devices."
