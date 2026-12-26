"""The "Move to Wrennie" page and what runs behind it, as far as it can be checked without a station:
nothing unsigned from the internet is ever run, only the station's owner may ask, and the page is
reached the way the other owner's pages are."""

import json
import re
import subprocess
import sys
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MOVER = (ROOT / "scripts" / "wrennie_move.sh").read_text(encoding="utf-8")
API = (ROOT / "scripts" / "wrennie_api.php").read_text(encoding="utf-8")
PAGE = (ROOT / "scripts" / "wrennie.php").read_text(encoding="utf-8")
SCRIPT = (ROOT / "homepage" / "static" / "wrennie.js").read_text(encoding="utf-8")
VIEWS = (ROOT / "homepage" / "views.php").read_text(encoding="utf-8")
COMMON = (ROOT / "scripts" / "common.php").read_text(encoding="utf-8")
HERE = (ROOT / "scripts" / "wrennie_here.php").read_text(encoding="utf-8")
RELEASES = (ROOT / "scripts" / "release_updates.php").read_text(encoding="utf-8")


def test_this_copy_carries_wrennies_key_and_only_its_public_half():
    signers = (ROOT / "scripts" / "wrennie_signers").read_text(encoding="utf-8")
    (line,) = [written for written in signers.splitlines() if written.strip()]
    who, namespaces, kind, key = line.split()
    # The name and the purpose the mover asks ssh-keygen for, and a key of the kind Wrennie signs with.
    assert (who, namespaces, kind) == ("wrennie-release", 'namespaces="wrennie-release"', "ssh-ed25519")
    assert key.startswith("AAAAC3NzaC1lZDI1NTE5") and "PRIVATE" not in signers
    assert '-I wrennie-release -n wrennie-release' in MOVER


def test_nothing_unsigned_from_the_internet_is_run():
    obtain = MOVER[MOVER.index("obtain() {") : MOVER.index("keep_log() {")]
    downloads = obtain[obtain.index("if [[ ! -f $SIGNERS ]]; then") :]
    # Without the key there is no download at all; with it, each file is checked before it is used.
    assert "fetch " not in obtain[: obtain.index("if [[ ! -f $SIGNERS ]]; then")]
    assert downloads.index("CODE=unsigned") < downloads.index("fetch 30")
    assert downloads.index('if ! signed "$INSTALLER"; then') < downloads.index("[[ $want == all ]] || return 0")
    assert downloads.count('if ! signed "$BUNDLE"; then') == 1
    # Only https, only GitHub's own addresses, and the installer is never piped from the network.
    assert "--proto '=https' --proto-redir '=https'" in MOVER and 'startswith("https://github.com/")' in MOVER
    assert not re.search(r"curl[^\n]*\|\s*(sudo\s+)?bash", MOVER)
    # A rehearsal's folder is named only by a file of root's own.
    assert '[[ -f $CONF && ! -L $CONF && "$(stat -c %u "$CONF")" == 0 ]]' in MOVER


def test_the_installer_is_the_one_judge():
    assert 'bash "$INSTALLER" --check' in MOVER and '--progress "$STATE/status.json"' in MOVER
    assert "--share-disk" in MOVER and "SHARE=1" in MOVER  # only when its owner checked the box
    for decides in ("MemTotal", "df -", "arecord", "systemctl stop", "systemctl mask"):
        assert decides not in MOVER, decides
    # The setup code is the page's to hand over: never in the log, never on a command line.
    assert 'WRENNIE_SETUP_CODE="$SETUP_CODE" bash' in MOVER and 'grep --line-buffered -v "setup code"' in MOVER


