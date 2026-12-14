# YantraGo Watchdog

Lightweight production watchdog for the single-server deployment. Runs every
5 minutes via systemd timer and sends Telegram alerts when something is wrong.

## Why it exists

In December 2026 a WebSocket reconnect storm exhausted the shared rate-limit
budget; users saw "something went wrong" for days before anyone noticed. The
watchdog checks the failure modes we actually hit, plus the basics:

| Check | Source | Threshold |
|---|---|---|
| Backend/gateway services running | systemctl | any not active |
| Backend health UP | `127.0.0.1:8080/actuator/health` | not `"UP"` |
| Users being rate-limited | backend journal + nginx access log | ≥10 blocked / 5 min |
| WebSocket handshake rejections | nginx access log `/ws` + 401 | ≥20 / 5 min |
| Memory pressure | /proc/meminfo | ≥90% unavailable (12h cooldown; recovers below 80%) |
| Disk pressure | `df /` | ≥85% used |

Design rules:

- **Silence = good news.** One alert per problem per cooldown (default 1h),
  plus a single "recovered" message when it clears.
- **Cheap.** Incremental log reading (byte offsets in the state dir) — it
  never rescans old logs and finishes in well under a second.
- **Self-contained.** Bash + curl only, nothing installed, nothing inside
  the application. If it crashes, the app is unaffected.
- **It cannot see a dead server.** If the whole machine dies, the watchdog
  dies with it — that case is covered by the external UptimeRobot monitor.

## Install (already done on yantrago-prod-01)

```bash
cp yantrago-watchdog.sh /usr/local/bin/ && chmod 755 /usr/local/bin/yantrago-watchdog.sh
cp yantrago-watchdog.service yantrago-watchdog.timer /etc/systemd/system/
umask 077 && cat > /etc/yantrago-watchdog.conf <<EOF
TELEGRAM_BOT_TOKEN=<bot token>
TELEGRAM_CHAT_ID=<chat id>
EOF
systemctl daemon-reload && systemctl enable --now yantrago-watchdog.timer
```

## Operations

- Run once manually: `systemctl start yantrago-watchdog.service`
- Next runs: `systemctl list-timers yantrago-watchdog.timer`
- State (alert cooldowns, log offsets): `/var/lib/yantrago-watchdog/`
- Reset a check's cooldown: delete `/var/lib/yantrago-watchdog/alerted-<name>`

## Telegram bot

Bot: `@yantrago_alerts_bot` (created via @BotFather, Dec 2026). The token
lives only in `/etc/yantrago-watchdog.conf` (chmod 600) — never commit it.
To rotate: `/revoke` with @BotFather, then update the config file.
