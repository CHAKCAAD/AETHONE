/* AETHONE landing — no dependencies, no network calls, no trackers.
   Persian strings live in index.html (the no-JS default); English lives here.
   Preferences are kept only in localStorage on the visitor's device.
   Effects are small vanilla re-implementations of ideas from React Bits, Motion-Primitives,
   Animate UI, Cult UI, Aceternity UI and Libraries.dev (see site/README.md for credits/licences).
   Only transform / opacity (and a short blur on text) animate; loops pause off screen;
   prefers-reduced-motion turns every effect off. */
(function () {
  'use strict';
  var d = document.documentElement;
  var store; try { store = window.localStorage; } catch (e) { store = null; }
  function save(k, v) { try { store && store.setItem(k, v); } catch (e) {} }
  var reduce = window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)');
  function still() { return !!(reduce && reduce.matches); }
  var desk = window.matchMedia && matchMedia('(min-width: 1024px) and (pointer: fine)');
  var wide = window.matchMedia && matchMedia('(min-width: 768px)');
  var io = 'IntersectionObserver' in window;
  function $(s, r) { return (r || document).querySelector(s); }
  function $$(s, r) { return Array.prototype.slice.call((r || document).querySelectorAll(s)); }

  var EN = {
 "chip.auto": "Smart Auto",
 "chip.hybrid": "Hybrid routing",
 "d.cta": "Latest release",
 "d.kicker": "Download",
 "d.s1": "Download the build for your platform from the Releases page. Android: arm64-v8a for most phones. Windows: x64 or ARM64.",
 "d.s2": "Install and open AETHONE.",
 "d.s3": "Choose a connection mode and protocol.",
 "d.s4": "Review the routing options that apply to your setup, then connect.",
 "d.title": "Get it from GitHub Releases",
 "d.warn": "Download only from the official repository. Review the release notes and verify the checksums published with each release before installing.",
 "f.apps.d": "Include selected apps in the tunnel or exclude them, depending on the selected mode.",
 "f.apps.t": "Per-app routing",
 "f.auto.d": "Scores connection routes using network-specific history, switches MASQUE between HTTP/2 and HTTP/3 when needed, and recovers from short interruptions.",
 "f.auto.t": "Smart Auto",
 "f.details.d": "After connecting, see the entry IP, port, and SNI of the active connection.",
 "f.details.t": "Connection details",
 "f.hybrid.d": "Combine protocol paths and choose which apps use the secondary route, with domain- and IP-based rules. On Android and Windows.",
 "f.hybrid.t": "Hybrid routing",
 "f.kicker": "Features",
 "f.lang.d": "Persian, English, Russian, Simplified Chinese, and Turkmen.",
 "f.lang.t": "Five languages",
 "f.lead": "Pick a protocol and a routing style, and manage the connection from a single place.",
 "f.look.d": "Light and night themes, an accent color picker, and three home looks, including «Psiphon».",
 "f.look.t": "Make it yours",
 "f.modes.d": "Android's VPN tunnel or a local SOCKS5 proxy. On Windows: Tunnel, Proxy, or System Proxy.",
 "f.modes.t": "Tunnel and proxy modes",
 "f.oss.d": "AETHONE is released under the GNU AGPL-3.0. Third-party components keep their own licenses.",
 "f.oss.t": "Open source",
 "f.quick.d": "Home-screen widget, Quick Settings tile, and notification controls.",
 "f.quick.t": "Quick access",
 "f.sni.d": "Manage custom SNI values and run connection scans, plus a one-tap edge scanner for Psiphon's CDN mode.",
 "f.sni.t": "SNI tools",
 "f.tg.d": "A built-in local MTProto proxy for Telegram Desktop that runs independently of the VPN, with one-click «Open in Telegram» setup.",
 "f.tg.t": "Telegram Proxy",
 "f.title": "You decide where your traffic goes",
 "f.traffic.d": "Per-app and per-network usage with a daily chart and trend. On Android, per-app limits for mobile data, Wi-Fi, and roaming.",
 "f.traffic.t": "Traffic analytics & limits",
 "ft.ack": "Built on the work of the Aether, Zeptun, Lantern, Psiphon, Lyrebird, and other open-source communities.",
 "ft.notices": "Third-party notices",
 "ft.tg": "Telegram",
 "hero.cta": "Download for Android",
 "hero.ctaSub": "Slide or tap · GitHub Releases",
 "hero.eyebrow": "Open source · AGPL-3.0",
 "hero.gh": "Source on GitHub",
 "hero.lead": "AETHONE is a multi-protocol tunnel and proxy client for Android. It brings multiple connectivity engines and transport technologies together in one interface, so advanced tunnel and proxy setups are easier to manage without running each component separately.",
 "hero.meta": "Android 7+ · Windows 10/11 (experimental, x64 and ARM64)",
 "hero.t1": "Many protocols.",
 "hero.t2": "One clear interface.",
 "hero.tg": "Telegram channel",
 "i.title": "Install in four steps",
 "matrix": "Feature Matrix",
 "nav.download": "Download",
 "nav.features": "Features",
 "nav.platforms": "Platforms",
 "nav.protocols": "Protocols",
 "nav.screens": "Screens",
 "nav.story": "How it works",
 "p.and.b": "Primary platform",
 "p.and.d": "Stable releases are published as APKs on GitHub Releases. arm64-v8a suits most modern Android phones.",
 "p.and.t": "Android 7+",
 "p.kicker": "Platforms",
 "p.lead": "Android is the primary platform. A Windows client is also available, but remains experimental.",
 "p.oth.b": "In development",
 "p.oth.d": "Do not assume feature parity with Android.",
 "p.oth.t": "Other desktop targets",
 "p.title": "Platform support",
 "p.win.b": "Experimental",
 "p.win.d": "x64 and ARM64 installers, with hybrid routing, System Proxy mode, Traffic Analytics, and the Telegram Proxy. Some features may be incomplete or unreliable.",
 "p.win.t": "Windows 10 (1809+) / 11",
 "pro.combo": "Combined protocols: Psiphon, Tor, or Lantern over WARP, and WARP over Psiphon, Tor, or Lantern.",
 "pro.comboT": "Combined protocols",
 "pro.engine": "Connectivity engine",
 "pro.family": "Protocol family",
 "pro.kicker": "Protocols & engines",
 "pro.lead": "The MASQUE, WireGuard (WARP), GOOL, GOOL Classic and MIM protocol families, plus the Tor, Psiphon and Lantern connectivity engines.",
 "pro.note": "Availability of each protocol or combination can depend on platform and release.",
 "pro.title": "Every protocol, one place",
 "s.accD": "The app ships eight presets, with Blue as the default. Pick one and this whole page, app screenshots included, follows it.",
 "s.accT": "Accent color",
 "s.d1": "A large AETHONE mark at the centre that turns to your accent once connected, a row of flags, the protocol card, the connect button, and download/upload stats.",
 "s.d2": "A map at the top with the exit location, a large connect button that shows how long you have been connected, and stats, flags, and the protocol card below it.",
 "s.d3": "A full-screen map with a central orb and slide-to-connect: AETHONE's newest look.",
 "s.kicker": "Screens",
 "s.l1": "Look 1",
 "s.l2": "Look 2",
 "s.l3": "«Psiphon»",
 "s.lead": "Pick your home look under «Look & language» in Settings.",
 "s.off": "Disconnected",
 "s.on": "Connected",
 "s.real": "These images are rendered from the app's real widgets, in light and night, in all eight accent presets.",
 "s.state": "State",
 "s.tabs": "Home look",
 "s.title": "Three home looks",
 "skip": "Skip to content",
 "st.c0": "Disconnected",
 "st.c1": "Connecting",
 "st.c2": "Connected",
 "st.issues": "Report an issue on GitHub",
 "st.p1": "AETHONE is under active development. A feature being present in the code does not by itself prove runtime behavior on every device, and real-device traffic-leak testing has not been fully established for every routing configuration. Review the Feature Matrix and release notes before relying on a configuration in a high-risk environment.",
 "st.title": "Project status",
 "st2.kicker": "From tap to tunnel",
 "st2.lead": "The real states of the «Psiphon» look, from disconnected to connected.",
 "st2.s1d": "Choose a protocol or connectivity engine. The orb and the slider stay grey until you connect.",
 "st2.s1t": "Disconnected: pick a protocol",
 "st2.s2d": "Slide the knob all the way. While connecting, the orb blends from grey into your accent.",
 "st2.s2t": "Connecting: slide",
 "st2.s3d": "The exit city shows on the full-screen map, with ping and usage. Tap the status to see the entry IP, port, and SNI of the active connection.",
 "st2.s3t": "Connected: the exit on the map",
 "st2.title": "Three states, one gesture",
 "tag.win": "Windows",
 "theme": "Switch light / night"
};
  var META = {
    fa: { title: document.title, desc: ($('meta[name=description]') || {}).content },
    en: { title: 'AETHONE — multi-protocol tunnel and proxy client',
          desc: 'AETHONE is an open-source multi-protocol tunnel and proxy client for Android: MASQUE, WireGuard (WARP), GOOL, MIM, Tor, Psiphon, and Lantern in one interface.' }
  };

  /* snapshot the Persian originals from the markup */
  var FA = {};
  var nodes = $$('[data-i18n]');
  nodes.forEach(function (n) { var k = n.getAttribute('data-i18n'); if (!(k in FA)) FA[k] = n.textContent; });
  $$('[data-i18n-aria]').forEach(function (n) { var k = n.getAttribute('data-i18n-aria'); FA[k] = FA[k] || n.getAttribute('aria-label'); });
  $$('[data-i18n-alt]').forEach(function (n) { var k = n.getAttribute('data-i18n-alt'); FA[k] = FA[k] || n.getAttribute('alt'); });
  var FA_DIGITS = '۰۱۲۳۴۵۶۷۸۹';
  var hooks = [];   /* re-run after a language switch (measurements, splits) */

  var langBtn = $('#langBtn');
  function setLang(l, persist) {
    var dict = l === 'en' ? EN : FA;
    d.lang = l; d.dir = l === 'en' ? 'ltr' : 'rtl';
    nodes.forEach(function (n) { var v = dict[n.getAttribute('data-i18n')]; if (v != null) n.textContent = v; });
    $$('[data-i18n-aria]').forEach(function (n) { var v = dict[n.getAttribute('data-i18n-aria')]; if (v) n.setAttribute('aria-label', v); });
    $$('[data-i18n-alt]').forEach(function (n) { var v = dict[n.getAttribute('data-i18n-alt')]; if (v) n.setAttribute('alt', v); });
    $$('.snum').forEach(function (n, i) { n.textContent = l === 'en' ? String(i + 1) : FA_DIGITS[i + 1]; });
    document.title = META[l].title;
    var md = $('meta[name=description]'); if (md && META[l].desc) md.content = META[l].desc;
    if (l === 'en') { langBtn.textContent = 'فا'; langBtn.lang = 'fa'; langBtn.setAttribute('aria-label', 'فارسی'); }
    else { langBtn.textContent = 'EN'; langBtn.lang = 'en'; langBtn.setAttribute('aria-label', 'English'); }
    if (persist) save('aeth.lang', l);
    window.aethFill(document);
    hooks.forEach(function (h) { h(); });
  }
  setLang(d.getAttribute('data-lang-pending') === 'en' ? 'en' : 'fa', false);
  d.removeAttribute('data-lang-pending');
  langBtn.addEventListener('click', function () { setLang(d.lang === 'en' ? 'fa' : 'en', true); });

  /* ---- theme ------------------------------------------------------------- */
  var mq = window.matchMedia ? matchMedia('(prefers-color-scheme: dark)') : null;
  function setTheme(t, persist) { d.setAttribute('data-theme', t); if (persist) save('aeth.theme', t); window.aethFill(document); }
  $('#themeBtn').addEventListener('click', function () { setTheme(d.getAttribute('data-theme') === 'night' ? 'light' : 'night', true); });
  if (mq) {
    var onChange = function (e) { if (!(store && store.getItem('aeth.theme'))) setTheme(e.matches ? 'night' : 'light', false); };
    mq.addEventListener ? mq.addEventListener('change', onChange) : mq.addListener && mq.addListener(onChange);
  }

  /* ---- accent presets (lib/core/accent.dart): page, favicon and screenshots */
  var MARK = { blue: ['#4081F2', '#2460E9'], indigo: ['#6666EE', '#4C43DD'], violet: ['#8F5EF3', '#7837E6'], cyan: ['#14AFCD', '#098EAE'],
               teal: ['#1BB1A1', '#0D9085'], emerald: ['#1AB17F', '#059267'], orange: ['#F27222', '#E5550C'], rose: ['#ED4363', '#DD1C47'] };
  var fav = $('#favicon');
  function favicon(a) {
    var c = MARK[a] || MARK.blue;
    var svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 42 42"><defs><linearGradient id="g" x1="0" y1="1" x2="1" y2="0"><stop offset="0" stop-color="' + c[1] + '"/><stop offset="1" stop-color="' + c[0] + '"/></linearGradient></defs>' +
      '<path d="M39.501 10.9064V34.419L27.1979 41.7331V18.4603L14.7857 12.1628L13.5185 11.52L6.24289 7.82901L18.5044 0.253471L39.501 10.9064Z" fill="url(#g)"/>' +
      '<path d="M23.5425 30.8356L11.8053 38.6112L2.48282 33.7823V23.3047L14.7857 15.6215V26.2989L23.5425 30.8356Z" fill="' + c[1] + '" fill-opacity=".8"/></svg>';
    fav.setAttribute('type', 'image/svg+xml'); fav.removeAttribute('sizes');
    fav.href = 'data:image/svg+xml,' + encodeURIComponent(svg);
  }
  var sw = $$('.sw button');
  function markAccent() { var a = d.getAttribute('data-accent') || 'blue'; sw.forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-accent') === a)); }); }
  function setAccent(a) { d.setAttribute('data-accent', a); save('aeth.accent', a); markAccent(); favicon(a); window.aethFill(document); }
  sw.forEach(function (b) { b.addEventListener('click', function () { setAccent(b.getAttribute('data-accent')); }); });
  markAccent(); favicon(d.getAttribute('data-accent') || 'blue');
  var accBtn = $('#accBtn'), accMenu = $('#accMenu');
  function menu(open) { accMenu.hidden = !open; accBtn.setAttribute('aria-expanded', String(open)); }
  accBtn.addEventListener('click', function (e) { e.stopPropagation(); menu(accMenu.hidden); if (!accMenu.hidden) { var p = accMenu.querySelector('[aria-pressed="true"]'); p && p.focus(); } });
  accMenu.addEventListener('click', function (e) { e.stopPropagation(); });
  document.addEventListener('click', function () { if (!accMenu.hidden) menu(false); });
  document.addEventListener('keydown', function (e) { if (e.key === 'Escape' && !accMenu.hidden) { menu(false); accBtn.focus(); } });

  /* ---- lazy screenshots: arm when they come near the viewport --------------- */
  function arm(img) { if (img.hasAttribute('data-armed')) return; img.setAttribute('data-armed', ''); img.loading = 'eager'; window.aethFill(img.parentNode); }
  var lazy = $$('img[data-shot][loading="lazy"]');
  if (io) {
    var lazyIO = new IntersectionObserver(function (es) {
      es.forEach(function (e) { if (e.isIntersecting) { var box = e.target.closest('.story-phone, .look-stage') || e.target.parentNode; $$('img[data-shot]', box).forEach(arm); lazyIO.unobserve(e.target); } });
    }, { rootMargin: '400px 0px' });
    lazy.forEach(function (im) { lazyIO.observe(im.closest('.phone, .frame') || im); });
  } else lazy.forEach(arm);

  /* ---- loops pause while their section is off screen ----------------------- */
  var visible = new WeakMap();
  if (io) {
    var liveIO = new IntersectionObserver(function (es) {
      es.forEach(function (e) { visible.set(e.target, e.isIntersecting); e.target.classList.toggle('paused', !e.isIntersecting); });
    }, { rootMargin: '80px 0px' });
    $$('.live').forEach(function (s) { liveIO.observe(s); });
  }
  function onScreen(el) { var s = el.closest('.live'); return !s || visible.get(s) !== false; }

  /* ---- text: blur-in by WORD (React Bits BlurText / Motion-Primitives TextEffect)
     Persian is split on spaces only, so letters inside a word stay joined. */
  var words = $$('.fx-words');
  function splitWords(el) {
    var t = el.textContent; el.textContent = '';
    t.split(/( +)/).forEach(function (part, i) {
      if (!part) return;
      if (/^ +$/.test(part)) { el.appendChild(document.createTextNode(part)); return; }
      var s = document.createElement('span'); s.className = 'w'; s.textContent = part; el.appendChild(s);
    });
    var base = el.closest('h1') && el.previousElementSibling ? el.previousElementSibling.querySelectorAll('.w').length : 0;
    $$('.w', el).forEach(function (w, i) { w.style.setProperty('--wi', base + i); });
  }
  var wordIO = io && !still() ? new IntersectionObserver(function (es) {
    es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('play'); wordIO.unobserve(e.target); } });
  }, { rootMargin: '0px 0px -12% 0px' }) : null;
  function armWords(replay) {
    words.forEach(function (el) {
      splitWords(el);
      if (!wordIO) { el.classList.add('play'); return; }
      if (replay && !el.classList.contains('play')) return;
      el.classList.remove('play'); el.classList.add('armed');
      void el.offsetWidth;
      if (el.closest('.hero')) { el.style.setProperty('--wd', '60ms'); requestAnimationFrame(function () { el.classList.add('play'); }); }
      else if (replay) { el.classList.add('play'); }
      else wordIO.observe(el);
    });
  }
  armWords(false);
  hooks.push(function () { armWords(true); });

  /* ---- text: decrypt / scramble for protocol names (Latin only; React Bits DecryptedText) */
  var GLYPHS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789/<>#';
  function scramble(el) {
    if (still() || el.__run) return;
    var t = el.getAttribute('data-t') || el.textContent; el.setAttribute('data-t', t);
    el.__run = true; var n = 0, total = 14;
    var timer = setInterval(function () {
      n++;
      var shown = Math.floor(t.length * n / total), out = '';
      for (var i = 0; i < t.length; i++) {
        var c = t[i];
        out += (i < shown || c === ' ' || c === '(' || c === ')') ? c : GLYPHS[(Math.random() * GLYPHS.length) | 0];
      }
      el.textContent = out;
      if (n >= total) { clearInterval(timer); el.textContent = t; el.__run = false; }
    }, 42);
  }
  var scr = $$('.fx-scr');
  if (io && !still()) {
    var scrIO = new IntersectionObserver(function (es) {
      es.forEach(function (e, k) { if (e.isIntersecting) { var el = e.target; setTimeout(function () { scramble(el); }, k * 70); scrIO.unobserve(el); } });
    }, { rootMargin: '0px 0px -10% 0px' });
    scr.forEach(function (el) { scrIO.observe(el); });
    $$('.proto').forEach(function (p) { p.addEventListener('pointerenter', function (e) { if (e.pointerType === 'mouse') { var b = p.querySelector('.fx-scr'); b && scramble(b); } }); });
  }

  /* ---- marquee: second, hidden copy of the chains for a seamless loop ------- */
  $$('.mq-track').forEach(function (tr) {
    var list = tr.querySelector('.chains'); if (!list) return;
    var c = list.cloneNode(true); c.setAttribute('aria-hidden', 'true'); tr.appendChild(c);
  });

  /* ---- header hairline, progress bar, parallax fallback --------------------- */
  var top = $('#top'), bar = $('.prog span');
  var cssScroll = window.CSS && CSS.supports && CSS.supports('animation-timeline: scroll()');
  var navLinks = $$('.nav a');
  if (io) {
    var secIO = new IntersectionObserver(function (es) {
      es.forEach(function (e) { if (e.isIntersecting) navLinks.forEach(function (a) { a.classList.toggle('cur', a.getAttribute('href') === '#' + e.target.id); }); });
    }, { rootMargin: '-45% 0px -50% 0px' });
    $$('main section[id]').forEach(function (s) { secIO.observe(s); });
  }

  /* ---- entrance reveal fallback (CSS view() timelines where supported) ----- */
  var rv = $$('.rv');
  rv.forEach(function (el) { var p = el.parentNode; p.__rvi = (p.__rvi || 0) + 1; el.style.setProperty('--i', Math.min(p.__rvi - 1, 8)); });
  if (!(window.CSS && CSS.supports && CSS.supports('animation-timeline: view()'))) {
    if (io && !still()) {
      var rvIO = new IntersectionObserver(function (es) {
        es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add('in'); rvIO.unobserve(e.target); } });
      }, { rootMargin: '0px 0px -8% 0px' });
      rv.forEach(function (el) { rvIO.observe(el); });
    } else rv.forEach(function (el) { el.classList.add('in'); });
  }

  /* ---- story: sticky phone; cards scroll over it (Aceternity sticky-scroll idea) */
  var grid = $('#storyGrid'), sp = $('.story-phone');
  var spImgs = sp ? $$('.phone img', sp) : [], spOrb = sp ? $('.orb', sp) : null;
  var steps = $$('.sstep'), cards = steps.map(function (s) { return s.querySelector('.scard'); });
  var labels = sp ? $$('.ilabels > span', sp) : [], ilab = sp ? $('.ilabels', sp) : null;
  var rail = $('.rail span'), cur = -1;
  function island() { if (!ilab || cur < 0) return; ilab.style.width = labels[cur].offsetWidth + 'px'; }
  labels.forEach(function (l) { l.style.width = 'max-content'; l.style.justifySelf = 'start'; });
  function setStep(i) {
    if (!sp || i === cur) return; cur = i;
    sp.setAttribute('data-step', i);
    spImgs.forEach(function (im, k) { im.classList.toggle('on', k === i); });
    steps.forEach(function (s, k) { s.classList.toggle('cur', k === i); });
    labels.forEach(function (l, k) { l.classList.toggle('on', k === i); });
    spOrb.classList.toggle('mid', i === 1); spOrb.classList.toggle('on', i === 2);
    island();
  }
  hooks.push(function () { requestAnimationFrame(island); });
  function story() {
    if (!grid) return;
    var vh = innerHeight, g = grid.getBoundingClientRect();
    if (g.bottom < -vh || g.top > vh * 2) return;
    var i = 0;
    if (wide && wide.matches) {
      var mid = vh / 2, best = 1e9;
      steps.forEach(function (s, k) { var r = s.getBoundingClientRect(), c = Math.abs(r.top + r.height / 2 - mid); if (c < best) { best = c; i = k; } });
      if (rail) rail.parentNode.style.setProperty('--sp', Math.max(0, Math.min(1, (mid - g.top) / g.height)).toFixed(4));
      cards.forEach(function (c) { c.style.removeProperty('--co'); });
    } else {
      cards.forEach(function (c, k) {
        var r = c.getBoundingClientRect(), pin = vh - 16 - r.height;
        if (r.top <= pin + 2) i = k;
        /* a card leaving upward fades as it crosses the phone */
        var gone = pin - r.top;
        c.style.setProperty('--co', still() ? 1 : Math.max(0, Math.min(1, 1 - gone / (r.height * .9))).toFixed(3));
      });
    }
    setStep(i);
  }
  if (sp) {
    setStep(0);
    /* tap the phone to go to the next state */
    grid.querySelector('.sp-body').style.pointerEvents = 'auto';
    grid.querySelector('.sp-body').addEventListener('click', function () {
      var n = steps[(cur + 1) % 3]; if (!n) return;
      var y = n.getBoundingClientRect().top + scrollY - (wide.matches ? innerHeight * .1 : innerHeight * .08);
      if (cur === 2) y = steps[0].getBoundingClientRect().top + scrollY - innerHeight * .4;
      scrollTo({ top: y, behavior: still() ? 'auto' : 'smooth' });
    });
  }

  /* one passive scroll loop for everything scroll-linked */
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
      story();
    });
  }
  window.addEventListener('scroll', onScroll, { passive: true });
  window.addEventListener('resize', onScroll, { passive: true });
  onScroll();

  /* ---- looks: animated tabs + 3D carousel ---------------------------------- */
  var stage = $('#lookStage'), tabs = $$('#lookTabs [role=tab]'), states = $$('#stateSeg button');
  var ORDER = ['l1', 'l2', 'l3'];
  function ind(seg) {
    var on = seg.querySelector('[aria-selected="true"],[aria-pressed="true"]'), i = seg.querySelector('.ind');
    if (!on || !i) return;
    i.style.setProperty('--iw', on.offsetWidth + 'px'); i.style.setProperty('--ix', on.offsetLeft + 'px');
  }
  function layout() {
    var sel = stage.getAttribute('data-sel'), st = stage.getAttribute('data-state');
    var si = ORDER.indexOf(sel), rtl = d.dir === 'rtl';
    $$('.lphone', stage).forEach(function (f) {
      var lk = f.getAttribute('data-look'), off = ORDER.indexOf(lk) - si;
      if (off === 2) off = -1; if (off === -2) off = 1;
      if (rtl) off = -off;
      f.setAttribute('data-pos', off);
      f.querySelector('img').setAttribute('data-shot', lk + ':' + st);
    });
    tabs.forEach(function (t) { var on = t.getAttribute('data-look') === sel; t.setAttribute('aria-selected', String(on)); t.tabIndex = on ? 0 : -1; });
    stage.setAttribute('aria-labelledby', 'tab-' + sel);
    states.forEach(function (b) { b.setAttribute('aria-pressed', String(b.getAttribute('data-state') === st)); });
    $$('.look-desc p').forEach(function (p) { p.classList.toggle('on', p.getAttribute('data-look') === sel); });
    window.aethFill(stage);
    $$('.seg').forEach(ind);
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
  $$('.lphone', stage).forEach(function (f) { f.addEventListener('click', function () { pick(f.getAttribute('data-look')); }); });
  var sx = null, sy0 = 0;
  stage.addEventListener('touchstart', function (e) { sx = e.touches[0].clientX; sy0 = e.touches[0].clientY; }, { passive: true });
  stage.addEventListener('touchend', function (e) {
    if (sx == null) return; var dx = e.changedTouches[0].clientX - sx, dy = e.changedTouches[0].clientY - sy0; sx = null;
    if (Math.abs(dx) < 40 || Math.abs(dy) > Math.abs(dx)) return;
    var si = ORDER.indexOf(stage.getAttribute('data-sel')), step = (dx < 0) !== (d.dir === 'rtl') ? 1 : -1;
    pick(ORDER[(si + step + 3) % 3]);
  });
  layout();
  hooks.push(function () { layout(); });
  window.addEventListener('resize', function () { $$('.seg').forEach(ind); island(); });
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(function () { $$('.seg').forEach(ind); island(); });

  /* ---- bento visuals (decorative, pause off screen) ------------------------ */
  $$('.viz-sw i').forEach(function (s, k) { s.style.setProperty('--k', k); });
  var bars = $$('.viz-bars i');
  function rollBars() { bars.forEach(function (b, k) { b.style.setProperty('--h', (0.25 + 0.7 * Math.abs(Math.sin(k * 1.7 + Date.now() / 2300))).toFixed(2)); }); }
  rollBars();
  var pill = $('.viz-auto .pill'), rot = $$('.viz-lang i'), ri = 0;
  if (!still()) {
    setInterval(function () {
      if (pill && onScreen(pill)) { var b = pill.classList.toggle('b'); pill.querySelector('.a').classList.toggle('on', !b); pill.querySelector('.b').classList.toggle('on', b); }
    }, 2600);
    setInterval(function () { if (bars.length && onScreen(bars[0])) rollBars(); }, 2300);
    setInterval(function () {
      if (!rot.length || !onScreen(rot[0])) return;
      var o = rot[ri]; o.classList.remove('on'); o.classList.add('out');
      setTimeout(function () { o.classList.remove('out'); }, 600);
      ri = (ri + 1) % rot.length; rot[ri].classList.add('on');
    }, 2000);
  }

  /* ---- pointer effects: spotlight, tilt, magnetic (mouse only) ------------- */
  function fine() { return desk && desk.matches && !still(); }
  var mags = $$('.mag'), feats = $('.feats-sec'), pend = null;
  document.addEventListener('pointermove', function (e) {
    if (e.pointerType !== 'mouse') return;
    var g = e.target.closest && e.target.closest('.glow');
    if (g) { var r = g.getBoundingClientRect(); g.style.setProperty('--mx', (e.clientX - r.left) + 'px'); g.style.setProperty('--my', (e.clientY - r.top) + 'px'); }
    if (!fine()) return;
    var queued = !!pend; pend = e;
    if (queued) return;
    requestAnimationFrame(function () {
      var ev = pend; if (!ev) return;
      /* Motion-Primitives Magnetic: pull toward the cursor inside a small range */
      mags.forEach(function (m) {
        var r = m.getBoundingClientRect(), cx = r.left + r.width / 2, cy = r.top + r.height / 2;
        var dx = ev.clientX - cx, dy = ev.clientY - cy, dist = Math.sqrt(dx * dx + dy * dy), R = Math.max(r.width, r.height) * 0.5 + 40;
        if (dist < R) { var k = 0.28 * (1 - dist / R); m.style.setProperty('--gx', (dx * k).toFixed(1) + 'px'); m.style.setProperty('--gy', (dy * k).toFixed(1) + 'px'); m.classList.add('pull'); }
        else if (m.classList.contains('pull')) { m.classList.remove('pull'); m.style.removeProperty('--gx'); m.style.removeProperty('--gy'); }
      });
      if (feats) { var fr = feats.getBoundingClientRect(); if (ev.clientY > fr.top && ev.clientY < fr.bottom) { feats.style.setProperty('--dx', (ev.clientX - fr.left) + 'px'); feats.style.setProperty('--dy', (ev.clientY - fr.top) + 'px'); } }
      pend = null;
    });
  }, { passive: true });
  $$('.tilt').forEach(function (el) {
    var target = el.classList.contains('stage') ? $('.phone.front', el) : el.querySelector('.frame');
    el.addEventListener('pointermove', function (e) {
      if (e.pointerType !== 'mouse' || !fine()) return;
      var r = el.getBoundingClientRect(), x = (e.clientX - r.left) / r.width - .5, y = (e.clientY - r.top) / r.height - .5;
      var t = el.classList.contains('stage') ? $('.phone.front', el) : el;
      t.style.setProperty('--rx', (-y * 10).toFixed(2) + 'deg'); t.style.setProperty('--ry', (x * 12).toFixed(2) + 'deg');
    });
    el.addEventListener('pointerleave', function () { var t = el.classList.contains('stage') ? $('.phone.front', el) : el; t.style.removeProperty('--rx'); t.style.removeProperty('--ry'); });
  });

  /* ---- slide-to-download (look-3 «slide to connect»), spring like the app -- */
  $$('.slide').forEach(function (el) {
    var knob = el.querySelector('.knob'), fill = el.querySelector('.fill');
    if (!el.querySelector('.shine')) { var sh = document.createElement('span'); sh.className = 'shine'; sh.setAttribute('aria-hidden', 'true'); el.insertBefore(sh, fill); }
    var startX = 0, dx = 0, max = 0, dragging = false, moved = false, p = 0, v = 0, raf = 0;
    function sign() { return d.dir === 'rtl' ? -1 : 1; }
    function apply(q) { knob.style.transform = 'translateX(' + (q * max * sign()) + 'px)'; fill.style.width = (62 + Math.max(0, q) * max) + 'px'; }
    function springTo(target, done) {
      cancelAnimationFrame(raf);
      if (still()) { p = target; apply(p); done && done(); return; }
      var last = performance.now();
      (function tick(now) {
        var dt = Math.min(0.032, (now - last) / 1000); last = now;
        var k = 260, c = 16;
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
      else springTo(0, function () { knob.style.transform = ''; fill.style.width = ''; });
    }
    knob.addEventListener('pointerup', end);
    knob.addEventListener('pointercancel', function () { dragging = false; el.classList.remove('dragging'); springTo(0); });
    el.addEventListener('pointerenter', function (e) { if (e.pointerType === 'mouse' && !dragging && !still()) { measure(); v = 1.4; springTo(0); } });
    el.addEventListener('click', function (e) { if (moved) { e.preventDefault(); moved = false; } });
    window.addEventListener('pageshow', function () { el.classList.remove('done'); p = 0; v = 0; knob.style.transform = ''; fill.style.width = ''; });
  });
})();
