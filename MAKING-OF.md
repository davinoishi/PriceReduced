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

## Session 3 — 18 Dec 2026: the backup worked and the alert said it hadn't

Kuma #49 (pi5-ai2 Price Monitor backup) went down at 05:51 with a 503. The backup had run at
03:36 and was fine: 17 items, 4,633 price points, integrity check ok. Only its report was lost.
pi5-ai2's guest Wi-Fi was dropping and reconnecting from about 03:33, and Kuma's checks on
pi5-ai2, the Nagi host and Toronto also failed between 03:34 and 03:38. The script's curl gave up after three
retries 10 s apart (`beat not accepted: curl error`, the only such line since 25 Nov). The Worker
then called the 17 Dec report stale at 26 h, as designed. So Session 2's "a failed report never
fails the backup" was true, and still left a false alarm two hours later.

`beat()` now tries once a minute, 31 times, and stops at once on a 4xx such as a wrong token.
Test first, in `tests/test_backup_beat.py`, with a fake curl and sleep sharing a clock: the old
script failed 4 of 6 (it gave up at 30 s of a 300 s outage), the new one passes 6 of 6, 80 of 80
in the whole suite. One of those four old failures is the test's doing: the fake curl doesn't
retry a 503 itself, and the real one did.

Installed on pi5-ai2 (sha256 starts `47b7e545`, old one kept as `.bak-2026-12-18`) and run by
hand at 09:10: backup ok, 4,638 points, report accepted first time. Not tested on the Pi: a real
outage. Not looked into: why the Wi-Fi dropped.

Confirmed after the entry above was written: Kuma #49 read `200 - OK` at 16:11:41 UTC (09:11 on
the Pi), its first poll after the hand run, and 46 of 46 active monitors were up. Noted on T-127.

## Session 4 — 26 Dec 2026: Dependabot watches the Python packages

Added `.github/dependabot.yml` on Davin's word, after the same step in Hawaiian Rummy: once a week, minor and patch versions in
one pull request, no major ones. The Docker base image is left out, because a "minor" step there is a new Python version.

Doubt written down before its first run: every line in `requirements.txt` says `>=`, and the newest version always satisfies
that. Dependabot may have nothing to raise. The running image was built on 30 August and stays as it is until somebody builds it again.

### Correction to session 4, minutes later: ten pull requests, not none

WRONG THEORY: with `>=` everywhere, Dependabot may have nothing to raise. It opened ten at once (#7 to #16), one for each package,
and each only raises a minimum: `fastapi>=0.111` to `>=0.168.4`. The grouping and the "no major versions" rule did nothing.
Both compare with a current version, and `>=` doesn't give one.

Now one group takes every package, so it is one pull request a week. "No major versions" can't be promised in this repository
until the versions are pinned, so the file says to read it before merging.

### Later, 26 Dec: the next rebuild would not have started

Testing Dependabot's first real pull request (#18, 14 packages) brought up something it didn't cause. A fresh image from `main`
gets the same new versions, because `>=` takes the newest. That image stops at once:

```
ImportError: Modest backend is deprecated since selectolax 1.0.
```

The live app runs an image from 30 August and is fine. Any rebuild, for whatever reason, would have taken it down.

With `selectolax` held below 1 the app started and both pages answered 200, and still 19 of 80 tests failed.
WRONG THEORY: SQLAlchemy 2.1. With 2.0.59 the same 19 fail. It is `sqlmodel` 0.0.53: "Datetime values must have timezone information".
The page looked healthy; saving a price check would have failed.

Now `requirements.txt` names the exact versions the live app runs. Fresh image from that: starts, 80 of 80, as the live image.
The packages those bring along are still free, 27 of them newer than live in this test. With exact versions Dependabot can also tell
a small step from a big one, so "no major versions" works after all.

### Later, 26 Dec: live on the exact versions

Dependabot's group pull request #20 (9 updates) is merged, and the live app was rebuilt from it at 16:59 MST. It had been running an old image.

Old and new image ran side by side on a copy of the live database, without a network so that neither could check prices or call the LLM.
39 pages and answers each. 21 were the same to the byte and 18 were not, with the same length: the fields in the JSON
come out in a different order. Read as data, all values are equal.

After the swap: 39 of 39 answer 200, 401 without the password, and the price sweep runs every five minutes.

The first three live checks after the swap all said `no_price`. Not the update: those hotel items said so in 83 of 93 checks the week before.
To be sure, eight items that normally have a price were checked with the new image on the database copy, LLM off: eight times the same price as live.

### Later, 26 Dec: the base image is watched too

Dependabot now also checks the Dockerfile. `python:3.12-slim` became `python:3.12.16-slim`, the version already running: without a patch number
Dependabot has nothing to propose. New Python lines (3.13 and later) stay out, they need a person.
