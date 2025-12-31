#!/bin/sh

# Adblock Simple for Entware/Keenetic
# -----------------------------------
# This script downloads the Hagezi Multi PRO++ blocklist (Dnsmasq format)
# and reloads the service.
#
# Requirements: 
#   opkg install dnsmasq-full curl
#
# Usage:
#   chmod +x adblock.sh
#   ./adblock.sh

# Configuration
# USING NATIVE DNSMASQ FORMAT (No parsing needed!)
BLOCKLIST_URL="https://raw.githubusercontent.com/hagezi/dns-blocklists/main/dnsmasq/pro.plus.txt"

DNSMASQ_CONF_DIR="/opt/etc/dnsmasq.d"
DNSMASQ_BLOCK_FILE="$DNSMASQ_CONF_DIR/adblock.conf"
WHITELIST_FILE="/opt/etc/adblock_whitelist"
MAIN_CONF="/opt/etc/dnsmasq.conf"

# specific to Keenetic/Entware
INIT_SCRIPT="/opt/etc/init.d/S56dnsmasq" 

# Ensure directories exist
mkdir -p "$DNSMASQ_CONF_DIR"

# FIX: Ensure main config loads our directory
if ! grep -q "^conf-dir=$DNSMASQ_CONF_DIR" "$MAIN_CONF"; then
    echo "[i] Configuring dnsmasq.conf to include $DNSMASQ_CONF_DIR..."
    echo "" >> "$MAIN_CONF"
    echo "conf-dir=$DNSMASQ_CONF_DIR" >> "$MAIN_CONF"
fi

echo "[i] Starting Adblock update..."

# 0. Configure dnsmasq to listen on port 5353
echo "port=5353" > "$DNSMASQ_CONF_DIR/port.conf"

# FIX: Add Upstream DNS servers
# We point to 127.0.0.1 (Localhost) because Keenetic already has DoH/Zapret running there.
# This ensures we don't bypass your secure DNS setup.
echo "server=127.0.0.1#53" >> "$DNSMASQ_CONF_DIR/port.conf"

# 1. Download the list
echo "[i] Downloading blocklist from $BLOCKLIST_URL..."
# Since the source is already in "address=/domain/" format, we just dump it to the file.
if ! curl -s "$BLOCKLIST_URL" -o "$DNSMASQ_BLOCK_FILE"; then
    echo "[!] Error: Failed to download blocklist."
    exit 1
fi

# 2. Apply Whitelist (if exists)
if [ -f "$WHITELIST_FILE" ]; then
    echo "[i] Applying whitelist from $WHITELIST_FILE..."
    while read -r domain; do
        [ -z "$domain" ] && continue
        # Remove the blocking rule for this domain from the config
        # This is a simple grep -v filter. For large lists, this might be slow, but it works for simple cases.
        sed -i "\#address=/$domain/#d" "$DNSMASQ_BLOCK_FILE"
    done < "$WHITELIST_FILE"
fi

# 3. Restart/Reload dnsmasq
echo "[i] Reloading dnsmasq..."
if [ -x "$INIT_SCRIPT" ]; then
    "$INIT_SCRIPT" restart
else
    # Fallback if specific init script not found
    killall -HUP dnsmasq 2>/dev/null || echo "[!] Warning: Could not reload dnsmasq automatically."
fi

echo "[✓] Adblock update completed."
