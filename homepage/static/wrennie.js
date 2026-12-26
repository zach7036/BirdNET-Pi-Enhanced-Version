// Wrennie, the next version of BirdNET-Pi Enhanced: the notice on every page, and the "Move to
// Wrennie" page (scripts/wrennie.php). Nothing here decides anything about the station: it asks
// scripts/wrennie_api.php, shows the answer, and starts the move only when its owner presses the button.
(function () {
  'use strict';
  const NOTICE_KEY = 'wrennie-notice-until';
  const DAY = 86400000;

  function putNoticeAway(days) {
    const notice = document.getElementById('wrennieNotice');
    // (The way back to a Wrennie that is installed is put away apart from the invitation to move.)
    const key = (notice && notice.dataset.key) || NOTICE_KEY;
    try { localStorage.setItem(key, String(Date.now() + days * DAY)); } catch (e) { /* private mode */ }
    if (notice) notice.hidden = true;
  }

  // -- the notice -------------------------------------------------------------------------------
  const later = document.getElementById('wrennieNoticeLater');
  if (later) later.addEventListener('click', function () { putNoticeAway(30); });

  // -- the page ---------------------------------------------------------------------------------
  const page = document.getElementById('wrenniePage');
  if (!page) return;
  const api = page.dataset.api;
  const el = function (id) { return document.getElementById(id); };
  const verdict = el('wrennieVerdict');
  const share = el('wrennieShare');
  const shareOk = el('wrennieShareOk');
  const startButton = el('wrennieStart');
  const retryButton = el('wrennieRetry');
  const stands = el('wrennieStands');
  const grid = page.querySelector('.wrennie-grid');
  const lede = page.querySelector('.wrennie-lede');
  const ledeText = lede.textContent;
  const heading = page.querySelector('.wrennie-head h2');
  const headingText = heading.textContent;
  const ORDER = ['download', 'install', 'history', 'model', 'start', 'takeover', 'ready'];
  let found = null;        // what the last look at this Pi found
  let code = '';           // the setup code Wrennie will ask for: handed over when it opens
  let port = 8390;
  let lastStep = 'download';
  let startedAt = 0;
  let lostSince = 0;       // when the station's pages stopped answering (Enhanced stops as Wrennie takes over)
  let timer = null;
  // Wrennie is installed on this Pi already (its owner went back to Enhanced): the page offers the
  // way back to it. The port is the one its own pages answer on.
  const herePort = Number(page.dataset.herePort) || 0;
  const back = herePort > 0;
  if (back) port = herePort;

  async function ask(action, method, body) {
    const response = await fetch(api + '?action=' + action, {
      method: method || 'GET', credentials: 'same-origin', cache: 'no-store',
      headers: Object.assign({'X-Requested-With': 'XMLHttpRequest'}, body ? {'Content-Type': 'application/x-www-form-urlencoded'} : {}),
      body: body || undefined
    });
    if (!response.ok) { const error = new Error('http ' + response.status); error.status = response.status; throw error; }
    return response.json();
  }

  function gb(mb) {
    const value = mb / 1024;
    return value >= 10 ? String(Math.round(value)) : value.toFixed(1).replace(/\.0$/, '');
  }

  function say(target, kind, title, lines) {
    target.className = 'wrennie-verdict wrennie-' + kind;
    target.textContent = '';
    if (kind === 'wait') {
      const spinner = document.createElement('span');
      spinner.className = 'wrennie-spinner';
      spinner.setAttribute('aria-hidden', 'true');
      target.appendChild(spinner);
    }
    const box = document.createElement('div');
    const strong = document.createElement('strong');
    strong.textContent = title;
    box.appendChild(strong);
    (lines || []).forEach(function (line) {
      if (!line) return;
      const p = document.createElement('p');
      p.textContent = line;
      box.appendChild(p);
    });
    target.appendChild(box);
    target.hidden = false;
  }

  function ready() {
    startButton.disabled = !found || !found.can || (found.share && !shareOk.checked);
  }

  function showCheck(data) {
    found = data;
    share.hidden = true;
    grid.hidden = false;
    lede.textContent = ledeText;
    heading.textContent = headingText;
    stands.parentElement.hidden = false;
    retryButton.hidden = true;
    startButton.hidden = false;
    startButton.textContent = 'Move this station to Wrennie';
    stands.textContent = 'Nothing changes until you press the button.';
    if (!data.can) {
      // (The installer's reasons follow its own "Stopped:", so they start small.)
      const why = data.why ? data.why.charAt(0).toUpperCase() + data.why.slice(1) : '';
      startButton.hidden = true;
      retryButton.hidden = false;
      if (data.asked === false) {
        say(verdict, 'unsure', 'This Pi couldn’t be looked at just now', [why, 'BirdNET-Pi Enhanced carries on as it is.']);
        stands.textContent = '';
      } else {
        // A Pi that is too small stays too small: what moving would bring isn't dangled before its
        // owner, there is nothing to look at again, and the notice needn't come back.
        const never = data.code === 'memory' || data.code === 'system';
        say(verdict, 'no', never ? 'This Pi can’t run Wrennie' : 'This Pi can’t run Wrennie as it is', [why]);
        stands.textContent = /carries on as it is/.test(why) ? '' : 'BirdNET-Pi Enhanced carries on as it is.';
        if (never) {
          retryButton.hidden = true;
          grid.hidden = true;
          el('wrennieLook').hidden = true;
          heading.textContent = 'Wrennie';
          lede.textContent = 'Wrennie is the new app from the maker of BirdNET-Pi Enhanced.';
          stands.parentElement.hidden = !stands.textContent;
          putNoticeAway(3650);
        }
      }
      ready();
      return;
    }
    const pi = (data.board || 'This Pi') + (data.memory_mb ? ', with ' + gb(data.memory_mb) + ' GB of memory' : '');
    const model = data.model === 'light'
      ? 'It will listen with the light build of the BirdNET model V3.0 (a download of about ' + data.model_mb + ' MB): smaller and quicker, and a little less sure of what it hears.'
      : 'It will listen with the full BirdNET model V3.0 (a download of about ' + data.model_mb + ' MB).';
    const history = data.history ? '' : 'Your history can’t come over just yet: the disk needs about ' + data.history_short_mb
      + ' MB more room. It can be brought over later, from Wrennie’s Settings.';
    if (data.already) {
      say(verdict, 'yes', 'Wrennie already runs this station', []);
      startButton.hidden = true;
      stands.textContent = '';
    } else if (data.move) {
      say(verdict, 'yes', 'Yes, this Pi can run Wrennie', [pi + '.', model, history]);
    } else {
      const why = data.stays === 'cameras'
        ? 'Enhanced listens to camera streams here, and their passwords can’t be brought over. So Wrennie is installed beside Enhanced, which carries on. You then add the cameras in Wrennie and switch over there.'
        : 'No microphone was found on this Pi for Wrennie to take over. So Wrennie is installed beside Enhanced, which carries on. With a microphone plugged in, you switch over in Wrennie.';
      say(verdict, 'unsure', 'This Pi can run Wrennie, but Wrennie can’t take over by itself yet', [why, model, history]);
      startButton.textContent = 'Install Wrennie beside Enhanced';
    }
    if (data.share && !data.already) {
      const amount = gb(data.share_mb);
      el('wrennieShareText').textContent = 'This Pi’s disk is nearly full, and Enhanced keeps it under ' + data.purge
        + '% full by deleting its oldest recordings. Making room for Wrennie means it deletes about ' + amount + ' GB more of them.'
        + ' Only the sound goes: every detection stays in your history.'
        + (data.protects ? ' Protected recordings (' + data.protects + ') are never deleted.' : '')
        + ' Check this box to allow it.';
      shareOk.checked = false;
      share.hidden = false;
      stands.textContent = 'Nothing changes until you check the box and press the button.';
    }
    ready();
  }

  async function look() {
    say(verdict, 'wait', 'Looking at this Pi…', ['Nothing is changed by looking.']);
    retryButton.hidden = true;
    startButton.disabled = true;
    try {
      const data = await ask('check');
      if (data.moving) { showProgress(); poll(); return; }
      showCheck(data);
    } catch (e) {
      found = null;
      say(verdict, 'unsure', 'This Pi couldn’t be looked at just now', ['The station didn’t answer. BirdNET-Pi Enhanced carries on as it is.']);
      startButton.hidden = true;
      retryButton.hidden = false;
      stands.textContent = '';
    }
  }

  // -- moving -----------------------------------------------------------------------------------

  function showProgress() {
    el('wrennieIntro').hidden = true;
    el('wrennieProgress').hidden = false;
  }

  function showSteps(step, state) {
    const at = Math.max(0, ORDER.indexOf(step === 'setup' ? 'history' : step));
    el('wrennieSteps').querySelectorAll('li').forEach(function (item) {
      const index = ORDER.indexOf(item.dataset.step);
      item.className = index < at ? 'wrennie-done' : index === at && state === 'running' ? 'wrennie-now' : index === at && state === 'failed' ? 'wrennie-stopped' : '';
      if (index === at && state === 'running') item.setAttribute('aria-current', 'step'); else item.removeAttribute('aria-current');
    });
  }

  function minutes() {
    if (!startedAt) return '';
    const m = Math.floor((Date.now() / 1000 - startedAt) / 60);
    return m < 1 ? '' : ' ' + m + (m === 1 ? ' minute' : ' minutes') + ' so far.';
  }

  function wrennieAt(path) {
    // (A Wrennie that is switched back to was set up long ago: it opens at its front page.)
    if (back) return '/';
    return path + (code ? '#code=' + encodeURIComponent(code) : '');
  }

  // Wrennie's own address, which is plain http. This page's name for the Pi does for it, unless the page
  // is open at an address that is passed on to it (https, Tailscale's): that has no such port, so the
  // Pi's name on the home network is used.
  function wrennieOwn(path) {
    const passedOn = location.protocol === 'https:' || /\.ts\.net$/i.test(location.hostname);
    const home = (page.dataset.host || '').split('.')[0];
    return 'http://' + (passedOn && home ? home + '.local' : location.hostname) + ':' + port + path;
  }

  function after(label, href) {
    const box = el('wrennieAfter');
    box.textContent = '';
    const link = document.createElement('a');
    link.className = 'wrennie-button';
    link.href = href;
    link.textContent = label;
    box.appendChild(link);
    box.hidden = false;
  }

  function showLog(text) {
    if (!text) return;
    el('wrennieLog').textContent = text;
    el('wrennieLogWrap').hidden = false;
  }

  function show(status) {
    if (status.code) {
      code = status.code;
      el('wrennieCode').querySelector('strong').textContent = code;
      el('wrennieCode').hidden = false;
    }
    if (status.port) port = status.port;
    if (status.started) startedAt = status.started;
    if (status.step) lastStep = status.step;
    const note = el('wrennieProgressNote');
    const result = el('wrennieResult');
    if (back && status.state === 'running') {
      showSteps('takeover', 'running');
      note.textContent = 'Enhanced is finishing what it had recorded. Then Wrennie takes over, and this page opens it by itself.' + minutes();
      return true;
    }
    if (back && status.state !== 'done') {
      showSteps('takeover', 'failed');
      el('wrennieProgressTitle').textContent = 'The switch didn’t go through';
      note.textContent = '';
      say(result, 'no', 'BirdNET-Pi Enhanced runs this station, as before', [status.message || 'The switch stopped before it was done.']);
      after('Back to the start', '?view=Wrennie');
      showLog(status.log);
      return false;
    }
    if (status.state === 'running') {
      showSteps(lastStep, 'running');
      note.textContent = (lastStep === 'takeover'
        ? 'Enhanced is finishing what it had recorded. Then Wrennie takes over, and this page opens it by itself.'
        : 'Keep this page open. Enhanced keeps listening until the last step.') + minutes();
      return true;
    }
    if (status.state === 'done') {
      showSteps('ready', 'done');
      note.textContent = 'Wrennie runs this station now. Opening it…';
      location.replace(wrennieAt('/setup'));
      return false;
    }
    if (status.state === 'beside') {
      showSteps('takeover', 'failed');
      el('wrennieProgressTitle').textContent = 'Wrennie is installed. Enhanced still runs this station';
      note.textContent = '';
      say(result, 'unsure', 'Wrennie couldn’t take over by itself', [status.message || '', 'Nothing of Enhanced’s was changed, and it is listening as before. You finish the move in Wrennie: Settings, then Advanced.']);
      after('Open Wrennie', wrennieOwn(wrennieAt('/setup')));
      showLog(status.log);
      return false;
    }
    showSteps(lastStep, 'failed');
    el('wrennieProgressTitle').textContent = 'The move didn’t go through';
    note.textContent = '';
    say(result, 'no', 'BirdNET-Pi Enhanced runs this station, as before', [status.message || 'The move stopped before it was done.']);
    after('Back to the start', '?view=Wrennie');
    showLog(status.log);
    return false;
  }

  async function wrennieAnswers() {
    try {
      const response = await fetch('/api/v2/health', {cache: 'no-store'});
      return response.ok && (response.headers.get('content-type') || '').indexOf('json') !== -1;
    } catch (e) { return false; }
  }

  async function poll() {
    clearTimeout(timer);
    let again = true;
    try {
      const status = await ask('progress');
      lostSince = 0;
      if (status.state === 'none') { el('wrennieProgress').hidden = true; if (back) showBack(); else { el('wrennieIntro').hidden = false; look(); } return; }
      again = show(status);
    } catch (e) {
      // Enhanced's pages stop answering as Wrennie takes over: Wrennie then answers at this address.
      if (await wrennieAnswers()) { location.replace(wrennieAt('/setup')); return; }
      if (e.status === 401 || e.status === 403) {
        el('wrennieProgressNote').textContent = 'This browser is no longer signed in to BirdNET-Pi Enhanced. Reload this page to sign in again: the move carries on meanwhile.';
        timer = setTimeout(poll, 5000);
        return;
      }
      if (!lostSince) lostSince = Date.now();
      const note = el('wrennieProgressNote');
      if (Date.now() - lostSince < 10 * 60000) {
        showSteps('takeover', 'running');
        note.textContent = 'Enhanced has stopped, and Wrennie is taking over. This page opens Wrennie by itself.' + minutes();
      } else {
        note.textContent = 'This page has lost touch with the station. Try opening ' + location.protocol + '//' + location.host
          + '/ in a minute. If BirdNET-Pi Enhanced’s pages open, the move didn’t go through and Enhanced runs the station as before.';
      }
    }
    if (again) timer = setTimeout(poll, 2000);
  }

  async function start() {
    const beside = found && !found.move;
    const question = beside
      ? {title: 'Install Wrennie beside Enhanced', message: 'Wrennie is installed on this Pi. Enhanced carries on running the station until you switch over in Wrennie.', confirmText: 'Install Wrennie'}
      : {title: 'Move this station to Wrennie', message: 'Enhanced is stopped (never removed), and Wrennie takes over the microphone and this address. You can go back from Wrennie’s Settings.', confirmText: 'Move to Wrennie'};
    let ok;
    try {
      ok = window.BirdNETUI && typeof BirdNETUI.confirmAction === 'function'
        ? await BirdNETUI.confirmAction(Object.assign({danger: false}, question)) : window.confirm(question.message);
    } catch (e) { ok = window.confirm(question.message); }
    if (!ok) return;
    startButton.disabled = true;
    try {
      const answer = await ask('start', 'POST', 'share=' + (found && found.share && shareOk.checked ? '1' : '0'));
      if (!answer.started) throw new Error('not started');
      startedAt = Math.floor(Date.now() / 1000);
      showProgress();
      showSteps('download', 'running');
      el('wrennieProgressTitle').focus();
      timer = setTimeout(poll, 1500);
    } catch (e) {
      say(verdict, 'no', 'The move couldn’t be started', ['Nothing was changed. BirdNET-Pi Enhanced carries on as it is.']);
      ready();
    }
  }

  // -- switching back to a Wrennie that is installed already ---------------------------------------

  function showBack() {
    el('wrennieIntro').hidden = true;
    el('wrennieBack').hidden = false;
    el('wrennieLook').hidden = true;  // (the real one is a button away)
    heading.textContent = 'Switch back to Wrennie';
    page.querySelector('.wrennie-kicker').textContent = 'Wrennie is installed on this Pi';
    lede.textContent = 'BirdNET-Pi Enhanced is running the station just now. Wrennie can take over again whenever you like, and you can come back here the same way.';
    el('wrennieOpen').href = wrennieOwn('/');
  }

  function showSwitching() {
    el('wrennieBack').hidden = true;
    showProgress();
    el('wrennieProgressTitle').textContent = 'Switching back to Wrennie';
    // (Nothing is downloaded or brought over: the one step is Wrennie taking over.)
    el('wrennieSteps').querySelectorAll('li').forEach(function (item) { item.hidden = item.dataset.step !== 'takeover'; });
    showSteps('takeover', 'running');
  }

  async function switchBack() {
    const question = {title: 'Switch back to Wrennie', message: 'Enhanced is stopped (never removed), and Wrennie takes over the microphone and this address. You can go back from Wrennie’s Settings.', confirmText: 'Switch to Wrennie'};
    let ok;
    try {
      ok = window.BirdNETUI && typeof BirdNETUI.confirmAction === 'function'
        ? await BirdNETUI.confirmAction(Object.assign({danger: false}, question)) : window.confirm(question.message);
    } catch (e) { ok = window.confirm(question.message); }
    if (!ok) return;
    const button = el('wrennieSwitch');
    button.disabled = true;
    try {
      const answer = await ask('switch', 'POST', 'go=1');
      if (!answer.started) throw new Error('not started');
      startedAt = Math.floor(Date.now() / 1000);
      showSwitching();
      el('wrennieProgressTitle').focus();
      timer = setTimeout(poll, 1500);
    } catch (e) {
      say(el('wrennieBackSaid'), 'no', 'The switch couldn’t be started', ['Nothing was changed. BirdNET-Pi Enhanced carries on as it is.']);
      button.disabled = false;
    }
  }

  shareOk.addEventListener('change', ready);
  startButton.addEventListener('click', start);
  retryButton.addEventListener('click', look);
  el('wrennieSwitch').addEventListener('click', switchBack);

  // A move already under way (the page was opened again): straight to how it is going.
  ask('progress').then(function (status) {
    if (status.state === 'running') {
      if (back) showSwitching(); else showProgress();
      show(status);
      timer = setTimeout(poll, 2000);
    } else if (back) showBack(); else look();
  }).catch(function () { if (back) showBack(); else look(); });
})();
