import io
import math
import sqlite3
import tempfile
import unittest
from datetime import datetime
from pathlib import Path
from unittest.mock import patch

import numpy as np
import soundfile

from scripts.utils import db, reporting
from scripts.utils.classes import Detection
from tests.helpers import Settings


def heard(name, cutoff=None):
    detection = Detection(datetime(2026, 10, 1, 6), 0, 3, *name, 0.9, cutoff)
    detection.file_name_extr = f'/tmp/{detection.common_name_safe}.mp3'
    return detection


HERON, MAGPIE = ('Ardea herodias', 'Great Blue Heron'), ('Pica pica', 'Eurasian Magpie')


class TestVoicesNeverLeave(unittest.TestCase):

    def test_only_those_moments_are_silent(self):
        sound = np.ones((1500, 2))
        out = reporting.silence_voices(sound, 100, [(3.0, 6.0), (12.0, math.inf)])
        self.assertEqual([out[i, 1] for i in (0, 299, 300, 599, 600, 1199, 1200, 1499)], [1, 1, 0, 0, 1, 1, 0, 0])
        self.assertTrue(sound.all(), 'the recording itself is left as it is')
        self.assertIs(reporting.silence_voices(sound, 100, []), sound)

    def test_birdweather_gets_the_silenced_recording(self):
        class File:
            file_name, iso8601, voices = 'x.wav', '2026-10-01T06:00:00', [(0.0, 1.0)]

        sent = {}

        def post(url, data=None, **_):
            sent.setdefault('sound', data)
            raise RuntimeError('nothing is sent anywhere')

        with patch('scripts.utils.helpers._load_settings', return_value=Settings(BIRDWEATHER_ID='test')), \
             patch('scripts.utils.reporting.soundfile.read', return_value=(np.ones(4800) * 0.9, 1600)), \
             patch.object(reporting.requests, 'post', post):
            try:
                reporting.bird_weather(File, [heard(MAGPIE)])
            except RuntimeError:
                pass
        data, rate = soundfile.read(io.BytesIO(sent['sound']))
        self.assertEqual(rate, 1600)
        self.assertEqual((abs(data[:1600]).max(), abs(data[1600:]).min() > 0.8), (0, True))


class TestWhatTheLogSays(unittest.TestCase):
    """The log can be read by others: the station's BirdWeather code and its heartbeat address stay out of it."""

    def said(self, settings, does):
        def fails(url, **_):
            raise reporting.requests.ConnectionError(f'Max retries exceeded with url: {url} (no such host)')

        with patch('scripts.utils.helpers._load_settings', return_value=Settings(settings)), \
             patch('scripts.utils.reporting.soundfile.read', return_value=(np.zeros(100), 100)), \
             patch.object(reporting.requests, 'post', fails), patch.object(reporting.requests, 'get', fails), \
             self.assertLogs(reporting.log, 'ERROR') as kept:
            does()
        return ' '.join(kept.output)

    def test_no_birdweather_code(self):
        class File:
            file_name, iso8601, voices = 'x.wav', '2026-10-01T06:00:00', []

        text = self.said({'BIRDWEATHER_ID': 'AbC123'}, lambda: reporting.bird_weather(File, [heard(MAGPIE)]))
        self.assertNotIn('AbC123', text)
        self.assertIn('no such host', text, 'why it failed is still there')

    def test_no_heartbeat_address(self):
        text = self.said({'HEARTBEAT_URL': 'https://hc.example/ping/5f1c'}, reporting.heartbeat)
        self.assertNotIn('5f1c', text)
        self.assertIn('ConnectionError', text)


class TestTheScoreInForce(unittest.TestCase):

    @patch('scripts.utils.helpers._load_settings')
    def test_a_birds_own_or_the_stations(self, settings):
        settings.return_value = Settings.with_defaults()
        self.assertEqual([reporting.cutoff_of(heard(HERON, 0.85)), reporting.cutoff_of(heard(HERON))], [0.85, 0.7])

    @patch('scripts.utils.reporting.sendAppriseNotifications')
    @patch('scripts.utils.helpers._load_settings')
    def test_an_alert_is_told_how_often_the_bird_is_in_this_recording(self, settings, send):
        settings.return_value = Settings.with_defaults()
        reporting.apprise(None, [heard(HERON), heard(MAGPIE), heard(HERON)])
        self.assertEqual([(call[0][0], call[0][-1]) for call in send.call_args_list], [('Ardea herodias', 2), ('Pica pica', 1)])


class TestOwnScoresFromTheDatabase(unittest.TestCase):

    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.file = str(Path(self.folder.name) / 'birds.db')
        self.addCleanup(self.folder.cleanup)
        patcher = patch.object(db, 'DB_PATH', self.file)
        patcher.start()
        self.addCleanup(patcher.stop)
        db._OWN_SCORES = {}

    def run_sql(self, sql):
        con = sqlite3.connect(self.file)
        con.executescript(sql)
        con.close()

    def test_what_is_set_and_what_is_not(self):
        self.assertEqual(db.get_own_scores(), {}, 'no database yet')
        self.run_sql('CREATE TABLE detections (x)')
        self.assertEqual(db.get_own_scores(), {}, 'nobody has set one')
        self.run_sql("""CREATE TABLE species_prefs (sci_name TEXT PRIMARY KEY, custom_threshold REAL);
            INSERT INTO species_prefs VALUES ('Ardea herodias', 0.85), ('Pica pica', NULL), ('Strix varia', 0), ('Bubo bubo', 7)""")
        self.assertEqual(db.get_own_scores(), {'Ardea herodias': 0.85})
        self.run_sql("UPDATE species_prefs SET custom_threshold = NULL")
        self.assertEqual(db.get_own_scores(), {})

    def test_a_busy_database_keeps_the_last_answer(self):
        self.run_sql("CREATE TABLE species_prefs (sci_name TEXT, custom_threshold REAL); INSERT INTO species_prefs VALUES ('Ardea herodias', 0.85)")
        db.get_own_scores()
        with patch.object(db.sqlite3, 'connect', side_effect=sqlite3.OperationalError('database is locked')):
            self.assertEqual(db.get_own_scores(), {'Ardea herodias': 0.85})


if __name__ == '__main__':
    unittest.main()
