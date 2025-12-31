#!/bin/sh

# Dnsmasq Persistence Watchdog
# Checks if redirection rules exist. If not, adds them.
# Run this via CRON every minute.

# Rule definitions
# 1. Allow traffic to port 5353 (Input) - CRITICAL for clients to reach dnsmasq
ARGS_INPUT_UDP="-i br0 -p udp --dport 5353 -j ACCEPT"
ARGS_INPUT_TCP="-i br0 -p tcp --dport 5353 -j ACCEPT"

# 2. Redirect traffic from 53 to 5353 (NAT)
ARGS_NAT_UDP="-t nat -i br0 -p udp --dport 53 -j REDIRECT --to-ports 5353"
ARGS_NAT_TCP="-t nat -i br0 -p tcp --dport 53 -j REDIRECT --to-ports 5353"

# --- INPUT CHECKS ---
iptables -C INPUT $ARGS_INPUT_UDP 2>/dev/null
if [ $? -ne 0 ]; then
    iptables -I INPUT 1 $ARGS_INPUT_UDP
fi

iptables -C INPUT $ARGS_INPUT_TCP 2>/dev/null
if [ $? -ne 0 ]; then
    iptables -I INPUT 1 $ARGS_INPUT_TCP
fi

# --- NAT CHECKS ---
iptables $ARGS_NAT_UDP -C PREROUTING 2>/dev/null # Note: -C needs table arg usually at start but variable includes it? No, wait.
# iptables command structure: iptables -t nat -C ...
# My variable ARGS_NAT_UDP starts with "-t nat" so:
# iptables $ARGS_NAT_UDP -> "iptables -t nat ..." -> THIS IS WRONG for -C checks usually?
# Wait, "iptables -t nat -C PREROUTING ..." works.
# Let's fix the variables to be safer or just write full commands.

# Check UDP NAT
iptables -t nat -C PREROUTING -i br0 -p udp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
if [ $? -ne 0 ]; then
    iptables -t nat -I PREROUTING 1 -i br0 -p udp --dport 53 -j REDIRECT --to-ports 5353
    logger -t "AdBlock" "Restored missing UDP redirect rule."
fi

# Check TCP NAT
iptables -t nat -C PREROUTING -i br0 -p tcp --dport 53 -j REDIRECT --to-ports 5353 2>/dev/null
if [ $? -ne 0 ]; then
    iptables -t nat -I PREROUTING 1 -i br0 -p tcp --dport 53 -j REDIRECT --to-ports 5353
    logger -t "AdBlock" "Restored missing TCP redirect rule."
fi
