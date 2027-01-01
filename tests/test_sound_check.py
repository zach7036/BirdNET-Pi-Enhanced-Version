"""Station Doctor's look at the sound itself (scripts/sound_check.php): recordings are written as the
recorder leaves them, and the check is asked what it says of them."""

import json
import os
import shutil
import struct
import subprocess
import threading
import time
from itertools import cycle, islice
from pathlib import Path

import pytest


ROOT = Path(__file__).resolve().parents[1]
RATE = 48000
QUIET_NIGHT = (3, -4, 0, 5, -2, 1)  # the noise a microphone makes with nothing to hear
SILENCE = (0,)
MUTED = (0, 1, 0, -1)  # as flat as a line gets from some sound cards
OFF_CENTER = (100, 101)  # muted, and not at zero

STREAM = {'RTSP_STREAM': 'rtsp://camera.invalid/1'}
STREAMS = {'RTSP_STREAM': 'rtsp://camera.invalid/1,rtsp://camera.invalid/2, http://camera.invalid/3'}


@pytest.fixture
def station(tmp_path):
    php = os.environ.get('BIRDNET_TEST_PHP') or shutil.which('php')
    if not php:
        pytest.skip('no PHP here')
    folder = tmp_path / 'BirdSongs/StreamData'
    folder.mkdir(parents=True)

    class Station:
        path = folder

        @staticmethod
        def record(age, sound, seconds=15.0, stream=None, right=None, extra=b'', header=True):
            """A recording that began `age` seconds ago. `header=False`: its start doesn't say yet how
            long it is, as while it is still being recorded."""
            frames = int(seconds * RATE)
            both = zip(cycle(sound), cycle(right or sound))
            data = b''.join(struct.pack('<hh', *pair) for pair in islice(both, frames))
            size = len(data) if header else 0
            head = b'RIFF' + struct.pack('<I', 36 + len(extra) + size) + b'WAVEfmt ' + struct.pack(
                '<IHHIIHH', 16, 1, 2, RATE, RATE * 4, 4, 16) + extra + b'data' + struct.pack('<I', size)
            name = f'2026-12-31-birdnet-{f"RTSP_{stream}-" if stream else ""}12:{59 - age // 60:02d}:{59 - age % 60:02d}.wav'
            path = folder / name
            path.write_bytes(head + data)
            ended = time.time() - max(0, age - seconds)
            os.utime(path, (ended, ended))
            return path

        @staticmethod
        def check(config=None):
            ask = ('require $argv[1]; $d = json_decode(stream_get_contents(STDIN), true);'
                   'echo json_encode(sound_health_check($d[0], $d[1]));')
            done = subprocess.run([php, '-d', 'display_errors=stderr', '-d', 'error_reporting=-1', '-r', ask,
                                   str(ROOT / 'scripts/sound_check.php')],
                                  input=json.dumps([config or {}, str(tmp_path)]), capture_output=True, text=True, timeout=60)
            assert done.returncode == 0 and not done.stderr, done.stderr + done.stdout
            return json.loads(done.stdout)
    return Station


def says(check, status, message):
    assert (check['status'], check['message']) == (status, message)
    assert bool(check['action']) == (status != 'ok')


GOOD = ('ok', 'Sound is coming in.')
NONE = ('error', 'Recording is running, but no sound is coming in.')
SILENT = ('warn', 'Recording is running, but the microphone is giving only silence.')


def test_a_quiet_night_is_sound(station):
    station.record(5, QUIET_NIGHT, seconds=5, header=False)
    check = station.check()
    says(check, *GOOD)
    assert check['label'] == 'Microphone'


@pytest.mark.parametrize('sound', [SILENCE, MUTED, OFF_CENTER])
def test_a_flat_line_is_silence(station, sound):
    station.record(5, sound, seconds=5, header=False)
    says(station.check(), *SILENT)


