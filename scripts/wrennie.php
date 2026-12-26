<?php
// The "Move to Wrennie" page: what Wrennie is, what moving does, whether this Pi can run it, and
// the button that moves the station. Shown inside views.php (view "Wrennie", the owner's sign-in).
// The words are here; what the station answers comes from scripts/wrennie_api.php, and the page's
// behaviour is homepage/static/wrennie.js (loaded, with its styles, by views.php for every page).
$wrennie_host = preg_replace('/[^A-Za-z0-9.\-]/', '', (string)gethostname());
// Wrennie installed on this Pi already (its owner went back to Enhanced): the page is the way back
// to it, with nothing to download and nothing to bring over.
require_once __DIR__ . '/wrennie_here.php';
$wrennie_back = wrennie_here();
?>
<div class="wrennie-page" id="wrenniePage" data-api="scripts/wrennie_api.php" data-host="<?php echo h($wrennie_host); ?>" data-here-port="<?php echo $wrennie_back === null ? '' : (int)$wrennie_back['port']; ?>">
  <header class="wrennie-head">
    <span class="wrennie-mark" aria-hidden="true">
      <svg viewBox="210 240 875 800" focusable="false">
        <path fill-rule="evenodd" d="M228 818 L669 329 C714 279 766 255 821 255 C893 255 956 302 974 373 L1069 402 L974 457 L974 583 C974 709 894 818 785 818 L785 615 L590 818 Z M900 391 A33.5 33.5 0 1 0 833 391 A33.5 33.5 0 1 0 900 391 Z"/>
        <path d="M590 818 H785 L610 1024 H414 Z"/>
      </svg>
    </span>
    <div>
      <p class="wrennie-kicker">The next version of BirdNET-Pi Enhanced</p>
      <h2>Move this station to Wrennie</h2>
      <p class="wrennie-lede">Wrennie is the new app from the maker of BirdNET-Pi Enhanced. It takes over this station, on this Pi, with everything you have collected so far.</p>
    </div>
    <a id="wrennieLook" class="wrennie-button wrennie-look" href="https://zach7036.github.io/wrennie/" target="_blank" rel="noopener" aria-label="See what Wrennie looks like (opens in a new tab)">See what Wrennie looks like <span aria-hidden="true">&#8599;</span></a>
  </header>

  <section id="wrennieBack" class="wrennie-card wrennie-decide" hidden>
    <h3>Wrennie is already on this Pi</h3>
    <p>BirdNET-Pi Enhanced is running the station just now. Wrennie is installed beside it, with its history as you left it. Switching back takes a few minutes, and nothing is downloaded.</p>
    <ol class="wrennie-list">
      <li>Enhanced finishes what it had recorded, and is stopped. It is never removed.</li>
      <li>Wrennie tries the microphone. If it hears nothing, Enhanced is started again as it was.</li>
      <li>Wrennie takes over the microphone and this address, and this page opens it by itself.</li>
    </ol>
    <div id="wrennieBackSaid" class="wrennie-verdict" role="alert" hidden></div>
    <div class="wrennie-actions">
      <button type="button" id="wrennieSwitch" class="wrennie-button">Switch back to Wrennie</button>
      <a id="wrennieOpen" class="wrennie-button wrennie-quiet" href="#">Open Wrennie without switching</a>
      <p class="wrennie-small">Nothing changes until you press the button. Going back to Enhanced again is in Wrennie&rsquo;s Settings, under Advanced.</p>
    </div>
  </section>

  <div id="wrennieIntro">
    <div class="wrennie-grid">
      <section class="wrennie-card">
        <h3>What you get</h3>
        <ul class="wrennie-list">
          <li><strong>Still BirdNET, in its newer version.</strong> Wrennie listens with the BirdNET model V3.0. Enhanced uses V2.4.</li>
          <li><strong>Everything comes with you.</strong> Every detection since your first day, your settings and your recordings.</li>
          <li><strong>A new design,</strong> made for phones as well as computers.</li>
          <li><strong>You can go back.</strong> Enhanced is stopped, never removed.</li>
        </ul>
      </section>
      <section class="wrennie-card">
        <h3>What happens when you move</h3>
        <ol class="wrennie-list">
          <li>Wrennie and the BirdNET model V3.0 are downloaded to this Pi.</li>
          <li>Your history, settings and recordings are brought over. Nothing of Enhanced&rsquo;s is changed.</li>
          <li>Wrennie tries the microphone. If it hears nothing, Enhanced is started again as it was.</li>
          <li>Enhanced is stopped, and Wrennie opens at this same address.</li>
        </ol>
      </section>
      <section class="wrennie-card">
        <h3>Good to know</h3>
        <ul class="wrennie-list">
          <li>Enhanced keeps listening until the last step. Then the station is quiet for a few minutes while Wrennie takes over.</li>
          <li>Going back is in Wrennie&rsquo;s Settings, under Advanced. While Wrennie runs the station, Enhanced records nothing, so its own history has a gap for that time.</li>
          <li>A few of Enhanced&rsquo;s tools have no counterpart in Wrennie. When Wrennie first opens, it lists what came over and what didn&rsquo;t.</li>
        </ul>
      </section>
    </div>

    <section class="wrennie-card wrennie-decide">
      <h3>Can this Pi run Wrennie?</h3>
      <div id="wrennieVerdict" class="wrennie-verdict wrennie-wait" role="status" aria-live="polite">
        <span class="wrennie-spinner" aria-hidden="true"></span>
        <div><strong>Looking at this Pi&hellip;</strong><p>Nothing is changed by looking.</p></div>
      </div>
      <label id="wrennieShare" class="wrennie-share" hidden>
        <input type="checkbox" id="wrennieShareOk">
        <span id="wrennieShareText"></span>
      </label>
      <div class="wrennie-actions">
        <button type="button" id="wrennieStart" class="wrennie-button" disabled>Move this station to Wrennie</button>
        <button type="button" id="wrennieRetry" class="wrennie-button wrennie-quiet" hidden>Look again</button>
        <p id="wrennieStands" class="wrennie-small">Nothing changes until you press the button.</p>
      </div>
      <noscript><p class="wrennie-small">This page needs JavaScript to look at the Pi and to move the station.</p></noscript>
    </section>
  </div>

  <section id="wrennieProgress" class="wrennie-card wrennie-progress" hidden>
    <h3 id="wrennieProgressTitle" tabindex="-1">Moving this station to Wrennie</h3>
    <p id="wrennieProgressNote" class="wrennie-small" role="status" aria-live="polite">Keep this page open. Enhanced keeps listening until the last step.</p>
    <ol class="wrennie-steps" id="wrennieSteps">
      <li data-step="download"><span class="wrennie-dot" aria-hidden="true"></span><span>Downloading Wrennie</span></li>
      <li data-step="install"><span class="wrennie-dot" aria-hidden="true"></span><span>Installing Wrennie</span></li>
      <li data-step="history"><span class="wrennie-dot" aria-hidden="true"></span><span>Bringing over your history, settings and recordings<small>This can take several minutes with a long history. It&rsquo;s normal for it to stay on this step for a while.</small></span></li>
      <li data-step="model"><span class="wrennie-dot" aria-hidden="true"></span><span>Downloading the BirdNET model V3.0</span></li>
      <li data-step="start"><span class="wrennie-dot" aria-hidden="true"></span><span>Starting Wrennie</span></li>
      <li data-step="takeover"><span class="wrennie-dot" aria-hidden="true"></span><span>Trying the microphone and taking over</span></li>
    </ol>
    <p id="wrennieCode" class="wrennie-small" hidden>If Wrennie asks for a setup code, it is <strong></strong>. This page hands it over for you.</p>
    <div id="wrennieResult" class="wrennie-verdict" role="alert" hidden></div>
    <details id="wrennieLogWrap" hidden>
      <summary>What the installer said</summary>
      <pre id="wrennieLog" class="wrennie-log"></pre>
    </details>
    <div class="wrennie-actions" id="wrennieAfter" hidden></div>
  </section>
</div>
