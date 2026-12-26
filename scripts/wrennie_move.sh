#!/usr/bin/env bash
# Moving this station to Wrennie, the next version of BirdNET-Pi Enhanced.
#
# Run as root by the "Move to Wrennie" page (scripts/wrennie.php, through scripts/wrennie_api.php):
#
#   wrennie_move.sh check                 Says, as one line of JSON, whether this computer can run
#                                         Wrennie and what moving would do. Changes nothing.
#   wrennie_move.sh move [--share-disk]   Downloads Wrennie's release, checks it, and runs its
#                                         installer. That moves the station: history, settings and
#                                         recordings come over, BirdNET-Pi Enhanced is stopped (never
#                                         removed) and Wrennie takes the microphone and the address.
#                                         If Wrennie can't take over, its installer starts BirdNET-Pi
#                                         Enhanced again as it was. How far it has got is kept in
#                                         status.json, which the installer itself keeps up to date.
#   wrennie_move.sh switch                For a Pi where Wrennie is installed already and BirdNET-Pi
#                                         Enhanced has the station back: Wrennie takes over again.
#                                         Wrennie's own program does it (the one its Settings use);
#                                         nothing is downloaded.
#
# Wrennie's own installer is the one judge of what this computer can run and of what moving does:
# this script only brings it here, checks it is Wrennie's, runs it and passes on what it says.
#
# The release comes from GitHub and must be signed with the key in scripts/wrennie_signers: nothing
# unsigned from the internet is ever run. For a rehearsal, root may name a folder that already holds
# install.sh and the release, in /etc/birdnet/wrennie-move.conf:  WRENNIE_FILES=/home/me/wrennie-trial
set -uo pipefail

MY_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
RELEASES="https://api.github.com/repos/zach7036/Wrennie"
SIGNERS="$MY_DIR/wrennie_signers"
STATE="${WRENNIE_MOVE_STATE:-/run/wrennie-move}"      # status.json, install.log, what was downloaded
CONF="${WRENNIE_MOVE_CONF:-/etc/birdnet/wrennie-move.conf}"
WEB_GROUP=caddy                                        # the web pages' user reads status.json
WRENNIE_FILES=""
WHY="" CODE="" INSTALLER="" BUNDLE=""

[[ ${1:-} == check || ${1:-} == move || ${1:-} == switch ]] || { sed -n '2,25p' "${BASH_SOURCE[0]}"; exit 2; }
[[ $EUID -eq 0 ]] || { echo "run it as root" >&2; exit 2; }
if [[ -f $CONF && ! -L $CONF && "$(stat -c %u "$CONF")" == 0 ]]; then
  WRENNIE_FILES="$(sed -n 's/^WRENNIE_FILES=//p' "$CONF" | tail -n1 | tr -d "\"'")"
fi

getent group "$WEB_GROUP" >/dev/null || WEB_GROUP=root
install -d -m 0750 -o root -g "$WEB_GROUP" "$STATE"
LOG="$STATE/install.log"

quoted() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n\t' '  '; }  # inside a JSON string

status() {  # status STATE STEP MESSAGE : status.json as this script leaves it (the installer takes over from there)
  local now; now="$(date +%s)"
  printf '{"state": "%s", "step": "%s", "message": "%s", "code": "%s", "started": %s, "updated": %s}\n' \
    "$1" "$2" "$(quoted "$3")" "${SETUP_CODE:-}" "${STARTED:-$now}" "$now" > "$STATE/status.json.new"
  chmod 0640 "$STATE/status.json.new"
  chgrp "$WEB_GROUP" "$STATE/status.json.new" 2>/dev/null || true
  mv "$STATE/status.json.new" "$STATE/status.json"
}

cannot() {  # cannot CODE WHY : the answer to "check" when Wrennie's installer couldn't be asked
  printf '{"check": 1, "can": false, "asked": false, "code": "%s", "why": "%s"}\n' "$1" "$(quoted "$2")"
}

