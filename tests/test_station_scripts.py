"""The station's own scripts, run with stand-ins for what they would change: a restore, the installer's
first question, the Log page's password, and what the log leaves out."""

import io
import os
import re
import shutil
import subprocess
import tarfile
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parents[1]


def read(name):
    return (ROOT / name).read_text(encoding='utf-8')


def posix(path):
    """A path as bash and tar take it, also on Windows (where tar reads "C:" as another computer)."""
    text = Path(path).as_posix()
    return f'/{text[0].lower()}{text[2:]}' if text[1:2] == ':' else text


@pytest.fixture
def bash(tmp_path):
    """bash(script, *arguments, stdin=b'', **environment), with the commands in tmp_path/bin first."""
    found = shutil.which('bash')
    if not found or 'system32' in found.lower():  # Windows' own "bash" only opens its Linux
        pytest.skip('no bash here')
    bin_folder = tmp_path / 'bin'
    bin_folder.mkdir()

    def run(script, *arguments, stdin=b'', **environment):
        env = {**os.environ, **environment, 'PATH': str(bin_folder) + os.pathsep + os.environ['PATH']}
        return subprocess.run([found, posix(script), *arguments], env=env, input=stdin, timeout=60,
                              stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return run


def command(folder, name, text):
    path = folder / name
    path.write_text('#!/usr/bin/env bash\n' + text + '\n', encoding='utf-8', newline='\n')
    path.chmod(0o755)


# -- restoring a backup --------------------------------------------------------------------------------

NEEDED = {'BirdNET-Pi/birdnet.conf': 'BIRDNET_USER=ana\n', 'BirdNET-Pi/scripts/birds.db': 'detections',
          'BirdNET-Pi/BirdDB.txt': 'list', 'BirdSongs/Extracted/Charts/chart.png': 'chart',
          'BirdSongs/Extracted/By_Date/2026-12-01/Robin/1.mp3': 'one',
          'BirdSongs/Extracted/By_Date/2026-12-01/Robin/2.mp3': 'two'}


@pytest.fixture
def station(tmp_path, bash):
    home = tmp_path / 'home/ana'
    for name, text in NEEDED.items():
        path = home / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text if name.endswith('birdnet.conf') else 'mine: ' + text, encoding='utf-8', newline='\n')
    scripts = home / 'BirdNET-Pi/scripts'
    for name in ('stop_core_services.sh', 'restart_services.sh', 'install_language_label.sh'):
        command(scripts, name, f'echo {name} >> {posix(tmp_path)}/ran')
    text = read('scripts/backup_data.sh')
    assert text.count('source /etc/birdnet/birdnet.conf') == 2
    text = text.replace('/etc/birdnet/birdnet.conf', posix(home / 'BirdNET-Pi/birdnet.conf'))
    # The two lines that fix up the settings are about /home/<user>/ itself, which this isn't
    text = text.replace('/home/$', posix(tmp_path) + '/home/$')
    script = tmp_path / 'backup_data.sh'
    script.write_text(text, encoding='utf-8', newline='\n')

    class Station:
        def now(self):
            return {str(p.relative_to(home).as_posix()): p.read_text(encoding='utf-8')
                    for p in home.rglob('*') if p.is_file() and p.parent != scripts or p.name == 'birds.db'}

        def restore(self, backup):
            done = bash(script, '-a', 'restore', '-f', '-', stdin=backup)
            return done.returncode, done.stdout.decode('utf-8', 'replace')

        def ran(self):
            path = tmp_path / 'ran'
            return path.read_text(encoding='utf-8').split() if path.exists() else []
    station = Station()
    station.home, station.tmp = home, tmp_path
    return station


def backup(leave_out=()):
    """As backup_data.sh makes one: each of the needed things at its top."""
    made = io.BytesIO()
    with tarfile.open(fileobj=made, mode='w', format=tarfile.GNU_FORMAT) as tar:
        for name, text in NEEDED.items():
            short = re.sub(r'^BirdNET-Pi/(scripts/)?|^BirdSongs/Extracted/', '', name)
            if short.split('/')[0] in leave_out:
                continue
            for folder in [p for p in reversed(Path(short).parents) if str(p) != '.']:
                if folder.as_posix() not in tar.getnames():
                    info = tarfile.TarInfo(folder.as_posix())
                    info.type, info.mode = tarfile.DIRTYPE, 0o755
                    tar.addfile(info)
            data = (text if short == 'birdnet.conf' else 'backed up: ' + text).encode() * (400 if short.endswith('.mp3') else 1)
            info = tarfile.TarInfo(short)
            info.size, info.mode = len(data), 0o644
            tar.addfile(info, io.BytesIO(data))
        ends = [(m.name, m.offset) for m in tar.getmembers()]
    return made.getvalue(), dict(ends)


