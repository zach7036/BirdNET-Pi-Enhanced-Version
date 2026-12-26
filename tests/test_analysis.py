import os
import unittest
from datetime import datetime
from unittest.mock import patch

from scripts.utils.analysis import run_analysis
from scripts.utils.classes import Detection, ParseFileName, birdnet_week
from tests.helpers import TESTDATA, Settings
from scripts.utils.analysis import filter_humans, voices_in


class TestRunAnalysis(unittest.TestCase):

    def setUp(self):
        source = os.path.join(TESTDATA, 'Pica pica_30s.wav')
        self.test_file = os.path.join(TESTDATA, '2024-02-24-birdnet-16:19:37.wav')
        if os.path.exists(self.test_file):
            os.unlink(self.test_file)
        os.symlink(source, self.test_file)

    def tearDown(self):
        if os.path.exists(self.test_file):
            os.unlink(self.test_file)

    @patch('scripts.utils.helpers._load_settings')
    @patch('scripts.utils.analysis.loadCustomSpeciesList')
    def test_run_analysis(self, mock_loadCustomSpeciesList, mock_load_settings):
        # Mock the settings and species list
        mock_load_settings.return_value = Settings.with_defaults()
        mock_loadCustomSpeciesList.return_value = []

        # Test file
        test_file = ParseFileName(self.test_file)

        # Expected results
        expected_results = [
            {"confidence": 0.912, 'sci_name': 'Pica pica'},
            {"confidence": 0.9316, 'sci_name': 'Pica pica'},
            {"confidence": 0.8857, 'sci_name': 'Pica pica'}
        ]

        # Run the analysis
        detections = run_analysis(test_file)

        # Assertions
        self.assertEqual(len(detections), len(expected_results))
        for det, expected in zip(detections, expected_results):
            self.assertAlmostEqual(det.confidence, expected['confidence'], delta=1e-4)
            self.assertEqual(det.scientific_name, expected['sci_name'])


class TestOwnScores(unittest.TestCase):
    """A bird's own score (set on its page) decides for that bird, the station's for the others."""

    def heard(self, raw, own_scores):
        file = ParseFileName('/tmp/2024-02-24-birdnet-16:19:37.wav')
        with patch('scripts.utils.helpers._load_settings', return_value=Settings.with_defaults()), \
             patch('scripts.utils.analysis.load_global_model'), \
             patch('scripts.utils.analysis.loadCustomSpeciesList', return_value=[]), \
             patch('scripts.utils.analysis.get_language', return_value={'Ardea herodias': 'Great Blue Heron', 'Pica pica': 'Eurasian Magpie'}), \
             patch('scripts.utils.analysis.readAudioData', return_value=[]), \
             patch('scripts.utils.analysis.analyzeAudioData', return_value=(raw, [])), \
             patch('scripts.utils.analysis.get_own_scores', return_value=own_scores):
            return file, [(d.common_name, d.confidence, d.cutoff) for d in run_analysis(file)]

    def test_higher_and_lower(self):
        raw = {'0.0;3.0': [('Ardea herodias', 0.82), ('Pica pica', 0.6)],
               '3.0;6.0': [('Ardea herodias', 0.9), ('Pica pica', 0.71)]}
        self.assertEqual(self.heard(raw, {})[1], [('Great Blue Heron', 0.82, 0.7), ('Great Blue Heron', 0.9, 0.7), ('Eurasian Magpie', 0.71, 0.7)])
        self.assertEqual(self.heard(raw, {'Ardea herodias': 0.85})[1], [('Great Blue Heron', 0.9, 0.85), ('Eurasian Magpie', 0.71, 0.7)])
        self.assertEqual(self.heard(raw, {'Ardea herodias': 0.95, 'Pica pica': 0.6})[1], [('Eurasian Magpie', 0.6, 0.6), ('Eurasian Magpie', 0.71, 0.6)])

    def test_the_recording_knows_when_a_voice_was_heard(self):
        file, detections = self.heard({'0.0;3.0': [('Pica pica', 0.9)], '3.0;6.0': [('Human_Human', 0.0)], '6.0;9.0': [('Pica pica', 0.1)]}, {})
        self.assertEqual((file.voices, len(detections)), ([(3.0, 6.0)], 1))


class TestVoices(unittest.TestCase):

    def test_none(self):
        self.assertEqual(voices_in({}), [])
        self.assertEqual(voices_in({'0.0;3.0': [('Bird_A', 0.9)], '3.0;6.0': [('Bird_B', 0.0)]}), [])

    def test_a_voice_at_the_end_lasts_to_the_end(self):
        human = [('Human_Human', 0.0)]
        self.assertEqual(voices_in({'0.0;3.0': human, '2.0;5.0': human, '4.0;7.0': [('Bird_A', 0.9)], '6.0;9.0': human}),
                         [(0.0, 3.0), (2.0, 5.0), (6.0, float('inf'))])


