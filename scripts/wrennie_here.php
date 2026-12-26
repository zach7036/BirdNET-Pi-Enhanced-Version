<?php
// Whether Wrennie is already installed on this computer, and the port its own pages answer on.
// Read from the service file Wrennie's installer wrote (root's own): nothing is run, nothing is
// changed. While these pages are being served, BirdNET-Pi Enhanced runs the station: a Wrennie that
// is here is waiting beside it (its owner went back, or it was installed to try), and the notice
// and the "Wrennie" page offer the way back to it instead of a move.
// (Asked for by the pages' frame and by the "Wrennie" page inside it: defined once.)
if (!function_exists('wrennie_here')) {
function wrennie_here($unit = '/etc/systemd/system/wrennie.service') {
  if (!is_file($unit) || is_link($unit) || @fileowner($unit) !== 0) return null;
  $text = (string)@file_get_contents($unit, false, null, 0, 16384);
  if (!preg_match('/^ExecStart=\/\S*\/current\/venv\/bin\/wrennie up .*? --port (\d{2,5})(?:\s|$)/m', $text, $found)) return null;
  $port = (int)$found[1];
  return $port >= 1024 && $port <= 65535 ? ['port' => $port] : null;
}
}
