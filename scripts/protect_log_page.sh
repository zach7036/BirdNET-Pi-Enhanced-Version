#!/usr/bin/env bash
# Puts the Log page behind the station's password, where it has one, by changing one line of Caddy's
# settings file. Used where that file is written (install_services.sh, update_caddyfile.sh) and by the
# updater, which leaves the rest of the file as it is: some owners added lines of their own to it.
#   protect_log_page.sh [Caddyfile]
#
# The log comes over a WebSocket, and Safari doesn't sign in to one with a password. So the page, once
# signed in to, gives the browser a key (a cookie) that opens the rest of it.

caddyfile=${1:-/etc/caddy/Caddyfile}
open_line='^[[:space:]]*reverse_proxy[[:space:]]+/log[*][[:space:]]+localhost:8080[[:space:]]*$'

[ -f "$caddyfile" ] || exit 0
grep -q 'birdnet_log=' "$caddyfile" && exit 0
grep -qE "$open_line" "$caddyfile" || exit 0

# The password's hash, as it stands with the pages that ask for it already. None: no password.
hash=$(awk '/basic_?auth/ {inside = 1} inside && $1 == "birdnet" && NF == 2 {print $2; exit} /}/ {inside = 0}' "$caddyfile")
[ -n "$hash" ] || exit 0

key=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')
[ "${#key}" == 32 ] || exit 1

new=$(mktemp) || exit 1
trap 'rm -f "$new"' EXIT
hash=$hash key=$key awk -v open_line="$open_line" '
  $0 ~ open_line && !done {
    print "\t@log_signed_out {"
    print "\t\tpath /log*"
    print "\t\tnot header Cookie *birdnet_log=" ENVIRON["key"] "*"
    print "\t}"
    print "\troute /log* {"
    print "\t\tbasicauth @log_signed_out {"
    print "\t\t\tbirdnet " ENVIRON["hash"]
    print "\t\t}"
    print "\t\theader Set-Cookie \"birdnet_log=" ENVIRON["key"] "; Path=/log; HttpOnly; SameSite=Strict\""
    print "\t\treverse_proxy localhost:8080"
    print "\t}"
    done = 1
    next
  }
  {print}' "$caddyfile" > "$new"

# Never a file that Caddy can't read: the whole station would be gone from the browser
if ! caddy validate --adapter caddyfile --config "$new" &>/dev/null; then
  echo "The Log page could not be put behind the password: Caddy didn't accept the change. Nothing was changed."
  exit 1
fi
cat "$new" > "$caddyfile"
echo "The Log page now asks for the password."
