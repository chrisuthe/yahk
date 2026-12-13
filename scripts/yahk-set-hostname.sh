#!/bin/sh
# Sets this Pi's hostname, the name it answers to as <name>.local.
#
# Usage: yahk-set-hostname <name>
#        yahk-set-hostname --default
#
# <name> is lowercased and must be one DNS label: 1-63 letters, digits and
# hyphens, not starting or ending with a hyphen. --default gives a Pi that
# still has a stock name (raspberrypi, localhost, yahk, hearth, or none) a name
# of its own, yahk-<last 4 hex digits of its serial>, and leaves any other
# name alone.
#
# Installed root-owned at /usr/local/bin/yahk-set-hostname by setup-pi.sh and
# the OTA updater. The yahk user may run it through sudo
# (/etc/sudoers.d/yahk-hostname), so it validates its own argument and trusts
# nothing about its caller.

set -e
export LC_ALL=C

# YAHK_SYSROOT lets tests point every file at a scratch directory. sudo's
# env_reset strips it, and it is ignored under sudo anyway, so a caller cannot
# use it to make root write elsewhere.
SYSROOT="${YAHK_SYSROOT:-}"
[ -z "$SUDO_USER" ] || SYSROOT=""
HOSTS_FILE="$SYSROOT/etc/hosts"
AVAHI_CONF="$SYSROOT/etc/avahi/avahi-daemon.conf"
CLOUD_DIR="$SYSROOT/etc/cloud"

usage() {
    echo "usage: yahk-set-hostname <name> | --default" >&2
    exit 2
}

invalid() {
    echo "invalid hostname '$1': use 1-63 letters, digits or hyphens, not starting or ending with a hyphen" >&2
    exit 1
}

# Last four hex digits of the board serial, so two Pis never share a default
# name and the same Pi always gets the same one. Falls back to a MAC address,
# then to random.
default_suffix() {
    serial=$(tr -d '\000' 2>/dev/null < "$SYSROOT/sys/firmware/devicetree/base/serial-number" || true)
    [ -n "$serial" ] || serial=$(sed -n 's/^Serial[[:space:]]*:[[:space:]]*//p' "$SYSROOT/proc/cpuinfo" 2>/dev/null | head -1)
    [ -n "$serial" ] || serial=$(cat "$SYSROOT"/sys/class/net/*/address 2>/dev/null | grep -v '^00:00:00:00:00:00$' | head -1)
    serial=$(printf '%s' "$serial" | tr -cd '0-9a-fA-F' | tr 'A-F' 'a-f')
    if [ ${#serial} -ge 4 ]; then
        printf '%s' "$serial" | tail -c 4
    else
        od -An -N2 -tx1 /dev/urandom | tr -d ' \n'
    fi
}

# Install $1 over $2 with mode $3 when the content differs. Returns 1 if
# nothing changed.
replace_if_changed() {
    if cmp -s "$1" "$2"; then
        rm -f "$1"
        return 1
    fi
    chmod "$3" "$1" && mv -f "$1" "$2"
}

[ $# -eq 1 ] || usage
current=$(hostname 2>/dev/null || true)

if [ "$1" = "--default" ]; then
    case "$current" in
        ''|raspberrypi|localhost|yahk|hearth) ;;
        *)
            echo "Keeping hostname $current"
            exit 0
            ;;
    esac
    name="yahk-$(default_suffix)"
else
    # Checked before lowercasing so nothing (a newline included) is lost in
    # the conversion.
    case "$1" in
        ''|-*|*-|*[!A-Za-z0-9-]*) invalid "$1" ;;
    esac
    [ ${#1} -le 63 ] || invalid "$1"
    name=$(printf '%s' "$1" | tr 'A-Z' 'a-z')
fi

changed=""

# Point the 127.0.1.1 line of hosts file $1 at the new name: exactly one
# such line, and the 127.0.0.1 yahk/hearth lines setup-pi.sh used to append
# go. Everything else is kept as it was. Returns 1 if nothing changed.
name_hosts_file() {
    tmp="$1.yahk.$$"
    awk -v name="$name" '
        $1 == "127.0.1.1" { if (!done) print "127.0.1.1\t" name; done = 1; next }
        $1 == "127.0.0.1" && NF == 2 && ($2 == "yahk" || $2 == "hearth") { next }
        { print }
        END { if (!done) print "127.0.1.1\t" name }
    ' "$1" > "$tmp" || { rm -f "$tmp"; exit 1; }
    replace_if_changed "$tmp" "$1" 644
}

# /etc/hosts first, so the new name resolves the moment it is set and sudo
# does not warn that it cannot resolve the host.
if [ -f "$HOSTS_FILE" ]; then
    name_hosts_file "$HOSTS_FILE" && changed=1
fi

# Raspberry Pi OS images set up with Imager run cloud-init, which on every
# boot puts back the hostname it was flashed with and rewrites /etc/hosts from
# a template. Its cached user-data outranks /etc/cloud/cloud.cfg.d, so:
# preserve_hostname (which that user-data does not set) stops the hostname
# reverting, and the template itself names the new host.
if [ -d "$CLOUD_DIR/cloud.cfg.d" ]; then
    tmp="$CLOUD_DIR/cloud.cfg.d/.99-yahk-hostname.cfg.$$"
    printf '%s\n' \
        '# Written by yahk-set-hostname: YAHK sets this hostname, so cloud-init' \
        '# must not put back the one the Pi was flashed with.' \
        'preserve_hostname: true' > "$tmp" || { rm -f "$tmp"; exit 1; }
    replace_if_changed "$tmp" "$CLOUD_DIR/cloud.cfg.d/99-yahk-hostname.cfg" 644 && changed=1
fi
for template in "$CLOUD_DIR"/templates/hosts.*.tmpl; do
    [ -f "$template" ] || continue
    name_hosts_file "$template" && changed=1
done

if [ "$name" != "$current" ]; then
    hostnamectl set-hostname "$name"
    changed=1
fi

# Older installs pinned avahi to host-name=yahk, which would keep publishing
# yahk.local whatever the hostname is. Without the line avahi follows the
# hostname.
if grep -q '^[[:space:]]*host-name[[:space:]]*=' "$AVAHI_CONF" 2>/dev/null; then
    tmp="$AVAHI_CONF.yahk.$$"
    grep -v '^[[:space:]]*host-name[[:space:]]*=' "$AVAHI_CONF" > "$tmp" || true
    replace_if_changed "$tmp" "$AVAHI_CONF" 644 && changed=1
fi

# avahi does not notice a hostname change on its own; restart it so
# <name>.local is published now rather than at the next boot.
if [ -n "$changed" ]; then
    systemctl try-restart avahi-daemon.service 2>/dev/null || true
fi

echo "Hostname $name"