def test_only_the_owner_may_ask_and_only_from_the_stations_own_pages():
    guard = API.index("if (!is_authenticated()) wrennie_json(['error' => 'auth'], 403);")
    header = API.index("HTTP_X_REQUESTED_WITH")
    assert guard < header < API.index("exec(", header)
    assert API.count("exec(") == 3 and "shell_exec" not in API and "WWW-Authenticate" not in API
    assert "if (($action === 'start' || $action === 'switch') && $method === 'POST') {" in API
    assert re.search(r"if\(\$_GET\['view'\] == \"Wrennie\"\)\{\s*ensure_authenticated\(\);", VIEWS)
    assert "'Wrennie'" in COMMON[COMMON.index("function is_protected_view") : COMMON.index("function ensure_authenticated")]


def test_the_page_says_what_matters_before_the_button():
    for said in (
        "Still BirdNET, in its newer version.",
        "the BirdNET model V3.0",
        "Enhanced is stopped, never removed.",
        "If it hears nothing, Enhanced is started again as it was.",
        "Going back is in Wrennie&rsquo;s Settings, under Advanced.",
        "Nothing changes until you press the button.",
    ):
        assert said in PAGE, said
    assert "Only the sound goes: every detection stays in your history." in SCRIPT
    assert "disabled = !found || !found.can || (found.share && !shareOk.checked)" in SCRIPT
    # The steps shown are the installer's own, in its order.
    assert re.findall(r'data-step="(\w+)"', PAGE) == ["download", "install", "history", "model", "start", "takeover"]


def test_the_notice_can_be_put_away_and_is_never_on_the_page_itself():
    notice = VIEWS[VIEWS.index("/* Wrennie, the next version") : VIEWS.index("function update_species_list")]
    assert "SILENCE_UPDATE_INDICATOR" in notice and "['Wrennie', 'Kiosk']" in notice
    assert 'href="?view=Wrennie"' in notice and 'id="wrennieNoticeLater"' in notice
    assert "wrennie-notice-until" in notice and "putNoticeAway(30)" in SCRIPT


def test_where_wrennie_is_installed_already_the_way_back_is_offered():
    # Whether it is installed is read from the service file its installer wrote, root's own, and
    # nothing is run to find out (the notice asks on every page).
    assert "is_link($unit) || @fileowner($unit) !== 0" in HERE and "exec" not in HERE
    assert "/etc/systemd/system/wrennie.service" in HERE
    notice = VIEWS[VIEWS.index("/* Wrennie, the next version") : VIEWS.index("function update_species_list")]
    assert "$wrennie_here = wrennie_here();" in notice
    assert "<strong>Wrennie is on this Pi.</strong>" in notice and "Switch back to Wrennie</a>" in notice
    assert "wrennie-back-until" in notice and "notice.dataset.key" in SCRIPT  # put away apart from the invitation
    assert '($wrennie_here === null ? "Move to Wrennie" : "Switch back to Wrennie")' in VIEWS
    # The page says what switching does before the button, and offers Wrennie's own address too.
    for said in (
        "Wrennie is already on this Pi",
        "It is never removed.",
        "If it hears nothing, Enhanced is started again as it was.",
        "Nothing changes until you press the button.",
        "Open Wrennie without switching",
    ):
        assert said in PAGE, said
    # Wrennie's website, to see it before moving: in a tab of its own, so a move under way stays open.
    assert 'href="https://zach7036.github.io/wrennie/" target="_blank" rel="noopener"' in PAGE
    # The step that takes longest says so while it runs.
    assert "This can take several minutes with a long history." in PAGE
    assert "data-here-port=" in PAGE and "Number(page.dataset.herePort)" in SCRIPT
    # Its address is always plain http, and the Pi's own name where the page is open at another's.
    assert "data-host=" in PAGE and SCRIPT.count("wrennieOwn(") == 3
    assert "location.protocol + '//' + location.hostname + ':' + port" not in SCRIPT
    # Only where Wrennie is installed, and only its owner (the same guard as the move).
    switch = API[API.index("if ($action === 'switch') {") : API.index("// Its own unit")]
    assert "if (wrennie_here() === null) wrennie_json(['started' => false" in switch and "409" in switch
    # Behind the button: Wrennie's own program takes over, found where root's service file says it
    # is. Nothing is downloaded, and this script still stops and starts nothing itself.
    section = MOVER[MOVER.index("if [[ $1 == switch ]]; then") : MOVER.index("# -- move ---")]
    assert "obtain" not in section and "fetch " not in section and "INSTALLER" not in section
    assert '"$(stat -c %u "$UNITS/wrennie-switch.service")" == 0' in section and "! -L $UNITS/wrennie-switch.service" in section
    assert "[[ $THEIR_PYTHON != /*/current/venv/bin/python || ! -x $THEIR_PYTHON" in section
    assert '"$THEIR_PYTHON" -m wrennie.switch over --pick --data "$THEIR_DATA" --user "$THEIR_USER"' in section
    # A Wrennie that took over and then doesn't answer gives the station back.
    assert section.index("wrennie.switch over") < section.index("/api/v2/health") < section.index("wrennie.switch back")
    assert "flock -n 9" in section


