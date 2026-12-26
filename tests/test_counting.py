"""The SQL that leaves birds marked wrong out of the counts (common.php) and answers the Weather tab
(weather_data.php), read out of the PHP and tried on a database made here."""
import re
import sqlite3
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def sql_of(file, function):
    body = (ROOT / file).read_text(encoding='utf-8').split('function ' + function + '(')[1]
    return re.search(r'\$sql = "(.*?)";\n', body, re.S).group(1)


def station(reviews=()):
    con = sqlite3.connect(':memory:')
    con.executescript("""
        CREATE TABLE detections (Date DATE, Time TIME, Sci_Name TEXT, Com_Name TEXT, Confidence FLOAT, File_Name TEXT);
        CREATE TABLE detection_reviews (id INTEGER PRIMARY KEY, file_name TEXT UNIQUE, status TEXT);
        CREATE TABLE weather (Date DATE, Hour INT, Temp FLOAT, ConditionCode INT, WindSpeed FLOAT, WindDirection FLOAT);
        INSERT INTO weather VALUES ('2026-10-01', 6, 40, 0, 3, 90), ('2026-10-01', 7, 60, 61, 12, 200);""")
    con.executemany("INSERT INTO detections VALUES ('2026-10-01', ?, ?, ?, 0.9, ?)", [
        ('06:01:00', 'Pica pica', 'Magpie', 'a'), ('06:02:00', 'Pica pica', 'Magpie', 'b'), ('07:00:00', 'Pica pica', 'Magpie', 'c'),
        ('07:01:00', 'Ardea herodias', 'Heron', 'd'), ('09:00:00', 'Strix varia', 'Owl', 'e')])
    con.executemany('INSERT INTO detection_reviews (file_name, status) VALUES (?, ?)', reviews)
    con.commit()
    return con


class TestCounting(unittest.TestCase):

    def test_marked_wrong_or_hidden_is_not_counted(self):
        con = station([('a', 'confirmed'), ('b', 'false_positive'), ('d', 'hidden'), ('e', 'unsure'), ('gone', 'false_positive')])
        con.executescript(sql_of('scripts/common.php', 'leave_out_wrong_birds'))
        self.assertEqual(con.execute('SELECT File_Name FROM detections ORDER BY 1').fetchall(), [('a',), ('c',), ('e',)])
        self.assertEqual(con.execute('SELECT Sci_Name, COUNT(*) FROM detections d GROUP BY 1 ORDER BY 1').fetchall(), [('Pica pica', 2), ('Strix varia', 1)])
        self.assertEqual(con.execute('SELECT COUNT(*) FROM main.detections').fetchone(), (5,), 'nothing is deleted')

    def test_it_is_done_on_a_connection_that_cannot_write(self):
        con = station([('b', 'false_positive')])
        with tempfile.TemporaryDirectory() as folder:
            file = Path(folder) / 'birds.db'
            disk = sqlite3.connect(file)
            con.backup(disk)
            disk.close()
            reader = sqlite3.connect(f'{file.as_uri()}?mode=ro', uri=True)
            reader.executescript(sql_of('scripts/common.php', 'leave_out_wrong_birds'))
            self.assertEqual(reader.execute('SELECT COUNT(*) FROM detections').fetchone(), (4,))
            reader.close()

    def test_the_weather_tab_counts_every_detection_with_its_hours_weather(self):
        con = station()
        con.executescript(sql_of('scripts/weather_data.php', 'make_heard_in_weather').replace('$weather_table', 'weather'))
        by_matching = con.execute("""SELECT w.Temp, COUNT(*), COUNT(DISTINCT d.Sci_Name) FROM detections d
            INNER JOIN weather w ON d.Date = w.Date AND CAST(substr(d.Time, 1, 2) AS INTEGER) = w.Hour GROUP BY 1 ORDER BY 1""").fetchall()
        now = con.execute('SELECT Temp, SUM(n), COUNT(DISTINCT Sci_Name) FROM heard_in_weather GROUP BY 1 ORDER BY 1').fetchall()
        self.assertEqual(now, by_matching)
        self.assertEqual(con.execute("SELECT ROUND(SUM(Temp * n) / SUM(n), 1) FROM heard_in_weather WHERE Sci_Name = 'Pica pica'").fetchone(), (46.7,))


if __name__ == '__main__':
    unittest.main()
