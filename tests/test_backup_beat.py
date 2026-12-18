"""The backup script's report to the heartbeat Worker must outlast a Wi-Fi drop.

18 Dec 2026: the backup worked, the guest Wi-Fi was down for about 5 minutes, the report was
given up on after 30 s, and Kuma called the backup down. These tests run the script's real
beat() with a fake curl and sleep that share a clock, so no test waits or touches the network.
"""

import os
import re
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(
    os.environ.get("BACKUP_SCRIPT")
    or Path(__file__).resolve().parents[1] / "deploy" / "pricemonitor-backup.sh"
)

# The network is down until UP_AT seconds, then the server answers CODE.
# curl's own --retry/--retry-delay count as time passing, as they do for real.
HARNESS = r"""
set -u
HB_URL=http://test.invalid/beat
HB_TOKEN_FILE="$WORK/token"
echo t > "$HB_TOKEN_FILE"
echo 0 > "$WORK/clock"
now() { cat "$WORK/clock"; }
sleep() { echo $(( $(now) + $1 )) > "$WORK/clock"; }
logger() { echo "$*" >> "$WORK/log"; }
curl() {
    local retry=0 delay=0
    echo call >> "$WORK/calls"
    while [ $# -gt 0 ]; do
        case "$1" in --retry) retry=$2 ;; --retry-delay) delay=$2 ;; esac
        shift
    done
    while [ "$(now)" -lt "$UP_AT" ]; do
        [ "$retry" -gt 0 ] || { printf 000; return 6; }
        retry=$((retry - 1)); sleep "$delay"
    done
    echo "$CODE" >> "$WORK/answers"
    printf '%s' "$CODE"
}
"""


def run_beat(tmp_path, up_at, code="200"):
    source = SCRIPT.read_text()
    func = re.search(r"^beat\(\) \{.*?^\}", source, re.M | re.S).group(0)
    settings = "\n".join(re.findall(r"^BEAT_\w+=.*$", source, re.M))
    done = subprocess.run(
        ["bash", "-c", f'{HARNESS}\n{settings}\n{func}\nbeat up "OK test"'],
        env={**os.environ, "WORK": str(tmp_path), "UP_AT": str(up_at), "CODE": code},
        capture_output=True, text=True, timeout=60,
    )

    def lines(name):
        path = tmp_path / name
        return path.read_text().splitlines() if path.exists() else []

    return {
        "rc": done.returncode, "stderr": done.stderr,
        "clock": int(lines("clock")[0]), "log": "\n".join(lines("log")),
        "calls": len(lines("calls")), "answers": lines("answers"),
    }


def test_sent_at_once_when_the_network_is_up(tmp_path):
    r = run_beat(tmp_path, up_at=0)
    assert (r["rc"], r["answers"], r["clock"], r["calls"]) == (0, ["200"], 0, 1), r


@pytest.mark.parametrize("outage", [300, 1200])
def test_report_survives_an_outage(tmp_path, outage):
    r = run_beat(tmp_path, up_at=outage)
    assert r["rc"] == 0 and r["answers"] == ["200"], r
    assert "not accepted" not in r["log"], r


def test_gives_up_in_the_end_without_failing_the_backup(tmp_path):
    r = run_beat(tmp_path, up_at=10**9)
    assert r["rc"] == 0 and r["answers"] == [], r
    assert "not accepted" in r["log"], r
    # Well inside the 2 h of slack in the Worker's 26 h window.
    assert 1200 < r["clock"] <= 3600, r


def test_a_refused_token_is_not_retried(tmp_path):
    r = run_beat(tmp_path, up_at=0, code="401")
    assert r["rc"] == 0 and r["calls"] == 1, r
    assert "not accepted: 401" in r["log"], r


def test_a_server_error_is_retried(tmp_path):
    r = run_beat(tmp_path, up_at=0, code="503")
    assert r["rc"] == 0 and r["calls"] > 1, r
    assert "not accepted: 503" in r["log"], r