def test_channels_are_looked_at_one_by_one(station):
    path = station.record(5, SILENCE, right=OFF_CENTER, seconds=5)
    says(station.check(), *SILENT)
    path.unlink()
    station.record(5, SILENCE, right=QUIET_NIGHT, seconds=5)  # a microphone on one side only
    says(station.check(), *GOOD)


def test_one_call_in_a_silent_recording_is_enough(station):
    # A camera that takes the noise out of its sound: silence, and then a bird for half a second.
    station.record(15, SILENCE * (RATE * 9) + (900, -900) * (RATE // 4) + SILENCE * (RATE * 6))
    says(station.check(), *GOOD)


def test_the_newest_recording_decides(station):
    station.record(20, QUIET_NIGHT)
    station.record(5, SILENCE, seconds=5)
    says(station.check(), *SILENT)
    station.record(2, QUIET_NIGHT, seconds=2)
    says(station.check(), *GOOD)


def test_one_that_has_only_just_begun_does_not_decide(station):
    station.record(16, QUIET_NIGHT)
    station.record(0, SILENCE, seconds=0.2, header=False)
    says(station.check(), *GOOD)


def test_no_new_recordings(station):
    says(station.check(), *NONE)
    station.record(300, QUIET_NIGHT)  # the last one from before it stopped
    says(station.check(), *NONE)


def test_a_recording_that_begins_while_it_looks(station):
    late = threading.Timer(0.5, station.record, (2, QUIET_NIGHT), {'seconds': 2})
    late.start()
    says(station.check(), *GOOD)
    late.join()


def test_nothing_is_said_of_what_cannot_be_read(station):
    (station.path / '2026-12-31-birdnet-12:59:59.wav').write_bytes(b'not a recording' * 9000)
    assert station.check() is None
    shutil.rmtree(station.path)
    assert station.check() is None


def test_recordings_kept_elsewhere(station, tmp_path):
    station.record(5, QUIET_NIGHT, seconds=5)
    (tmp_path / 'elsewhere').mkdir()
    station.path.rename(tmp_path / 'elsewhere/StreamData')
    assert station.check() is None
    says(station.check({'RECS_DIR': '$HOME/elsewhere'}), *GOOD)
    says(station.check({'RECS_DIR': str(tmp_path / 'elsewhere')}), *GOOD)


def test_a_stream(station):
    # ffmpeg writes a few words about itself before the sound.
    about = b'LIST' + struct.pack('<I', 26) + b'INFOISFT' + struct.pack('<I', 14) + b'Lavf59.27.100\0'
    path = station.record(5, QUIET_NIGHT, seconds=5, stream=1, extra=about)
    check = station.check(STREAM)
    says(check, *GOOD)
    assert check['label'] == 'Audio stream'
    path.unlink()
    station.record(5, SILENCE, seconds=5, stream=1, extra=about)
    says(station.check(STREAM), 'warn', 'The stream is giving only silence.')


def test_each_of_several_streams(station):
    for stream in (1, 2, 3):
        station.record(5, QUIET_NIGHT, seconds=5, stream=stream)
    check = station.check(STREAMS)
    says(check, *GOOD)
    assert check['label'] == 'Audio streams'
    station.record(5, SILENCE, seconds=5, stream=2)
    says(station.check(STREAMS), 'warn', 'Stream 2 is giving only silence.')
    station.record(5, SILENCE, seconds=5, stream=3)
    says(station.check(STREAMS), 'warn', 'Streams 2 and 3 are giving only silence.')
    next(station.path.glob('*RTSP_1*')).unlink()
    says(station.check(STREAMS), 'error', 'No sound is coming in from stream 1. Streams 2 and 3 are giving only silence.')


def test_it_only_looks(station):
    station.record(16, QUIET_NIGHT)
    station.record(1, SILENCE, seconds=1)

    def all_of_it():
        return {p.name: (p.read_bytes(), p.stat().st_mtime_ns) for p in station.path.iterdir()}
    before = all_of_it()
    station.check()
    assert all_of_it() == before
