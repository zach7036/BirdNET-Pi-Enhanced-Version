import sqlite3
import time as timeim
from datetime import datetime

from .helpers import DB_PATH

_DB = None
_OWN_SCORES = {}


def get_db():
    global _DB
    if _DB is None:
        con = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True)
        con.row_factory = sqlite3.Row
        _DB = con
    return _DB


def get_records(select_sql, params=None):
    con = get_db()
    try:
        cur = con.execute(select_sql, params or [])
        records = cur.fetchall()
    except sqlite3.Error as e:
        print(e)
        timeim.sleep(2)
        records = []
    return records


def get_record(select_sql, params=None):
    records = get_records(select_sql, params)
    return dict(records[0]) if records else None


def get_latest():
    select_sql = "SELECT * FROM detections ORDER BY Date DESC, Time DESC LIMIT 1"
    return get_record(select_sql)


def get_todays_count_for(sci_name):
    today = datetime.now().strftime("%Y-%m-%d")
    select_sql = "SELECT COUNT(*) FROM detections WHERE Date = DATE(?) AND Sci_Name = ?"
    records = get_records(select_sql, [today, sci_name])
    return records[0][0] if records else 0


def get_this_weeks_count_for(sci_name):
    today = datetime.now().strftime("%Y-%m-%d")
    select_sql = "SELECT COUNT(*) FROM detections WHERE Date >= DATE(?, '-7 day') AND Sci_Name = ?"
    records = get_records(select_sql, [today, sci_name])
    return records[0][0] if records else 0


def get_lifetime_count_for(sci_name):
    select_sql = "SELECT COUNT(*) FROM detections WHERE Sci_Name = ?"
    records = get_records(select_sql, [sci_name])
    return records[0][0] if records else 0


def get_species_prefs(sci_name):
    """Per-species notification preferences saved by the web UI.

    The species_prefs table is part of the web data spine and may not exist
    yet on a given station; missing table or any error simply means
    "no preferences set", so this never raises and never sleeps.
    """
    try:
        con = get_db()
        cur = con.execute("SELECT * FROM species_prefs WHERE sci_name = ?", [sci_name])
        row = cur.fetchone()
        return dict(row) if row else None
    except sqlite3.Error:
        return None


def get_own_scores():
    """The birds that need a score of their own (set on the bird's page): {scientific name: score}.

    Asked by the analysis for every recording, over a connection of its own: the shared one above
    belongs to the thread that reports. While the database is busy the last answer stands, so a bird
    isn't suddenly held to the station's score again."""
    global _OWN_SCORES
    try:
        con = sqlite3.connect(f"file:{DB_PATH}?mode=ro", uri=True, timeout=2)
        try:
            rows = con.execute("SELECT sci_name, custom_threshold FROM species_prefs WHERE custom_threshold > 0 AND custom_threshold <= 1").fetchall()
        finally:
            con.close()
        _OWN_SCORES = {sci_name: float(score) for sci_name, score in rows}
    except sqlite3.Error as e:
        if 'no such' in str(e):  # no table, or no column: nobody has set one
            _OWN_SCORES = {}
    return _OWN_SCORES


def get_summary():
    total_count = get_record("SELECT COUNT(*) as total_count FROM detections")
    todays_count = get_record("SELECT COUNT(*) as todays_count FROM detections WHERE Date == DATE('now', 'localtime')")
    hour_count = get_record("SELECT COUNT(*) as hour_count FROM detections "
                            "WHERE Date == Date('now', 'localtime') AND TIME >= TIME('now', 'localtime', '-1 hour')")
    todays_species_tally = get_record("SELECT COUNT(DISTINCT(Sci_Name)) as todays_species_tally FROM detections WHERE Date == Date('now','localtime')")
    species_tally = get_record("SELECT COUNT(DISTINCT(Sci_Name)) as species_tally FROM detections")

    summary = {**total_count, **todays_count, **hour_count, **todays_species_tally, **species_tally}
    return summary


def get_species_by(sort_by=None, date=None):
    params = []
    if date is not None:
        where = "WHERE Date == ?"
        params.append(date)
    else:
        where = ""
    if sort_by == "occurrences":
        select_sql = (f"SELECT Date, Time, File_Name, Com_Name, Sci_Name, COUNT(*) as Count, MAX(Confidence) as MaxConfidence "
                      f"FROM detections {where} GROUP BY Sci_Name ORDER BY COUNT(*) DESC;")
    elif sort_by == "confidence":
        select_sql = (f"SELECT Date, Time, File_Name, Com_Name, Sci_Name, COUNT(*) as Count, MAX(Confidence) as MaxConfidence "
                      f"FROM detections {where} GROUP BY Sci_Name ORDER BY MAX(Confidence) DESC;")
    elif sort_by == "date":
        select_sql = (f"SELECT Date, Time, File_Name, Com_Name, Sci_Name, COUNT(*) as Count, MAX(Confidence) as MaxConfidence "
                      f"FROM detections {where} GROUP BY Sci_Name ORDER BY MIN(Date) DESC, Time DESC;")
    else:
        select_sql = (f"SELECT Date, Time, File_Name, Com_Name, Sci_Name, COUNT(*) as Count, MAX(Confidence) as MaxConfidence "
                      f"FROM detections {where} GROUP BY Sci_Name ORDER BY Com_Name ASC;")
    records = get_records(select_sql, params)
    return records
