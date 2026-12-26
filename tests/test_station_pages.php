<?php
// Run: php -d extension=sqlite3 tests/test_station_pages.php
// What the pages lean on in common.php, on a made-up database in a temporary folder.
require_once __DIR__ . '/../scripts/common.php';

function same($got, $want, $what) {
  if ($got !== $want) throw new RuntimeException($what . ': ' . json_encode($got) . ' !== ' . json_encode($want));
  echo "ok  $what\n";
}

$folder = sys_get_temp_dir() . '/birdnet-pages-' . bin2hex(random_bytes(4));
mkdir("$folder/scripts", 0700, true);
chdir($folder);
$db = new SQLite3('./scripts/birds.db');
$db->exec("CREATE TABLE detections (Date DATE, Time TIME, Sci_Name TEXT, Com_Name TEXT, Confidence FLOAT, File_Name TEXT);
  CREATE TABLE detection_reviews (id INTEGER PRIMARY KEY, file_name TEXT UNIQUE, sci_name TEXT, status TEXT);
  INSERT INTO detections VALUES (DATE('now','localtime'), '00:00:01', 'Pica pica', 'Magpie', 0.9, 'a'),
    (DATE('now','localtime'), '00:00:02', 'Pica pica', 'Magpie', 0.8, 'b'),
    (DATE('now','localtime'), '00:00:03', 'Ardea herodias', 'Heron', 0.7, 'c');
  INSERT INTO detection_reviews (file_name, sci_name, status) VALUES ('c', 'Ardea herodias', 'false_positive'), ('a', 'Pica pica', 'confirmed');");
$db->close();

$sum = get_summary();
same([$sum['totalcount'], $sum['todaycount'], $sum['totalspeciestally'], $sum['topspecies']], [2, 2, 1, 'Magpie'], 'the counts leave out what was marked wrong');
$listed = [];
$result = fetch_species_array('alphabetical');
while ($row = $result->fetchArray(SQLITE3_ASSOC)) $listed[] = $row['Com_Name'];
same($listed, ['Heron', 'Magpie'], 'the recordings still list it');
$counted = [];
$result = fetch_species_array('alphabetical', null, counting_db());
while ($row = $result->fetchArray(SQLITE3_ASSOC)) $counted[] = $row['Com_Name'];
same($counted, ['Magpie'], 'the statistics do not');
same(count(get_visits(counting_db(), [])), 1, 'visits are counted without it');

same(species_dir_name("Indigofink/Cooper's Fink"), 'Indigofink_Coopers_Fink', 'a name with a slash is one folder');
same(detection_clip_relative_path('2026-10-01', "Cooper's Hawk", 'x.mp3'), '2026-10-01/Coopers_Hawk/x.mp3', 'the others are where they were');
same(text_length('Grünfink'), 8, 'letters, not bytes');

$_SESSION = ['own_page_key' => 'k1'];
$_SERVER = ['REQUEST_METHOD' => 'GET', 'HTTP_HOST' => 'birdnetpi.local'];
$_POST = ['key' => 'k1'];
same(from_own_page(), false, 'a link is never a form of the station');
$_SERVER['REQUEST_METHOD'] = 'POST';
same(from_own_page(), true, 'its form carries the key');
$_POST = ['key' => 'guess'];
$_SERVER['HTTP_ORIGIN'] = 'https://elsewhere.example';
same(from_own_page(), false, 'another site has no key');
$_SESSION = [];
$_POST = [];
same(from_own_page(), false, 'no key at all');
$_SERVER['HTTP_ORIGIN'] = 'http://birdnetpi.local';
same(from_own_page(), true, 'sent from this very address');
$_SERVER = ['REQUEST_METHOD' => 'POST', 'HTTP_HOST' => '192.0.2.7:8080', 'HTTP_ORIGIN' => 'http://192.0.2.7'];
same(from_own_page(), false, 'another port is another address');

unlink('./scripts/birds.db');
chdir(sys_get_temp_dir());
rmdir("$folder/scripts");
rmdir($folder);
echo "all well\n";
