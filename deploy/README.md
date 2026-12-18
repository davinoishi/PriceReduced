# Deployment & operations (pi5-ai2)

The app runs via docker compose in `/root/PriceMonitorApp` on pi5-ai2.

## Keeping it up

- `restart: unless-stopped` restarts the container after crashes and reboots
  (Docker itself is `systemctl enable`d).
- The compose healthcheck polls `/health`; the `autoheal` sidecar restarts the
  container if it goes unhealthy (hung process), which the restart policy
  alone would never catch.
- Container logs are capped (json-file rotation) so they can't fill the SD card.

## Backups

Nightly at 03:30 (America/Vancouver) a systemd timer runs
[`pricemonitor-backup.sh`](pricemonitor-backup.sh): an online `sqlite3
.backup` of `prices.db`, integrity-checked, gzipped to
`/mnt/backups/pricemonitor/` (ext4 USB drive, fstab `nofail` mount), rotated
to the newest 30. `.env` and `docker-compose.yml` are snapshotted alongside.
Status: `/var/lib/pricemonitor-backup/last-status.txt` (on the SD card, so it
survives a missing drive; also copied to the drive's `last-status.txt`) and
`journalctl -t pricemonitor-backup`. Each run also reports up or down to the
`nagi-heartbeat` Worker (check `pi5ai2-pm-backup`, 26 h window), which Uptime
Kuma polls, so a failed or skipped night alerts. If the network is down it
tries again every minute for about half an hour. The push token is
`/etc/pricemonitor-backup/hb.token` (root, 0600); without it the backup still
runs and logs "beat skipped". Worker side: `infra/home-network/nagi-heartbeat`.

**Plug the drive into a black USB 2.0 port.** On a blue USB 3 port it
negotiates SuperSpeed and then fails ("Read Capacity(10) failed", 0 B): that
is why no backup was taken from 8 Oct to 25 Nov 2026.

Install on a fresh host:

```bash
cp deploy/pricemonitor-backup.sh /usr/local/bin/
cp deploy/pricemonitor-backup.{service,timer} /etc/systemd/system/
systemctl daemon-reload && systemctl enable --now pricemonitor-backup.timer
```

## Restore

```bash
cd /root/PriceMonitorApp && docker compose stop app
gunzip -c /mnt/backups/pricemonitor/prices-<STAMP>.db.gz \
  > /var/lib/docker/volumes/pricemonitorapp_app_data/_data/prices.db
docker compose start app
```
