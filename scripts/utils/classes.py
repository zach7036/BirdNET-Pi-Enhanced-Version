import datetime
import os
import re

from tzlocal import get_localzone


def birdnet_week(day):
    """The week BirdNET's location model counts in: four to a month, 48 to a year (not the calendar's
    52). Anything that asks the model which birds to expect has to ask for one of these. The same as
    birdnet_week() in scripts/common.php."""
    return (day.month - 1) * 4 + min(3, (day.day - 1) // 7) + 1


def safe_name(common_name):
    """A bird's name as its folder and files are called. In many languages some names hold a "/"
    ("Indigokardinal/Ecuadorkardinal"), which would name a folder inside a folder. The same as
    species_dir_name() in scripts/common.php."""
    return common_name.replace("'", "").replace("/", "_").replace(" ", "_")


class Detection:
    def __init__(self, file_date, start_time, stop_time, scientific_name, common_name, confidence, cutoff=None):
        self.start = float(start_time)
        self.stop = float(stop_time)
        self.datetime = file_date + datetime.timedelta(seconds=self.start)
        self.date = self.datetime.strftime("%Y-%m-%d")
        self.time = self.datetime.strftime("%H:%M:%S")
        self.iso8601 = self.datetime.astimezone(get_localzone()).isoformat()
        self.week = self.datetime.isocalendar()[1]  # the calendar's, as the database has always kept it
        self.cutoff = cutoff  # the score this bird needed; None: the station's
        self.confidence = round(float(confidence), 4)
        self.confidence_pct = round(self.confidence * 100)
        self.species = scientific_name
        self.scientific_name = scientific_name
        self.common_name = common_name
        self.common_name_safe = safe_name(self.common_name)
        self.file_name_extr = None

    def __str__(self):
        return f'Detection({self.species}, {self.common_name}, {self.confidence}, {self.iso8601})'


class ParseFileName:
    def __init__(self, file_name):
        self.file_name = file_name
        name = os.path.splitext(os.path.basename(file_name))[0]
        date_created = re.search('^[0-9]+-[0-9]+-[0-9]+', name).group()
        time_created = re.search('[0-9]+:[0-9]+:[0-9]+$', name).group()
        self.file_date = datetime.datetime.strptime(f'{date_created}T{time_created}', "%Y-%m-%dT%H:%M:%S")
        self.root = name

        ident_match = re.search("RTSP_[0-9]+-", file_name)
        self.RTSP_id = ident_match.group() if ident_match is not None else ""
        # When a voice was heard in it: (start, stop) in seconds. Filled in by the analysis.
        self.voices = []

    @property
    def iso8601(self):
        current_iso8601 = self.file_date.astimezone(get_localzone()).isoformat()
        return current_iso8601

    @property
    def week(self):
        """The week to ask BirdNET's location model about."""
        return birdnet_week(self.file_date)
