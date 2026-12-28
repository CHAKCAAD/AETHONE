/* AETHONE landing — no dependencies, no network calls, no trackers.
   Persian strings live in index.html (the no-JS default); English lives here.
   Preferences are kept only in localStorage on the visitor's device. */
(function () {
  'use strict';
  var d = document.documentElement;
  var store; try { store = window.localStorage; } catch (e) { store = null; }
  function save(k, v) { try { store && store.setItem(k, v); } catch (e) {} }
  var reduce = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)');
  function still() { return !!(reduce && reduce.matches); }
  var desk = window.matchMedia && matchMedia('(min-width: 1024px) and (pointer: fine)');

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
  Object.assign(EN, {
    'nav.story': 'How it works', 'cue': 'Continue',
    'pro.comboT': 'Combined protocols',
    'st2.kicker': 'From tap to tunnel', 'st2.title': 'Three states, one gesture',
    'st2.lead': 'The real states of the «Psiphon» look, from disconnected to connected.',
    'st2.s1t': 'Disconnected: pick a protocol',
    'st2.s1d': 'Choose a protocol or connectivity engine. The orb and the slider stay grey until you connect.',
    'st2.s2t': 'Connecting: slide',
    'st2.s2d': 'Slide the knob all the way. While connecting, the orb blends from grey into your accent.',
    'st2.s3t': 'Connected: the exit on the map',
    'st2.s3d': 'The exit city shows on the full-screen map, with ping and usage. Tap the status to see the entry IP, port, and SNI of the active connection.',
    'st2.a1': '«Psiphon» look, disconnected', 'st2.a2': '«Psiphon» look, connecting', 'st2.a3': '«Psiphon» look, connected',
    's.title': 'Three home looks',
    's.lead': "Pick your home look under «Look & language» in Settings. These images are rendered from the app's real widgets, in light and night, in all eight accent presets.",
    's.tabs': 'Home look', 's.state': 'State', 's.l1': 'Look 1', 's.l2': 'Look 2', 's.l3': '«Psiphon»', 's.off': 'Disconnected', 's.on': 'Connected',
    's.d1': 'A large AETHONE mark at the centre that turns to your accent once connected, a row of flags, the protocol card, the connect button, and download/upload stats.',
    's.d2': 'A map at the top with the exit location, a large connect button that shows how long you have been connected, and stats, flags, and the protocol card below it.',
    's.d3': "A full-screen map with a central orb and slide-to-connect: AETHONE's newest look.",
    's.accD': 'The app ships eight presets, with Blue as the default. Pick one and this whole page, app screenshots included, follows it.',
    'f.look.d': 'Light and night themes, an accent color picker, and three home looks, including «Psiphon».'
  });
  var META = {
    fa: { title: document.title, desc: (document.querySelector('meta[name=description]') || {}).content },
    en: { title: 'AETHONE — multi-protocol tunnel and proxy client',
          desc: 'AETHONE is an open-source multi-protocol tunnel and proxy client for Android: MASQUE, WireGuard (WARP), GOOL, MIM, Tor, Psiphon, and Lantern in one interface.' }
  };

  /* snapshot the Persian originals from the markup */
  var FA = {};
  var nodes = document.querySelectorAll('[data-i18n]');
  nodes.forEach(function (n) { var k = n.getAttribute('data-i18n'); if (!(k in FA)) FA[k] = n.textContent; });
  document.querySelectorAll('[data-i18n-aria]').forEach(function (n) { var k = n.getAttribute('data-i18n-aria'); FA[k] = FA[k] || n.getAttribute('aria-label'); });
  document.querySelectorAll('[data-i18n-alt]').forEach(function (n) { var k = n.getAttribute('data-i18n-alt'); FA[k] = FA[k] || n.getAttribute('alt'); });
  var FA_DIGITS = '۰۱۲۳۴۵۶۷۸۹';

  var langBtn = document.getElementById('langBtn');
  function setLang(l, persist) {
    var dict = l === 'en' ? EN : FA;
    d.lang = l; d.dir = l === 'en' ? 'ltr' : 'rtl';
    nodes.forEach(function (n) { var v = dict[n.getAttribute('data-i18n')]; if (v != null) n.textContent = v; });
    document.querySelectorAll('[data-i18n-aria]').forEach(function (n) { var v = dict[n.getAttribute('data-i18n-aria')]; if (v) n.setAttribute('aria-label', v); });
    document.querySelectorAll('[data-i18n-alt]').forEach(function (n) { var v = dict[n.getAttribute('data-i18n-alt')]; if (v) n.setAttribute('alt', v); });
    document.querySelectorAll('.snum').forEach(function (n, i) { n.textContent = l === 'en' ? String(i + 1) : FA_DIGITS[i + 1]; });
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

  /* ---- screenshots follow theme + accent (real renders per preset) -------- */
  function refreshShots() { window.aethFill(document); }
  refreshShots();

  /* theme: follows prefers-color-scheme until the visitor picks one */
  var mq = window.matchMedia ? matchMedia('(prefers-color-scheme: dark)') : null;
  function setTheme(t, persist) {
    d.setAttribute('data-theme', t);
    if (persist) save('aeth.theme', t);
    refreshShots();
  }
  document.getElementById('themeBtn').addEventListener('click', function () {
    setTheme(d.getAttribute('data-theme') === 'night' ? 'light' : 'night', true);
  });
  if (mq) {
    var onChange = function (e) { if (!(store && store.getItem('aeth.theme'))) setTheme(e.matches ? 'night' : 'light', false); };
    mq.addEventListener ? mq.addEventListener('change', onChange) : mq.addListener && mq.addListener(onChange);
  }

  /* ---- accent presets (lib/core/accent.dart): page, favicon and screenshots */
  var MARK = { blue: ['#4081F2', '#2460E9'], indigo: ['#6666EE', '#4C43DD'], violet: ['#8F5EF3', '#7837E6'], cyan: ['#14AFCD', '#098EAE'],
               teal: ['#1BB1A1', '#0D9085'], emerald: ['#1AB17F', '#059267'], orange: ['#F27222', '#E5550C'], rose: ['#ED4363', '#DD1C47'] };
  var fav = document.getElementById('favicon');
  function favicon(a) {
    var c = MARK[a] || MARK.blue;
    var svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 42 42"><defs><linearGradient id="g" x1="0" y1="1" x2="1" y2="0"><stop offset="0" stop-color="' + c[1] + '"/><stop offset="1" stop-color="' + c[0] + '"/></linearGradient></defs>' +
      '<path d="M39.501 10.9064V34.419L27.1979 41.7331V18.4603L14.7857 12.1628L13.5185 11.52L6.24289 7.82901L18.5044 0.253471L39.501 10.9064Z" fill="url(#g)"/>' +
      '<path d="M23.5425 30.8356L11.8053 38.6112L2.48282 33.7823V23.3047L14.7857 15.6215V26.2989L23.5425 30.8356Z" fill="' + c[1] + '" fill-opacity=".8"/></svg>';
    fav.setAttribute('type', 'image/svg+xml'); fav.removeAttribute('sizes');
    fav.href = 'data:image/svg+xml,' + encodeURIComponent(svg);
  }
  var sw = document.querySelectorAll('.sw button');
  function markAccent() { var a = d.getAttribute('data-accent') || 'blue'; sw.forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-accent') === a)); }); }
  function setAccent(a) {
    d.setAttribute('data-accent', a); save('aeth.accent', a); markAccent(); favicon(a); refreshShots();
  }
  sw.forEach(function (b) { b.addEventListener('click', function () { setAccent(b.getAttribute('data-accent')); }); });
  markAccent(); favicon(d.getAttribute('data-accent') || 'blue');

  var accBtn = document.getElementById('accBtn'), accMenu = document.getElementById('accMenu');
  function menu(open) { accMenu.hidden = !open; accBtn.setAttribute('aria-expanded', String(open)); }
  accBtn.addEventListener('click', function (e) { e.stopPropagation(); menu(accMenu.hidden); if (!accMenu.hidden) { var p = accMenu.querySelector('[aria-pressed="true"]'); p && p.focus(); } });
  accMenu.addEventListener('click', function (e) { e.stopPropagation(); });
  document.addEventListener('click', function () { if (!accMenu.hidden) menu(false); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !accMenu.hidden) { menu(false); accBtn.focus(); } });

  /* ---- header hairline, scroll progress + parallax fallback --------------- */
  var top = document.getElementById('top');
  var bar = document.querySelector('.prog span');
  var cssScroll = window.CSS && CSS.supports && CSS.supports('animation-timeline: scroll()');
  var ticking = false;
  function onScroll() {
    if (ticking) return; ticking = true;
    requestAnimationFrame(function () {
      ticking = false;
      var y = window.scrollY;
      top.classList.toggle('scrolled', y > 8);
      if (!cssScroll) {
        var h = d.scrollHeight - innerHeight;
        bar.style.setProperty('--p', h > 0 ? Math.min(1, y / h) : 0);
        if (desk && desk.matches && !still()) d.style.setProperty('--sy', Math.min(y, innerHeight));
      }
    });
  }
  window.addEventListener('scroll', onScroll, { passive: true }); onScroll();

  /* nav: mark the section in view */
  var navLinks = document.querySelectorAll('.nav a');
  var io = 'IntersectionObserver' in window;
  if (io) {
    var secIO = new IntersectionObserver(function (es) {
      es.forEach(function (e) {
        if (!e.isIntersecting) return;
        navLinks.forEach(function (a) { a.classList.toggle('cur', a.getAttribute('href') === '#' + e.target.id); });
      });
    }, { rootMargin: '-45% 0px -50% 0px' });
    document.querySelectorAll('main section[id]').forEach(function (s) { secIO.observe(s); });
  }

  /* ---- entrance reveal (fallback where CSS view() timelines are missing) -- */
  var rv = document.querySelectorAll('.rv');
  /* stagger siblings: --i = index among .rv siblings (capped) */
  rv.forEach(function (el) { var p = el.parentNode; p.__rvi = (p.__rvi || 0) + 1; el.style.setProperty('--i', Math.min(p.__rvi - 1, 8)); });
  if (!(window.CSS && CSS.supports && CSS.supports('animation-timeline: view()'))) {
    if (io && !still()) {
      var rvIO = new IntersectionObserver(function (es) {
        es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('in'); rvIO.unobserve(e.target); } });
      }, { rootMargin: '0px 0px -8% 0px' });
      rv.forEach(function (el) { rvIO.observe(el); });
    } else { rv.forEach(function (el) { el.classList.add('in'); }); }
  }

  /* ---- story: the sticky phone follows the step in view ------------------ */
  var sp = document.querySelector('.story-phone');
  var spImgs = sp ? sp.querySelectorAll('.phone img') : [];
  var spOrb = sp ? sp.querySelector('.orb') : null;
  var steps = document.querySelectorAll('.sstep');
  function setStep(i) {
    if (!sp || sp.getAttribute('data-step') === String(i) && steps[i].classList.contains('cur')) return;
    sp.setAttribute('data-step', i);
    spImgs.forEach(function (im, k) { im.classList.toggle('on', k === i); });
    steps.forEach(function (s, k) { s.classList.toggle('cur', k === i); });
    spOrb.classList.toggle('mid', i === 1); spOrb.classList.toggle('on', i === 2);
  }
  if (sp && io) {
    var stIO = new IntersectionObserver(function (es) {
      es.forEach(function (e) { if (e.isIntersecting) setStep(+e.target.getAttribute('data-step')); });
    }, { rootMargin: '-48% 0px -48% 0px' });
    steps.forEach(function (s) { stIO.observe(s); });
    /* fetch the other two story frames once the section is near */
    var warm = new IntersectionObserver(function (es) {
      if (es[0].isIntersecting) { spImgs.forEach(function (im) { im.loading = 'eager'; }); warm.disconnect(); }
    }, { rootMargin: '600px 0px' });
    warm.observe(sp);
  }
  if (sp) setStep(0);

  /* ---- looks showcase ----------------------------------------------------- */
  var stage = document.getElementById('lookStage');
  var tabs = document.querySelectorAll('#lookTabs [role=tab]');
  var states = document.querySelectorAll('#stateSeg button');
  var ORDER = ['l1', 'l2', 'l3'];
  function layout() {
    var sel = stage.getAttribute('data-sel'), st = stage.getAttribute('data-state');
    var si = ORDER.indexOf(sel), rtl = d.dir === 'rtl';
    stage.querySelectorAll('.lphone').forEach(function (f) {
      var lk = f.getAttribute('data-look'), off = ORDER.indexOf(lk) - si;
      if (off === 2) off = -1; if (off === -2) off = 1;
      if (rtl) off = -off;
      f.setAttribute('data-pos', off);
      f.querySelector('img').setAttribute('data-shot', lk + ':' + st);
    });
    tabs.forEach(function (t) { var on = t.getAttribute('data-look') === sel; t.setAttribute('aria-selected', String(on)); t.tabIndex = on ? 0 : -1; });
    stage.setAttribute('aria-labelledby', 'tab-' + sel);
    states.forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-state') === st)); });
    document.querySelectorAll('.look-desc p').forEach(function (p) { p.classList.toggle('on', p.getAttribute('data-look') === sel); });
    window.aethFill(stage);
  }
  function pick(lk) { stage.setAttribute('data-sel', lk); layout(); }
  tabs.forEach(function (t, i) {
    t.addEventListener('click', function () { pick(t.getAttribute('data-look')); });
    t.addEventListener('keydown', function (e) {
      var k = e.key, n = null, fwd = d.dir === 'rtl' ? 'ArrowLeft' : 'ArrowRight', back = d.dir === 'rtl' ? 'ArrowRight' : 'ArrowLeft';
      if (k === fwd) n = (i + 1) % 3; else if (k === back) n = (i + 2) % 3; else if (k === 'Home') n = 0; else if (k === 'End') n = 2;
      if (n != null) { e.preventDefault(); pick(ORDER[n]); tabs[n].focus(); }
    });
  });
  states.forEach(function (b) { b.addEventListener('click', function () { stage.setAttribute('data-state', b.getAttribute('data-state')); layout(); }); });
  stage.querySelectorAll('.lphone').forEach(function (f) { f.addEventListener('click', function () { pick(f.getAttribute('data-look')); }); });
  /* swipe between looks on touch */
  var sx = null;
  stage.addEventListener('touchstart', function (e) { sx = e.touches[0].clientX; }, { passive: true });
  stage.addEventListener('touchend', function (e) {
    if (sx == null) return; var dx = e.changedTouches[0].clientX - sx; sx = null;
    if (Math.abs(dx) < 40) return;
    var si = ORDER.indexOf(stage.getAttribute('data-sel')), step = (dx < 0) !== (d.dir === 'rtl') ? 1 : -1;
    pick(ORDER[(si + step + 3) % 3]);
  });
  layout();
  new MutationObserver(function (m) { m.forEach(function (r) { if (r.attributeName === 'dir') layout(); }); }).observe(d, { attributes: true });

  /* ---- pointer spotlight + tilt (mouse only, motion allowed) -------------- */
  function fine() { return desk && desk.matches && !still(); }
  document.addEventListener('pointermove', function (e) {
    if (e.pointerType !== 'mouse') return;
    var g = e.target.closest && e.target.closest('.glow');
    if (g) { var r = g.getBoundingClientRect(); g.style.setProperty('--mx', (e.clientX - r.left) + 'px'); g.style.setProperty('--my', (e.clientY - r.top) + 'px'); }
  }, { passive: true });
  document.querySelectorAll('.tilt').forEach(function (el) {
    el.addEventListener('pointermove', function (e) {
      if (e.pointerType !== 'mouse' || !fine()) return;
      var r = el.getBoundingClientRect(), x = (e.clientX - r.left) / r.width - .5, y = (e.clientY - r.top) / r.height - .5;
      el.style.setProperty('--rx', (-y * 10).toFixed(2) + 'deg'); el.style.setProperty('--ry', (x * 12).toFixed(2) + 'deg');
      el.classList.add('tilting');
    });
    el.addEventListener('pointerleave', function () { el.classList.remove('tilting'); el.style.removeProperty('--rx'); el.style.removeProperty('--ry'); });
  });

  /* ---- slide-to-download (look-3 «slide to connect»), spring like the app -- */
  document.querySelectorAll('.slide').forEach(function (el) {
    var knob = el.querySelector('.knob'), fill = el.querySelector('.fill');
    if (!el.querySelector('.shine')) { var sh = document.createElement('span'); sh.className = 'shine'; sh.setAttribute('aria-hidden', 'true'); el.insertBefore(sh, fill); }
    var startX = 0, dx = 0, max = 0, dragging = false, moved = false, p = 0, v = 0, raf = 0;
    function sign() { return d.dir === 'rtl' ? -1 : 1; }
    function apply(q) {
      knob.style.transform = 'translateX(' + (q * max * sign()) + 'px)';
      fill.style.width = (62 + Math.max(0, q) * max) + 'px';
    }
    function springTo(target, done) {
      cancelAnimationFrame(raf);
      if (still()) { p = target; apply(p); done && done(); return; }
      var last = performance.now();
      (function tick(now) {
        var dt = Math.min(0.032, (now - last) / 1000); last = now;
        var k = 260, c = 16;            /* stiff, slightly under-damped: one small overshoot */
        v += (-(p - target) * k - v * c) * dt; p += v * dt;
        apply(p);
        if (Math.abs(p - target) < 0.002 && Math.abs(v) < 0.01) { p = target; apply(p); done && done(); return; }
        raf = requestAnimationFrame(tick);
      })(last);
    }
    function measure() { max = el.clientWidth - knob.offsetWidth - 10; }
    el.addEventListener('dragstart', function (e) { e.preventDefault(); });
    knob.addEventListener('pointerdown', function (e) {
      if (e.button !== 0) return;
      e.preventDefault(); cancelAnimationFrame(raf);
      dragging = true; moved = false; startX = e.clientX; dx = 0; v = 0; measure();
      el.classList.add('dragging');
      try { knob.setPointerCapture(e.pointerId); } catch (_) {}
    });
    knob.addEventListener('pointermove', function (e) {
      if (!dragging) return;
      dx = (e.clientX - startX) * sign();
      if (Math.abs(dx) > 4) moved = true;
      p = Math.max(0, Math.min(1, dx / max)); apply(p);
    });
    function end() {
      if (!dragging) return; dragging = false; el.classList.remove('dragging');
      if (moved && p > 0.7) { el.classList.add('done'); springTo(1, function () { window.location.href = el.href; }); }
      else { springTo(0, function () { knob.style.transform = ''; fill.style.width = ''; }); }
    }
    knob.addEventListener('pointerup', end);
    knob.addEventListener('pointercancel', function () { dragging = false; el.classList.remove('dragging'); springTo(0); });
    /* hover: a small nudge with spring back, like a hint */
    el.addEventListener('pointerenter', function (e) { if (e.pointerType === 'mouse' && !dragging && !still()) { measure(); v = 1.4; springTo(0); } });
    el.addEventListener('click', function (e) { if (moved) { e.preventDefault(); moved = false; } });
    window.addEventListener('pageshow', function () { el.classList.remove('done'); p = 0; v = 0; knob.style.transform = ''; fill.style.width = ''; });
  });
})();
