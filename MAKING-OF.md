# Making of PriceReduced

The running story of this project: what got decided, what got tested, and what turned out
to be wrong. Appended to after every working session. Newest entry at the bottom. Rules:
`CLAUDE.md` in the Projects-AI root.

The point of this file is the wrong turns. README.md says where things landed; this is
the record of how, so a decision doesn't get re-litigated in six months because nobody
remembers why it went the way it did.

---

## Session 1 — 8 Oct 2026: the file starts

Created in the Projects-AI making-of review, which found this project had no making-of.
Nothing in the project itself changed in that session.

**Before this file:** 28 commits from 3 Jul 2026 in git log, and the plan in `PLAN.md`.

## Session 2 — 25 Nov 2026: seven weeks without a backup, and the alert that would have caught it

The nightly backup (`deploy/pricemonitor-backup.sh`) last worked on **7 Oct**. From 8 Oct to 25 Nov
every run failed with "/mnt/backups is not mounted". Nobody knew: the script wrote its failure to
`last-status.txt` on the missing drive, and pi5-ai2's journal doesn't survive reboots.

WRONG THEORY: the drive or its USB bridge was dead. On pi5-ai2 it read as 0 bytes, and the Mac
couldn't read it either. But macOS can't read ext4 at all, and on Pi5-RGB it came up first time at
USB 2.0 with all 30 old backups intact. The failure was the USB 3 link on pi5-ai2's blue port.
In a black USB 2.0 port it works. Davin moved it, and the first backup since 7 Oct ran and was
checked by restoring it (`gzip -t`, `integrity_check` ok, 17 items, 3,987 price points).

The script now writes its status to `/var/lib/pricemonitor-backup/last-status.txt` as well, and
reports up or down to the home network's heartbeat Worker, which Kuma polls with a 26 h window. Four
paths were tested on the Pi against a local listener (failure, no token, success, Worker
unreachable); a failed report never fails the backup. The Kuma side waits on a Worker deploy
(T-165). Detail: `infra/home-network/MAKING-OF.md` Sessions 45–49. Nothing committed.
