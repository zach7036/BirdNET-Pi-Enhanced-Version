// The "Move to Wrennie" page in a real browser, against the stand-in station that
// tests/wrennie_station.sh puts up: the notice, the look at this Pi, the button, and a move followed
// to its end. Nothing here is intercepted: the browser talks to the station's own PHP, which runs
// scripts/wrennie_move.sh, which runs the stand-in for Wrennie's installer.
//
//   WRENNIE_STATION=http://127.0.0.1:8123 WRENNIE_STATION_AUTH=birdnet:<password> node --test tests/test_wrennie_station_ui.js
//
// Without a stand-in station to open, every test here is skipped.
const assert = require('node:assert/strict');
const {execFileSync} = require('node:child_process');
const http = require('node:http');
const path = require('node:path');
const test = require('node:test');

const base = process.env.WRENNIE_STATION || '';
const [username, password] = (process.env.WRENNIE_STATION_AUTH || ':').split(':');
const skip = base ? false : 'no stand-in station (see tests/wrennie_station.sh)';
const TRIAL = '/home/birdnet/wrennie-trial';
const CODE = /^[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$/;
// (The real installer's answer, key for key, for a Pi 5 that can move.)
const CAN_MOVE = {check: 1, can: true, asked: true, code: '', why: '', old: 'BirdNET-Pi', beside: false,
  board: 'Raspberry Pi 5 Model B Rev 1.0', memory_mb: 8192, model: 'full', model_mb: 190, move: true, stays: '',
  already: false, installed: false, share: false, share_mb: 0, purge: 95, full: 'purge', free_mb: 40000,
  protects: '', history: true, history_short_mb: 0, recordings: true, cameras: 0, host: 'birdnetpi', port: 8390};
let browser;

// What the stand-in installer does next: how a move ends, how long each step takes, what a look finds.
function installer(ends, pace, check) {
  const put = (name, value) => value === null
    ? execFileSync('sudo', ['rm', '-f', TRIAL + '/' + name])
    : execFileSync('sudo', ['tee', TRIAL + '/' + name], {input: String(value) + '\n', stdio: ['pipe', 'ignore', 'inherit']});
  put('ends', ends);
  put('pace', pace);
  put('check.json', check ? JSON.stringify(check) : null);
  execFileSync('sudo', ['rm', '-f', TRIAL + '/called']);
}

function called() {
  return Object.fromEntries(execFileSync('sudo', ['cat', TRIAL + '/called'], {encoding: 'utf8'}).trim().split('\n').map(line => line.split(/=(.*)/s).slice(0, 2)));
}

function idle() {  // waits for a move to have ended
  for (let i = 0; i < 120; i++) {
    try { execFileSync('systemctl', ['is-active', '--quiet', 'wrennie-move.service']); } catch (e) { return; }
    execFileSync('sleep', ['0.5']);
  }
  throw new Error('a move never ended');
}

async function station(t, {signedIn = true} = {}) {
  const context = await browser.newContext({viewport: {width: 1280, height: 734}, serviceWorkers: 'block',
    httpCredentials: signedIn ? {username, password} : undefined});
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', error => errors.push(String(error)));
  page.on('console', message => { if (message.type() === 'error' && /wrennie\.(js|css)/.test(message.text() + message.location().url)) errors.push(message.text()); });
  t.after(async () => {
    await context.close();
    assert.deepEqual(errors, [], 'no errors in the browser');
  });
  return page;
}

// A Pi where Wrennie is installed already, as its installer leaves it: its service files (root's
// own, never started here) and a stand-in for its own program (tests/wrennie_stand_in_switch.sh).
const HERE = '/opt/wrennie-stand-in';
const UNITS = ['/etc/systemd/system/wrennie.service', '/etc/systemd/system/wrennie-switch.service'];
function wrennieInstalled(ends) {
  const put = (file, text) => execFileSync('sudo', ['tee', file], {input: text, stdio: ['pipe', 'ignore', 'inherit']});
  execFileSync('sudo', ['install', '-D', '-m', '0755', path.join(__dirname, 'wrennie_stand_in_switch.sh'), HERE + '/current/venv/bin/python']);
  put(UNITS[0], '[Service]\nExecStart=' + HERE + '/current/venv/bin/wrennie up --data /var/lib/wrennie-stand-in --web ' + HERE + '/current/web --host 0.0.0.0 --port 8391\n');
  put(UNITS[1], '[Service]\nExecStart=' + HERE + '/current/venv/bin/python -m wrennie.switch handle --request /var/lib/wrennie-stand-in/switch-request --data /var/lib/wrennie-stand-in --user birdnet --service wrennie\n');
  put(HERE + '/ends', ends + '\n');
  execFileSync('sudo', ['rm', '-f', HERE + '/called']);
}
function wrennieRemoved() {
  execFileSync('sudo', ['rm', '-rf', HERE, ...UNITS]);
}
function wrennieCalled() {
  try { return execFileSync('sudo', ['cat', HERE + '/called'], {encoding: 'utf8'}); } catch (e) { return ''; }
}

// Presses the button and says yes in Enhanced's own confirmation box.
async function press(page, confirmText) {
  await page.locator('#wrennieStart').click();
  const yes = page.locator('dialog.ui-confirm-dialog button[value="confirm"]');
  await yes.waitFor();
  assert.equal((await yes.textContent()).trim(), confirmText);
  await yes.click();
}

test.before(async () => {
  if (!base) return;
  const {chromium} = require('playwright');
  browser = await chromium.launch({headless: true, channel: process.env.BIRDNET_TEST_BROWSER || undefined});
});
test.after(async () => {
  if (browser) await browser.close();
  if (base) { idle(); installer('done', 1, null); }
});

test('the notice is on the station\'s pages, leads to the page, and can be put away', {skip}, async t => {
  installer('done', 1, null);
  const page = await station(t);
  await page.goto(base + '/');
  const notice = page.locator('#wrennieNotice');
  await notice.waitFor();
  assert.match(await notice.textContent(), /Wrennie is here\. The next version of BirdNET-Pi Enhanced is ready for this station\./);
  await notice.getByRole('link', {name: 'See what’s new'}).click();
  await page.waitForURL(/[?&]view=Wrennie/);
  await page.locator('#wrenniePage').waitFor();
  assert.equal(await page.locator('#wrennieNotice').count(), 0, 'no notice on the page it leads to');

  await page.goto(base + '/');
  await page.getByRole('button', {name: 'Not now'}).click();
  await notice.waitFor({state: 'hidden'});
  await page.reload();
  await page.locator('.views').first().waitFor();
  assert.equal(await notice.isVisible(), false, 'put away, it stays away');
});

test('a Pi that can move: looked at, moved, and Wrennie opened with its setup code', {skip}, async t => {
  installer('done', 2, null);
  const page = await station(t);
  await page.goto(base + '/?view=Wrennie');
  const verdict = page.locator('#wrennieVerdict.wrennie-yes');
  await verdict.waitFor();
  const found = await verdict.textContent();
  assert.match(found, /Yes, this Pi can run Wrennie/);
  assert.match(found, /Raspberry Pi 5 Model B Rev 1\.0, with 8 GB of memory\./);
  assert.match(found, /the full BirdNET model V3\.0 \(a download of about 190 MB\)/);
  assert.equal(await page.locator('#wrennieStart').isEnabled(), true);
  assert.equal(await page.locator('#wrennieShare').isVisible(), false);
  assert.equal((await page.locator('#wrennieStands').textContent()).trim(), 'Nothing changes until you press the button.');
  const look = page.getByRole('link', {name: /See what Wrennie looks like/});
  assert.equal(await look.getAttribute('href'), 'https://zach7036.github.io/wrennie/');
  assert.equal(await look.getAttribute('target'), '_blank');

  await press(page, 'Move to Wrennie');
  await page.locator('#wrennieProgress').waitFor();
  assert.equal(await page.locator('#wrennieIntro').isVisible(), false);
  await page.locator('#wrennieSteps li.wrennie-now').first().waitFor();
  // (Read in one go: the steps move on meanwhile.)
  const [said, running] = await page.locator('#wrennieSteps li[data-step="history"]').evaluate(item =>
    [item.querySelector('small').offsetHeight > 0, item.classList.contains('wrennie-now')]);
  assert.equal(said, running, 'that a step takes long is said only while it runs');
  await page.locator('#wrennieSteps li[data-step="install"].wrennie-done').waitFor({timeout: 30000});
  const code = (await page.locator('#wrennieCode strong').textContent()).trim();
  assert.match(code, CODE);
  assert.match(await page.locator('#wrennieProgressNote').textContent(), /Enhanced keeps listening until the last step|Then Wrennie takes over/);
  // Done, the page opens Wrennie where Enhanced was, handing over the setup code.
  await page.waitForURL(url => url.pathname === '/setup' && url.hash === '#code=' + code, {timeout: 60000});
  idle();
  const ran = called();
  assert.equal(ran.uid, '0');
  assert.equal(ran.code, code);
  assert.equal(ran.share, '0');
});

test('a nearly full disk: nothing starts until the box is checked, and a move that can\'t take over says so', {skip}, async t => {
  installer('beside', 1, {...CAN_MOVE, share: true, share_mb: 1536, protects: 'the best few of each bird'});
  const page = await station(t);
  await page.goto(base + '/?view=Wrennie');
  await page.locator('#wrennieVerdict.wrennie-yes').waitFor();
  const share = page.locator('#wrennieShare');
  await share.waitFor();
  const asked = await share.textContent();
  assert.match(asked, /keeps it under 95% full by deleting its oldest recordings/);
  assert.match(asked, /deletes about 1\.5 GB more of them\. Only the sound goes: every detection stays in your history\./);
  assert.match(asked, /Protected recordings \(the best few of each bird\) are never deleted\./);
  assert.equal(await page.locator('#wrennieStart').isDisabled(), true, 'nothing to press until the box is checked');
  assert.equal((await page.locator('#wrennieStands').textContent()).trim(), 'Nothing changes until you check the box and press the button.');
  await page.locator('#wrennieShareOk').check();
  assert.equal(await page.locator('#wrennieStart').isEnabled(), true);

  await press(page, 'Move to Wrennie');
  const result = page.locator('#wrennieResult');
  await result.waitFor({timeout: 60000});
  assert.equal((await page.locator('#wrennieProgressTitle').textContent()).trim(), 'Wrennie is installed. Enhanced still runs this station');
  const said = await result.textContent();
  assert.match(said, /Wrennie couldn’t take over by itself/);
  assert.match(said, /No microphone was found on this computer for Wrennie to take over\./);
  assert.match(said, /Nothing of Enhanced’s was changed, and it is listening as before\./);
  const open = page.locator('#wrennieAfter a');
  assert.equal((await open.textContent()).trim(), 'Open Wrennie');
  assert.match(await open.getAttribute('href'), /^http:\/\/127\.0\.0\.1:8390\/setup#code=[A-HJKMNP-Z2-9]{4}-[A-HJKMNP-Z2-9]{4}$/);
  assert.match(await page.locator('#wrennieLog').textContent(), /stand-in: installed beside/);
  idle();
  assert.equal(called().share, '1', 'leave to delete recordings reached the installer');
});

test('a move that stops says where, and Enhanced carries on', {skip}, async t => {
  installer('failed', 1, null);
  const page = await station(t);
  await page.goto(base + '/?view=Wrennie');
  await page.locator('#wrennieVerdict.wrennie-yes').waitFor();
  await press(page, 'Move to Wrennie');
  const result = page.locator('#wrennieResult');
  await result.waitFor({timeout: 60000});
  assert.equal((await page.locator('#wrennieProgressTitle').textContent()).trim(), 'The move didn’t go through');
  const said = await result.textContent();
  assert.match(said, /BirdNET-Pi Enhanced runs this station, as before/);
  assert.match(said, /told to stop while bringing the history over/);
  await page.locator('#wrennieSteps li[data-step="history"].wrennie-stopped').waitFor();
  assert.match(await page.locator('#wrennieLog').textContent(), /stand-in: history/);
  idle();
  // Back at the start, the page looks again rather than showing the move that stopped.
  installer('done', 1, null);
  await page.locator('#wrennieAfter a').click();
  await page.locator('#wrennieVerdict.wrennie-yes').waitFor();
  assert.equal(await page.locator('#wrennieProgress').isVisible(), false);
});

test('a Pi that can never run Wrennie is told so plainly: nothing to press, and no notice afterwards', {skip}, async t => {
  installer('done', 1, {check: 1, can: false, asked: true, code: 'memory', why: 'this computer has 1 GB of memory, and Wrennie needs 2 GB.'});
  const page = await station(t);
  await page.goto(base + '/?view=Wrennie');
  const verdict = page.locator('#wrennieVerdict.wrennie-no');
  await verdict.waitFor();
  const found = await verdict.textContent();
  assert.match(found, /This Pi can’t run Wrennie/);
  assert.match(found, /This computer has 1 GB of memory, and Wrennie needs 2 GB\./);
  assert.equal(await page.locator('#wrennieStart').isVisible(), false);
  assert.equal(await page.locator('#wrennieRetry').isVisible(), false);
  assert.equal(await page.locator('.wrennie-grid').isVisible(), false);
  assert.equal(await page.locator('#wrennieLook').isVisible(), false);
  assert.equal((await page.locator('.wrennie-head h2').textContent()).trim(), 'Wrennie');
  await page.goto(base + '/');
  await page.locator('.views').first().waitFor();
  assert.equal(await page.locator('#wrennieNotice').isVisible(), false);
});

test('where Wrennie is installed already, the notice and the page are the way back to it', {skip}, async t => {
  wrennieInstalled('refused');
  t.after(() => { idle(); wrennieRemoved(); });
  const page = await station(t);
  await page.goto(base + '/');
  const notice = page.locator('#wrennieNotice');
  await notice.waitFor();
  assert.match(await notice.textContent(), /Wrennie is on this Pi\. BirdNET-Pi Enhanced is running the station just now\./);
  await notice.getByRole('link', {name: 'Switch back to Wrennie'}).click();
  await page.waitForURL(/[?&]view=Wrennie/);

  // The page offers the switch, not a move: nothing is looked at and nothing would be downloaded.
  const back = page.locator('#wrennieBack');
  await back.waitFor();
  assert.equal((await page.locator('.wrennie-head h2').textContent()).trim(), 'Switch back to Wrennie');
  assert.equal(await page.locator('#wrennieIntro').isVisible(), false);
  assert.equal(await page.locator('#wrennieLook').isVisible(), false, 'no website to look at Wrennie on: it is here');
  assert.match(await back.textContent(), /Wrennie is already on this Pi/);
  assert.match(await back.textContent(), /If it hears nothing, Enhanced is started again as it was\./);
  assert.equal(await page.locator('#wrennieOpen').getAttribute('href'), 'http://127.0.0.1:8391/');
  assert.equal(wrennieCalled(), '', 'nothing is asked of Wrennie by opening the page');

  // Wrennie can't take over (no sound from the microphone): said plainly, and Enhanced carries on.
  const sayYes = async () => {
    await page.locator('#wrennieSwitch').click();
    const yes = page.locator('dialog.ui-confirm-dialog button[value="confirm"]');
    await yes.waitFor();
    assert.equal((await yes.textContent()).trim(), 'Switch to Wrennie');
    await yes.click();
  };
  await sayYes();
  const result = page.locator('#wrennieResult');
  await result.waitFor({timeout: 60000});
  assert.equal((await page.locator('#wrennieProgressTitle').textContent()).trim(), 'The switch didn’t go through');
  const said = await result.textContent();
  assert.match(said, /BirdNET-Pi Enhanced runs this station, as before/);
  assert.match(said, /The microphone gave no sound, so BirdNET-Pi Enhanced was started again as it was\./);
  assert.deepEqual(await page.locator('#wrennieSteps li:visible').evaluateAll(items => items.map(item => item.dataset.step)), ['takeover']);
  idle();
  assert.match(wrennieCalled(), /^uid=0\nasked=over --pick --data \/var\/lib\/wrennie-stand-in --user birdnet\n$/);

  // With a Wrennie that takes over and answers, the page opens it by itself.
  wrennieInstalled('ok');
  const wrennie = http.createServer((request, response) => {
    response.writeHead(request.url === '/api/v2/health' ? 200 : 404, {'Content-Type': 'application/json'});
    response.end('{"status": "ok"}');
  });
  await new Promise(resolve => wrennie.listen(8391, '127.0.0.1', resolve));
  t.after(() => wrennie.close());
  await page.locator('#wrennieAfter a').click();
  await back.waitFor();
  await sayYes();
  await page.waitForURL(base + '/', {timeout: 60000});
  idle();
  assert.match(wrennieCalled(), /^uid=0\nasked=over --pick --data \/var\/lib\/wrennie-stand-in --user birdnet\n$/);
});

test('without the owner\'s sign-in the page isn\'t shown', {skip}, async t => {
  // (A browser asks for the sign-in here. One with nobody to ask gives up, which is as good.)
  const page = await station(t, {signedIn: false});
  let status = 0;
  try {
    status = (await page.goto(base + '/?view=Wrennie')).status();
  } catch (error) {
    assert.match(String(error), /ERR_INVALID_AUTH_CREDENTIALS/);
  }
  assert.ok(status === 0 || status === 401, 'asked to sign in, got ' + status);
  assert.equal(await page.locator('#wrenniePage').count(), 0);
  assert.equal(await page.locator('#wrennieStart').count(), 0);
});
