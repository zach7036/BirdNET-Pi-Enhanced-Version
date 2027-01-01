<?php
/* Station Doctor's look at the sound itself: whether any is arriving, and whether there is anything in
   it. A microphone that comes loose can leave the recording service running with nothing but silence.
   This only reads the recordings that wait to be analyzed. It changes nothing, and restarts nothing. */

/* Whether one recording has any sound in it: true, false, or null when that can't be told (not a
   16-bit WAV file, or silent so far with less than a second in it). Even a quiet night has some noise in
   it; a microphone that is muted or gone gives a flat line, at most 4 of the 65,536 steps high. */
function recording_has_sound($path) {
  $file = @fopen($path, 'rb');
  if (!$file) return null;
  $head = (string)fread($file, 4096);
  $data = strlen($head) >= 44 && substr($head, 0, 4) === 'RIFF' ? strpos($head, 'data', 36) : false;
  $form = $data === false ? null : unpack('vchannels/Vrate/Vbytes/vframe/vbits', substr($head, 22, 14));
  if (!$form || $form['bits'] !== 16 || $form['channels'] < 1 || $form['rate'] < 1) {
    fclose($file);
    return null;
  }
  // The file may still be written to, so its own size says how long it is, not what its start says.
  $frame = 2 * $form['channels'];
  $start = $data + 8;
  $frames = intdiv(max(0, fstat($file)['size'] - $start), $frame);
  $sound = false;
  // At most 64 short looks, spread over the whole recording.
  $step = max(1024, (int)ceil($frames / 64));
  for ($at = 0; $at < $frames && !$sound; $at += $step) {
    fseek($file, $start + $at * $frame);
    $read = (string)fread($file, min(1024, $frames - $at) * $frame);
    if (strlen($read) < $frame) break;
    $samples = array_chunk(unpack('s*', $read), $form['channels']);
    for ($channel = 0; $channel < $form['channels']; $channel++) {
      $one = array_column($samples, $channel);
      if (max($one) - min($one) > 4) $sound = true;
    }
  }
  fclose($file);
  if ($sound) return true;
  return $frames >= $form['rate'] ? false : null;
}

/* What each source gives now: 'sound', 'silence', 'nothing' (no recording was written to in the last
   minute) or 'unsure'. $streams is how many audio streams the station has; with 0 it is the microphone. */
function sound_now($folder, $streams) {
  clearstatcache();
  $fresh = [];
  foreach (glob($folder . '/*.wav') ?: [] as $path) {
    $written = @filemtime($path);
    if ($written !== false && time() - $written <= 60) $fresh[] = $path;
  }
  rsort($fresh);  // the names end with the date and time, so the newest comes first
  $now = [];
  foreach ($streams ? range(1, $streams) : [0] as $source) {
    $now[$source] = 'nothing';
    foreach ($fresh as $path) {
      if ($source && strpos(basename($path), '-RTSP_' . $source . '-') === false) continue;
      $sound = recording_has_sound($path);
      $now[$source] = $sound === null ? 'unsure' : ($sound ? 'sound' : 'silence');
      if ($sound !== null) break;
    }
  }
  return $now;
}

function sound_streams_named($which, $all) {
  if ($all === 1) return 'the stream';
  $last = array_pop($which);
  return $which ? 'streams ' . implode(', ', $which) . ' and ' . $last : 'stream ' . $last;
}

/* Station Doctor's check, to be asked for only while the recording service runs. Null when the
   recordings can't be read, so that nothing is said about a sound nobody looked at. */
function sound_health_check($config, $home) {
  $recordings = str_replace('$HOME', $home, trim((string)($config['RECS_DIR'] ?? '')));
  $folder = ($recordings !== '' ? $recordings : $home . '/BirdSongs') . '/StreamData';
  if (!is_dir($folder) || !is_readable($folder)) return null;

  $streams = count(preg_split('/[\s,]+/', (string)($config['RTSP_STREAM'] ?? ''), -1, PREG_SPLIT_NO_EMPTY));
  $now = sound_now($folder, $streams);
  if (array_diff($now, ['sound'])) {
    // A recording may only just have begun: look once more before saying that something is wrong.
    usleep(1200000);
    $now = sound_now($folder, $streams);
  }

  $nothing = array_keys($now, 'nothing', true);
  $silent = array_keys($now, 'silence', true);
  $restart = ', then use "Restart recording" in the quick fixes below.';
  $check = ['id' => 'sound', 'label' => $streams ? ($streams === 1 ? 'Audio stream' : 'Audio streams') : 'Microphone'];
  if (!$nothing && !$silent) {
    if (!in_array('sound', $now, true)) return null;
    return $check + ['status' => 'ok', 'message' => 'Sound is coming in.', 'action' => null];
  }
  if (!$streams) {
    return $check + ($nothing ? [
      'status' => 'error',
      'message' => 'Recording is running, but no sound is coming in.',
      'action' => 'Make sure the microphone is plugged in' . $restart,
    ] : [
      'status' => 'warn',
      'message' => 'Recording is running, but the microphone is giving only silence.',
      'action' => 'Make sure the microphone is plugged in all the way and not muted' . $restart,
    ]);
  }
  $messages = [];
  $actions = [];
  if ($nothing) {
    $messages[] = 'No sound is coming in from ' . sound_streams_named($nothing, $streams) . '.';
    $actions[] = 'Make sure the camera or other device is turned on and connected' . $restart;
  }
  if ($silent) {
    $messages[] = ucfirst(sound_streams_named($silent, $streams)) . (count($silent) === 1 ? ' is' : ' are') . ' giving only silence.';
    $actions[] = 'Make sure the microphone in the camera or other device is turned on. Some cameras send silence when it is quiet, so check again in a few minutes.';
  }
  return $check + ['status' => $nothing ? 'error' : 'warn', 'message' => implode(' ', $messages), 'action' => implode(' ', $actions)];
}
