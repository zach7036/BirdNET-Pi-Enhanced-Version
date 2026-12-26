#!/usr/bin/env bash
# The "Move to Wrennie" page on a stand-in station: BirdNET-Pi Enhanced's own pages, laid out and
# served the way a station serves them, with a stand-in for Wrennie's installer
# (tests/wrennie_stand_in_installer.sh). Nothing is downloaded and nothing is installed.
#
#   sudo bash tests/wrennie_station.sh up     Makes the station and starts its pages.
#   sudo bash tests/wrennie_station.sh ask    Asks the page and what is behind its button everything
#                                             a browser would, and a few things one shouldn't.
#
# For a throwaway computer only (a GitHub runner): it makes users, a sudo rule and /etc/birdnet. It
# refuses to start where a station is installed.
set -uo pipefail

WORK=/tmp/wrennie-station
BASE="http://127.0.0.1:8123"
STATION_HOME=/home/birdnet
APP=$STATION_HOME/BirdNET-Pi
EXTRACTED=$STATION_HOME/BirdSongs/Extracted
TRIAL=$STATION_HOME/wrennie-trial
STATE=/run/wrennie-move
CONF=/etc/birdnet/wrennie-move.conf
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

[[ $EUID -eq 0 ]] || { echo "run it as root" >&2; exit 2; }
[[ ${1:-} == up || ${1:-} == ask ]] || { sed -n '2,11p' "${BASH_SOURCE[0]}"; exit 2; }

# -- up ----------------------------------------------------------------------------------------------