def test_wrennies_own_newest_release_is_picked_out(tmp_path):
    # The mover asks for the list (never the one GitHub calls "latest") and picks the newest whole
    # release: the part that picks is run here, as the mover runs it.
    assert '"$RELEASES/releases?per_page=100"' in MOVER and "releases/latest" not in MOVER
    picker = MOVER.split("<<'PY'\n", 1)[1].split("\nPY\n", 1)[0]

    def release(tag, *names, **more):
        files = [{"name": n, "browser_download_url": f"https://github.com/o/r/releases/download/{tag}/{n}"} for n in names]
        return {"tag_name": tag, "draft": False, "prerelease": False, "assets": files, **more}

    def whole(version):
        bundle = f"wrennie-{version}.tar.gz"
        return ("install.sh", "install.sh.sig", bundle, bundle + ".sig")

    def picked(releases):
        listing = tmp_path / "release.json"
        listing.write_text(json.dumps(releases), encoding="utf-8")
        done = subprocess.run([sys.executable, "-c", picker, str(listing)], capture_output=True, text=True)
        return done.returncode, done.stdout.split()

    theirs = [release("v2.9.0", "notes.txt"), release("v2.8.4")]
    trial = release("v0.3.0", *whole("0.3.0"), prerelease=True)
    draft = release("v0.2.9", *whole("0.2.9"), draft=True)
    code, said = picked([theirs[0], trial, draft, release("v0.2.0", *whole("0.2.0")), release("v0.10.1", *whole("0.10.1")), theirs[1]])
    assert code == 0 and said[0] == "v0.10.1" and said[2] == "wrennie-0.10.1.tar.gz"
    assert said[1].endswith("/v0.10.1/install.sh") and said[3].endswith("/v0.10.1/wrennie-0.10.1.tar.gz")
    # Nothing of Wrennie's out yet, a newest release still missing its signatures, an answer that
    # isn't a list of releases: nothing is picked.
    assert picked([*theirs, trial, draft])[0] == 1
    assert picked([release("v0.2.0", *whole("0.2.0")), release("v0.2.1", "install.sh", "wrennie-0.2.1.tar.gz")])[0] == 1
    assert picked({"message": "Moved Permanently"})[0] == 1
    # A file offered from anywhere but GitHub is never taken.
    elsewhere = release("v0.2.2", *whole("0.2.2"))
    elsewhere["assets"][0]["browser_download_url"] = "https://example.test/install.sh"
    assert picked([elsewhere])[0] == 1


def test_the_move_looks_where_wrennie_is_published_and_enhanceds_own_check_stays_with_enhanced():
    assert 'RELEASES="https://api.github.com/repos/zach7036/Wrennie"' in MOVER
    assert "const BIRDNET_RELEASE_REPO = 'zach7036/BirdNET-Pi-Enhanced-Version';" in RELEASES
