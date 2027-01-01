#!/usr/bin/env bash
# The Log page behind the password, asked of a real Caddy with the settings file that the station's own
# scripts write. Changes nothing on this computer.
#
#   bash tests/log_page.sh [caddy]
set -uo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
BASE=http://127.0.0.1:8099
PASS=0 FAIL=0
mkdir -p "$WORK/bin" "$WORK/home" "$WORK/web"
CADDY="$(command -v "${1:-caddy}")" || { echo "no caddy here" >&2; exit 2; }
ln -s "$CADDY" "$WORK/bin/caddy"
export PATH="$WORK/bin:$PATH" HOME="$WORK/home"
# shellcheck disable=SC2046
trap 'kill $(jobs -p) 2> /dev/null; rm -rf "$WORK"' EXIT

ask() {  # ask NAME STATUS PATH [curl's own options] : its headers are left in $WORK/last
  local name="$1" expected="$2" path="$3" got
  shift 3
  got="$(curl -s -o /dev/null -D "$WORK/last" -w '%{http_code}' -m 3 "$@" "$BASE$path")"
  if [[ $got == "$expected" ]]; then PASS=$((PASS + 1)); echo "ok   $name ($got)"
  else FAIL=$((FAIL + 1)); echo "FAIL $name: expected $expected, got $got"; fi
}
is() { if [[ $2 == "$3" ]]; then PASS=$((PASS + 1)); echo "ok   $1"; else FAIL=$((FAIL + 1)); echo "FAIL $1: $2 instead of $3"; fi; }

write() {  # write PASSWORD : the settings file, by update_caddyfile.sh, for this port and folder
  printf 'CADDY_PWD=%s\nBIRDNETPI_URL=\nEXTRACTED=%s\n' "$1" "$WORK/web" > "$WORK/birdnet.conf"
  sed -e "s#/etc/birdnet/#$WORK/#; s#/etc/caddy/#$WORK/#g; s#http:// #$BASE #; s#^sudo systemctl .*##; s#^sudo ##" \
    -e "s#protect_log_page.sh\"#protect_log_page.sh\" \"$WORK/Caddyfile\"#; s#\[ -d /etc/caddy \].*##" \
    "$REPO/scripts/update_caddyfile.sh" > "$WORK/update_caddyfile.sh"
  cp "$REPO/scripts/protect_log_page.sh" "$WORK/"
  bash "$WORK/update_caddyfile.sh" > "$WORK/written" 2>&1 || cat "$WORK/written"
  { echo '{'; echo 'admin off'; echo '}'; cat "$WORK/Caddyfile"; } > "$WORK/run"
}
start() {
  caddy run --adapter caddyfile --config "$WORK/run" > "$WORK/caddy.log" 2>&1 &
  RUNNING=$!
  for _ in $(seq 1 40); do curl -s -o /dev/null -m 1 "$BASE/log/" && return; sleep 0.25; done
  cat "$WORK/caddy.log"; exit 1
}

# In the place of the log's own program: a page, and a WebSocket that says hello
cat > "$WORK/log.py" <<'PY'
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
class Log(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.1'
    def do_GET(self):
        if self.headers.get('Upgrade', '').lower() == 'websocket':
            self.wfile.write(b'HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\nhello')
            self.close_connection = True
            return
        self.send_response(200)
        self.send_header('Content-Length', '3')
        self.end_headers()
        self.wfile.write(b'log')
    def log_message(self, *args): pass
ThreadingHTTPServer(('127.0.0.1', 8080), Log).serve_forever()
PY
python3 "$WORK/log.py" &
SOCKET=(--http1.1 -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==')

caddy version
write secret123
is "the file has it, once" "$(grep -c '@log_signed_out {' "$WORK/Caddyfile")" 2
start
ask "without the password" 401 /log/
is "no key is given" "$(grep -ci '^set-cookie:' "$WORK/last")" 0
ask "nor the live part of it" 401 /log/ws "${SOCKET[@]}"
ask "with a wrong password" 401 /log/ -u birdnet:wrong
is "no key is given either" "$(grep -ci '^set-cookie:' "$WORK/last")" 0
ask "with the password" 200 /log/ -u birdnet:secret123
KEY="$(grep -i '^set-cookie:' "$WORK/last" | grep -oE 'birdnet_log=[0-9a-f]{32}')"
is "it gives the key" "${#KEY}" 44
ask "the live part, as Safari asks: the key alone" 101 /log/ws "${SOCKET[@]}" -H "Cookie: other=1; $KEY"
ask "and as the others do" 101 /log/ws "${SOCKET[@]}" -u birdnet:secret123
ask "a made-up key" 401 /log/ws "${SOCKET[@]}" -H 'Cookie: birdnet_log=0123456789abcdef0123456789abcdef'
ask "an empty one" 401 /log/ -H 'Cookie: birdnet_log='
ask "the terminal asks as it did" 401 /terminal/
kill "$RUNNING"; wait "$RUNNING" 2> /dev/null

write ''
is "without a password the file has none of it" "$(grep -c 'birdnet_log' "$WORK/Caddyfile")" 0
start
ask "and the log opens, as it did" 200 /log/

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL == 0 ]]