if [[ $1 == up ]]; then
  [[ ${GITHUB_ACTIONS:-} == true || ${WRENNIE_STATION:-} == throwaway ]] \
    || { echo "for a throwaway computer only (say WRENNIE_STATION=throwaway to mean it)" >&2; exit 2; }
  [[ ! -e /etc/birdnet/birdnet.conf ]] || { echo "a station is installed here: left alone" >&2; exit 2; }
  set -e
  php -r 'exit(extension_loaded("sqlite3") ? 0 : 1);' || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq php-sqlite3
  php -r 'exit(extension_loaded("sqlite3") ? 0 : 1);'

  # The station's owner, and the web pages' user with the rule the installer gives it.
  id birdnet >/dev/null 2>&1 || useradd -m -d "$STATION_HOME" birdnet
  getent group caddy >/dev/null || groupadd --system caddy
  id caddy >/dev/null 2>&1 || useradd --system -g caddy -d /var/lib/caddy -s /usr/sbin/nologin caddy
  echo 'caddy ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/010_caddy-nopasswd
  chmod 0440 /etc/sudoers.d/010_caddy-nopasswd
  # (GitHub's machines carry access lists on /home, which a Pi doesn't: with them, group write isn't.)
  if command -v setfacl > /dev/null; then setfacl -b -k "$STATION_HOME"; fi
  chmod 0755 "$STATION_HOME"

  # The app, and the web folder as scripts/install_services.sh links it.
  rm -rf "$APP" "$EXTRACTED" "$TRIAL" "$WORK" "$STATE"
  mkdir -p "$APP" "$EXTRACTED" "$TRIAL" "$WORK/sessions"
  tar -C "$REPO" --exclude=.git -cf - . | tar -C "$APP" -xf -
  ln -fs "$APP"/homepage/* "$EXTRACTED"
  ln -fs "$APP/scripts" "$EXTRACTED"
  for page in play spectrogram overview stats todays_detections history insights; do
    ln -fs "$APP/scripts/$page.php" "$EXTRACTED"
  done
  chown -R birdnet: "$STATION_HOME"
  chown caddy: "$WORK/sessions"

  # Its settings: what docs/DEVELOPMENT.md lists, with a password made up here for this run only.
  mkdir -p /etc/birdnet
  PASSWORD="$(tr -dc 'a-z0-9' < /dev/urandom | head -c 20 || true)"
  cat > /etc/birdnet/birdnet.conf <<EOF
BIRDNET_USER=birdnet
SITE_NAME="Stand-in station"
COLOR_SCHEME=light
LATITUDE=40.030
LONGITUDE=-75.020
SILENCE_UPDATE_INDICATOR=0
IMAGE_PROVIDER=
INFO_SITE=ALLABOUTBIRDS
DATABASE_LANG=en
FLICKR_API_KEY=
FLICKR_FILTER_EMAIL=
CADDY_PWD=$PASSWORD
RECS_DIR=$STATION_HOME/BirdSongs
RTSP_STREAM=
RTSP_STREAM_TO_LIVESTREAM=0
CUSTOM_IMAGE=
CUSTOM_IMAGE_TITLE=
FREQSHIFT_RECONNECT_DELAY=4000
EOF
  printf 'birdnet:%s\n' "$PASSWORD" > "$WORK/auth"
  sudo -u birdnet php "$APP/tests/seed_demo_db.php" > /dev/null
  chgrp caddy "$APP/scripts" "$APP/scripts/birds.db"   # (the pages write to the database too)
  chmod g+w "$APP/scripts" "$APP/scripts/birds.db"

  # Wrennie's files, as root puts them for a rehearsal: the stand-in installer and something to
  # call the release.
  install -m 0755 "$REPO/tests/wrennie_stand_in_installer.sh" "$TRIAL/install.sh"
  echo "a stand-in for Wrennie's release" > "$WORK/README"
  tar -C "$WORK" -czf "$TRIAL/wrennie-0.0.0.tar.gz" README
  chown -R root:root "$TRIAL"
  printf 'WRENNIE_FILES=%s\n' "$TRIAL" > "$CONF"

  # The pages, as Caddy serves them: a file that is there is served, anything else is index.php.
  cat > "$WORK/router.php" <<'EOF'
<?php
$path = parse_url($_SERVER['REQUEST_URI'], PHP_URL_PATH);
if ($path !== '/' && is_file($_SERVER['DOCUMENT_ROOT'] . $path)) {
  return false;
}
require $_SERVER['DOCUMENT_ROOT'] . '/index.php';
EOF
  chmod 0644 "$WORK/router.php" "$WORK/auth"
  : > "$WORK/server.log"; chown caddy: "$WORK/server.log"
  cd "$EXTRACTED"
  PHP_CLI_SERVER_WORKERS=4 nohup sudo -u caddy env PHP_CLI_SERVER_WORKERS=4 php \
    -d display_errors=1 -d log_errors=1 -d error_reporting=E_ALL -d html_errors=0 -d session.save_path="$WORK/sessions" \
    -S 127.0.0.1:8123 -t "$EXTRACTED" "$WORK/router.php" >> "$WORK/server.log" 2>&1 &
  for _ in $(seq 1 40); do
    curl -fs -o /dev/null -m 2 "$BASE/static/wrennie.js" && { echo "The stand-in station is up at $BASE"; exit 0; }
    sleep 0.5
  done
  echo "the stand-in station's pages never answered" >&2
  cat "$WORK/server.log" >&2
  exit 1
fi

# -- ask ---------------------------------------------------------------------------------------------

PASS=0 FAIL=0
AUTH=(-u "$(cat "$WORK/auth")")
XHR=(-H 'X-Requested-With: XMLHttpRequest')
API=/scripts/wrennie_api.php
CODE_LOOKS='^[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$'

ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [[ -z ${2:-} ]] || echo "       $2"; }
said() { head -c 400 "$WORK/last" | tr '\n' ' '; }

ask() {  # ask NAME STATUS PATH [curl's own options] : what came back is left in $WORK/last
  local name="$1" expected="$2" path="$3" got
  shift 3
  got="$(curl -s -o "$WORK/last" -w '%{http_code}' -m 240 "$@" "$BASE$path")"
  if [[ $got == "$expected" ]]; then ok "$name ($got)"; else bad "$name" "expected $expected, got $got: $(said)"; fi
}
has() { if grep -qF -- "$2" "$WORK/last"; then ok "$1"; else bad "$1" "missing: $2"; fi; }
hasnt() { if grep -qF -- "$2" "$WORK/last"; then bad "$1" "there, and shouldn't be: $2"; else ok "$1"; fi; }
is() {  # is NAME PYTHON : true of the JSON that came back, read as d
  if python3 -c 'import json, re, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
sys.exit(0 if eval(sys.argv[2]) else 1)' "$WORK/last" "$2" 2>/dev/null; then ok "$1"; else bad "$1" "$(said)"; fi
}
clean() {  # clean NAME : PHP found nothing wrong in the page that came back
  local fatal mine
  fatal="$(grep -E 'Fatal error|Parse error|Uncaught ' "$WORK/last" | head -n3 | cut -c1-300 | tr '\n' ' ' || true)"
  mine="$(grep -E '(Warning|Notice|Deprecated)(</b>)?: ' "$WORK/last" | grep -i wrennie | head -n3 | cut -c1-300 | tr '\n' ' ' || true)"
  if [[ -n $fatal ]]; then bad "$1" "$fatal"; elif [[ -n $mine ]]; then bad "$1" "$mine"; else ok "$1"; fi
}
told() { sed -n "s/^$1=//p" "$TRIAL/called" 2>/dev/null; }  # what the stand-in installer was run with
field() {  # field NAME : of the JSON that came back
  python3 -c 'import json, sys
print(json.load(open(sys.argv[1], encoding="utf-8")).get(sys.argv[2], ""))' "$WORK/last" "$1" 2>/dev/null
}
idle() {  # waits for a move to have ended
  for _ in $(seq 1 60); do
    systemctl is-active --quiet wrennie-move.service || return 0
    sleep 0.5
  done
  return 1
}

# move ENDS SHARE : starts a move that ends that way and follows it there. Leaves STATE_NOW, the
# steps it passed through in STEPS, and the last answer in $WORK/last.
move() {
  local step
  echo "$1" > "$TRIAL/ends"
  rm -f "$TRIAL/called"
  STEPS="" STATE_NOW=""
  ask "the move is started ($1)" 200 "$API?action=start" "${AUTH[@]}" "${XHR[@]}" -X POST -d "share=$2"
  is "and says so" 'd == {"started": True}'
  for _ in $(seq 1 120); do
    curl -s -o "$WORK/last" -m 20 "${AUTH[@]}" "${XHR[@]}" "$BASE$API?action=progress"
    STATE_NOW="$(field state)"
    step="$(field step)"
    [[ -z $step || " $STEPS " == *" $step "* ]] || STEPS="$STEPS $step"
    [[ $STATE_NOW == running ]] || break
    sleep 0.3
  done
  STEPS="${STEPS# }"
  idle || bad "the move's own unit ends ($1)"
}

echo "== The page =="
ask "without signing in, the page isn't shown" 401 "/views.php?view=Wrennie"
hasnt "nor anything of it" "wrenniePage"
ask "signed in as the owner, it is" 200 "/views.php?view=Wrennie" "${AUTH[@]}"
clean "PHP finds nothing wrong in it"
has "the page itself" 'id="wrenniePage" data-api="scripts/wrennie_api.php"'
has "its heading" "<h2>Move this station to Wrennie</h2>"
has "still BirdNET" "Still BirdNET, in its newer version."
has "what stays" "Enhanced is stopped, never removed."
has "the button, which waits" 'id="wrennieStart" class="wrennie-button" disabled'
has "the way back is in the page, hidden until Wrennie is found installed" 'id="wrennieBack" class="wrennie-card wrennie-decide" hidden'
has "its script, with a version" "static/wrennie.js?v=1"
has "its styles, with a version" "static/css/wrennie.css?v=1"
hasnt "no notice on its own page" 'id="wrennieNotice"'
ask "the same through the front door" 200 "/?view=Wrennie" "${AUTH[@]}"
has "the page itself" 'id="wrenniePage"'
ask "its script is served" 200 "/static/wrennie.js"
has "and is the script" "wrennie-notice-until"
ask "its styles are served" 200 "/static/css/wrennie.css"
ask "the front page carries the invitation to move, where Wrennie isn't installed" 200 "/" "${AUTH[@]}"
clean "PHP finds nothing wrong in it"
has "the invitation" "<strong>Wrennie is here.</strong>"
hasnt "and not the way back" "Wrennie is on this Pi."
ask "switching where Wrennie isn't installed is refused" 409 "$API?action=switch" "${AUTH[@]}" "${XHR[@]}" -X POST -d "go=1"
is "and says why" 'd["started"] is False and "installed" in d["why"]'
ask "nor without the owner's sign-in" 403 "$API?action=switch" "${XHR[@]}" -X POST -d "go=1"

echo "== The notice =="
ask "the front page" 200 "/"
clean "PHP finds nothing wrong in it"
has "carries the notice" 'id="wrennieNotice"'
has "which says what it is" "<strong>Wrennie is here.</strong>"
has "and leads to the page" 'href="?view=Wrennie"'
ask "the Tools page" 200 "/?view=Tools" "${AUTH[@]}"
has "lists the page with the owner's other tools" 'value="Wrennie" form="views">Move to Wrennie</button>'
ask "another page" 200 "/?view=Species"
clean "PHP finds nothing wrong in it"
has "carries it too" 'id="wrennieNotice"'
ask "the kiosk" 200 "/?view=Kiosk"
hasnt "doesn't" 'id="wrennieNotice"'
sed -i 's/^SILENCE_UPDATE_INDICATOR=0$/SILENCE_UPDATE_INDICATOR=1/' /etc/birdnet/birdnet.conf
ask "with update notices silenced in Settings" 200 "/"
hasnt "there is no notice" 'id="wrennieNotice"'
sed -i 's/^SILENCE_UPDATE_INDICATOR=1$/SILENCE_UPDATE_INDICATOR=0/' /etc/birdnet/birdnet.conf

echo "== Who may ask =="
ask "not signed in: refused" 403 "$API?action=check" "${XHR[@]}"
is "and told why" 'd == {"error": "auth"}'
ask "the wrong password: refused" 403 "$API?action=check" -u "birdnet:not-the-password" "${XHR[@]}"
ask "another site's form (no header of the page's own): refused" 400 "$API?action=check" "${AUTH[@]}"
is "and told why" 'd == {"error": "request"}'
ask "a move is never started by a link" 400 "$API?action=start" "${AUTH[@]}" "${XHR[@]}"
ask "nothing else is answered" 400 "$API?action=remove" "${AUTH[@]}" "${XHR[@]}"
is "and told so" 'd == {"error": "unknown"}'
[[ ! -e $TRIAL/called ]] && ok "none of that reached the installer" || bad "none of that reached the installer"

echo "== Looking at this Pi =="
ask "a look" 200 "$API?action=check" "${AUTH[@]}" "${XHR[@]}"
is "is the installer's own answer" 'd["check"] == 1 and d["can"] is True and d["move"] is True and d["board"] == "Raspberry Pi 5 Model B Rev 1.0" and d["memory_mb"] == 8192 and d["history"] is True'
[[ ! -e $TRIAL/called ]] && ok "and moves nothing" || bad "and moves nothing"
ask "before any move, there is none to follow" 200 "$API?action=progress" "${AUTH[@]}" "${XHR[@]}"
is "and it says so" 'd == {"state": "none", "step": "download"}'
echo '{"check": 1, "can": false, "asked": true, "code": "memory", "why": "this computer has 1 GB of memory, and Wrennie needs 2 GB."}' > "$TRIAL/check.json"
ask "a Pi that is too small" 200 "$API?action=check" "${AUTH[@]}" "${XHR[@]}"
is "is told so in the installer's words" 'd["can"] is False and d["code"] == "memory" and "needs 2 GB" in d["why"]'
rm -f "$TRIAL/check.json"

echo "== A move that goes through =="
echo 1 > "$TRIAL/pace"
move "done" 0
[[ $STATE_NOW == "done" ]] && ok "it ends done" || bad "it ends done" "$STATE_NOW: $(said)"
[[ $STEPS == "download install setup history model start takeover ready" || $STEPS == "install setup history model start takeover ready" ]] \
  && ok "through every step, in order" || bad "through every step, in order" "$STEPS"
is "the page is told where Wrennie answers" 'd["port"] == 8390 and d["started"] > 0 and "log" not in d'
SETUP_CODE="$(field code)"
[[ $SETUP_CODE =~ $CODE_LOOKS ]] && ok "and holds a setup code of Wrennie's own kind" || bad "and holds a setup code of Wrennie's own kind" "$SETUP_CODE"
[[ $(told uid) == 0 ]] && ok "the installer ran as root" || bad "the installer ran as root" "$(told uid)"
[[ $(told bundle) == "$TRIAL/wrennie-0.0.0.tar.gz" && $(told bundle_there) == yes ]] && ok "with the release" || bad "with the release" "$(told bundle)"
[[ $(told progress) == "$STATE/status.json" && $(told yes) == 1 ]] && ok "unasked, keeping the page told" || bad "unasked, keeping the page told"
[[ $(told share) == 0 ]] && ok "without leave to delete recordings" || bad "without leave to delete recordings"
[[ $(told code) == "$SETUP_CODE" ]] && ok "and with the same setup code" || bad "and with the same setup code" "$(told code)"
[[ $(told stdin) == none ]] && ok "it had nobody to ask" || bad "it had nobody to ask"
grep -q "stand-in: done" "$STATE/install.log" && ok "what it said is kept" || bad "what it said is kept"
if grep -qi "setup code" "$STATE/install.log" || grep -q "$SETUP_CODE" "$STATE/install.log"; then bad "without the setup code"; else ok "without the setup code"; fi
if grep -q $'\x1b' "$STATE/install.log"; then bad "and without a terminal's colours"; else ok "and without a terminal's colours"; fi
[[ $(stat -c '%a %U %G' "$STATE/status.json") == "640 root caddy" ]] && ok "only root and the pages read how it goes" || bad "only root and the pages read how it goes" "$(stat -c '%a %U %G' "$STATE/status.json")"

echo "== While a move is under way =="
echo 3 > "$TRIAL/pace"
echo "done" > "$TRIAL/ends"
ask "a move is started" 200 "$API?action=start" "${AUTH[@]}" "${XHR[@]}" -X POST -d "share=0"
is "and what is asked next is about this move, not the last" 'd == {"started": True}'
ask "how it is going" 200 "$API?action=progress" "${AUTH[@]}" "${XHR[@]}"
is "is this move's" 'd["state"] == "running" and d["step"] in ("download", "install")'
SECOND_CODE="$(field code)"
[[ $SECOND_CODE =~ $CODE_LOOKS && $SECOND_CODE != "$SETUP_CODE" ]] && ok "with a setup code of its own" || bad "with a setup code of its own" "$SECOND_CODE"
ask "pressed again" 200 "$API?action=start" "${AUTH[@]}" "${XHR[@]}" -X POST -d "share=0"
is "there is still one move" 'd == {"started": True, "already": True}'
ask "a look, meanwhile" 200 "$API?action=check" "${AUTH[@]}" "${XHR[@]}"
is "says a move is under way" 'd == {"check": 1, "moving": True}'
systemctl stop wrennie-move.service
idle || bad "the move's own unit ends (stopped)"
echo 1 > "$TRIAL/pace"

echo "== A move that can't take over =="
move beside 1
[[ $STATE_NOW == beside ]] && ok "it ends beside Enhanced" || bad "it ends beside Enhanced" "$STATE_NOW: $(said)"
is "with the installer's reason" '"No microphone was found" in d["message"]'
is "and what the installer said" '"stand-in: installed beside" in d["log"] and "setup code" not in d["log"].lower()'
[[ $(told share) == 1 ]] && ok "leave to delete recordings is passed on only when given" || bad "leave to delete recordings is passed on only when given"

echo "== A move that stops =="
move failed 0
[[ $STATE_NOW == failed ]] && ok "it ends failed" || bad "it ends failed" "$STATE_NOW: $(said)"
is "at the step it had reached, with the installer's reason" 'd["step"] == "history" and "told to stop while bringing the history over" in d["message"]'
is "and what the installer said" '"stand-in: history" in d["log"]'
move dies 0
[[ $STATE_NOW == failed ]] && ok "an installer that stops without a word: failed too" || bad "an installer that stops without a word: failed too" "$STATE_NOW: $(said)"
is "and the page is told what is known" '"The move stopped before it was done." in d["message"] and "stand-in: stopping without a word" in d["log"]'

echo "== Nothing unsigned from the internet =="
# This copy carries Wrennie's key. One from before there was a key (the file put aside) is asked
# first: it downloads nothing.
[[ -s $APP/scripts/wrennie_signers ]] && ok "this copy carries Wrennie's key" || bad "this copy carries Wrennie's key"
mv "$APP/scripts/wrennie_signers" "$WORK/signers.kept" 2>/dev/null || true
mv "$CONF" "$CONF.away"
ask "with no rehearsal folder and no key, a look" 200 "$API?action=check" "${AUTH[@]}" "${XHR[@]}"
is "downloads nothing, and says why" 'd["can"] is False and d["asked"] is False and d["code"] == "unsigned" and "no key to check" in d["why"]'
move "done" 0
[[ $STATE_NOW == failed ]] && ok "and a move doesn't start" || bad "and a move doesn't start" "$STATE_NOW: $(said)"
is "for the same reason" 'd["step"] == "download" and "no key to check" in d["message"]'
[[ ! -e $TRIAL/called ]] && ok "the installer was never run" || bad "the installer was never run"
[[ ! -e $STATE/release ]] && ok "and nothing was fetched" || bad "and nothing was fetched"
mv "$CONF.away" "$CONF"
# A rehearsal's files that carry signatures are held to them, with the key this copy carries
# (a key made here, standing in for Wrennie's: nothing here can sign with the real one).
ssh-keygen -q -t ed25519 -N '' -C stand-in -f "$WORK/key"
printf 'wrennie-release %s\n' "$(cut -d' ' -f1,2 "$WORK/key.pub")" > "$APP/scripts/wrennie_signers"
for file in "$TRIAL/install.sh" "$TRIAL/wrennie-0.0.0.tar.gz"; do
  ssh-keygen -q -Y sign -f "$WORK/key" -n wrennie-release "$file" 2>/dev/null
done
ask "signed with the key this copy carries, a look" 200 "$API?action=check" "${AUTH[@]}" "${XHR[@]}"
is "is answered" 'd["can"] is True and d["asked"] is True'
cmp -s "$APP/scripts/wrennie_signers" "$TRIAL/allowed_signers" && ok "and the key is passed on to the installer" || bad "and the key is passed on to the installer"
echo "touch $TRIAL/tampered" >> "$TRIAL/install.sh"
ask "changed after it was signed, a look" 200 "$API?action=check" "${AUTH[@]}" "${XHR[@]}"
is "is refused" 'd["can"] is False and d["asked"] is False and d["code"] == "signature"'
move "done" 0
[[ $STATE_NOW == failed ]] && ok "and so is a move" || bad "and so is a move" "$STATE_NOW: $(said)"
[[ ! -e $TRIAL/tampered && ! -e $TRIAL/called ]] && ok "the changed installer was never run" || bad "the changed installer was never run"
# (Back as it was, for whatever asks next.)
install -m 0755 "$REPO/tests/wrennie_stand_in_installer.sh" "$TRIAL/install.sh"
rm -f "$TRIAL"/*.sig "$TRIAL/allowed_signers" "$APP/scripts/wrennie_signers" "$TRIAL/ends" "$TRIAL/called"
if [[ -f $WORK/signers.kept ]]; then
  install -m 0644 "$WORK/signers.kept" "$APP/scripts/wrennie_signers"
  chown birdnet: "$APP/scripts/wrennie_signers"
fi
echo 1 > "$TRIAL/pace"

echo "== What PHP said along the way =="
FATAL="$(grep -E 'PHP (Fatal|Parse) error' "$WORK/server.log" | head -n3 | cut -c1-300 | tr '\n' ' ' || true)"
[[ -z $FATAL ]] && ok "nothing fatal anywhere" || bad "nothing fatal anywhere" "$FATAL"
MINE="$(grep -E 'PHP (Warning|Notice|Deprecated)' "$WORK/server.log" | grep -i wrennie | head -n3 | cut -c1-300 | tr '\n' ' ' || true)"
[[ -z $MINE ]] && ok "no complaint about the page or what is behind it" || bad "no complaint about the page or what is behind it" "$MINE"
echo "(Complaints about the rest of the stand-in station, which has no recordings and no services: $(grep -Ec 'PHP (Warning|Notice|Deprecated)' "$WORK/server.log" || true))"
grep -E 'PHP (Warning|Notice|Deprecated)' "$WORK/server.log" | sed -E 's/^\[[^]]*\] //' | sort | uniq -c | sort -rn | head -n 12 | cut -c1-260 || true

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL == 0 ]]
