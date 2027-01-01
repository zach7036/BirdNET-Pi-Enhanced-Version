"""The weekly report's message: what is asked of the station's page, what is sent, and which days the
report covers. The page itself is asked in tests/station_pages.sh."""

import json
import os
import shutil
import subprocess
from datetime import date, timedelta
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parents[1]
SCRIPT = (ROOT / 'scripts/weekly_report.sh').read_text(encoding='utf-8')
REPORTS = (ROOT / 'scripts/reports.php').read_text(encoding='utf-8')
VIEWS = (ROOT / 'homepage/views.php').read_text(encoding='utf-8')

REPORT = """BirdNET-Pi Periodic Report - Week 51 Report
Range: 2026-12-13 to 2026-12-19

Total Detections: 412
Unique Species: 2

Top 10 Species:
- Cooper's Hawk: 400
- Grünfink #1 & <co>: 12
"""


@pytest.fixture
def send(tmp_path):
    """Runs the script with a stand-in for the station's page (curl) and for Apprise."""
    bash = shutil.which('bash')
    if not bash or 'system32' in bash.lower():  # Windows' own "bash" only opens its Linux
        pytest.skip('no bash here')
    apprise = tmp_path / 'BirdNET-Pi/birdnet/bin/apprise'
    curl = tmp_path / 'bin/curl'
    keep = '#!/usr/bin/env bash\nprintf \'%s\\0\' "$@" > "$HOME/{0}"\n'
    for path, text in ((apprise, keep.format('sent')),
                       (curl, keep.format('asked') + 'cat "$HOME/page"\nexit "$PAGE_FAILS"\n')):
        path.parent.mkdir(parents=True)
        path.write_text(text, encoding='utf-8', newline='\n')
        path.chmod(0o755)
    conf = tmp_path / 'birdnet.conf'
    script = tmp_path / 'weekly_report.sh'
    assert SCRIPT.count('source /etc/birdnet/birdnet.conf') == 1
    script.write_text(SCRIPT.replace('/etc/birdnet/birdnet.conf', conf.as_posix()), encoding='utf-8', newline='\n')

    def run(page=REPORT, wanted='1', fails=0):
        conf.write_text(f'APPRISE_WEEKLY_REPORT={wanted}\n', encoding='utf-8', newline='\n')
        (tmp_path / 'page').write_text(page, encoding='utf-8', newline='\n')
        env = {**os.environ, 'HOME': tmp_path.as_posix(), 'PAGE_FAILS': str(fails),
               'PATH': str(curl.parent) + os.pathsep + os.environ['PATH']}
        done = subprocess.run([bash, script.as_posix()], env=env, capture_output=True, text=True, timeout=60)
        assert not done.stderr, done.stderr

        def words(name):
            kept = tmp_path / name
            return kept.read_text(encoding='utf-8').split('\0')[:-1] if kept.exists() else None
        return words('asked'), words('sent')
    return run


def test_the_report_is_sent_as_the_page_wrote_it(send):
    asked, sent = send()
    title, body = REPORT.rstrip('\n').split('\n', 1)
    assert sent[sent.index('-t') + 1] == title
    assert sent[sent.index('-b') + 1] == body, 'every line, the "#" and the "<" included'
    assert '--input-format=text' in sent
    assert sent[-1].endswith('/BirdNET-Pi/apprise.txt')


def test_it_is_the_week_that_has_ended(send):
    before = date.today()
    asked, _ = send()
    days = {(day - timedelta(7)).isoformat() for day in (before, date.today())}
    assert asked[-1] in {f'http://localhost/views.php?view=Weekly%20Report&ascii=true&date={day}' for day in days}


def test_nothing_is_sent_when_it_is_off_or_there_is_no_report(send):
    assert send(wanted='0') == (None, None)
    for page, fails in (('', 0), ('<html>an error page</html>', 22), ('', 7)):
        asked, sent = send(page=page, fails=fails)
        assert asked and sent is None


def test_the_plain_report_leaves_before_the_page_begins():
    plain = VIEWS.index("isset($_GET['ascii'])")
    assert VIEWS.index('set_timezone();') < plain < VIEWS.index('<!DOCTYPE html>')
    # The names it answers to are the report page's own, and none of them asks for a password.
    for name in ('Weekly Report', 'Report', 'Reports'):
        assert f"$_GET['view'] == \"{name}\"" in VIEWS
    assert "in_array($_GET['view'], ['Weekly Report', 'Report', 'Reports'], true)" in VIEWS


def test_a_week_is_seven_days_when_the_clocks_change():
    php = os.environ.get('BIRDNET_TEST_PHP') or shutil.which('php')
    if not php:
        pytest.skip('no PHP here')
    # The report's own lines, from the date it is asked for to the days it looks up.
    lines = REPORTS[REPORTS.index('// --- Parameter Handling ---'):REPORTS.index('$db = counting_db();')]
    monday = date(2026, 1, 5)
    weeks = [monday + timedelta(7 * n) for n in range(210)]
    ask = '''foreach (json_decode(stream_get_contents(STDIN), true) as [$zone, $day]) {
        date_default_timezone_set($zone); $_GET = ['date' => $day];
        %s
        $said[] = [$start_str, $end_str, $prior_start_str, $prior_end_str, $prev_date, $next_date];
    } echo json_encode($said);''' % lines
    zones = ('America/New_York', 'Europe/Berlin', 'Australia/Sydney', 'America/Santiago', 'UTC')
    asked = [(zone, day.isoformat()) for zone in zones for day in weeks]
    done = subprocess.run([php, '-r', ask], input=json.dumps(asked), capture_output=True, text=True, timeout=60)
    assert done.returncode == 0, done.stderr + done.stdout
    for (zone, day), said in zip(asked, json.loads(done.stdout)):
        sunday = date.fromisoformat(day) - timedelta(1)
        right = [sunday + timedelta(n) for n in (0, 6, -7, -1, -7, 7)]
        assert said == [each.isoformat() for each in right], (zone, day)
