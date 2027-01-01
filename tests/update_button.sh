#!/usr/bin/env bash
# An update that runs inside PHP, as the Update button's does, on a computer that lacks php-mbstring
# (new installs of Enhanced up to v2.8.4). Installing that part restarts PHP, and with it whatever PHP
# is running. For a throwaway computer only: it takes the part away and puts it back.
#
#   sudo WRENNIE_STATION=throwaway bash tests/update_button.sh
set -uo pipefail
[[ $EUID -eq 0 && (${GITHUB_ACTIONS:-} == true || ${WRENNIE_STATION:-} == throwaway) ]] || { echo "for a throwaway computer only" >&2; exit 2; }

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK=/srv/update-button  # (not /tmp: a service may have one of its own)
export DEBIAN_FRONTEND=noninteractive
rm -rf "$WORK"; mkdir -p "$WORK"; chmod 0755 "$WORK"
apt-get update -qq > /dev/null
apt-get install -y -qq php-fpm libfcgi-bin > /dev/null || exit 1
POOL="$(find /etc/php -path '*/fpm/pool.d/www.conf' | sort -V | tail -n 1)"
VERSION="$(cut -d/ -f4 <<< "$POOL")"
SOCKET="/run/php/php$VERSION-fpm.sock"
echo 'www-data ALL=(ALL) NOPASSWD: ALL' > /etc/sudoers.d/update-button
chmod 0440 /etc/sudoers.d/update-button
systemctl start "php$VERSION-fpm" || exit 1
echo "PHP $VERSION"

press() {  # press SCRIPT : the page runs it, as views.php runs an update; what the page said is printed
  printf '<?php echo shell_exec("sudo bash %s 2>&1");' "$1" > "$WORK/page.php"
  SCRIPT_FILENAME="$WORK/page.php" REQUEST_METHOD=GET timeout 300 cgi-fcgi -bind -connect "$SOCKET" 2>&1
}
take_away() {
  dpkg --configure -a > /dev/null 2>&1
  apt-get purge -y -qq php-mbstring 'php[0-9]*-mbstring' > /dev/null 2>&1
  ! dpkg -s php-mbstring > /dev/null 2>&1 || { echo "php-mbstring could not be taken away" >&2; exit 1; }
  systemctl restart "php$VERSION-fpm"
}

echo "== As v2.9.0 did it: in the middle of the update =="
take_away
cat > "$WORK/old.sh" <<END
echo "the update began"
apt-get -y install php-mbstring
echo "the update went on" | tee "$WORK/old"
END
press "$WORK/old.sh" | grep "the update" || echo "(the page said nothing)"
sleep 5
[[ -e $WORK/old ]] && echo "note: it was not stopped here" || echo "note: it was stopped halfway, as reported"

echo "== As it is done now: after it, on its own =="
take_away
{ echo 'echo "the update began"'
  sed -n '/^# New installs of Enhanced up to v2.8.4/,$p' "$REPO/scripts/update_birdnet_snippets.sh" | tr -d '\r' | sed 's/--on-active=60/--on-active=5/'
  echo "echo 'the update went on' | tee $WORK/new"; } > "$WORK/new.sh"
grep -q 'on-active=5 ' "$WORK/new.sh" || { echo "FAIL the end of the updater was not found"; exit 1; }
said="$(press "$WORK/new.sh")"
FAIL=0
[[ -e $WORK/new && $said == *"the update went on"* ]] && echo "ok   the update went on, and the page said so" || { FAIL=1; echo "FAIL the update went on, and the page said so: $said"; }
for _ in $(seq 1 90); do
  [[ $(dpkg-query -W -f='${db:Status-Status}' php-mbstring 2> /dev/null) == installed ]] && break
  sleep 2
done
[[ $(dpkg-query -W -f='${db:Status-Status}' php-mbstring 2> /dev/null) == installed ]] && echo "ok   and the missing part came after it" || { FAIL=1; echo "FAIL and the missing part came after it"; journalctl -u birdnet_php_mbstring --no-pager | tail -n 20; }
rm -f /etc/sudoers.d/update-button
exit $FAIL
