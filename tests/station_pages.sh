#!/usr/bin/env bash
# What v2.9.0 changes on the pages, asked of the stand-in station that tests/wrennie_station.sh has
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