def test_a_whole_backup_is_restored(station):
    (station.home / 'BirdSongs/Extracted/By_Date/2026-12-30').mkdir()
    (station.home / 'BirdSongs/Extracted/By_Date/2026-12-30/newer.mp3').write_text('newer')
    code, said = station.restore(backup()[0])
    assert code == 0 and 'Restore done' in said, said
    now = station.now()
    assert set(now) == set(NEEDED), 'exactly what was backed up, and nothing left lying about'
    assert all(text.startswith('backed up: ') for name, text in now.items() if not name.endswith('.conf'))
    assert station.ran().count('stop_core_services.sh') == 1 and station.ran()[-1] == 'restart_services.sh'


@pytest.mark.parametrize('how', ['inside a file', 'between two files', 'a file missing', 'nothing but the first', 'not a backup', 'empty'])
def test_a_backup_that_is_not_whole_changes_nothing(station, how):
    whole, ends = backup()
    last = ends['By_Date/2026-12-01/Robin/2.mp3']
    cut = {'inside a file': whole[:last + 700], 'between two files': whole[:last],
           'a file missing': backup(leave_out=['birds.db'])[0], 'nothing but the first': whole[:ends['birds.db']],
           'not a backup': b'<html>Please sign in</html>' * 100, 'empty': b''}[how]
    before = station.now()
    code, said = station.restore(cut)
    assert station.now() == before, said
    assert code != 0 and 'Nothing was restored' in said and 'Restore done' not in said, said
    assert station.ran() == [], 'it went on listening all the while'


def test_a_restore_that_fails_halfway_is_undone(station, tmp_path):
    before = station.now()
    # The fourth thing can't be put in its place
    command(tmp_path / 'bin', 'mv', '[[ $1 == */tmp/Charts ]] && exit 1\nPATH=${PATH#*:}\nexec mv "$@"')
    code, said = station.restore(backup()[0])
    assert station.now() == before, said
    assert code != 0 and "Could not put 'Charts'" in said and 'Nothing was restored' in said, said
    assert station.ran()[-1] == 'restart_services.sh', 'and it listens again'


def test_what_a_power_cut_left_is_kept(station):
    songs = station.home / 'BirdSongs/Extracted'
    (songs / 'By_Date').rename(songs / 'By_Date.before-restore')
    # (a restore that then fails for another reason must not have lost them)
    code, said = station.restore(backup()[0])
    assert code == 0, said
    assert not list(songs.glob('*.before-restore'))


# -- the installer's first question --------------------------------------------------------------------

@pytest.mark.parametrize('pi', [True, False])
def test_the_installer_says_what_to_do_about_a_sudo_password(bash, tmp_path, pi):
    for name, text in {'uname': 'echo aarch64', 'python3': 'echo 313',
                       'sudo': '[[ $1 == -K ]] && exit 0\necho "sudo: a password is required" >&2\nexit 1',
                       'git': f'echo git >> {posix(tmp_path)}/ran', 'id': 'echo ana',
                       'which': 'exit 0' if pi else 'exit 1'}.items():
        command(tmp_path / 'bin', name, text)
    done = bash(ROOT / 'newinstaller.sh' if b'\r\n' not in (ROOT / 'newinstaller.sh').read_bytes() else unix(tmp_path, 'newinstaller.sh'))
    said = done.stdout.decode()
    assert done.returncode == 1 and not (tmp_path / 'ran').exists(), said
    assert 'Nothing was installed yet' in said and 'start this installer again' in said, said
    assert ('sudo raspi-config nonint do_sudo_pass 1' in said) is pi, said


def unix(folder, name):
    """The script as a station has it (a copy of the repository on Windows has other line ends)."""
    path = folder / Path(name).name
    path.write_text(read(name), encoding='utf-8', newline='\n')
    return path


# -- the Log page --------------------------------------------------------------------------------------

HASH = '$2a$14$abcdefghijklmnopqrstuv0123456789ABCDEFGHIJKLMNOPQRSTU'


