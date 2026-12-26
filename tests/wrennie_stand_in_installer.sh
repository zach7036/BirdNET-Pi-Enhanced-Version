#!/usr/bin/env bash
# A stand-in for Wrennie's installer, for tests/wrennie_station.sh. It answers the way the real one
# does (deploy/install.sh in Wrennie's repository) and installs nothing: all it changes is the
# progress file it is given and its own notes beside it.
#
#   --check                                               One line of JSON: can this computer run Wrennie?
#   --bundle FILE --yes --progress FILE [--share-disk]    "Moves" the station, saying how far it has got.
#
# Beside it, the test may leave:
#   check.json   the answer to --check, in place of the usual one
#   ends         how a move ends: done (the usual), beside, failed, or dies (it stops without a word)
#   pace         seconds each step takes (1)
# and it leaves "called": what it was run with, for the test to read.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ENDS="$(cat "$HERE/ends" 2>/dev/null || echo "done")"
PACE="$(cat "$HERE/pace" 2>/dev/null || echo 1)"
PORT=8390
CHECK=0 BUNDLE="" PROGRESS="" YES=0 SHARE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check) CHECK=1; shift ;;
    --bundle) BUNDLE="$2"; shift 2 ;;
    --progress) PROGRESS="$2"; shift 2 ;;
    --yes) YES=1; shift ;;
    --share-disk) SHARE=1; shift ;;
    *) echo "stand-in installer: unknown option $1" >&2; exit 2 ;;
  esac
done

if [[ $CHECK == 1 ]]; then
  if [[ -f $HERE/check.json ]]; then
    tr -d '\n' < "$HERE/check.json"; echo
  else
    # (The real installer's answer, key for key, for a Pi 5 that can move.)
    echo '{"check": 1, "can": true, "asked": true, "code": "", "why": "", "old": "BirdNET-Pi", "beside": false, "board": "Raspberry Pi 5 Model B Rev 1.0", "memory_mb": 8192, "model": "full", "model_mb": 190, "move": true, "stays": "", "already": false, "installed": false, "share": false, "share_mb": 0, "purge": 95, "full": "purge", "free_mb": 40000, "protects": "", "history": true, "history_short_mb": 0, "recordings": true, "cameras": 0, "host": "birdnetpi", "port": 8390}'
  fi
  exit 0
fi

# The real installer's own way of keeping the progress file: what is in it stays (the setup code,
# when the move started), and so does who may read it.
progress() {  # progress STATE STEP [SAYING]
  [[ -n $PROGRESS ]] || return 0
  P_STATE="$1" P_STEP="$2" P_SAYING="${3:-}" P_PORT="$PORT" python3 - "$PROGRESS" <<'PY' || true
import json
import os
import sys
import time

path, e = sys.argv[1], os.environ
try:
    with open(path, encoding="utf-8") as f:
        now = json.load(f)
except (OSError, ValueError):
    now = {}
now.update(state=e["P_STATE"], message=e["P_SAYING"], port=int(e["P_PORT"]), updated=int(time.time()))
if e["P_STEP"]:
    now["step"] = e["P_STEP"]
with open(path + ".new", "w", encoding="utf-8") as f:
    json.dump(now, f)
try:
    was = os.stat(path)
    os.chmod(path + ".new", was.st_mode & 0o777)
    os.chown(path + ".new", was.st_uid, was.st_gid)
except OSError:
    pass
os.replace(path + ".new", path)
PY
}

{
  echo "uid=$(id -u)"
  echo "bundle=$BUNDLE"
  echo "bundle_there=$([[ -f $BUNDLE ]] && echo yes || echo no)"
  echo "progress=$PROGRESS"
  echo "yes=$YES"
  echo "share=$SHARE"
  echo "code=${WRENNIE_SETUP_CODE:-}"
  echo "stdin=$([[ -t 0 ]] && echo terminal || echo none)"
} > "$HERE/called"

if [[ $YES != 1 || -z $BUNDLE || -z $PROGRESS ]]; then
  echo "stand-in installer: asked to move without --bundle, --yes and --progress" >&2
  exit 2
fi

printf '\n\033[1m%s\033[0m\n' "Installing Wrennie (a stand-in: nothing is installed)"
echo "  Your setup code is ${WRENNIE_SETUP_CODE:-none}"
for step in install setup history model start; do
  progress running "$step"
  echo "  stand-in: $step"
  sleep "$PACE"
  if [[ $ENDS == failed && $step == history ]]; then
    progress failed "" "The stand-in was told to stop while bringing the history over. Nothing was changed."
    printf '\n\033[31mStopped:\033[0m %s\n' "the stand-in was told to stop while bringing the history over." >&2
    exit 1
  fi
  if [[ $ENDS == dies && $step == model ]]; then
    echo "  stand-in: stopping without a word" >&2
    exit 3
  fi
done
progress running takeover
echo "  stand-in: takeover"
sleep "$PACE"

if [[ $ENDS == beside ]]; then
  progress beside ready "No microphone was found on this computer for Wrennie to take over. Plug one in, then switch over in Wrennie (Settings → Advanced)."
  echo "  stand-in: installed beside"
  exit 4
fi
progress "done" ready
echo "  stand-in: done"
exit 0
