// The pages' own scripts, in a real browser, that change something: which recording "Change species"
// changes, and that the Live page's switches, the test message and the species lists ask the way the
// station answers. EVERY request is intercepted; no PHP is executed.
// Run: BIRDNET_TEST_BROWSER=chrome node --test tests/test_own_page_ui.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const {chromium} = require('playwright');
const root = process.env.BIRDNET_TEST_ROOT || path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8').replaceAll('\r\n', '\n');
const LABELS = ['Turdus migratorius_American Robin', 'Cyanocitta cristata_Blue Jay', 'Corvus corax_Common Raven'];
let browser;

test.before(async () => {
  browser = await chromium.launch({headless: true, channel: process.env.BIRDNET_TEST_BROWSER || undefined});
});
test.after(async () => { if (browser) await browser.close(); });

// The page's script from one line of it up to another, with what PHP writes into it given here
function script(file, from, to, php = {}) {
  const text = read(file);
  let part = text.slice(text.indexOf(from), text.indexOf(to, text.indexOf(from)));
  assert.ok(text.includes(from) && part.length, `${file}: ${from}`);
  for (const [code, value] of Object.entries(php)) part = part.replaceAll(code, value);
  assert.ok(!part.includes('<?php'), `${file}: PHP left in the script`);
  return part;
}

async function open(t, body, code) {
  const context = await browser.newContext({serviceWorkers: 'block'});
  const state = {asked: [], errors: [], questions: []};
  t.after(async () => {
    await context.close();
    assert.deepEqual(state.errors, [], 'no uncaught browser errors');
  });
  await context.route('**/*', route => {
    const req = route.request();
    const url = new URL(req.url());
    if (url.pathname === '/') return route.fulfill({contentType: 'text/html', body: `<!doctype html><body>${body}<script>${code}</script>`});
    if (url.search === '?getlabels=true') return route.fulfill({contentType: 'application/json', body: JSON.stringify(LABELS)});
    state.asked.push({method: req.method(), path: url.pathname, query: Object.fromEntries(url.searchParams),
      sent: Object.fromEntries(new URLSearchParams(req.postData() || '')), own: req.headers()['x-requested-with']});
    return route.fulfill({contentType: 'text/plain', body: 'OK'});
  });
  const page = await context.newPage();
  page.on('pageerror', error => state.errors.push(String(error)));
  page.on('dialog', dialog => { state.questions.push(dialog.message()); return dialog.accept(); });
  await page.goto('https://station.test/');
  return {page, state};
}

const change = () => script('scripts/play.php', 'function changeDetection(', '</script>');
const FIRST = '2026-12-01/American_Robin/American_Robin-81-2026-12-01-birdnet-06:00:00.mp3';
const SECOND = '2026-12-02/Blue_Jay/Blue_Jay-77-2026-12-02-birdnet-07:00:00.mp3';

test('after a cancel, "Change species" changes the recording it was opened for', async t => {
  const {page, state} = await open(t, '', change());
  await page.evaluate(name => changeDetection(name), FIRST);
  await page.click('#cancelButton');
  await page.waitForSelector('#labelDropdown', {state: 'hidden'});
  await page.evaluate(name => changeDetection(name), SECOND);
  await page.waitForSelector('#labelDropdown', {state: 'visible'});
  await page.waitForFunction(count => document.querySelectorAll('#labelDropdown option').length >= count, LABELS.length);
  const listed = await page.locator('#labelDropdown option').count();
  await page.selectOption('#labelDropdown', LABELS[2]);
  await page.waitForFunction(() => !document.querySelector('#labelDropdown') || document.querySelector('#myModal').style.display === 'none');
  await page.waitForLoadState('networkidle');
  assert.deepEqual(state.asked.map(({query, own}) => ({...query, own})), [{changefile: SECOND, newname: LABELS[2], own: 'XMLHttpRequest'}]);
  assert.equal(listed, LABELS.length, 'each bird once in the list');
  assert.ok(state.questions[0].includes(SECOND.split('/').pop()), 'the question names the recording: ' + state.questions[0]);
});