fetch() {  # fetch SECONDS URL FILE : https only, GitHub's forwarding followed, nothing run
  curl --disable --fail --silent --show-error --location --proto '=https' --proto-redir '=https' \
    --max-redirs 5 --connect-timeout 15 --max-time "$1" --user-agent BirdNET-Pi-Move-To-Wrennie \
    --output "$3" "$2" 2>> "$LOG"
}

signed() {  # signed FILE : its signature (FILE.sig) is the release key's
  [[ -f $1.sig ]] || return 1
  ssh-keygen -Y verify -f "$SIGNERS" -I wrennie-release -n wrennie-release -s "$1.sig" < "$1" >/dev/null 2>&1
}

# obtain installer|all : sets INSTALLER (and, for all, BUNDLE) to checked files; or sets CODE and WHY.
obtain() {
  local want=$1 dir="$STATE/release" listed tag installer_url bundle_name bundle_url
  if [[ -n $WRENNIE_FILES ]]; then
    # A rehearsal: root put the files here. Signed files are still checked; unsigned ones are root's say.
    INSTALLER="$WRENNIE_FILES/install.sh"
    BUNDLE="$(find "$WRENNIE_FILES" -maxdepth 1 -name 'wrennie-*.tar.gz' 2>/dev/null | sort | tail -n1)"
    if [[ ! -f $INSTALLER || -z $BUNDLE ]]; then
      CODE=files WHY="The folder named in $CONF holds no install.sh and wrennie-….tar.gz."
      return 1
    fi
    if [[ -f $SIGNERS ]] && { [[ -f $INSTALLER.sig ]] || [[ -f $BUNDLE.sig ]]; }; then
      if ! signed "$INSTALLER" || ! signed "$BUNDLE"; then
        CODE=signature WHY="Wrennie's files in $WRENNIE_FILES don't carry its signature. Nothing was run."
        return 1
      fi
      install -m 0644 "$SIGNERS" "$WRENNIE_FILES/allowed_signers" 2>/dev/null || true
    fi
    return 0
  fi
  if [[ ! -f $SIGNERS ]]; then
    CODE=unsigned WHY="This copy of BirdNET-Pi Enhanced has no key to check Wrennie's release with, so it won't download it. Update BirdNET-Pi Enhanced, then come back to this page."
    return 1
  fi
  command -v ssh-keygen >/dev/null || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq openssh-client >> "$LOG" 2>&1
  install -d -m 0700 "$dir"
  # Wrennie's releases (asked again after an hour). The newest whole one is picked out of them below,
  # never taken from the one GitHub calls "latest".
  if [[ ! -s $dir/release.json || -n "$(find "$dir/release.json" -mmin +60 2>/dev/null)" ]]; then
    if ! fetch 30 "$RELEASES/releases?per_page=100" "$dir/release.json.new"; then
      rm -f "$dir/release.json.new"
      CODE=unreachable WHY="Wrennie's release couldn't be reached on GitHub just now. Check that this Pi is online, then try again."
      return 1
    fi
    mv "$dir/release.json.new" "$dir/release.json"
    rm -f "$dir/install.sh" "$dir/install.sh.sig"
  fi
  listed="$(python3 - "$dir/release.json" <<'PY'
import json
import re
import sys

try:
    releases = json.load(open(sys.argv[1], encoding="utf-8"))
except (OSError, ValueError):
    sys.exit(1)
# Wrennie's own, out for everyone: not a draft or a trial, tagged with a version number, and
# carrying that version's bundle.
best = None
for release in releases if isinstance(releases, list) else []:
    try:
        if release["draft"] is not False or release["prerelease"] is not False:
            continue
        tag = release["tag_name"]
        assets = {a["name"]: a["browser_download_url"] for a in release["assets"]}
    except (KeyError, TypeError):
        continue
    numbered = re.fullmatch(r"v([0-9]{1,5})[.]([0-9]{1,5})[.]([0-9]{1,5})", tag if isinstance(tag, str) else "")
    if not numbered or "wrennie-" + tag[1:] + ".tar.gz" not in assets:
        continue
    number = tuple(int(n) for n in numbered.groups())
    if best is None or number > best[0]:
        best = (number, tag, assets)
if best is None:
    sys.exit(1)
_, tag, assets = best
bundle = "wrennie-" + tag[1:] + ".tar.gz"
for name in ("install.sh", "install.sh.sig", bundle, bundle + ".sig"):
    if not str(assets.get(name, "")).startswith("https://github.com/"):
        sys.exit(1)
print(tag, assets["install.sh"], bundle, assets[bundle])
PY
)" || { CODE=release WHY="Wrennie's latest release on GitHub isn't complete yet. Try again later."; return 1; }
  read -r tag installer_url bundle_name bundle_url <<< "$listed"
  INSTALLER="$dir/install.sh"
  if [[ ! -s $INSTALLER ]]; then
    if ! fetch 120 "$installer_url" "$INSTALLER" || ! fetch 60 "$installer_url.sig" "$INSTALLER.sig"; then
      rm -f "$INSTALLER" "$INSTALLER.sig"
      CODE=unreachable WHY="Wrennie's installer couldn't be downloaded just now. Check that this Pi is online, then try again."
      return 1
    fi
  fi
  if ! signed "$INSTALLER"; then
    rm -f "$INSTALLER" "$INSTALLER.sig" "$dir/release.json"
    CODE=signature WHY="What was downloaded doesn't carry Wrennie's signature, so it wasn't run. Nothing was changed."
    return 1
  fi
  [[ $want == all ]] || return 0
  BUNDLE="$dir/$bundle_name"
  if ! fetch 900 "$bundle_url" "$BUNDLE" || ! fetch 60 "$bundle_url.sig" "$BUNDLE.sig"; then
    rm -f "$BUNDLE" "$BUNDLE.sig"
    CODE=unreachable WHY="Wrennie $tag couldn't be downloaded just now. Check that this Pi is online, then try again."
    return 1
  fi
  if ! signed "$BUNDLE"; then
    rm -f "$BUNDLE" "$BUNDLE.sig"
    CODE=signature WHY="What was downloaded doesn't carry Wrennie's signature, so it wasn't run. Nothing was changed."
    return 1
  fi
  # (Beside the installer, so it checks the release against the same key before unpacking it.)
  install -m 0644 "$SIGNERS" "$dir/allowed_signers"
}

