#!/usr/bin/env bash
# yantrago-watchdog.sh — lightweight production watchdog for the YantraGo
# single-server deployment.
#
# Runs every 5 minutes via systemd timer. Checks vital signs and sends
# Telegram alerts when something is wrong, plus a single "recovered"
# message when it clears. One alert per problem per cooldown window —
# silence means good news.
#
# Why this exists: in Dec 2026 a WebSocket reconnect storm exhausted the
# shared rate-limit budget and users saw "something went wrong" for days
# before anyone noticed. These checks are built around the failure modes
# we actually hit: rate-limit blocks (429), handshake rejection bursts
# (401 on /ws), service death, health DOWN, memory/disk pressure.
#
# Config: /etc/yantrago-watchdog.conf (chmod 600, root only) with:
#   TELEGRAM_BOT_TOKEN=...
#   TELEGRAM_CHAT_ID=...
#
# State: /var/lib/yantrago-watchdog/ — per-check alert state, log offsets.

set -u

CONF=/etc/yantrago-watchdog.conf
STATE_DIR=/var/lib/yantrago-watchdog
NGINX_LOG=/var/log/nginx/access.log
BACKEND_UNIT=yantrago-backend
GATEWAY_UNIT=yantrago-gateway

# Thresholds
RATE_LIMIT_ALERT=10        # backend "rate limit exceeded" lines since last run
WS_401_ALERT=20            # rejected /ws handshakes since last run
MEM_ALERT_PCT=90           # percent of MemTotal not MemAvailable
MEM_RECOVER_PCT=80         # "recovered" only below this (gap avoids flapping)
DISK_ALERT_PCT=85          # root filesystem usage
COOLDOWN_SECONDS=3600      # min time between repeated alerts per check

mkdir -p "$STATE_DIR"

if [ ! -r "$CONF" ]; then
    echo "watchdog: missing config $CONF" >&2
    exit 1
fi
# shellcheck disable=SC1090
. "$CONF"

NOW=$(date +%s)
NOW_HUMAN=$(date -u '+%H:%M UTC')

send_telegram() {
    # $1 = message text. Failures here must never break the watchdog.
    curl -s -m 10 -o /dev/null \
        -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
        -d chat_id="${TELEGRAM_CHAT_ID}" \
        --data-urlencode text="$1" 2>/dev/null
}

# alert <check-name> <message> [cooldown-seconds]
# Sends the message unless the same check alerted within the cooldown.
alert() {
    local name="$1" msg="$2" cooldown="${3:-$COOLDOWN_SECONDS}"
    local state_file="$STATE_DIR/alerted-$name"
    local last=0
    [ -f "$state_file" ] && last=$(cat "$state_file" 2>/dev/null || echo 0)
    if [ $((NOW - last)) -ge $cooldown ]; then
        send_telegram "⚠️ YantraGo alert ($NOW_HUMAN)
$msg"
        echo "$NOW" > "$state_file"
    fi
}

# recover <check-name> <message>
# If the check was in alerted state and is now healthy, say so once.
recover() {
    local name="$1" msg="$2"
    local state_file="$STATE_DIR/alerted-$name"
    if [ -f "$state_file" ]; then
        send_telegram "✅ YantraGo recovered ($NOW_HUMAN)
$msg"
        rm -f "$state_file"
    fi
}

# new_lines <tag> <file> — prints lines added to <file> since the last run.
# Offset tracking keeps the watchdog cheap: it never rescans old logs.
new_lines() {
    local tag="$1" file="$2"
    local offset_file="$STATE_DIR/offset-$tag"
    local size offset=0
    [ -f "$file" ] || return 0
    size=$(stat -c %s "$file" 2>/dev/null || echo 0)
    [ -f "$offset_file" ] && offset=$(cat "$offset_file" 2>/dev/null || echo 0)
    # Log rotated or first run: first run reads nothing (only future lines).
    if [ "$offset" -gt "$size" ]; then
        offset=0
    fi
    if [ ! -f "$offset_file" ]; then
        echo "$size" > "$offset_file"
        return 0
    fi
    echo "$size" > "$offset_file"
    [ "$offset" -lt "$size" ] && tail -c +$((offset + 1)) "$file"
}

