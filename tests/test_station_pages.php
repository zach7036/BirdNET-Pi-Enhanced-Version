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

/* What is saved in the settings file: the station's scripts run that file as shell commands, so whatever
   was typed has to come back as the same text, to them and to the pages, and never be run. */
$_SERVER = ['REQUEST_METHOD' => 'GET', 'HTTP_HOST' => 'birdnetpi.local'];
same(settings_sent(), [], 'a link saves nothing');
$conf = "## the station\nSIDEBAR_SITE_NAME=0\nSITE_NAME=\"Old\"\nLATITUDE=40.5\nBIRDWEATHER_ID=\n#FULL_DISK=never\nFULL_DISK=purge\n";
$ran = "$folder/ran";
$typed = [  // what was typed, and what is kept of it
  ['Back yard', 'Back yard'], ["Ana &#38; Bo&#39;s", "Ana &#38; Bo&#39;s"], ['caf&eacute;', 'caf&eacute;'],
  ["x; touch $ran", "x; touch $ran"], ["\$(touch $ran)", "(touch $ran)"], ["`touch $ran`", "touch $ran"],
  ["\"; touch $ran; \"", "; touch $ran; "], ["a\ntouch $ran", "atouch $ran"], ["\\\"; touch $ran #", "; touch $ran #"],
  ['${IFS}x$1 5$', '{IFS}x1 5'], ['$1 \\1 $0', '1 1 0'], ['', ''], ['a & b | c > d', 'a & b | c > d'], ['=1', '=1'],
];
foreach ([true, false] as $quoted) foreach ($typed as [$value, $kept]) {
  $new = conf_set($conf, 'SITE_NAME', $value, $quoted);
  file_put_contents("$folder/conf", $new);
  $said = [];
  exec('bash -c ' . escapeshellarg('. "$1"; printf "%s|%s|%s" "$SITE_NAME" "$LATITUDE" "$SIDEBAR_SITE_NAME"') . ' - ' . escapeshellarg("$folder/conf") . ' 2>&1', $said);
  same([implode("\n", $said), is_file($ran)], [$kept . '|40.5|0', false], ($quoted ? 'in quotes: ' : 'without: ') . json_encode($value));
  same(parse_ini_string(preg_replace('~^#+.*$~m', '', $new))['SITE_NAME'], $kept, '  and to the pages');
  same(substr_count($new, "\n"), substr_count($conf, "\n"), '  every line is still there');
}
same(conf_set($conf, 'APPRISE_NOTIFICATION_TITLE', 'x'), $conf, 'a setting the file does not have is left out');
same(conf_set($conf, 'NEW', 'true', true, true), $conf . "NEW=\"true\"\n", 'or added at the end where asked');
same(conf_set($conf, 'LATITUDE', '-41.25'), str_replace('40.5', '-41.25', $conf), 'a number');
foreach (['40;id', '40,5', '$(id)', 'x', '1 2'] as $no) same(conf_set($conf, 'LATITUDE', $no), $conf, "not a number: $no");
same(conf_set($conf, 'LATITUDE', ['a']), $conf, 'nor a list');
same(conf_set($conf, 'FULL_DISK', 'keep'), str_replace("\nFULL_DISK=purge", "\nFULL_DISK=keep", $conf), 'a line that is a comment stays one');
$title = 'New: $comname ($confidence)';
same(conf_set('T="x"', 'T', $title, true), 'T="' . $title . '"', "an alert's title keeps its words for the bird");
/* A camera's address: what was typed is what the recorder gets and what Settings shows again, also where
   v2.9.0 or older saved it with &amp; in it. */
$conf = "RTSP_STREAM=\nLATITUDE=40.5\n";
foreach (['rtsp://192.0.2.9:554/live', 'rtsp://admin:it\'s@192.0.2.9:554/cam/realmonitor?channel=1&subtype=0',
          'http://192.0.2.9/flv?port=1935&app=bcs&stream=channel0_main.bcs&user=admin&password=x&copy=1#a',
          'http://192.0.2.9/café?a=1&b=2,rtsp://192.0.2.8/x?c=3&d=4', 'rtsp://u:pa$word1$2%25$@192.0.2.9/x?p=a\\b"c`d', ''] as $typed) {
  $sent = htmlentities($typed, ENT_QUOTES, 'UTF-8');  // as settings_sent() gives it
  $new = conf_set($conf, 'RTSP_STREAM', camera_address_saved($sent), true);
  file_put_contents("$folder/conf", $new);
  $said = [];
  exec('bash -c ' . escapeshellarg('. "$1"; printf "%s|%s" "$RTSP_STREAM" "$LATITUDE"') . ' - ' . escapeshellarg("$folder/conf") . ' 2>&1', $said);
  $written = str_replace(['$', '"', '`', '\\'], ['%24', '%22', '%60', '%5C'], $typed);  // the same address
  same(implode("\n", $said), $written . '|40.5', 'the camera ' . json_encode($typed));
  $saved = parse_ini_string($new)['RTSP_STREAM'];
  same($saved, $written, '  and to the pages');
  same(camera_address_saved($saved), $saved, '  saved once more, nothing changes');
  foreach ([$saved, $sent] as $was) same(html_entity_decode(h(camera_address($was)), ENT_QUOTES, 'UTF-8'), $typed, '  and shown again');
}
same(conf_set($conf, 'RTSP_STREAM', camera_address_saved("http://x/&quot;; touch $ran; &quot;\$(touch $ran)&#96;touch $ran&#96;"), true),
  "RTSP_STREAM=\"http://x/%22; touch $ran; %22%24(touch $ran)%60touch $ran%60\"\nLATITUDE=40.5\n", 'a command in it stays text');
same(conf_save(''), false, 'an empty file is never written');
unlink("$folder/conf");

unlink('./scripts/birds.db');
chdir(sys_get_temp_dir());
rmdir("$folder/scripts");
rmdir($folder);
echo "all well\n";