test('a click beside the box closes it, and the search still finds a bird', async t => {
  const {page, state} = await open(t, '<style>.modal{position:fixed;inset:0}.modal-content{margin:200px}</style>', change());
  await page.evaluate(name => changeDetection(name), FIRST);
  await page.waitForSelector('#labelDropdown');
  await page.mouse.click(5, 5);
  await page.waitForSelector('#labelDropdown', {state: 'hidden'});
  await page.evaluate(name => changeDetection(name), SECOND);
  await page.locator('#filterInput').pressSequentially('jay');
  assert.deepEqual(await page.locator('#labelDropdown option').allTextContents(), [LABELS[1]]);
  assert.deepEqual(state.asked, []);
});

test('a switch on the Live page sends its own setting and nothing else', async t => {
  const code = script('scripts/spectrogram.php', '// Changes one setting of the live audio', '\nfunction initialize(',
    {'<?php echo $page_key; ?>': 'this-sessions-key', '<?php echo $FREQSHIFT_RECONNECT_DELAY; ?>': '10'});
  const {page, state} = await open(t, '<img id="livestream_freqshift_spinner"><audio id="player"></audio>' +
    '<script>HTMLMediaElement.prototype.play = () => Promise.resolve();</script>', code);
  await page.evaluate(() => toggleFreqshift(true));
  await page.evaluate(() => changeLiveSetting(new XMLHttpRequest(), 'rtsp_stream_to_livestream', '1'));
  await page.waitForTimeout(300);
  const saved = state.asked.filter(ask => ask.path === '/views.php').map(({method, query, sent}) => ({method, query, sent}));
  assert.deepEqual(saved, [
    {method: 'POST', query: {view: 'Advanced'}, sent: {submit: 'live', key: 'this-sessions-key', activate_freqshift_in_livestream: 'true'}},
    {method: 'POST', query: {view: 'Advanced'}, sent: {submit: 'live', key: 'this-sessions-key', rtsp_stream_to_livestream: '1'}}]);
});

test('the test message is asked for by the page itself, with every letter of it', async t => {
  const code = script('scripts/config.php', 'function sendTestNotification(', '</script>');
  const {page, state} = await open(t, '<div id="testsuccessmsg"></div><input name="apprise_notification_title" value="A & B #1">' +
    '<textarea name="apprise_notification_body">$comname + more</textarea><textarea name="apprise_input">ntfys://topic?a=1&amp;b=2</textarea>' +
    '<button onclick="sendTestNotification(this)">Test</button>', code);
  await page.click('button');
  await page.waitForFunction(() => document.getElementById('testsuccessmsg').textContent.includes('Test sent!'));
  assert.deepEqual(state.asked, [{method: 'POST', path: '/scripts/config.php', query: {}, own: 'XMLHttpRequest',
    sent: {sendtest: 'true', apprise_notification_title: 'A & B #1', apprise_notification_body: '$comname + more', apprise_config: 'ntfys://topic?a=1&b=2'}}]);
});

// (The other form on two of them only opens a page.)
test('every form that saves settings is sent as a form of the station\'s own', () => {
  for (const [file, forms] of [['scripts/config.php', 1], ['scripts/advanced.php', 1], ['scripts/species_list.php', 2]]) {
    const found = [...read(file).matchAll(/<form (?!action="\.\.\/index\.php")[^\n]*method="(\w+)"[^\n]*\n\s*(<input type="hidden" name="key" value="<\?php echo own_page_key\(\); \?>">)?/g)];
    assert.equal(found.length, forms, file);
    for (const form of found) assert.ok(form[1] === 'POST' && form[2], `${file}: ${form[0]}`);
  }
  // Nothing on a page asks for a change by a plain address any more
  for (const file of fs.readdirSync(path.join(root, 'scripts')).filter(name => name.endsWith('.php') && !name.startsWith('adminer'))) {
    assert.ok(!/view=(Settings|Advanced)&submit=|[?&]submit=advanced/.test(read('scripts/' + file)), file);
  }
});
