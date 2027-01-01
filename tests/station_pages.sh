#!/usr/bin/env bash
# What v2.9.0 and v2.9.1 change on the pages, asked of the stand-in station that tests/wrennie_station.sh has
# started ("up"). For a throwaway computer only, like that one.
#
#   sudo bash tests/station_pages.sh
set -uo pipefail

WORK=/tmp/wrennie-station
BASE="http://127.0.0.1:8123"
CONF=/etc/birdnet/birdnet.conf
RAN=$WORK/ran
[[ $EUID -eq 0 && -f $WORK/auth && -f $CONF ]] || { echo "start the stand-in station first: tests/wrennie_station.sh up" >&2; exit 2; }
AUTH=(-u "$(cat "$WORK/auth")")
JAR=(-b "$WORK/jar" -c "$WORK/jar")
XHR=(-H 'X-Requested-With: XMLHttpRequest' -H 'Content-Type: application/json')
PASS=0 FAIL=0

ok() { PASS=$((PASS + 1)); echo "ok   $1"; }
bad() { FAIL=$((FAIL + 1)); echo "FAIL $1"; [[ -z ${2:-} ]] || echo "       $2"; }
said() { head -c 400 "$WORK/last" | tr '\n' ' '; }
ask() {  # ask NAME STATUS PATH [curl's own options] : what came back is left in $WORK/last
  local name="$1" expected="$2" path="$3" got
  shift 3
  got="$(curl -s -o "$WORK/last" -w '%{http_code}' -m 60 "$@" "$BASE$path")"
  if [[ $got == "$expected" ]]; then ok "$name ($got)"; else bad "$name" "expected $expected, got $got: $(said)"; fi
}
has() { if grep -qF -- "$2" "$WORK/last"; then ok "$1"; else bad "$1" "missing: $2 in $(said)"; fi; }
hasnt() { if grep -qF -- "$2" "$WORK/last"; then bad "$1" "there, and shouldn't be: $2"; else ok "$1"; fi; }
is() {  # is NAME PYTHON : true of the JSON that came back, read as d
  if python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
sys.exit(0 if eval(sys.argv[2]) else 1)' "$WORK/last" "$2" 2>/dev/null; then ok "$1"; else bad "$1" "$(said)"; fi
}
of() {  # of PYTHON : from the JSON that came back
  python3 -c 'import json, sys
d = json.load(open(sys.argv[1], encoding="utf-8"))
print(eval(sys.argv[2]))' "$WORK/last" "$1"
}
quote() { python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1"; }

echo "== Every page still opens =="
for view in Now Overview Timeline Species Recordings "Species Stats" "Daily Charts" "Todays Detections" Review Doctor Year "Weekly Report" \
            "Insights&subview=dashboard" "Insights&subview=behavior" "Insights&subview=migration" "Insights&subview=environmental" \
            "Insights&subview=health" "Insights&subview=forecasting" "Insights&subview=report" "Bird&sci_name=Cardinalis%20cardinalis"; do
  ask "$view" 200 "/?view=${view// /%20}" "${AUTH[@]}"
  if grep -qE 'Fatal error|Parse error|Uncaught ' "$WORK/last"; then bad "$view: nothing went wrong in it" "$(grep -E 'Fatal error|Parse error|Uncaught ' "$WORK/last" | head -n2 | cut -c1-300)"; fi
done

echo "== The weekly report, as its message asks for it =="
ask "without signing in" 200 "/views.php?view=Weekly%20Report&ascii=true&date=$(date -d '7 days ago' +%Y-%m-%d)"
if head -n1 "$WORK/last" | grep -qE '^BirdNET-Pi Periodic Report - Week [0-9]+ Report$'; then ok "it begins with its title"; else bad "it begins with its title" "$(said)"; fi
if [[ $(sed -n 2p "$WORK/last") == "Range: $(date -d "$(($(date +%w) + 7)) days ago" +%Y-%m-%d) to $(date -d "$(($(date +%w) + 1)) days ago" +%Y-%m-%d)" ]]; then
  ok "it is the week that has ended"; else bad "it is the week that has ended" "$(said)"; fi
has "it lists the birds" "Top 10 Species:"
hasnt "nothing of the page is around it" "<"
ask "the page itself" 200 "/views.php?view=Weekly%20Report"
has "is still a page" "<!DOCTYPE html>"

echo "== Station Doctor listens =="
# A recorder that only runs, and the recordings as it would leave them: noise, silence, or none.
STREAM=/home/birdnet/BirdSongs/StreamData
sound() {  # sound NOISE : a recording that is being written, 5 seconds long so far
  rm -f "$STREAM"/*.wav
  python3 -c 'import random, sys, wave
with wave.open(sys.argv[1], "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
    w.writeframes(b"".join(random.randint(-n, n).to_bytes(2, "little", signed=True) for n in [int(sys.argv[2])] * 480000))' \
    "$STREAM/$(date +%F-birdnet-%H:%M:%S).wav" "$1"
}
HEARD="[c for c in d['checks'] if c['id'] == 'sound']"
[[ -d $STREAM ]] || sudo -u birdnet mkdir -p "$STREAM"
ask "while nothing records" 200 "/api/v1/station/doctor"
is "it says nothing of the microphone" "$HEARD == []"
systemd-run --quiet --unit=birdnet_recording sleep 600
sound 20
ask "with a microphone that hears" 200 "/api/v1/station/doctor"
is "sound is coming in" "[c['status'] for c in $HEARD] == ['ok']"
sound 0
ask "with one that came loose" 200 "/api/v1/station/doctor"
is "it's only silence" "[c['status'] for c in $HEARD] == ['warn'] and 'only silence' in ${HEARD}[0]['message']"
rm -f "$STREAM"/*.wav
ask "with no recordings at all" 200 "/api/v1/station/doctor"
is "no sound is coming in" "[c['status'] for c in $HEARD] == ['error']"
systemctl stop birdnet_recording.service
ask "the RAM drive" 200 "/?view=Services" "${AUTH[@]}"
has "says what it does" "helps the card last longer"

echo "== A bird marked wrong counts nowhere =="
ask "the birds" 200 "/api/v1/species/list?limit=100"
SCI="$(of 'min(d["items"], key=lambda s: s["detections"])["scientific_name"]')"
WAS="$(of 'min(s["detections"] for s in d["items"])')"
KINDS="$(of 'd["total"]')"
echo "     (the rarest here: $SCI, $WAS detections)"
DB=/home/birdnet/BirdNET-Pi/scripts/birds.db
php -r '$db = new SQLite3($argv[1]); $s = $db->prepare("SELECT File_Name FROM detections WHERE Sci_Name = :s"); $s->bindValue(":s", $argv[2]); $r = $s->execute();
  while ($x = $r->fetchArray(SQLITE3_NUM)) echo $x[0], "\n";' "$DB" "$SCI" > "$WORK/files"
while read -r file; do
  curl -s -o "$WORK/last" -m 20 "${AUTH[@]}" "${XHR[@]}" -X POST -d "{\"file_name\": \"$file\", \"status\": \"false_positive\"}" "$BASE/api/v1/reviews"
done < "$WORK/files"
is "its detections are marked" 'd.get("status") == "ok" or "review" in str(d)'
ask "the birds, again" 200 "/api/v1/species/list?limit=100"
is "it isn't among them" "d['total'] == $KINDS - 1 and '$SCI' not in [s['scientific_name'] for s in d['items']]"
ask "its own page's numbers" 200 "/api/v1/species/detail?sci_name=$(quote "$SCI")"
is "say none, and the page still opens" 'd["total_detections"] == 0 and d["first_seen"] is None and sum(d["hourly_pattern"]) == 0 and len(d["common_name"]) > 2'
ask "its recordings" 200 "/?view=Recordings&species=$(quote "$SCI")" "${AUTH[@]}"
while read -r file; do
  curl -s -o "$WORK/last" -m 20 "${AUTH[@]}" "${XHR[@]}" -X POST -d "{\"file_name\": \"$file\", \"status\": \"clear\"}" "$BASE/api/v1/reviews"
done < "$WORK/files"
ask "the answers taken back" 200 "/api/v1/species/list?limit=100"
is "it counts again" "d['total'] == $KINDS"

echo "== A bird's own score =="
ask "it is set" 200 "/api/v1/species/prefs" "${AUTH[@]}" "${XHR[@]}" -X POST -d "{\"sci_name\": \"$SCI\", \"custom_threshold\": 0.85}"
is "and answered" 'float(d["prefs"]["custom_threshold"]) == 0.85'
ask "the bird's page knows it" 200 "/api/v1/species/detail?sci_name=$(quote "$SCI")"
is "beside the station's" 'float(d["prefs"]["custom_threshold"]) == 0.85 and 0 < d["station_score"] <= 1'
ask "it is given back" 200 "/api/v1/species/prefs" "${AUTH[@]}" "${XHR[@]}" -X POST -d "{\"sci_name\": \"$SCI\", \"custom_threshold\": null}"
is "for good" 'd["prefs"]["custom_threshold"] is None'
ask "a score of 7 isn't one" 400 "/api/v1/species/prefs" "${AUTH[@]}" "${XHR[@]}" -X POST -d "{\"sci_name\": \"$SCI\", \"custom_threshold\": 7}"

echo "== Only the station's own buttons do things =="
printf '#!/bin/sh\necho ran >> %s\necho "it ran"\n' "$RAN" > /usr/local/bin/stop_core_services.sh
chmod 0755 /usr/local/bin/stop_core_services.sh
: > "$RAN"; chown caddy: "$RAN"
rm -f "$WORK/jar"
ask "without signing in, nothing" 401 "/views.php" -X POST -d "submit=stop_core_services.sh"
ask "a link gets a question" 200 "/views.php?submit=stop_core_services.sh" "${AUTH[@]}" "${JAR[@]}"
has "which says nothing was done" "nothing has been done yet"
[[ ! -s $RAN ]] && ok "and nothing was" || bad "and nothing was"
KEY="$(grep -oE 'name="key" value="[0-9a-f]{32}"' "$WORK/last" | head -n1 | grep -oE '[0-9a-f]{32}')"
[[ -n $KEY ]] && ok "its button carries the session's key" || bad "its button carries the session's key"
ask "another site's form gets the question too" 200 "/views.php" "${AUTH[@]}" "${JAR[@]}" -H 'Origin: https://elsewhere.example' -d "submit=stop_core_services.sh&key=0123456789abcdef0123456789abcdef"
[[ ! -s $RAN ]] && ok "and does nothing" || bad "and does nothing"
ask "the station's own button" 200 "/views.php" "${AUTH[@]}" "${JAR[@]}" -d "submit=stop_core_services.sh&key=$KEY"
has "does it, and shows what it said" "it ran"
[[ $(wc -l < "$RAN") == 1 ]] && ok "once" || bad "once" "$(cat "$RAN")"
ask "a command that isn't one of its own" 200 "/views.php" "${AUTH[@]}" "${JAR[@]}" --data-urlencode "submit=touch $RAN.no" -d "key=$KEY"
[[ ! -e $RAN.no ]] && ok "never runs" || bad "never runs"
for view in "System Controls" Services Doctor; do
  ask "$view" 200 "/?view=${view// /%20}" "${AUTH[@]}" "${JAR[@]}"
  has "$view: its buttons carry the key" "name=\"key\" value=\"$KEY\""
  if grep -qE 'href="[^"]*[?&]submit=' "$WORK/last"; then bad "$view: none of them is a link"; else ok "$view: none of them is a link"; fi
done
rm -f /usr/local/bin/stop_core_services.sh

echo "== Settings change only from their own pages =="
cp -p "$CONF" "$WORK/conf.kept"
cat >> "$CONF" <<'MORE'
AUTOMATIC_UPDATE=1
CONFIDENCE=0.7
BIRDWEATHER_ID=
MODEL=BirdNET_GLOBAL_6K_V2.4_Model_FP16
SF_THRESH=0.03
APPRISE_NOTIFICATION_TITLE="New"
MORE
chgrp caddy "$CONF"; chmod 0664 "$CONF"
STATION=/home/birdnet/BirdNET-Pi
for file in apprise.txt body.txt scripts/exclude_species_list.txt; do
  : > "$STATION/$file"; chown birdnet:caddy "$STATION/$file"; chmod 0664 "$STATION/$file"
done
printf '#!/bin/sh\necho restarted >> %s\n' "$RAN" > /usr/local/bin/restart_services.sh
chmod 0755 /usr/local/bin/restart_services.sh
kept() { grep -E "^$1=" "$CONF"; }
same() { if [[ $2 == "$3" ]]; then ok "$1"; else bad "$1" "$2 instead of $3"; fi; }
unchanged() { if cmp -s "$CONF" "$WORK/conf.before"; then ok "$1"; else bad "$1" "$(diff "$WORK/conf.before" "$CONF" | head -n 4)"; fi; }
basic() {  # basic NAME LATITUDE SITE BIRDWEATHER STATUS [curl's own options] : the Settings form, sent
  local name="$1" latitude="$2" site="$3" code="$4"
  shift 4
  sleep 1  # (the pages read the file again when its time has changed, to the second)
  ask "$name" 200 "/?view=Settings" "${AUTH[@]}" "${JAR[@]}" --data-urlencode "latitude=$latitude" -d "longitude=-75.5" \
    --data-urlencode "site_name=$site" --data-urlencode "birdweather_id=$code" -d "apprise_input=" --data-urlencode 'apprise_notification_title=New: $comname' \
    -d "apprise_notification_body=x&minimum_time_limit=0&image_provider=&flickr_api_key=&flickr_filter_email=&language=en&info_site=ALLABOUTBIRDS" \
    -d "color_scheme=light&model=BirdNET_GLOBAL_6K_V2.4_Model_FP16&sf_thresh=0.05&only_notify_species_names=&only_notify_species_names_2=&submit=settings" "$@"
}
: > "$RAN"
for view in Settings Advanced Included Excluded Whitelisted; do
  ask "$view" 200 "/?view=$view" "${AUTH[@]}" "${JAR[@]}"
  has "$view: its form carries the key" "name=\"key\" value=\"$KEY\""
  hasnt "$view: and says nothing of saving" "Nothing was saved"
done
ask "Settings" 200 "/?view=Settings" "${AUTH[@]}"
has "names the easier way to a phone" "has the easier phone setup"
cp "$CONF" "$WORK/conf.before"
ask "a link to Settings" 200 "/?view=Settings&latitude=1&longitude=2&site_name=x&sf_thresh=0.9&submit=settings" "${AUTH[@]}" "${JAR[@]}"
has "says that nothing was saved" "Nothing was saved"
ask "a link to Advanced" 200 "/?view=Advanced&submit=advanced&confidence=0.1&caddy_pwd=mine" "${AUTH[@]}" "${JAR[@]}"
has "does too" "Nothing was saved"
ask "a link to a list" 200 "/?view=Excluded&species%5B%5D=Corvus%20corax_Common%20Raven&add=add" "${AUTH[@]}" "${JAR[@]}"
has "and that" "Nothing was saved"
basic "another site's form" 1 x x -H 'Origin: https://elsewhere.example' -d "key=0123456789abcdef0123456789abcdef"
has "says so as well" "Nothing was saved"
unchanged "and none of them changed a setting"
[[ ! -s $STATION/scripts/exclude_species_list.txt ]] && ok "nor a list" || bad "nor a list"
[[ ! -s $RAN ]] && ok "and nothing was restarted" || bad "and nothing was restarted"

basic "the page's own form" 41.25 "Ana's yard & more" abc123 -d "key=$KEY"
has "is saved" "Settings successfully updated"
same "the latitude" "$(kept LATITUDE)" "LATITUDE=41.25"
same "the station's code" "$(kept BIRDWEATHER_ID)" "BIRDWEATHER_ID=abc123"
same "the alert's title" "$(kept APPRISE_NOTIFICATION_TITLE)" 'APPRISE_NOTIFICATION_TITLE="New: $comname"'
same "one it didn't send" "$(kept AUTOMATIC_UPDATE) $(kept CONFIDENCE)" "AUTOMATIC_UPDATE=1 CONFIDENCE=0.7"
grep -q restarted "$RAN" && ok "and the station started again with them" || bad "and the station started again with them"
basic "a form with commands in it" "40; touch $RAN.no" "\$(touch $RAN.no)\`touch $RAN.no\`\"; touch $RAN.no; \"" "x; touch $RAN.no" -d "key=$KEY"
same "is no latitude" "$(kept LATITUDE)" "LATITUDE=41.25"
bash -c '. "$1"' - "$CONF" > /dev/null 2>&1
[[ ! -e $RAN.no ]] && ok "and never runs" || bad "and never runs" "$(kept SITE_NAME) $(kept BIRDWEATHER_ID)"

sleep 1
ask "Freq shift on the Live page" 200 "/views.php?view=Advanced" "${AUTH[@]}" "${JAR[@]}" -d "submit=live&key=$KEY&activate_freqshift_in_livestream=true"
same "is kept" "$(kept ACTIVATE_FREQSHIFT_IN_LIVESTREAM)" 'ACTIVATE_FREQSHIFT_IN_LIVESTREAM="true"'
same "and automatic updates stay on" "$(kept AUTOMATIC_UPDATE)" "AUTOMATIC_UPDATE=1"
sleep 1
ask "and off again" 200 "/views.php?view=Advanced" "${AUTH[@]}" "${JAR[@]}" -d "submit=live&key=$KEY&activate_freqshift_in_livestream=false"
same "in the same line" "$(kept ACTIVATE_FREQSHIFT_IN_LIVESTREAM)" 'ACTIVATE_FREQSHIFT_IN_LIVESTREAM="false"'
ask "the camera to listen to" 200 "/views.php?view=Advanced" "${AUTH[@]}" "${JAR[@]}" -d "submit=live&key=$KEY&rtsp_stream_to_livestream=1"
same "is kept, and nothing else" "$(kept RTSP_STREAM_TO_LIVESTREAM) $(kept AUTOMATIC_UPDATE)" 'RTSP_STREAM_TO_LIVESTREAM="1" AUTOMATIC_UPDATE=1'
PASSWORD_LINE="$(kept CADDY_PWD)"
sleep 1
ask "the Advanced page's own form" 200 "/?view=Advanced" "${AUTH[@]}" "${JAR[@]}" -d "submit=advanced&key=$KEY&confidence=0.8" --data-urlencode "caddy_pwd=\$(touch $RAN.no)"
has "is saved" "Settings successfully updated"
same "with a box that isn't ticked" "$(kept CONFIDENCE) $(kept AUTOMATIC_UPDATE)" "CONFIDENCE=0.8 AUTOMATIC_UPDATE=0"
same "and no password but letters and digits" "$(kept CADDY_PWD)" "$PASSWORD_LINE"
camera() { sleep 1; ask "$1" 200 "/?view=Advanced" "${AUTH[@]}" "${JAR[@]}" -d "submit=advanced&key=$KEY" --data-urlencode "rtsp_stream=$2"; }
CAMERAS="rtsp://admin:it's@192.0.2.9:554/live?channel=1&subtype=0,http://192.0.2.8/flv?user=admin&password=x"
camera "a camera's address with & in it" "$CAMERAS"
same "is saved as it was typed" "$(kept RTSP_STREAM)" "RTSP_STREAM=\"$CAMERAS\""
same "and is what the recorder reads" "$(bash -c '. "$1" > /dev/null 2>&1; echo "$RTSP_STREAM"' - "$CONF")" "$CAMERAS"
has "and shown again" 'value="rtsp://admin:it&#039;s@192.0.2.9:554/live?channel=1&amp;subtype=0"'
has "the second one too" 'value="http://192.0.2.8/flv?user=admin&amp;password=x"'
sleep 1
sed -i 's/^RTSP_STREAM=.*/RTSP_STREAM="http:\/\/192.0.2.8\/flv?user=admin\&amp;password=x"/' "$CONF"
ask "one that v2.9.0 saved" 200 "/?view=Advanced" "${AUTH[@]}" "${JAR[@]}"
has "is shown as it was typed" 'value="http://192.0.2.8/flv?user=admin&amp;password=x"'
camera "saving the page" "http://192.0.2.8/flv?user=admin&password=x"
same "puts it right" "$(kept RTSP_STREAM)" 'RTSP_STREAM="http://192.0.2.8/flv?user=admin&password=x"'
camera "a password with a dollar sign" 'rtsp://admin:pa$word@192.0.2.9/live'
same "is saved as addresses write it" "$(kept RTSP_STREAM)" 'RTSP_STREAM="rtsp://admin:pa%24word@192.0.2.9/live"'
has "and shown as it was typed" 'value="rtsp://admin:pa$word@192.0.2.9/live"'
camera "a command in an address" "http://192.0.2.8/\$(touch $RAN.no)\`touch $RAN.no\`\"; touch $RAN.no; \""
bash -c '. "$1"' - "$CONF" > /dev/null 2>&1
[[ ! -e $RAN.no ]] && ok "never runs" || bad "never runs" "$(kept RTSP_STREAM)"
camera "no camera" ""
same "is the microphone again" "$(kept RTSP_STREAM)" 'RTSP_STREAM=""'

RAVEN='Corvus corax_Common Raven'
ask "a bird put on a list" 200 "/?view=Excluded" "${AUTH[@]}" "${JAR[@]}" -d "key=$KEY&add=add" --data-urlencode "species[]=$RAVEN"
grep -qxF "$RAVEN" "$STATION/scripts/exclude_species_list.txt" && ok "is on it" || bad "is on it"
ask "and taken off" 200 "/?view=Excluded" "${AUTH[@]}" "${JAR[@]}" -d "key=$KEY&del=del" --data-urlencode "species[]=$RAVEN"
grep -qF "$RAVEN" "$STATION/scripts/exclude_species_list.txt" && bad "is off it" || ok "is off it"
TOGGLE="/scripts/species_tools.php?toggle=exclude&action=add&species=$(quote "$RAVEN")"
ask "Species Management by a link" 403 "$TOGGLE" "${AUTH[@]}"
[[ ! -s $STATION/scripts/exclude_species_list.txt ]] && ok "does nothing" || bad "does nothing"
ask "and by its own button" 200 "$TOGGLE" "${AUTH[@]}" -H 'X-Requested-With: XMLHttpRequest'
grep -qxF "$RAVEN" "$STATION/scripts/exclude_species_list.txt" && ok "does it" || bad "does it"
: > "$STATION/scripts/exclude_species_list.txt"
ask "deleting a bird by a link" 403 "/scripts/species_tools.php?delete=$(quote 'Corvus corax')" "${AUTH[@]}"
ask "a backup from another site" 403 "/scripts/restore.php" "${AUTH[@]}" -F "file=@$CONF"
[[ ! -e /tmp/bird_pipe ]] && ok "is not begun" || bad "is not begun"
ask "a test message from another site" 403 "/scripts/config.php" "${AUTH[@]}" -d "sendtest=true"
ask "a photo hidden by a link" 403 "/overview.php?blacklistimage=1" "${AUTH[@]}"
ask "a weather sync by a link" 403 "/scripts/doctor.php?sync_weather=true" "${AUTH[@]}"
ask "and without signing in" 401 "/scripts/doctor.php?sync_weather=true"

echo "== The Log page =="
ask "without signing in" 401 "/?view=View%20Log"
ask "signed in" 200 "/?view=View%20Log" "${AUTH[@]}"
has "it shows the log" 'src="log"'
sed -i 's/^CADDY_PWD=.*/CADDY_PWD=/' "$CONF"
ask "on a station without a password" 200 "/?view=View%20Log"
rm -f /usr/local/bin/restart_services.sh "$STATION/apprise.txt" "$STATION/body.txt" "$STATION/scripts/exclude_species_list.txt"
cat "$WORK/conf.kept" > "$CONF"
chgrp root "$CONF"; chmod 0644 "$CONF"


echo "== The database tool and the file manager =="
ask "with a password set, the database tool opens" 200 "/scripts/adminer.php" "${AUTH[@]}"
hasnt "as it did" "Set a password first"
cp -p "$CONF" "$WORK/conf.kept"
for none in 'CADDY_PWD=' 'CADDY_PWD=""'; do
  sed -i "s/^CADDY_PWD=.*/$none/" "$CONF"
  for tool in adminer.php adminer-de.php adminer-fr.php filemanager/filemanager.php; do
    ask "$none: $tool stays shut" 403 "/scripts/$tool"
    has "and says what to do" "Set a password first"
  done
done
cat "$WORK/conf.kept" > "$CONF"
# (It sends a first visit on to its top folder.)
ask "set again, the file manager opens" 200 "/scripts/filemanager/filemanager.php" "${AUTH[@]}" "${JAR[@]}" -L
hasnt "as it did" "Set a password first"

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL == 0 ]]
