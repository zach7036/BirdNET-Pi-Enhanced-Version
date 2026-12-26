<?php
// What the "Move to Wrennie" page (scripts/wrennie.php) asks of the station. JSON out.
//
//   GET  ?action=check      Can this computer run Wrennie, and what would moving do? Changes nothing.
//   POST ?action=start      Start the move. share=1 says the oldest recordings may be deleted to make room.
//   POST ?action=switch     Wrennie is installed here already: let it take over again. Nothing is downloaded.
//   GET  ?action=progress   How far the move has got.
//
// Only the station's owner may ask (the same sign-in as Settings), and only from the station's own
// pages. The work itself is scripts/wrennie_move.sh, run as root: this file decides nothing.
define('__ROOT__', dirname(dirname(__FILE__)));
session_start();
require_once(__ROOT__ . '/scripts/common.php');
require_once(__ROOT__ . '/scripts/wrennie_here.php');

const WRENNIE_MOVE_STATE = '/run/wrennie-move';
const WRENNIE_MOVE_UNIT = 'wrennie-move';

function wrennie_json($data, $status = 200) {
  http_response_code($status);
  header('Content-Type: application/json; charset=utf-8');
  header('Cache-Control: no-store');
  echo json_encode($data, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
  exit;
}

function wrennie_unit_active() {
  $lines = [];
  $code = 1;
  exec('systemctl is-active --quiet ' . escapeshellarg(WRENNIE_MOVE_UNIT . '.service'), $lines, $code);
  return $code === 0;
}

function wrennie_status() {
  $file = WRENNIE_MOVE_STATE . '/status.json';
  $status = is_file($file) && !is_link($file) ? json_decode((string)@file_get_contents($file, false, null, 0, 65536), true) : null;
  return is_array($status) ? $status : null;
}

// What the installer said last: shown when a move stops, so its owner has something to pass on.
function wrennie_log_tail($lines = 40) {
  $file = WRENNIE_MOVE_STATE . '/install.log';
  if (!is_file($file) || is_link($file)) return '';
  $size = filesize($file);
  $text = (string)@file_get_contents($file, false, null, max(0, $size - 16384));
  $all = preg_split('/\R/', trim($text));
  return implode("\n", array_slice($all, -$lines));
}

$config = get_config();
if (session_status() === PHP_SESSION_ACTIVE) session_write_close();  // a check may take a while

// No sign-in prompt from here: the page was let in already, and a request without it is refused.
if (!is_authenticated()) wrennie_json(['error' => 'auth'], 403);
if (($_SERVER['HTTP_X_REQUESTED_WITH'] ?? '') !== 'XMLHttpRequest') wrennie_json(['error' => 'request'], 400);

$action = $_GET['action'] ?? '';
$method = $_SERVER['REQUEST_METHOD'] ?? 'GET';
$mover = __ROOT__ . '/scripts/wrennie_move.sh';
if (!is_file($mover)) wrennie_json(['error' => 'missing'], 500);

if ($action === 'check' && $method === 'GET') {
  if (wrennie_unit_active()) wrennie_json(['check' => 1, 'moving' => true]);
  @set_time_limit(180);
  $lines = [];
  $code = 1;
  exec('sudo -n /bin/bash ' . escapeshellarg($mover) . ' check 2>/dev/null', $lines, $code);
  $answer = json_decode((string)end($lines), true);
  if ($code !== 0 || !is_array($answer) || ($answer['check'] ?? null) !== 1) {
    wrennie_json(['check' => 1, 'can' => false, 'asked' => false, 'code' => 'installer',
      'why' => 'This computer could not be looked at just now. Nothing was changed.']);
  }
  wrennie_json($answer);
}

if (($action === 'start' || $action === 'switch') && $method === 'POST') {
  if (wrennie_unit_active()) wrennie_json(['started' => true, 'already' => true]);
  if ($action === 'switch') {
    // Only where Wrennie is installed already; what it does is Wrennie's own program's to decide.
    if (wrennie_here() === null) wrennie_json(['started' => false, 'why' => 'Wrennie isn\'t installed on this Pi.'], 409);
    $asked = ' switch';
  } else {
    $asked = ' move' . (($_POST['share'] ?? '') === '1' ? ' --share-disk' : '');
  }
  // Its own unit, so it carries on when the web server it was started from is stopped by the move.
  $command = 'sudo -n systemd-run --unit=' . escapeshellarg(WRENNIE_MOVE_UNIT) . ' --collect --quiet'
    . ' --description=' . escapeshellarg('Move this station to Wrennie')
    . ' /bin/bash ' . escapeshellarg($mover) . $asked;
  $since = time();
  $lines = [];
  $code = 1;
  exec($command . ' 2>&1', $lines, $code);
  if ($code !== 0) wrennie_json(['started' => false, 'why' => 'The move could not be started. Nothing was changed.'], 500);
  // The page asks how it is going next, and that answer has to be this move's, never an earlier
  // one's (a move tried again after it stopped): wait, a few seconds at most, for its first word.
  for ($i = 0; $i < 40; $i++) {
    clearstatcache();
    $status = wrennie_status();
    if ($status !== null && (int)($status['started'] ?? 0) >= $since) break;
    usleep(100000);
  }
  wrennie_json(['started' => true]);
}

if ($action === 'progress' && $method === 'GET') {
  $status = wrennie_status();
  $active = wrennie_unit_active();
  if ($status === null) wrennie_json(['state' => $active ? 'running' : 'none', 'step' => 'download']);
  $state = (string)($status['state'] ?? 'running');
  // (A move that ended without saying how: its unit is gone, and nothing has been written for a while.)
  if ($state === 'running' && !$active && time() - (int)($status['updated'] ?? 0) > 20) {
    $state = 'failed';
    $status['message'] = 'The move stopped before it was done. What Wrennie\'s installer said last is below.';
  }
  $out = [
    'state' => $state,
    'step' => (string)($status['step'] ?? ''),
    'message' => (string)($status['message'] ?? ''),
    'code' => (string)($status['code'] ?? ''),
    'port' => (int)($status['port'] ?? 8390),
    'started' => (int)($status['started'] ?? 0),
  ];
  if ($state === 'failed' || $state === 'beside') $out['log'] = wrennie_log_tail();
  wrennie_json($out);
}

wrennie_json(['error' => 'unknown'], 400);
