<?php
// Included first by the file manager and the database tool. They can read and change everything on
// this station, and the web server only asks who you are once a password is set: until then they stay
// shut. It stands on its own, without common.php: Adminer has functions of the same names.
$station_settings = @file_get_contents('/etc/birdnet/birdnet.conf');
if (!is_string($station_settings) || !preg_match('/^\s*CADDY_PWD=["\']?[^"\'\s]/m', $station_settings)) {
  http_response_code(403);
  header('Content-Type: text/html; charset=utf-8');
  echo '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">'
    . '<title>Set a password first</title></head><body style="font-family:sans-serif;max-width:32em;margin:3em auto;padding:0 1em;line-height:1.5">'
    . '<h1 style="font-size:1.4em">Set a password first</h1>'
    . '<p>This tool can read and change everything on your station, and without a password anyone on your network could open it.</p>'
    . '<p>Set one under <b>Settings &gt; Advanced Settings &gt; Password</b>, then open this page again. The user name is <b>birdnet</b>.</p>'
    . '</body></html>';
  exit;
}
unset($station_settings);