class TestNamesAndWeeks(unittest.TestCase):

    def test_the_model_is_asked_in_its_own_weeks(self):
        """Four to a month: the calendar's week runs further ahead the later in the year it is."""
        for day, week in (('2026-01-01', 1), ('2026-01-08', 2), ('2026-01-31', 4), ('2026-05-10', 18), ('2026-10-01', 37), ('2026-12-31', 48)):
            self.assertEqual(birdnet_week(datetime.strptime(day, '%Y-%m-%d')), week, day)
        self.assertEqual(ParseFileName('/tmp/2026-10-01-birdnet-06:00:00.wav').week, 37)

    def test_the_database_keeps_the_calendars_week(self):
        self.assertEqual(Detection(datetime(2026, 10, 1, 6), 0, 3, 'Pica pica', 'Eurasian Magpie', 0.9).week, 40)

    def test_a_name_with_a_slash_is_one_folder(self):
        d = Detection(datetime(2026, 10, 1, 6), 0, 3, 'Passerina cyanea', "Indigofink/Cooper's Fink", 0.9)
        self.assertEqual(d.common_name_safe, 'Indigofink_Coopers_Fink')


class TestFilterHumans(unittest.TestCase):

    @patch('scripts.utils.helpers._load_settings')
    def test_filter_humans_no_human(self, mock_load_settings):
        mock_load_settings.return_value = Settings.with_defaults()

        # Input detections without humans
        detections = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Bird_C', 0.7), ('Bird_D', 0.6)]
        ]

        # Expected output
        expected = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Bird_C', 0.7), ('Bird_D', 0.6)]
        ]

        # Run filter_humans
        result = filter_humans(detections)

        # Assertions
        self.assertEqual(result, expected)

    @patch('scripts.utils.helpers._load_settings')
    def test_filter_empty(self, mock_load_settings):
        mock_load_settings.return_value = Settings.with_defaults()

        # Input detections without humans
        detections = []

        # Expected output
        expected = []

        # Run filter_humans
        result = filter_humans(detections)

        # Assertions
        self.assertEqual(result, expected)

    @patch('scripts.utils.helpers._load_settings')
    def test_filter_humans_with_human(self, mock_load_settings):
        mock_load_settings.return_value = Settings.with_defaults()

        # Input detections with humans
        detections = [
            [('Human_Human', 0.95), ('Bird_A', 0.8)],
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Bird_C', 0.9), ('Bird_D', 0.8)],
            [('Bird_B', 0.7), ('Human vocal_Human vocal', 0.9)]
        ]

        # Expected output
        expected = [
            [('Human_Human', 0.0)],
            [('Human_Human', 0.0)],
            [('Human_Human', 0.0)],
            [('Human_Human', 0.0)]
        ]

        # Run filter_humans
        result = filter_humans(detections)

        # Assertions
        self.assertEqual(result, expected)

    @patch('scripts.utils.helpers._load_settings')
    def test_filter_humans_with_human_neighbour(self, mock_load_settings):
        mock_load_settings.return_value = Settings.with_defaults()

        # Input detections with human neighbours
        detections = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Bird_D', 0.9), ('Bird_E', 0.8)],
            [('Human_Human', 0.95), ('Bird_C', 0.7)],
            [('Bird_F', 0.6), ('Bird_G', 0.5)]
        ]

        # Expected output
        expected = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Human_Human', 0.0)],
            [('Human_Human', 0.0)],
            [('Human_Human', 0.0)]
        ]

        # Run filter_humans
        result = filter_humans(detections)

        # Assertions
        self.assertEqual(result, expected)

    @patch('scripts.utils.helpers._load_settings')
    def test_filter_humans_with_deep_human(self, mock_load_settings):
        mock_load_settings.return_value = Settings.with_defaults()

        # Input detections with human neighbours
        detections = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Bird_D', 0.9), ('Bird_E', 0.8)],
            [('Bird_C', 0.7)] * 10 + [('Human_Human', 0.95)],
            [('Bird_F', 0.6), ('Bird_G', 0.5)]
        ]

        # Expected output
        expected = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Bird_D', 0.9), ('Bird_E', 0.8)],
            [('Bird_C', 0.7)] * 10,
            [('Bird_F', 0.6), ('Bird_G', 0.5)]
        ]

        # Run filter_humans
        result = filter_humans(detections)

        # Assertions
        self.assertEqual(result, expected)

    @patch('scripts.utils.helpers._load_settings')
    def test_filter_humans_with_human_deep(self, mock_load_settings):
        settings = Settings.with_defaults()
        settings['PRIVACY_THRESHOLD'] = 1
        mock_load_settings.return_value = settings

        # Input detections with human neighbours
        detections = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Bird_D', 0.9), ('Bird_E', 0.8)],
            [('Bird_C', 0.7)] * 10 + [('Human_Human', 0.95)],
            [('Bird_F', 0.6), ('Bird_G', 0.5)]
        ]

        # Expected output
        expected = [
            [('Bird_A', 0.9), ('Bird_B', 0.8)],
            [('Human_Human', 0.0)],
            [('Human_Human', 0.0)],
            [('Human_Human', 0.0)]
        ]

        # Run filter_humans
        result = filter_humans(detections)

        # Assertions
        self.assertEqual(result, expected)


if __name__ == '__main__':
    unittest.main()