def caddyfile(password):
    """What update_caddyfile.sh writes, with a password or without."""
    text = read('scripts/update_caddyfile.sh')
    files = re.findall(r'cat << EOF > /etc/caddy/Caddyfile\n(.*?)\nEOF\n', text, re.S)
    assert len(files) == 2
    return files[0 if password else 1].replace('${HASHWORD}', HASH).replace('${BIRDNETPI_URL}', '').replace('${EXTRACTED}', '/srv') + '\n'


@pytest.mark.parametrize('formatted', [False, True])
def test_the_log_page_gets_the_password(bash, tmp_path, formatted):
    command(tmp_path / 'bin', 'caddy', 'exit 0')
    script = unix(tmp_path, 'scripts/protect_log_page.sh')
    path = tmp_path / 'Caddyfile'
    before = caddyfile(True) + '# a line its owner added\n'
    if formatted:  # as "caddy fmt" leaves it
        before = re.sub('^( +)', lambda m: '\t' * (len(m[1]) // 2), before, flags=re.M)
    path.write_text(before, encoding='utf-8', newline='\n')
    assert bash(script, posix(path)).returncode == 0
    after = path.read_text(encoding='utf-8')
    key = re.search(r'not header Cookie \*birdnet_log=([0-9a-f]{32})\*', after)[1]
    block = after[after.index('@log_signed_out {'):after.index('reverse_proxy /stats*')]
    assert block.count('{') == block.count('}'), block
    assert f'birdnet {HASH}\n' in block and 'path /log*\n' in block
    # In a route, one after the other: the key is only given once the password was right
    assert block.index('basicauth @log_signed_out {') < block.index(f'birdnet_log={key}; Path=/log; HttpOnly') < block.index('reverse_proxy localhost:8080')
    assert not re.search(r'^\s*reverse_proxy /log', after, re.M), 'no way around it'
    rest = after.replace(after[after.index('\t@log_signed_out {'):re.search(r'^\s*reverse_proxy /stats', after, re.M).start()], '')
    assert rest == re.sub(r'^\s*reverse_proxy /log.*\n', '', before, flags=re.M), 'nothing else changed'
    # Done once
    bash(script, posix(path))
    assert path.read_text(encoding='utf-8') == after


def test_a_station_without_a_password_or_with_its_own_log_line_is_left_alone(bash, tmp_path):
    command(tmp_path / 'bin', 'caddy', 'exit 0')
    script = unix(tmp_path, 'scripts/protect_log_page.sh')
    path = tmp_path / 'Caddyfile'
    for text in (caddyfile(False), caddyfile(True).replace('localhost:8080', 'localhost:9999')):
        path.write_text(text, encoding='utf-8', newline='\n')
        assert bash(script, posix(path)).returncode == 0
        assert path.read_text(encoding='utf-8') == text
    assert bash(script, posix(tmp_path / 'none')).returncode == 0


def test_a_file_caddy_cannot_read_is_never_put_in_place(bash, tmp_path):
    command(tmp_path / 'bin', 'caddy', 'exit 1')
    path = tmp_path / 'Caddyfile'
    path.write_text(caddyfile(True), encoding='utf-8', newline='\n')
    done = bash(unix(tmp_path, 'scripts/protect_log_page.sh'), posix(path))
    assert done.returncode == 1 and b'Nothing was changed' in done.stdout
    assert path.read_text(encoding='utf-8') == caddyfile(True)


def test_the_log_leaves_out_what_only_the_owner_may_know(bash, tmp_path):
    lines = {
        'Dec 31 06:00:01 birdnet_recording[7]: rtsp://admin:s3cr@t@10.0.0.9:554/live?user=x&password=y: Connection refused':
            '06:00:01---rtsp://10.0.0.9:554/... Connection refused',
        "Dec 31 06:00:02 bash[7]: + loop_ffmpeg '-timeout 10000000' rtsps://u:p@cam.lan/s1,rtsp://u2:p2@cam2.lan/s2 1":
            "06:00:02---+ loop_ffmpeg '-timeout 10000000' rtsps://cam.lan/... 1",
        'Dec 31 06:00:03 python3[8]: [ERROR] Cannot POST soundscape: Max retries exceeded with url: /api/v1/stations/AbC123xyz/soundscapes?timestamp=1':
            '06:00:03---[ERROR] Cannot POST soundscape: Max retries exceeded with url: /api/v1/stations/.../soundscapes?timestamp=1',
        'Dec 31 06:00:04 python3[8]: icecast://source:birdnetpi@localhost:8000/stream':
            '06:00:04---icecast://localhost:8000/stream',
        'Dec 31 06:00:05 python3[8]: [INFO] 06:00:01-(Turdus migratorius_American Robin, 0.91)':
            '06:00:05---[INFO] 06:00:01-(Turdus migratorius_American Robin, 0.91)',
    }
    command(tmp_path / 'bin', 'journalctl', f'cat {posix(tmp_path)}/journal')
    command(tmp_path / 'bin', 'date', 'echo "Dec 31 "')
    (tmp_path / 'journal').write_text('\n'.join(lines) + '\n', encoding='utf-8', newline='\n')
    folder = tmp_path / 'BirdNET-Pi/scripts'
    folder.mkdir(parents=True)
    unix(folder, 'scripts/hide_secrets.sed')
    said = bash(unix(tmp_path, 'scripts/birdnet_log.sh'), HOME=posix(tmp_path)).stdout.decode().splitlines()
    # (the short lines are the ones the page shows; the time keeps the space the log puts before it)
    assert [line.strip().replace(' ---', '---') for line in said] == list(lines.values())


def test_a_camera_password_at_the_end_of_its_address_is_left_out(bash, tmp_path):
    lines = {
        # As ffmpeg says it, and as the recorder's own commands are shown when its log is set to more detail
        '[in#0 @ 0x55] Error opening input: http://10.0.0.9/flv?port=1935&app=bcs&user=admin&password=s3cret: Server returned 401':
            '[in#0 @ 0x55] Error opening input: http://10.0.0.9/flv?... Server returned 401',
        "+ loop_ffmpeg '-rw_timeout 10000000' 'https://cam.lan:8443/live.flv?user=admin&password=s3cret' 1":
            "+ loop_ffmpeg '-rw_timeout 10000000' 'https://cam.lan:8443/live.flv?... 1",
        "+ '[' -n http://cam.lan/a,http://cam2.lan/b?token=s3cret ']'":
            "+ '[' -n http://cam.lan/a,http://cam2.lan/b?... ']'",
        # Both ways at once, with an @ or a / in the password, and with nothing between the name and the ?
        'http://admin:s3cret@cam.lan/x?password=s3cret failed': 'http://cam.lan/x?... failed',
        'http://cam.lan/x?password=s3c@s3cret failed': 'http://cam.lan/x?... failed',
        'http://cam.lan?user=admin&password=s3c@s3cret failed': 'http://... failed',
        'http://cam.lan?password=s3c/s3c@s3cret failed': 'http://cam.lan?... failed',
        'http://admin:s3c?s3cret@cam.lan/x failed': 'http://... failed',
        # The recorder's log at its most detailed: the request itself, with no address in front
        '[http @ 0x55] request: GET /flv?port=1935&user=admin&password=s3cret HTTP/1.1':
            '[http @ 0x55] request: GET /flv?... HTTP/1.1',
        'Authorization: Basic czNjcmV0OnMzY3JldA==': 'Authorization: (hidden)',
        # What helps to find a fault stays
        '{"uri":"/views.php","headers":{"Referer":["http://birdnetpi.local/views.php?view=Log"]},"status":502}':
            '{"uri":"/views.php","headers":{"Referer":["http://birdnetpi.local/views.php?..."]},"status":502}',
        'http://cam.lan/live.flv: Connection refused': 'http://cam.lan/live.flv: Connection refused',
        'Is the microphone plugged in? GET it checked at http://birdnetpi.local/':
            'Is the microphone plugged in? GET it checked at http://birdnetpi.local/',
    }
    unix(tmp_path, 'scripts/hide_secrets.sed')
    show = tmp_path / 'show.sh'
    show.write_text(f'sed -E -f {posix(tmp_path)}/hide_secrets.sed', encoding='utf-8', newline='\n')
    said = bash(show, stdin=('\n'.join(lines) + '\n').encode()).stdout.decode().splitlines()
    assert said == list(lines.values())
    assert 's3c' not in ''.join(said) and 'czNj' not in ''.join(said)


def test_the_report_for_support_has_no_hash_in_it(bash, tmp_path):
    unix(tmp_path, 'scripts/hide_secrets.sed')
    show = tmp_path / 'show.sh'
    show.write_text(f'sed -E -f {posix(tmp_path)}/hide_secrets.sed', encoding='utf-8', newline='\n')
    said = bash(show, stdin=f'''\t\tbirdnet {HASH}
\t\tbirdnet $argon2id$v=19$m=47104,t=1,p=1$c2FsdHNhbHQ$aGFzaGhhc2g
\t\tbirdnet JDJhJDE0JGFiY2RlZmdoaWprbG1ub3BxcnN0dXYwMTIzNDU2Nzg5QUJDREVGR0hJSktMTU5PUA==
\t\tnot header Cookie *birdnet_log=0123456789abcdef0123456789abcdef*
0 * * * * birdnet /home/birdnet/BirdNET-Pi/birdnet/bin/python3 /home/birdnet/BirdNET-Pi/scripts/utils/weather.py
'''.encode()).stdout.decode().splitlines()
    assert [line.split()[-1] for line in said[:3]] == ['(hidden)'] * 3, said
    assert said[3].strip() == 'not header Cookie *birdnet_log=...*'
    assert said[4].endswith('weather.py') and 'birdnet /home/birdnet/' in said[4]
    report = read('scripts/print_diagnostic_info.sh')
    assert report.index('hide_secrets.sed') < report.index('service $service status')


# -- recording from a camera ----------------------------------------------------------------------------

def test_the_recorder_asks_the_camera_for_the_address_that_was_saved(bash, tmp_path):
    cameras = ["rtsp://admin:it's@192.0.2.9:554/live?channel=1&subtype=0",
               'http://192.0.2.8/flv?port=1935&app=bcs&user=admin&password=x&copy=1']
    (tmp_path / 'conf').write_text(f'''RECS_DIR={posix(tmp_path)}/BirdSongs
REC_CARD=default
CHANNELS=1
RECORDING_LENGTH=15
RTSP_STREAM="{','.join(cameras)}"
RTSP_STREAM_TO_LIVESTREAM="1"
''', encoding='utf-8', newline='\n')
    # Stands in for the program that connects: it notes the address and ends the loop that started it
    command(tmp_path / 'bin', 'ffmpeg', f'''[[ $1 == -version ]] && {{ echo "ffmpeg version 7.1"; exit; }}
while [[ $1 != -i ]]; do shift; done
echo "$2" >> {posix(tmp_path)}/asked
[[ -n $STAY ]] || kill $PPID''')
    for name, stay, wanted in (('birdnet_recording.sh', '', cameras), ('livestream.sh', '1', cameras[1:])):
        (tmp_path / 'asked').unlink(missing_ok=True)
        script = tmp_path / name
        script.write_text(read(f'scripts/{name}').replace('/etc/birdnet/birdnet.conf', f'{posix(tmp_path)}/conf'),
                          encoding='utf-8', newline='\n')
        bash(script, STAY=stay)
        assert sorted((tmp_path / 'asked').read_text().splitlines()) == sorted(wanted), name


# -- the end of an update ------------------------------------------------------------------------------

def test_the_part_of_php_comes_last_and_on_its_own(bash, tmp_path):
    text = read('scripts/update_birdnet_snippets.sh')
    start = text.index('# New installs of Enhanced up to v2.8.4')
    assert 'restart_services.sh\n\n# New installs' in text[start - 60:start + 20], 'after everything else'
    assert 'mbstring' not in text[:start], 'and nowhere before'
    last = tmp_path / 'last.sh'
    last.write_text(text[start:], encoding='utf-8', newline='\n')
    command(tmp_path / 'bin', 'systemd-run', f'printf "%s\\n" "$@" > {posix(tmp_path)}/ran')
    command(tmp_path / 'bin', 'apt-get', f'echo "apt in the update itself" >> {posix(tmp_path)}/wrong')
    for state, wanted in (('installed', False), ('', True), ('half-configured', True)):
        command(tmp_path / 'bin', 'dpkg-query', f'[[ -n "{state}" ]] || exit 1\necho -n "{state}"')
        (tmp_path / 'ran').unlink(missing_ok=True)
        assert bash(last).returncode == 0
        assert (tmp_path / 'ran').exists() is wanted, state
    assert 'install php-mbstring' in (tmp_path / 'ran').read_text() and not (tmp_path / 'wrong').exists()