keep_log() { : >> "$LOG"; chmod 0640 "$LOG"; chgrp "$WEB_GROUP" "$LOG" 2>/dev/null || true; }

# -- check -------------------------------------------------------------------------------------------

if [[ $1 == check ]]; then
  keep_log
  obtain installer || { cannot "$CODE" "$WHY"; exit 0; }
  # (The installer answers with one line of JSON, and changes nothing.)
  ANSWER="$(bash "$INSTALLER" --check 2>> "$LOG" < /dev/null | tail -n1)"
  if [[ $ANSWER == '{"check"'* ]]; then
    printf '%s\n' "$ANSWER"
  else
    cannot installer "Wrennie's installer couldn't look at this computer. Nothing was changed."
  fi
  exit 0
fi

# -- switch ------------------------------------------------------------------------------------------
# Wrennie is here already. Where its program is, where the station's data is and who it runs as are
# read from the service file its installer wrote (root's own), and Wrennie's own program takes over:
# it stops BirdNET-Pi Enhanced, tries the microphone, and starts Enhanced again as it was if it can't.

if [[ $1 == switch ]]; then
  exec 9> "$STATE/lock"
  flock -n 9 || { echo "a move is already under way" >&2; exit 2; }
  STARTED="$(date +%s)"
  : > "$LOG"; keep_log
  status running takeover ""
  UNITS=/etc/systemd/system
  LINE="" THEIR_PORT=""
  if [[ -f $UNITS/wrennie-switch.service && ! -L $UNITS/wrennie-switch.service \
    && "$(stat -c %u "$UNITS/wrennie-switch.service")" == 0 ]]; then
    LINE="$(sed -n 's/^ExecStart=//p' "$UNITS/wrennie-switch.service" | head -n1)"
    THEIR_PORT="$(sed -n 's/^ExecStart=.* --port \([0-9][0-9]*\).*/\1/p' "$UNITS/wrennie.service" 2>/dev/null | head -n1)"
  fi
  THEIR_PYTHON="${LINE%% *}"
  THEIR_DATA="$(sed -n 's/.* --data \([^ ]*\).*/\1/p' <<< "$LINE")"
  THEIR_USER="$(sed -n 's/.* --user \([^ ]*\).*/\1/p' <<< "$LINE")"
  if [[ $THEIR_PYTHON != /*/current/venv/bin/python || ! -x $THEIR_PYTHON || -z $THEIR_DATA || -z $THEIR_USER ]]; then
    status failed takeover "Wrennie wasn't found on this Pi, so there is nothing to switch to. BirdNET-Pi Enhanced carries on as it is."
    exit 1
  fi
  if ! "$THEIR_PYTHON" -m wrennie.switch over --pick --data "$THEIR_DATA" --user "$THEIR_USER" >> "$LOG" 2>&1 < /dev/null; then
    # (Wrennie has put BirdNET-Pi Enhanced back as it was before saying so.)
    WHY="$(grep -v '^[[:space:]]*$' "$LOG" | tail -n1)"
    status failed takeover "Wrennie couldn't take over. ${WHY:+It said: $WHY }BirdNET-Pi Enhanced runs the station, as before."
    exit 1
  fi
  # A station nobody can open is worse than one that hasn't switched: when Wrennie doesn't answer
  # after taking over, BirdNET-Pi Enhanced runs it again.
  for _ in $(seq 60); do
    if curl --disable -fs -m 2 "http://127.0.0.1:${THEIR_PORT:-8390}/api/v2/health" >/dev/null 2>&1; then
      status "done" ready ""
      exit 0
    fi
    sleep 1
  done
  "$THEIR_PYTHON" -m wrennie.switch back --data "$THEIR_DATA" --user "$THEIR_USER" >> "$LOG" 2>&1 < /dev/null || true
  status failed takeover "Wrennie didn't answer after taking over, so BirdNET-Pi Enhanced was started again as it was."
  exit 1
fi

# -- move --------------------------------------------------------------------------------------------

SHARE=0
[[ ${2:-} == --share-disk ]] && SHARE=1
exec 9> "$STATE/lock"
flock -n 9 || { echo "a move is already under way" >&2; exit 2; }

# The setup code Wrennie will ask its owner for, as Wrennie makes them (no 0/O or 1/I/L to misread).
# The page holds it from the start, and hands it to Wrennie when it opens: nobody has to read one
# off a terminal.
SETUP_CODE="$(tr -dc 'A-HJKMNP-Z2-9' < /dev/urandom | head -c 8 | sed 's/^\(....\)/\1-/')"
STARTED="$(date +%s)"
: > "$LOG"; keep_log
status running download ""

if ! obtain all; then
  status failed download "$WHY"
  exit 1
fi

ARGS=(--bundle "$BUNDLE" --yes --progress "$STATE/status.json")
[[ $SHARE == 1 ]] && ARGS+=(--share-disk)
# (From here the installer keeps status.json itself. Its own words go to the log, without the line
# that repeats the setup code.)
WRENNIE_SETUP_CODE="$SETUP_CODE" bash "$INSTALLER" "${ARGS[@]}" < /dev/null 2>&1 \
  | sed -u -e 's/\x1b\[[0-9;]*m//g' | grep --line-buffered -v "setup code" >> "$LOG"
RESULT=${PIPESTATUS[0]}

# Whatever happened, the page is told how it ended.
if [[ $RESULT != 0 && $RESULT != 4 ]] && ! grep -q '"state": "failed"' "$STATE/status.json" 2>/dev/null; then
  status failed "" "The move stopped before it was done. What Wrennie's installer said last is below."
fi
exit "$RESULT"
