// The bird page's "Score it needs", with its real markup and code; every request is answered here.
// Run: BIRDNET_TEST_BROWSER=chrome node --test tests/test_bird_score_ui.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const {chromium} = require('playwright');
const root = path.resolve(__dirname, '..');
const read = file => fs.readFileSync(path.join(root, file), 'utf8');
let browser;

test.before(async () => {
  browser = await chromium.launch({headless: true, channel: process.env.BIRDNET_TEST_BROWSER || undefined});
});
test.after(async () => { if (browser) await browser.close(); });

const detail = own => ({
  common_name: 'Great Blue Heron', scientific_name: 'Ardea herodias', total_detections: 0, first_seen: null, last_seen: null,
  best_confidence: 0, station_score: 0.7, best_recording: null, purged_best: null, hourly_pattern: Array(24).fill(0), calendar: {},
  prefs: own === undefined ? null : {favorite: 0, muted: 0, notify_mode: 'default', custom_threshold: own},
  recent_visits: [], note_count: 0, info_url: 'https://example.test/', info_title: 'Guide', wikipedia_url: 'https://example.test/'
});

async function open(t, own, answer) {
  const context = await browser.newContext({serviceWorkers: 'block'});
  t.after(() => context.close());
  const sent = [];
  const body = read('scripts/bird.php').replace(/<\?php echo h\(\$bird_sci\); \?>/g, 'Ardea herodias').replace(/<\?php[\s\S]*?\?>/g, '');
  await context.route('**/*', async route => {
    const url = new URL(route.request().url());
    if (url.pathname === '/') return route.fulfill({contentType: 'text/html', body: '<!doctype html><meta charset="utf-8"><link rel="stylesheet" href="/style.css"><link rel="stylesheet" href="/pages.css"><script>window.BIRDNET_UNITS = {};</script>' + body});
    if (url.pathname === '/style.css') return route.fulfill({contentType: 'text/css', body: read('homepage/style.css')});
    if (url.pathname === '/pages.css') return route.fulfill({contentType: 'text/css', body: read('homepage/static/css/pages.css')});
    if (url.pathname.endsWith('/species/detail')) return route.fulfill({json: detail(own)});
    if (url.pathname.endsWith('/species/prefs')) {
      sent.push(route.request().postDataJSON());
      return answer ? answer(route) : route.fulfill({json: {prefs: {favorite: 0, muted: 0, custom_threshold: sent.at(-1).custom_threshold}}});
    }
    if (url.pathname.endsWith('/notes')) return route.fulfill({json: {notes: []}});
    return route.fulfill({status: 404, body: ''});
  });
  const page = await context.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  t.after(() => assert.deepEqual(errors, []));
  await page.goto('http://station.test/');
  await page.getByRole('heading', {name: 'Great Blue Heron'}).waitFor();
  return {page, sent, score: page.getByLabel('Score a detection of this bird needs'), said: page.locator('#birdActionResult')};
}

test('a bird starts with the score the others need, gets one of its own, and gives it back', async t => {
  const {page, sent, score, said} = await open(t);
  assert.equal(await score.locator('option:checked').innerText(), 'Same as the others (0.70)');
  assert.deepEqual(await score.locator('option').allInnerTexts(),
    ['Same as the others (0.70)', '0.50', '0.55', '0.60', '0.65', '0.70', '0.75', '0.80', '0.85', '0.90', '0.95']);
  await score.selectOption('0.85');
  await said.getByText('this bird needs a score of 0.85').waitFor();
  await score.selectOption('');
  await said.getByText('the same score as the others again').waitFor();
  assert.deepEqual(sent, [{sci_name: 'Ardea herodias', custom_threshold: 0.85}, {sci_name: 'Ardea herodias', custom_threshold: null}]);
  assert.equal(await page.locator('.bird-stat-label').first().innerText().then(s => s.toLowerCase()), 'detections');
});

test('one set to something between is shown as it is', async t => {
  const {score} = await open(t, 0.82);
  assert.equal(await score.locator('option:checked').innerText(), '0.82');
});

test('one that could not be saved goes back to what it was, and says why', async t => {
  const {score, said} = await open(t, 0.8, route => route.fulfill({status: 401, body: ''}));
  await score.selectOption('0.9');
  await said.getByText('Sign in required').waitFor();
  assert.equal(await score.locator('option:checked').innerText(), '0.80');
});
