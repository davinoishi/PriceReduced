#!/bin/bash
# Nightly backup of the PriceMonitor SQLite DB to the USB drive.
# - Uses sqlite3's online .backup (safe while the app is writing).
# - Verifies the copy with PRAGMA integrity_check before keeping it.
# - Rotates: keeps the newest 30 daily backups.
# - Also snapshots .env + docker-compose.yml (needed for a full restore).
# Restore: gunzip a backup, stop the container, copy it over
#   /var/lib/docker/volumes/pricemonitorapp_app_data/_data/prices.db, start.
set -u

DB=/var/lib/docker/volumes/pricemonitorapp_app_data/_data/prices.db
APP_DIR=/root/PriceMonitorApp
DEST=/mnt/backups/pricemonitor
KEEP=30
STAMP=$(date +%Y%m%d-%H%M%S)
# A copy of the last status that survives a missing drive (the one on the drive can't).
LOCAL_STATUS=/var/lib/pricemonitor-backup/last-status.txt

# Report the result to the nagi-heartbeat Worker, which Kuma polls
# (check pi5ai2-pm-backup, 26 h window). pi5-ai2 is on guest Wi-Fi and can't reach
# Kuma itself. Never fails the backup: no token or no network just logs and moves on.
HB_URL=https://nagi-heartbeat.davin-o.workers.dev/beat
HB_TOKEN_FILE=/etc/pricemonitor-backup/hb.token
# Try once a minute for about half an hour: the guest Wi-Fi can drop for minutes at a time,
# and a lost report reads as a failed backup (18 Dec 2026).
BEAT_TRIES=31
BEAT_WAIT=60
beat() {  # beat up|down "message"
    [ -r "$HB_TOKEN_FILE" ] || { logger -t pricemonitor-backup "beat skipped: no $HB_TOKEN_FILE"; return 0; }
    local body code try
    body=$(python3 -c 'import json,sys; print(json.dumps({"checks":{"pi5ai2-pm-backup":{"status":sys.argv[1],"msg":sys.argv[2][:200]}}}))' "$1" "$2") || return 0
    for ((try = 1; try <= BEAT_TRIES; try++)); do
        code=$(curl -s -o /dev/null -w '%{http_code}' -m 20 \
            -H "Authorization: Bearer $(cat "$HB_TOKEN_FILE")" -H 'Content-Type: application/json' \
            --data "$body" "$HB_URL") || code="curl error"
        case "$code" in
            200) [ "$try" -eq 1 ] || logger -t pricemonitor-backup "beat accepted on try $try"
                 return 0 ;;
            408|429) ;;
            4??) break ;;  # a wrong token or check name: trying again won't help
        esac
        [ "$try" -eq "$BEAT_TRIES" ] || sleep "$BEAT_WAIT"
    done
    logger -t pricemonitor-backup "beat not accepted: $code"
    return 0
}

status() {  # status "line": write it locally and, when the drive is there, on the drive
    mkdir -p "$(dirname "$LOCAL_STATUS")" && echo "$1" > "$LOCAL_STATUS"
    [ -d "$DEST" ] && echo "$1" > "$DEST/last-status.txt" 2>/dev/null
    return 0
}

fail() {
    status "FAILED $STAMP: $1"
    logger -t pricemonitor-backup "FAILED: $1"
    beat down "FAILED $STAMP: $1"
    exit 1
}

# The USB drive is mounted nofail — refuse to write into the bare mountpoint
# directory on the SD card if the drive is missing.
mountpoint -q /mnt/backups || fail "/mnt/backups is not mounted (USB drive missing?)"
mkdir -p "$DEST" || fail "cannot create $DEST"
[ -f "$DB" ] || fail "database not found at $DB"

TMP="$DEST/.inflight-$STAMP.db"
sqlite3 "$DB" ".backup '$TMP'" || { rm -f "$TMP"; fail "sqlite .backup failed"; }

CHECK=$(sqlite3 "$TMP" "PRAGMA integrity_check;") || { rm -f "$TMP"; fail "integrity check errored"; }
[ "$CHECK" = "ok" ] || { rm -f "$TMP"; fail "integrity check: $CHECK"; }

ITEMS=$(sqlite3 "$TMP" "SELECT count(*) FROM item;")
POINTS=$(sqlite3 "$TMP" "SELECT count(*) FROM pricepoint;")

gzip -9 "$TMP" || { rm -f "$TMP" "$TMP.gz"; fail "gzip failed"; }
mv "$TMP.gz" "$DEST/prices-$STAMP.db.gz" || fail "rename failed"

# Config snapshot (contains secrets — the drive stays inside the Pi).
cp "$APP_DIR/.env" "$DEST/env-snapshot" 2>/dev/null
cp "$APP_DIR/docker-compose.yml" "$DEST/docker-compose-snapshot.yml" 2>/dev/null

# Rotate only after a verified backup landed.
ls -1t "$DEST"/prices-*.db.gz 2>/dev/null | tail -n +$((KEEP + 1)) | xargs -r rm -f

SIZE=$(du -h "$DEST/prices-$STAMP.db.gz" | cut -f1)
status "OK $STAMP: $ITEMS items, $POINTS price points, $SIZE"
logger -t pricemonitor-backup "OK: prices-$STAMP.db.gz ($ITEMS items, $POINTS points, $SIZE)"
beat up "OK $STAMP: $ITEMS items, $POINTS price points, $SIZE"
