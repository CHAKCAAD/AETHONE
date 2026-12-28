/* AETHONE landing — no dependencies, no network calls, no trackers.
   Persian strings live in index.html (the no-JS default); English lives here.
   Preferences are kept only in localStorage on the visitor's device. */
(function () {
  'use strict';
  var d = document.documentElement;
  var store; try { store = window.localStorage; } catch (e) { store = null; }
  function save(k, v) { try { store && store.setItem(k, v); } catch (e) {} }

  var EN = {
    'skip': 'Skip to content',
    'theme': 'Switch light / night',
    'nav.protocols': 'Protocols', 'nav.features': 'Features', 'nav.screens': 'Screens', 'nav.platforms': 'Platforms', 'nav.download': 'Download',
    'hero.eyebrow': 'Open source · AGPL-3.0',
    'hero.t1': 'Many protocols.', 'hero.t2': 'One clear interface.',
    'hero.lead': 'AETHONE is a multi-protocol tunnel and proxy client for Android. It brings multiple connectivity engines and transport technologies together in one interface, so advanced tunnel and proxy setups are easier to manage without running each component separately.',
    'hero.cta': 'Download for Android', 'hero.ctaSub': 'Slide or tap · GitHub Releases',
    'hero.tg': 'Telegram channel', 'hero.gh': 'Source on GitHub',
    'hero.meta': 'Android 7+ · Windows 10/11 (experimental, x64 and ARM64)',
    'chip.hybrid': 'Hybrid routing', 'chip.auto': 'Smart Auto',
    'pro.kicker': 'Protocols & engines', 'pro.title': 'Every protocol, one place',
    'pro.lead': 'The MASQUE, WireGuard (WARP), GOOL, GOOL Classic and MIM protocol families, plus the Tor, Psiphon and Lantern connectivity engines.',
    'pro.family': 'Protocol family', 'pro.engine': 'Connectivity engine',
    'pro.combo': 'Combined protocols: Psiphon, Tor, or Lantern over WARP, and WARP over Psiphon, Tor, or Lantern.',
    'pro.note': 'Availability of each protocol or combination can depend on platform and release.',
    'matrix': 'Feature Matrix',
    'f.kicker': 'Features', 'f.title': 'You decide where your traffic goes',
    'f.lead': 'Pick a protocol and a routing style, and manage the connection from a single place.',
    'f.hybrid.t': 'Hybrid routing', 'f.hybrid.d': 'Combine protocol paths and choose which apps use the secondary route, with domain- and IP-based rules. On Android and Windows.',
    'f.modes.t': 'Tunnel and proxy modes', 'f.modes.d': "Android's VPN tunnel or a local SOCKS5 proxy. On Windows: Tunnel, Proxy, or System Proxy.",
    'f.apps.t': 'Per-app routing', 'f.apps.d': 'Include selected apps in the tunnel or exclude them, depending on the selected mode.',
    'f.auto.t': 'Smart Auto', 'f.auto.d': 'Scores connection routes using network-specific history, switches MASQUE between HTTP/2 and HTTP/3 when needed, and recovers from short interruptions.',
    'f.traffic.t': 'Traffic analytics & limits', 'f.traffic.d': 'Per-app and per-network usage with a daily chart and trend. On Android, per-app limits for mobile data, Wi-Fi, and roaming.',
    'f.sni.t': 'SNI tools', 'f.sni.d': "Manage custom SNI values and run connection scans, plus a one-tap edge scanner for Psiphon's CDN mode.",
    'f.details.t': 'Connection details', 'f.details.d': 'After connecting, see the entry IP, port, and SNI of the active connection.',
    'f.quick.t': 'Quick access', 'f.quick.d': 'Home-screen widget, Quick Settings tile, and notification controls.',
    'f.tg.t': 'Telegram Proxy', 'tag.win': 'Windows',
    'f.tg.d': 'A built-in local MTProto proxy for Telegram Desktop that runs independently of the VPN, with one-click «Open in Telegram» setup.',
    'f.look.t': 'Make it yours', 'f.look.d': 'Light and night themes, an accent color picker, and several home looks, including «Psiphon».',
    'f.lang.t': 'Five languages', 'f.lang.d': 'Persian, English, Russian, Simplified Chinese, and Turkmen.',
    'f.oss.t': 'Open source', 'f.oss.d': 'AETHONE is released under the GNU AGPL-3.0. Third-party components keep their own licenses.',
    's.kicker': 'Screens', 's.title': 'The «Psiphon» home look',
    's.lead': 'A full-screen map with slide-to-connect, alongside the existing looks, in light and night.',
    's.gallery': 'App screenshots',
    's.c1': 'Night · connected', 's.c2': 'Night · connecting', 's.c3': 'Light · disconnected', 's.c4': 'Light · connected',
    's.accT': 'Accent color',
    's.accD': 'The app ships eight presets, with Blue as the default. This page follows your pick too (the screenshots above were taken in Blue).',
    'p.kicker': 'Platforms', 'p.title': 'Platform support',
    'p.lead': 'Android is the primary platform. A Windows client is also available, but remains experimental.',
    'p.and.t': 'Android 7+', 'p.and.b': 'Primary platform',
    'p.and.d': 'Stable releases are published as APKs on GitHub Releases. arm64-v8a suits most modern Android phones.',
    'p.win.t': 'Windows 10 (1809+) / 11', 'p.win.b': 'Experimental',
    'p.win.d': 'x64 and ARM64 installers, with hybrid routing, System Proxy mode, Traffic Analytics, and the Telegram Proxy. Some features may be incomplete or unreliable.',
    'p.oth.t': 'Other desktop targets', 'p.oth.b': 'In development', 'p.oth.d': 'Do not assume feature parity with Android.',
    'd.kicker': 'Download', 'd.title': 'Get it from GitHub Releases',
    'd.s1': 'Download the build for your platform from the Releases page. Android: arm64-v8a for most phones. Windows: x64 or ARM64.',
    'd.s2': 'Install and open AETHONE.',
    'd.s3': 'Choose a connection mode and protocol.',
    'd.s4': 'Review the routing options that apply to your setup, then connect.',
    'd.cta': 'Latest release',
    'd.warn': 'Download only from the official repository. Review the release notes and verify the checksums published with each release before installing.',
    'st.title': 'Project status',
    'st.p1': 'AETHONE is under active development. A feature being present in the code does not by itself prove runtime behavior on every device, and real-device traffic-leak testing has not been fully established for every routing configuration. Review the Feature Matrix and release notes before relying on a configuration in a high-risk environment.',
    'st.issues': 'Report an issue on GitHub',
    'ft.ack': 'Built on the work of the Aether, Zeptun, Lantern, Psiphon, Lyrebird, and other open-source communities.',
    'ft.tg': 'Telegram', 'ft.notices': 'Third-party notices'
  };
  var META = {
    fa: { title: document.title, desc: (document.querySelector('meta[name=description]') || {}).content },
    en: { title: 'AETHONE — multi-protocol tunnel and proxy client',
          desc: 'AETHONE is an open-source multi-protocol tunnel and proxy client for Android: MASQUE, WireGuard (WARP), GOOL, MIM, Tor, Psiphon, and Lantern in one interface.' }
  };

  /* snapshot the Persian originals from the markup */
  var FA = {};
  var nodes = document.querySelectorAll('[data-i18n]');
  nodes.forEach(function (n) { var k = n.getAttribute('data-i18n'); if (!(k in FA)) FA[k] = n.textContent; });
  document.querySelectorAll('[data-i18n-aria]').forEach(function (n) { FA[n.getAttribute('data-i18n-aria')] = FA[n.getAttribute('data-i18n-aria')] || n.getAttribute('aria-label'); });
  document.querySelectorAll('[data-i18n-alt]').forEach(function (n) { FA[n.getAttribute('data-i18n-alt')] = FA[n.getAttribute('data-i18n-alt')] || n.getAttribute('alt'); });

  var langBtn = document.getElementById('langBtn');
  function setLang(l, persist) {
    var dict = l === 'en' ? EN : FA;
    d.lang = l; d.dir = l === 'en' ? 'ltr' : 'rtl';
    nodes.forEach(function (n) { var v = dict[n.getAttribute('data-i18n')]; if (v != null) n.textContent = v; });
    document.querySelectorAll('[data-i18n-aria]').forEach(function (n) { var v = dict[n.getAttribute('data-i18n-aria')]; if (v) n.setAttribute('aria-label', v); });
    document.querySelectorAll('[data-i18n-alt]').forEach(function (n) { var v = dict[n.getAttribute('data-i18n-alt')]; if (v) n.setAttribute('alt', v); });
    document.title = META[l].title;
    var md = document.querySelector('meta[name=description]'); if (md && META[l].desc) md.content = META[l].desc;
    /* the button offers the OTHER language */
    if (l === 'en') { langBtn.textContent = 'فا'; langBtn.lang = 'fa'; langBtn.setAttribute('aria-label', 'فارسی'); }
    else { langBtn.textContent = 'EN'; langBtn.lang = 'en'; langBtn.setAttribute('aria-label', 'English'); }
    if (persist) save('aeth.lang', l);
  }
  setLang(d.getAttribute('data-lang-pending') === 'en' ? 'en' : 'fa', false);
  d.removeAttribute('data-lang-pending');
  langBtn.addEventListener('click', function () { setLang(d.lang === 'en' ? 'fa' : 'en', true); });

  /* theme: follows prefers-color-scheme until the visitor picks one */
  var mq = window.matchMedia ? matchMedia('(prefers-color-scheme: dark)') : null;
  function setTheme(t, persist) {
    d.setAttribute('data-theme', t);
    if (persist) save('aeth.theme', t);
  }
  document.getElementById('themeBtn').addEventListener('click', function () {
    setTheme(d.getAttribute('data-theme') === 'night' ? 'light' : 'night', true);
  });
  if (mq) {
    var onChange = function (e) { if (!(store && store.getItem('aeth.theme'))) setTheme(e.matches ? 'night' : 'light', false); };
    mq.addEventListener ? mq.addEventListener('change', onChange) : mq.addListener && mq.addListener(onChange);
  }

  /* accent presets (lib/core/accent.dart) */
  var sw = document.querySelectorAll('.sw button');
  function markAccent() { var a = d.getAttribute('data-accent') || 'blue'; sw.forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-accent') === a)); }); }
  sw.forEach(function (b) {
    b.addEventListener('click', function () { var a = b.getAttribute('data-accent'); d.setAttribute('data-accent', a); save('aeth.accent', a); markAccent(); });
  });
  markAccent();

  /* header hairline once scrolled */
  var top = document.getElementById('top');
  function onScroll() { top.classList.toggle('scrolled', window.scrollY > 8); }
  window.addEventListener('scroll', onScroll, { passive: true }); onScroll();

  /* slide-to-download (look-3 «slide to connect»): drag the knob, or just tap */
  document.querySelectorAll('.slide').forEach(function (el) {
    var knob = el.querySelector('.knob'), fill = el.querySelector('.fill');
    var startX = 0, dx = 0, max = 0, dragging = false, moved = false;
    function sign() { return d.dir === 'rtl' ? -1 : 1; }
    function apply(p) {
      knob.style.transform = 'translateX(' + (p * max * sign()) + 'px)';
      fill.style.width = (62 + p * max) + 'px';
    }
    function reset() { el.classList.remove('dragging'); knob.style.transform = ''; fill.style.width = ''; }
    el.addEventListener('dragstart', function (e) { e.preventDefault(); });
    knob.addEventListener('pointerdown', function (e) {
      if (e.button !== 0) return;
      e.preventDefault();
      dragging = true; moved = false; startX = e.clientX; dx = 0;
      max = el.clientWidth - knob.offsetWidth - 10;
      el.classList.add('dragging');
      try { knob.setPointerCapture(e.pointerId); } catch (_) {}
    });
    knob.addEventListener('pointermove', function (e) {
      if (!dragging) return;
      dx = (e.clientX - startX) * sign();
      if (Math.abs(dx) > 4) moved = true;
      apply(Math.max(0, Math.min(1, dx / max)));
    });
    function end() {
      if (!dragging) return; dragging = false;
      if (moved && dx / max > 0.7) { apply(1); window.location.href = el.href; }
      else { reset(); }
    }
    knob.addEventListener('pointerup', end);
    knob.addEventListener('pointercancel', function () { dragging = false; reset(); });
    el.addEventListener('click', function (e) { if (moved) { e.preventDefault(); moved = false; } });
  });
})();
