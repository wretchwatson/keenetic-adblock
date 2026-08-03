#!/bin/sh

# Adblock Simple for Entware/Keenetic (Zapret/DoH compatible)
# -----------------------------------
# Downloads the Hagezi Multi PRO++ blocklist (Dnsmasq format) and reloads
# the service. Safe for setups where Zapret + DoH run on the router:
#   - Our dnsmasq listens on port 5353 (never fights the Keenetic resolver
#     / DoH on 127.0.0.1:53).
#   - Upstream is 127.0.0.1:53 -> Keenetic resolver -> DoH. Zapret hooks the
#     WAN side, so it keeps working (it is NOT bypassed).
#
# Requirements:
#   opkg install dnsmasq-full curl
#
# Usage:
#   chmod +x adblock.sh
#   ./adblock.sh

# Configuration
BLOCKLIST_URL="https://raw.githubusercontent.com/hagezi/dns-blocklists/main/dnsmasq/pro.plus.txt"

DNSMASQ_CONF_DIR="/opt/etc/dnsmasq.d"
DNSMASQ_BLOCK_FILE="$DNSMASQ_CONF_DIR/adblock.conf"
WHITELIST_FILE="/opt/etc/adblock_whitelist"
MAIN_CONF="/opt/etc/dnsmasq.conf"

# specific to Keenetic/Entware
INIT_SCRIPT="/opt/etc/init.d/S56dnsmasq"

# Upstream must be the Keenetic resolver (DoH) on loopback:53.
UPSTREAM="127.0.0.1#53"
DNSMASQ_PORT="5353"

# ---------------------------------------------------------------------------
# Check that something is actually bound to a port (via /proc).
# $1 = port number (decimal).
port_listening() {
    hex=$(printf '%04X' "$1")
    for f in /proc/net/udp /proc/net/tcp /proc/net/udp6 /proc/net/tcp6; do
        grep -q ":$hex " "$f" 2>/dev/null && return 0
    done
    return 1
}

# ---------------------------------------------------------------------------
# Safety guard: never rewrite the DNS stack if the upstream resolver is dead.
# If 127.0.0.1:53 is silent, dnsmasq would break DNS for every client.
if ! port_listening 53; then
    echo "[!] ERROR: nothing is listening on 127.0.0.1:53."
    echo "[!]        Keenetic resolver / DoH is not up. Aborting to protect DNS."
    echo "[!]        Check: Internet -> DNS configuration (enable DoH/DoT)."
    exit 1
fi

# Ensure directories exist
mkdir -p "$DNSMASQ_CONF_DIR"

# Ensure the main config loads our directory
if ! grep -q "^conf-dir=$DNSMASQ_CONF_DIR" "$MAIN_CONF"; then
    echo "[i] Configuring dnsmasq.conf to include $DNSMASQ_CONF_DIR..."
    echo "" >> "$MAIN_CONF"
    echo "conf-dir=$DNSMASQ_CONF_DIR" >> "$MAIN_CONF"
fi

# Run our own dnsmasq on 5353; upstream is the Keenetic resolver (DoH).
# no-resolv/no-poll keep dnsmasq from adding stray upstreams that would
# bypass your secure DNS.
{
    echo "port=$DNSMASQ_PORT"
    echo "server=$UPSTREAM"
    echo "no-resolv"
    echo "no-poll"
} > "$DNSMASQ_CONF_DIR/port.conf"

echo "[i] Starting Adblock update..."

# 1. Download the blocklist (keep the previous list if anything fails)
echo "[i] Downloading blocklist from $BLOCKLIST_URL..."
if ! curl -fsSL "$BLOCKLIST_URL" -o /tmp/adblock_list.txt; then
    echo "[!] Error: Failed to download blocklist. Keeping previous list."
    exit 1
fi

if [ ! -s /tmp/adblock_list.txt ]; then
    echo "[!] Error: Downloaded blocklist is empty. Keeping previous list."
    rm -f /tmp/adblock_list.txt
    exit 1
fi

if ! grep -q "^address=/" /tmp/adblock_list.txt; then
    echo "[!] Error: Download does not look like a dnsmasq blocklist. Aborting."
    rm -f /tmp/adblock_list.txt
    exit 1
fi

# 2. Apply whitelist (single pass, literal matching -> fast & regex-safe)
if [ -f "$WHITELIST_FILE" ] && [ -s "$WHITELIST_FILE" ]; then
    echo "[i] Applying whitelist from $WHITELIST_FILE..."
    WLIST_TMP="/tmp/adblock_whitelist.$$"
    sed -e '/^[[:space:]]*$/d' -e '/^[[:space:]]*#/d' \
        -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$WHITELIST_FILE" |
        while IFS= read -r domain; do
            [ -n "$domain" ] && printf 'address=/%s/\n' "$domain"
        done > "$WLIST_TMP"

    if [ -s "$WLIST_TMP" ]; then
        grep -Fvxf "$WLIST_TMP" /tmp/adblock_list.txt > /tmp/adblock_list.final \
            && mv -f /tmp/adblock_list.final /tmp/adblock_list.txt
    fi
    rm -f "$WLIST_TMP"
fi

# 3. Restart dnsmasq only when the list actually changed
if [ -f "$DNSMASQ_BLOCK_FILE" ] && cmp -s "$DNSMASQ_BLOCK_FILE" /tmp/adblock_list.txt; then
    echo "[i] Blocklist unchanged - no restart needed."
    rm -f /tmp/adblock_list.txt
else
    mv -f /tmp/adblock_list.txt "$DNSMASQ_BLOCK_FILE"
    echo "[i] Blocklist updated - restarting dnsmasq..."
    if [ -x "$INIT_SCRIPT" ]; then
        "$INIT_SCRIPT" restart
    else
        killall -HUP dnsmasq 2>/dev/null || echo "[!] Warning: could not reload dnsmasq automatically."
    fi
fi

echo "[OK] Adblock update completed."