# --- Check 1: services alive ---
if systemctl is-active --quiet "$BACKEND_UNIT" && systemctl is-active --quiet "$GATEWAY_UNIT"; then
    recover services "Backend and gateway services are running again."
else
    backend_state=$(systemctl is-active "$BACKEND_UNIT" 2>/dev/null)
    gateway_state=$(systemctl is-active "$GATEWAY_UNIT" 2>/dev/null)
    alert services "Service down: backend=$backend_state gateway=$gateway_state. Users cannot use the app and devices cannot connect."
fi

# --- Check 2: backend health endpoint ---
health=$(curl -s -m 8 http://127.0.0.1:8080/actuator/health 2>/dev/null)
if echo "$health" | grep -q '"UP"'; then
    recover health "Backend health endpoint is UP again."
else
    alert health "Backend health is not UP (response: ${health:-no answer}). The API may be down or degraded."
fi

# --- Check 3: users being rate-limited ---
# Backend logs one line per blocked request; nginx 429s are counted from
# new access-log lines since the last run.
backend_429s=$(journalctl -u "$BACKEND_UNIT" --since '-5 min' --no-pager 2>/dev/null | grep -c 'rate limit exceeded')
nginx_new=$(new_lines nginx "$NGINX_LOG")
nginx_429s=$(printf '%s\n' "$nginx_new" | grep -c ' 429 ')
total_429s=$((backend_429s > nginx_429s ? backend_429s : nginx_429s))
if [ "$total_429s" -ge "$RATE_LIMIT_ALERT" ]; then
    alert ratelimit "Users are being blocked: ~$total_429s rate-limit rejections in the last 5 minutes. Users see 'something went wrong'."
else
    recover ratelimit "Rate limiting back to normal."
fi

# --- Check 4: WebSocket handshake rejection burst ---
ws_401s=$(printf '%s\n' "$nginx_new" | grep ' /ws' | grep -c ' 401 ')
if [ "$ws_401s" -ge "$WS_401_ALERT" ]; then
    alert ws401 "Live-connection rejections: $ws_401s failed WebSocket handshakes in the last 5 minutes. Live updates may be broken for users."
else
    recover ws401 "WebSocket handshakes back to normal."
fi

# --- Check 5: memory pressure ---
mem_total=$(awk '/^MemTotal:/ {print $2}' /proc/meminfo)
mem_avail=$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)
if [ -n "$mem_total" ] && [ -n "$mem_avail" ] && [ "$mem_total" -gt 0 ]; then
    used_pct=$(( (mem_total - mem_avail) * 100 / mem_total ))
    if [ "$used_pct" -ge "$MEM_ALERT_PCT" ]; then
        # 12h cooldown: memory pressure is chronic on this small server
        # until the planned upgrade — hourly repeats would be noise.
        alert memory "Memory pressure: ${used_pct}% of RAM unavailable (${mem_avail} kB free of ${mem_total} kB). The server may slow down or kill processes." 43200
    elif [ "$used_pct" -lt "$MEM_RECOVER_PCT" ]; then
        # Recover well below the alert line: usage hovers around it on
        # this server, and a single threshold flaps alert/recovered.
        recover memory "Memory usage back below ${MEM_RECOVER_PCT}% (now ${used_pct}%)."
    fi
fi

# --- Check 6: disk pressure ---
disk_pct=$(df -P / | awk 'NR==2 {gsub(/%/,"",$5); print $5}')
if [ -n "$disk_pct" ] && [ "$disk_pct" -ge "$DISK_ALERT_PCT" ]; then
    alert disk "Disk usage at ${disk_pct}% on /. Logs and the database need space — clean up or expand soon."
else
    recover disk "Disk usage back below ${DISK_ALERT_PCT}% (now ${disk_pct}%)."
fi

exit 0
