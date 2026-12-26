/// Location band + flag WHEEL (v5 — the «نمای 2» redesign of owner round 19).
///
/// BAND ORDER (v5, owner CSS «Group 15»/«Group 115»): the flag wheel sits
/// on TOP (y 636–688), the country row BELOW it (y 703–748) — the reverse
/// of the v4.13 order. The row itself:
///   [country name] —— [UP-chevron above the map icon, both at the EXACT
///   screen centre] —— [ping / آفلاین]
/// The «Hicon / Linear / Down 2» chevron rides 180°-rotated (pointing UP
/// at the wheel) and the Map glyph renders 180°-rotated like the CSS
/// (`transform: rotate(-180deg)`). The map icon is laid out independently
/// of both texts (two EQUAL Expanded slots + a fixed-width centre box), so
/// NO text change can ever move it off centre.
///   * connected  : name = wheel/exit country (ink) · «146 ms» green w400.
///   * disconnected: «آفلاین» in the theme ink w400.
///   * connecting : the ping slot stays empty (honest — nothing measured).
///
/// v5 — THE GREYSCALE LOCK (owner round 19: «قسمت نمایش پروتکل باید در
/// زمانی که پروتکل های غیر از سایفون و تور انتخاب میشود در حالت قطع سیاه
/// و سفید باشند و نباید قابلیت انتخاب پروتکل یا همون جابه جایی بین نقشه
/// کشور هارو داشته باشه و باید قفل باشه»): the v4.15 HIDE rule is RETIRED
/// — the band is ALWAYS laid out.
///   * Tor/Psiphon + disconnected → full colour, the real SELECTOR.
///   * every other protocol + disconnected → GREYSCALE + locked (the CSS
///     «قطع» frame: the Iran flag mask runs #252525/#FDFDFD/#3D3D3D).
///   * connected (any protocol) → full colour, locked on the exit.
/// The saturation cross-fades through ONE constant ColorFiltered tree (the
/// v4.15.1 lesson — swapping the wrapper would rebuild the PageView and
/// kill an in-flight roulette).
///
/// FLAG FALLOFF, owner CSS «Group 9» (301×52 strip, 402 frame) — unchanged:
///   centre 52×52 @ opacity 1.0 · ±1 42×42 @ 0.5 · ±2 35×35 @ 0.2.
/// v5: the clips are CIRCULAR (radius ≈ 0.47·size; round 27: rounded
/// rects, 0.30·size) and the centre flag carries a 4px ring («Ellipse 74»,
/// 58×58). Round 29: the ring is drawn PER FLAG, behind it, sized to its
/// live size and faded by its distance from the centre — it moves with
/// the flag while scrolling and hands over to the next centred flag
/// (FlagRingMotion; a hard switch under animations-off).
///
/// Flag wheel — UNBOUNDED PageView (v4.13): silently re-centered after
/// every settle — there are ALWAYS flags on BOTH edges and the cycle wraps.
///
/// CONNECT ROULETTE (v4.13): on the `connected` edge the wheel spins two
/// full laps forward and lands on the engine-reported exit country; a late
/// exit-country report RE-SPINS it. A monotonic EPOCH protocol makes every
/// programmatic spin the sole owner of the wheel; the roulette never
/// writes to the store — the engine owns the connected location.
///
/// Selection lock (v4.19 #5): ONLY the protocols whose pin the core
/// actually HONORS render the wheel as a selector (psiphon-exit + reverse
/// modes); tor-exit protocols render it as a locked DISPLAY. The
/// psiphon-EXIT modes additionally FILTER the flag list to the Psiphon
/// egress regions; a filter change re-anchors the wheel on the nearest
/// allowed flag and commits it.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../../core/app_assets.dart';
import '../../../core/country_names.dart';
import '../../../core/design_tokens.dart';
import '../../../core/desktop_scroll.dart';
import '../../../core/motion.dart';
import '../../../l10n/app_strings.dart';
import '../../../connection/transport_modes.dart' show LocationWheelPolicy;
import '../../shared/hyper_text.dart';
import 'ping_readout.dart';

class LocationHeader extends StatefulWidget {
  const LocationHeader({
    super.key,
    required this.connected,
    required this.protocolIsTorOrPsiphon,
    required this.selectable,
    required this.allowedCodes,
    required this.autoEntry,
    required this.anchorCode,
    required this.pingMs,
    required this.exitCountryCode,
    required this.onCountrySelected,
    required this.style,
    this.compact = false,
    this.viewportWidth,
    this.pingLoading = false,
    this.onPingTap,
  });

  /// UI polish 12-11 — a ping sample is in flight (the post-connect
  /// warm-up sample or a tap refresh): the slot shows the skeleton /
  /// refresh animation (see [PingReadoutView]).
  final bool pingLoading;

  /// UI polish 12-11 — tap-to-refresh on the ping readout (null ⇒ the
  /// readout is not tappable right now).
  final VoidCallback? onPingTap;

  /// Round 27 (item 5) — the settings embed (Psiphon / Tor / Lantern exit
  /// location): the SAME wheel the home screen spins, laid out on the
  /// card's own width ([viewportWidth]) with the 72 ref-px pitch kept, and
  /// a name-only row under it (no map glyph, no ping/offline slot — the
  /// settings card is a picker, not a session readout).
  final bool compact;

  /// The width the wheel lays out on in [compact] mode (the card's inner
  /// width); null = the home's inset viewport.
  final double? viewportWidth;

  final bool connected;

  /// Band-visibility family rule (v4.15 #3) — Tor/Psiphon protocols keep
  /// the band ALWAYS visible (selector or display), everything else reveals
  /// it only once connected.
  final bool protocolIsTorOrPsiphon;

  /// v4.21 — true only for the FAMILY selectors (psiphon + tor): the wheel
  /// is scrollable BEFORE connect and LOCKED on the connected location
  /// after it (owner: «در زمان قبل اتصال باید کاربر بتونه اسکرول کنه و
  /// لوکیشن رو انتخاب کنه ولی در زمان اتصال چون نقش نمایش لوکیشن رو داره
  /// باید فقط روی لوکیشن اتصال قفل باشه»).
  final bool selectable;

  /// v4.21 — the allowed country set, or null = the whole flag manifest.
  /// When non-null it is the EXACT wheel list (auto already included where
  /// it applies).
  final List<String>? allowedCodes;

  /// v4.21 — prepend the AUTO entry («خودکار» — the core's own choice) in
  /// front of the full manifest (the tor family + the reverse modes).
  final bool autoEntry;

  /// v4.21 — the wheel's ANCHOR: the current family's remembered pick
  /// ('auto' or a country code) while disconnected. A family switch
  /// re-anchors the wheel here (per-family memory, owner: «اپ باید انتخاب
  /// لوکیشن سایفون و تور رو یادش بمونه»).
  final String anchorCode;

  final int? pingMs;
  final String? exitCountryCode;

  /// Wheel selection committed (page settle / tap). The store routes it
  /// into the current family's remembered pick.
  final void Function(String code) onCountrySelected;

  /// The motion personality — the circles-selector arrival pop rides its
  /// tempos and dies under its kill-switch (OFF).
  final MotionStyle style;

  @override
  State<LocationHeader> createState() => _LocationHeaderState();
}

class _LocationHeaderState extends State<LocationHeader> {
  static const String defaultCode = 'ir';

  /// The wheel starts this many FULL CYCLES into the unbounded strip. The
  /// base is a MULTIPLE of the cycle length, so `page % cycle` IS the code
  /// index — the v4.13 first cut used 1,000,000 (106 pages past a cycle
  /// boundary), which silently shifted the whole mapping by 106 codes.
  static const int _startLap = 100000;

  List<String> _allCodes = const [defaultCode];
  List<String> _codes = const [defaultCode];
  String _selected = defaultCode;
  PageController? _pageController;

  /// The wheel shows the centre flag and two neighbours on each side.
  /// A set SHORTER than that would repeat itself on screen (owner round:
  /// Lantern offers only AUTO · DE · NL, and the strip showed «DE NL AUTO
  /// DE NL» — the same flags twice), so a short set becomes a BOUNDED
  /// strip: each flag once, the ends left empty.
  static const int _wheelSpan = 5;

  /// True when the set is too short to cycle without visible repeats.
  bool get _bounded => _cycle < _wheelSpan;

  /// The unbounded strip's rest position for the current cycle (0 for a
  /// bounded strip — page index IS the code index there).
  int get _lapBase => _bounded ? 0 : _cycle * _startLap;

  /// True while a PROGRAMMATIC animation drives the wheel (roulette /
  /// engine-follow / manifest jump): page changes update the header visually
  /// but are never committed to the store — the engine owns that channel.
  bool _programmatic = false;

  /// Roulette bookkeeping (see library doc).
  bool _rouletteRunning = false;
  bool _rouletteQueued = false;
  String? _rouletteTarget;

  /// Monotonic owner stamp for programmatic spins. Every [_spinToPage] call
  /// captures `++_epoch`; a completion that does not match the CURRENT epoch
  /// was superseded by a newer spin and must be a full no-op.
  int _epoch = 0;

  int get _cycle => _codes.length;

  @override
  void initState() {
    super.initState();
    _selected = _initialAnchor();
    _loadCodes();
  }

  /// The wheel's starting selection: while disconnected the family's
  /// remembered pick; a resumed/connected session anchors on the engine's
  /// real exit if it is already known.
  String _initialAnchor() {
    if (widget.connected && widget.exitCountryCode != null) {
      return widget.exitCountryCode!;
    }
    return widget.anchorCode;
  }

  @override
  void didUpdateWidget(covariant LocationHeader old) {
    super.didUpdateWidget(old);

    // v4.21 — FAMILY SWITCH (anchor change): re-anchor the wheel on the new
    // family's remembered pick while disconnected. Also covers the allowed
    // set change (psiphon list ⇄ full manifest). Same epoch discipline as
    // the manifest load: the re-anchor supersedes any in-flight spin.
    final setChanged =
        !_sameCodeSet(old.allowedCodes, widget.allowedCodes) ||
        old.autoEntry != widget.autoEntry;
    final anchorChanged = old.anchorCode != widget.anchorCode;
    if ((setChanged || anchorChanged) && !widget.connected) {
      _applyFilter(commit: anchorChanged);
      if (!_codes.contains(_selected) || anchorChanged) {
        _selected = _codes.contains(widget.anchorCode)
            ? widget.anchorCode
            : _codes.first;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final c = _pageController;
        if (c != null && c.hasClients) {
          // The store echoing the wheel's OWN rest commit (anchor only,
          // same set) is not a re-anchor: the wheel already rests on that
          // flag, and a jump here would cut a fling the user just started.
          final p = _safeController()?.page;
          if (!setChanged &&
              p != null &&
              (p - p.round()).abs() < 0.01 &&
              _codeAt(p.round()) == _selected) {
            return;
          }
          _epoch++; // invalidate any in-flight programmatic spin
          _programmatic = true;
          c.jumpToPage(_lapBase + _indexOf(_selected));
          _programmatic = false;
        }
      });
      return;
    }

    // v4.30 — DISCONNECT EDGE (owner round 6, the sync round): after a
    // session the wheel used to stay parked on the engine's last exit —
    // for a tor exit outside the offered set that flag is not even
    // PICKABLE — while the store held the remembered pick. Re-anchor on
    // the family's pick the moment the session ends: what the wheel shows
    // while disconnected is ALWAYS what the next connect will pin.
    if (old.connected && !widget.connected) {
      _applyFilter(commit: false);
      _selected = _codes.contains(widget.anchorCode)
          ? widget.anchorCode
          : _codes.first;
      // The jump is UNCONDITIONAL: even when `_selected` is already the
      // pick, the controller can still be parked on the session's last
      // exit page (the display union's insert may have shifted page
      // indices too). A same-page jump is a visual no-op.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final c = _pageController;
        if (c != null && c.hasClients) {
          _epoch++; // supersede any in-flight spin
          _programmatic = true;
          c.jumpToPage(_lapBase + _indexOf(_selected));
          _programmatic = false;
        }
      });
      return;
    }

    // CONNECT EDGE → roulette: spin through the countries, land on the
    // engine-reported (or currently selected) location. Fires on EVERY path
    // into `connected` — preview adapter AND the real core. Scheduled
    // POST-FRAME: scroll commands are never issued mid-build (a rebuild
    // window can transiently hold two scroll positions).
    if (!old.connected && widget.connected) {
      // v4.30 — the engine's exit may be a country this selector never
      // OFFERED (see _ensureDisplayCode): union it in BEFORE the roulette
      // targets it, so the spin lands on its real flag.
      _ensureDisplayCode(widget.exitCountryCode);
      _rouletteTarget = widget.exitCountryCode ?? _selected;
      _rouletteQueued = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _runRoulette();
      });
      return;
    }

    // Engine-reported exit country arrives/changes while connected:
    //  * if the roulette is queued/running, RE-SPIN it toward the real exit
    //    country (from the current wheel position — the two-lap feel stays;
    //    the superseded spin's completion is an epoch no-op);
    //  * otherwise follow it with the nearest-instance spin (never a long
    //    jump across the wheel).
    if (widget.connected &&
        widget.exitCountryCode != null &&
        widget.exitCountryCode != old.exitCountryCode) {
      final code = widget.exitCountryCode!;
      if (_rouletteRunning && _rouletteTarget == code) return;
      // v4.30 — an out-of-set exit joins the display set (was: the spin
      // fell into the _indexOf fallback → index 0 → the AUTO globe:
      // owner round 6 «بعد از اتصال لوکیشن رو آیکونی که برای انتخاب
      // خودکار لوکیشن در نظر گرفتیم نشون میده»).
      _ensureDisplayCode(code);
      _select(code, notify: false);
      _rouletteTarget = code;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          if (_rouletteRunning || _rouletteQueued) {
            _runRoulette();
          } else {
            _spinToCode(code);
          }
        }
      });
    }
  }

  Future<void> _loadCodes() async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    const prefix = 'assets/flags/';
    final codes =
        manifest
            .listAssets()
            .where(
              (p) =>
                  p.startsWith(prefix) &&
                  p.endsWith('.png') &&
                  // The AUTO placeholder globe shares the folder — it is NOT
                  // a country (v4.21); it enters the wheel only through the
                  // auto-entry prepend / the family lists.
                  p != '${prefix}auto.png',
            )
            .map((p) => p.substring(prefix.length, p.length - 4))
            .toList()
          ..sort();
    if (!mounted) return;
    _allCodes = codes;
    // commit:true — when the ALLOWED set excludes the current pick (the
    // psiphon filter vs the cold 'auto' default), the wheel re-anchors and
    // the store must mirror what the wheel actually shows.
    _applyFilter(commit: true);
    setState(() {});
    // The controller (if already created against the placeholder list) must
    // hop to the same code in the REAL cycle — same visual, correct index.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final c = _pageController;
      if (c != null && c.hasClients) {
        _epoch++; // invalidate any in-flight programmatic spin
        _programmatic = true;
        c.jumpToPage(_lapBase + _indexOf(_selected));
        _programmatic = false;
      }
    });
  }

  /// v4.21 — intersects the full flag manifest with [widget.allowedCodes]
  /// (manifest order kept) and re-anchors the selection when it fell out of
  /// the allowed set. The AUTO entry is prepended for the family selectors
  /// that run on the FULL manifest ([widget.autoEntry]). [commit] also
  /// writes the re-anchored pick to the store (a filter CHANGE means the
  /// protocol changed — the engine must receive the pick that is actually
  /// honorable). The commit is POST-FRAME: the manifest load often resumes
  /// mid-build, and store listeners must never be notified during a build
  /// phase.
  void _applyFilter({required bool commit}) {
    final allowed = widget.allowedCodes;
    List<String> filtered = allowed ?? _allCodes;
    if (allowed == null && widget.autoEntry) {
      filtered = [LocationWheelPolicy.autoCode, ..._allCodes];
    }
    _codes = _centerAuto(filtered.isEmpty ? _allCodes : filtered);
    if (!_codes.contains(_selected)) {
      _selected = _codes.contains(widget.anchorCode)
          ? widget.anchorCode
          : _codes.first;
      if (commit) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onCountrySelected(_selected);
        });
      }
    }
  }

  /// v4.30 — the connected DISPLAY union: the engine-reported exit may
  /// be a country the selector never OFFERED (a Tor exit relay in a
  /// country outside the snapshot when the live Onionoo refresh failed,
  /// a fresh Psiphon egress after the seed was baked). The engine truth
  /// is never fake: while CONNECTED the reported exit JOINS the display
  /// set (sorted in), so the roulette lands on its real flag instead of
  /// the old `_indexOf` fallback — index 0, the AUTO globe. Display-only:
  /// the union never enters the store, and the disconnect edge re-derives
  /// `_codes` from the offered set and re-anchors on the remembered pick.
  void _ensureDisplayCode(String? code) {
    if (code == null || code.length != 2) return;
    if (_codes.contains(code)) return;
    final hasAuto = _codes.contains(LocationWheelPolicy.autoCode);
    final next = [
      if (hasAuto) LocationWheelPolicy.autoCode,
      ...([..._codes.where((c) => c != LocationWheelPolicy.autoCode), code]..sort()),
    ];
    setState(() => _codes = _centerAuto(next));
  }

  /// Owner round (2026-12-14): on a SHORT (bounded) strip that carries the
  /// AUTO entry — Lantern's «AUTO · DE · NL» — AUTO sits in the MIDDLE and
  /// the countries flank it (it used to be the first page, so every other
  /// flag piled up on one side). With an odd number of countries the extra
  /// one goes to the right: [de, nl] → de · AUTO · nl; [de, nl, fr] →
  /// de · AUTO · nl · fr. A long (cycling) strip wraps, so AUTO already has
  /// neighbours on both sides there and the order is kept.
  static List<String> _centerAuto(List<String> codes) {
    const auto = LocationWheelPolicy.autoCode;
    if (codes.length < 2 || codes.length >= _wheelSpan || !codes.contains(auto)) {
      return codes;
    }
    final others = codes.where((c) => c != auto).toList();
    final left = others.length ~/ 2;
    return [...others.sublist(0, left), auto, ...others.sublist(left)];
  }

  static bool _sameCodeSet(List<String>? a, List<String>? b) {
    if (a == null && b == null) return true;
    if (a == null || b == null) return false;
    if (a.length != b.length) return false;
    final set = Set<String>.of(a);
    return b.every(set.contains);
  }

  int _indexOf(String code) {
    final i = _codes.indexOf(code);
    return i < 0 ? _codes.indexOf(defaultCode).clamp(0, _codes.length - 1) : i;
  }

  String _codeAt(int page) => _codes[page % _cycle];

  void _select(String code, {bool notify = true}) {
    if (_selected == code) return;
    setState(() => _selected = code);
    if (notify) widget.onCountrySelected(code);
  }

  /// The rest commit of a user scroll: the header already shows [code]
  /// (onPageChanged kept it live), so the store is told whenever its pick
  /// differs — even though `_selected` already matches.
  void _commitAtRest(String code) {
    if (_selected != code) setState(() => _selected = code);
    if (widget.anchorCode != code) widget.onCountrySelected(code);
  }

  void _ensureController(double s) {
    final embedded = widget.compact && widget.viewportWidth != null;
    _pageController ??= PageController(
      // 72px pitch on the INSET viewport (v5: the strip spans
      // pagePadding..refWidth-pagePadding like the mockup's clean side
      // margins — scale-free ratio). Round 27: the settings embed keeps
      // the same 72 ref-px pitch on the card's own width.
      viewportFraction: embedded
          ? (AethGeometry.flagPitch * s / widget.viewportWidth!).clamp(
              0.05,
              1.0,
            )
          : AethGeometry.flagPitch /
                (AethGeometry.refWidth - 2 * AethGeometry.pageHPadding),
      initialPage: _lapBase + _indexOf(_selected),
    );
  }

  /// Shortest signed step from code index [from] to [to] around the cycle.
  int _circularDelta(int to, int from, int n) {
    if (_bounded) return to - from; // no wrap on a bounded strip
    var d = (to - from) % n;
    if (d > n ~/ 2) d -= n;
    if (d < -(n ~/ 2)) d += n;
    return d;
  }

  /// The wheel's single scroll position when it is the ONLY client and
  /// layout is done — null during any rebuild/reattach window (a transient
  /// second position must never crash a paint). Every scroll command and
  /// every page read goes through this guard.
  PageController? _safeController() {
    final c = _pageController;
    if (c == null || !c.hasClients || c.positions.length != 1) return null;
    if (!c.positions.first.haveDimensions) return null;
    return c;
  }

  /// The single programmatic-scroll seam. A newer call SUPERSEDES an older
  /// in-flight one (epoch protocol): the superseded animation's completion
  /// is a full no-op — it never clears the programmatic flag, never
  /// re-centers, and never lets a mid-spin settle write to the store.
  /// Returns true only when THIS spin ran to completion as the current
  /// owner.
  Future<bool> _spinToPage(
    int page, {
    required Duration duration,
    required bool roulette,
  }) async {
    final c = _safeController();
    if (c == null || _cycle < 2) return false;
    final myEpoch = ++_epoch;
    _programmatic = true;
    _rouletteRunning = roulette;
    if (widget.style == MotionStyle.off) {
      // r27 — animations-off: the wheel lands on its page with no spin.
      c.jumpToPage(page);
      await Future<void>.value();
    } else {
      await c.animateToPage(
        page,
        duration: duration,
        curve: Curves.easeInOutCubic,
      );
    }
    if (!mounted || myEpoch != _epoch) return false; // superseded
    _programmatic = false;
    _rouletteRunning = false;
    _recenterIfFar();
    return true;
  }

  /// Engine exit-country follow: spin to the NEAREST instance of [code].
  Future<void> _spinToCode(String code) async {
    final c = _safeController();
    if (c == null || _cycle < 2) return;
    final from = c.page!.round();
    final delta = _circularDelta(_indexOf(code), from % _cycle, _cycle);
    if (delta == 0) {
      _syncSelectedToPage();
      return;
    }
    await _spinToPage(
      from + delta,
      duration: const Duration(milliseconds: MotionDurations.wheelSnap),
      roulette: false,
    );
  }

  /// CONNECT ROULETTE: two full laps forward through the countries, landing
  /// on the CURRENT [_rouletteTarget] (read at start — a late exit-country
  /// report updates it BEFORE this spin begins). Purely visual — no store
  /// writes (header updates ride the programmatic page changes; the engine
  /// owns the connected location).
  Future<void> _runRoulette() async {
    _rouletteQueued = false;
    final code = _rouletteTarget ?? _selected;
    final c = _safeController();
    if (c == null || _cycle < 2) return;
    final from = c.page!.round();
    final n = _cycle;
    if (_bounded) {
      // A short set has no lap to spin through: glide straight to the
      // target (a same-page landing is a still wheel, never a fake spin).
      final target = _indexOf(code);
      if (target != from) {
        final landed = await _spinToPage(
          target,
          duration: const Duration(milliseconds: MotionDurations.wheelGlide),
          roulette: true,
        );
        if (landed && mounted) _syncSelectedToPage();
      } else {
        _syncSelectedToPage();
      }
      return;
    }
    var forward = (_indexOf(code) - from % n) % n;
    if (forward < n ~/ 3) forward += n; // always a visible spin
    final landed = await _spinToPage(
      from + 2 * n + forward,
      duration: const Duration(milliseconds: MotionDurations.wheelRoulette),
      roulette: true,
    );
    if (landed && mounted) _syncSelectedToPage();
  }

  /// Header truth sync at rest: the header shows the country under the
  /// wheel's current rest position (never a stale captured code).
  void _syncSelectedToPage() {
    final c = _safeController();
    if (c == null) return;
    final p = c.page?.round();
    if (p == null) return;
    final code = _codeAt(p);
    if (_selected != code) setState(() => _selected = code);
  }

  /// Silent re-center: the strip repeats every cycle, so a jump of whole
  /// cycles is pixel-identical. Keeps the page index forever near [_baseOffset].
  void _recenterIfFar() {
    final c = _safeController();
    if (c == null || _cycle < 2 || _bounded) return;
    final p = c.page;
    if (p == null) return;
    final round = p.round();
    if ((p - round).abs() > 0.01) return; // only at rest
    final drift = round - _lapBase;
    final lap = (_cycle * 1000);
    if (drift > lap ~/ 2) {
      _programmatic = true;
      c.jumpToPage(round - lap);
      _programmatic = false;
    } else if (-drift > lap ~/ 2) {
      _programmatic = true;
      c.jumpToPage(round + lap);
      _programmatic = false;
    }
  }

  // ------------------------------------------------------------------
  // Header row — the centre icon is INDEPENDENT of both texts.
  // ------------------------------------------------------------------
  /// v5 — the country row block («Group 115», 45 tall): the UP-chevron
  /// rides ABOVE the map icon (both at the EXACT screen centre), the name
  /// and ping flank them on the row that is vertically centred on the map.
  Widget _buildCountryRow(BuildContext context, AppStrings strings, double s) {
    final connected = widget.connected;
    // v6 (owner round 23: «در زبان های مختلف لوکیشن اتصال همچنان به زبان
    // فارسی نوشته میشه … نام لوکیشن های اتصال هم باید برای همه زبان های
    // اپ ترجمه بشه») — the name reads the ACTIVE LOCALE's own table
    // (fa/en/ru/zh/tk), falling back to English, then the upper-cased
    // code — never the Persian spelling under a non-Persian tongue.
    final languageCode = Localizations.maybeLocaleOf(context)?.languageCode;
    final nameText = countryName(_selected, locale: languageCode) ?? '';

    // Ping slot: green «146 ms» when measured, «آفلاین» in the theme ink
    // when disconnected (owner CSS «حالت قطع»: #141C16, w400/15), empty
    // while the engine walks (nothing measured yet).
    // UI polish 12-11: connected-but-unmeasured reads '' under the
    // skeleton while a sample is pending, «— ms» once it failed.
    final pingText = connected
        ? (widget.pingMs != null
              ? strings.pingMs(widget.pingMs!)
              : (widget.pingLoading ? '' : strings.pingUnavailable))
        : strings.offline;

    Widget slot({
      required Alignment alignment,
      required EdgeInsets pad,
      required String text,
      required TextStyle style,
      TextDirection? dir,
      bool gradientInk = false,
    }) {
      // v8a (owner round 18: «روی متن قسمت نام کشور و قسمت نمایش پینگ هم
      // Hyper Text رو اعمال کن») — the flutterfx fx_10_hyper_text decode,
      // native. The RESTING render is byte-identical to the old Text
      // (style/ellipsis/direction preserved); only CHANGES animate.
      //
      // v5.2 (owner round 21) — [gradientInk] paints the resting accent
      // through the redesign's own GREEN gradient sweep («گردینت سبز و
      // قرمز … برای المان های سبز و قرمز رنگ دیگه هم اعمال کن»): a
      // ShaderMask in srcIn mode over the decoded glyphs, exactly the
      // trick the look-1 logo tint carries. The style's own color still
      // sets the OFF/flat pose.
      Widget content = HyperText(
        text,
        style: widget.style,
        textStyle: style,
        textDirection: dir,
      );
      if (gradientInk) {
        content = ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) => LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: AethColors.accentStops,
          ).createShader(bounds),
          child: content,
        );
      }
      return Expanded(
        child: Align(
          alignment: alignment,
          child: Padding(padding: pad, child: content),
        ),
      );
    }

    // Round 27 — the settings embed: the name alone, centred under the
    // wheel (same ink, size and HyperText decode as the home row).
    if (widget.compact) {
      return SizedBox(
        height: 24 * s,
        child: Center(
          child: HyperText(
            nameText,
            key: const ValueKey('location-wheel-name'),
            style: widget.style,
            textStyle: TextStyle(
              fontFamily: 'IRANYekanX',
              fontWeight: FontWeight.w500,
              fontSize: 15 * s,
              color: AethColors.textPrimary,
            ),
          ),
        ),
      );
    }

    // v5 owner CSS: the name carries the theme ink in BOTH states
    // («ایران … color: #141C16», w500/15); the ping is the accent green
    // w400/15 only when measured.
    final nameStyle = TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: FontWeight.w500,
      fontSize: 15 * s,
      color: AethColors.textPrimary,
    );
    // v5.2: the measured ping renders through the GREEN gradient sweep.
    final pingMeasured = connected && widget.pingMs != null;
    final pingStyle = TextStyle(
      fontFamily: 'IRANYekanX',
      fontWeight: FontWeight.w400,
      fontSize: 15 * s,
      color: pingMeasured ? AethColors.accentConnected : AethColors.textPrimary,
    );

    // The chevron: «Hicon / Linear / Down 2» rotated −180° → pointing UP
    // at the wheel (its 24-box rides the block's top; the 4px visual sits
    // at y 10–14, mockup-measured).
    final chevron = Transform.rotate(
      angle: math.pi,
      child: SvgPicture.asset(
        AppAssets.iconDown2,
        width: 24 * s,
        height: 24 * s,
        colorFilter: ColorFilter.mode(AethColors.textPrimary, BlendMode.srcIn),
      ),
    );

    // The 180°-rotated Map glyph — the row's centre anchor.
    final mapIcon = Transform.rotate(
      angle: math.pi,
      child: SvgPicture.asset(
        AppAssets.iconMap,
        key: const ValueKey('location-map-icon'),
        width: 24 * s,
        height: 24 * s,
        colorFilter: ColorFilter.mode(AethColors.textPrimary, BlendMode.srcIn),
      ),
    );

    // The block («Group 115», 45 tall): chevron box on top (y 0–24,
    // 3px overlap), the name/map/ping row at y 21–45 — the texts centre
    // on the MAP box exactly like the mockup (texts y 725–747).
    // Two EQUAL Expanded slots + the fixed map box ⇒ the icon is at the
    // exact horizontal centre of the screen at all times, whatever the
    // texts read (owner defect round 4 #1).
    return SizedBox(
      height: AethGeometry.countryRowHeight * s,
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Stack(
          children: [
            // The chevron box, centred (CSS boxes overlap the map by 3px).
            Padding(
              padding: EdgeInsets.only(bottom: 24 * s - 3 * s),
              child: Center(child: chevron),
            ),
            // The name · map · ping row, pinned to the block's bottom half.
            Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                height: 24 * s,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    slot(
                      alignment: Alignment.centerRight,
                      pad: EdgeInsets.only(
                        right: AethGeometry.locationSideGap * s,
                      ),
                      text: nameText,
                      style: nameStyle,
                    ),
                    SizedBox(
                      width: 24 * s,
                      child: Center(child: mapIcon),
                    ),
                    if (connected)
                      // UI polish 12-11 — the tappable one-shot readout
                      // (skeleton → value decode; tap = one re-measure).
                      // The touch padding (6 px) is taken out of the side
                      // gap so the text sits exactly where it did.
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: EdgeInsets.only(
                              left: AethGeometry.locationSideGap * s - 6 * s,
                            ),
                            child: OverflowBox(
                              alignment: Alignment.centerLeft,
                              maxHeight: 40 * s,
                              child: PingReadoutView(
                                text: pingText,
                                textStyle: pingStyle,
                                style: widget.style,
                                scale: s,
                                loading: widget.pingLoading,
                                hasValue: pingMeasured,
                                gradientInk: pingMeasured,
                                onTap: widget.onPingTap,
                                semanticsLabel: widget.pingLoading
                                    ? strings.pingMeasuring
                                    : strings.pingRefresh,
                              ),
                            ),
                          ),
                        ),
                      )
                    else
                      slot(
                        alignment: Alignment.centerLeft,
                        pad: EdgeInsets.only(
                          left: AethGeometry.locationSideGap * s,
                        ),
                        text: pingText,
                        style: pingStyle,
                        dir: TextDirection.ltr,
                        gradientInk: pingMeasured,
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    _pageController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppStrings.of(context);
    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final connected = widget.connected;

    // v4.21 + v5 — the lock rule: a family selector is scrollable ONLY
    // while disconnected; once connected the band is a pure DISPLAY locked
    // on the connected location (the roulette lands there and no user
    // scroll can move it). Non-family protocols are ALWAYS locked — v5
    /// keeps them VISIBLE but GREYSCALE while disconnected (the round-19
    /// decree) instead of hiding the band.
    final selectable = widget.selectable;
    final locked = widget.connected || !selectable;

    _ensureController(s);

    final wheel = _FlagsWheel(
      codes: _codes,
      bounded: _bounded,
      controller: _pageController!,
      locked: locked,
      style: widget.style,
      onTapFlag: locked
          ? null
          : (page) {
              // v4.30 — THE TAP COMMIT (owner round 6: «هرچقدر تغیر بدی
              // لوکیشن رو تغیر نمیده»). The old path delegated the commit
              // to the settle — and that commit was DEAD CODE for taps: the
              // ScrollEndNotification is dispatched synchronously inside
              // the scroll activity's end, while `_programmatic` is still
              // true (the animateToPage continuation that clears it runs a
              // microtask LATER), so `if (!_programmatic) _select(...)`
              // never fired. The wheel DISPLAYED the tapped flag while the
              // store kept the previous pick — a psiphon tap on آمریکا
              // left the pin at the settings pick (صربستان) and a tor tap
              // never left 'auto'. Commit HERE, deterministic and
              // ordering-free; the spin below is pure visual.
              _select(_codeAt(page));
              unawaited(
                _spinToPage(
                  page,
                  duration: const Duration(
                    milliseconds: MotionDurations.wheelTap,
                  ),
                  roulette: false,
                ),
              );
            },
      onPageSettled: (page) {
        // User-driven settle: commit the selection; programmatic settles
        // (roulette / engine follow) never touch the store.
        //
        // v4.30.1 — AND NEVER RE-CENTER FROM A PROGRAMMATIC SETTLE. A
        // recenter jump dispatches a synchronous ScrollEndNotification
        // from inside jumpTo→goIdle while the pixels are STILL the OLD
        // ones (setPixels has not run yet) — so a notification-driven
        // `_recenterIfFar` here computed the SAME far drift again, jumped
        // again, and ping-ponged until the stack died (the round-6 tor
        // regression: the display-union insert shifts `_lapBase`
        // mid-session, which parked the raw landing page beyond the
        // lap/2 corridor for the first time). Every programmatic jump
        // (the recenter's own, the anchor/disconnect/load re-anchors)
        // holds `_programmatic = true` across its synchronous window, so
        // THIS guard cuts the recursion at its first nesting; the
        // explicit `_recenterIfFar()` after a completed `_spinToPage`
        // (outside the flag window) is the one legitimate programmatic
        // recenter and still runs.
        if (!_programmatic) {
          _commitAtRest(_codeAt(page));
          _recenterIfFar();
        }
      },
      // Owner round (2026-12-14, «دونه دونه جابه‌جا میشه»): while the
      // finger or a fling is moving the wheel, a page change only updates
      // the header. It used to commit to the store on EVERY flag passed —
      // the store echoed it back as a new anchor, the anchor re-jump
      // killed the running fling, and the wheel could only move one flag
      // per swipe. The store now hears the pick once, when the wheel
      // rests (onPageSettled above).
      onPageChanged: (page) {
        final code = _codeAt(page);
        if (_selected != code) setState(() => _selected = code);
      },
    );

    final band = Column(
      key: const ValueKey('location-band'),
      children: [
        // v5 — the WHEEL leads the band (owner CSS «Group 15»: flags y
        // 636–688, country row 703–748).
        Padding(
          // v5 — the mockup's clean side margins: the strip spans
          // x 33–369 on the 402 frame (the ±2 flags end inside them).
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 0 : AethGeometry.pageHPadding * s,
          ),
          // Round 29 — the selection ring is no longer a fixed slot
          // painted behind the strip: every flag carries its own ring
          // (see _FlagsWheel), so it travels with the flag. The band keeps
          // its ring-tall layout; the wheel overflows it by a hair of
          // headroom so the arrival pop never clips the ring's stroke.
          child: SizedBox(
            height: AethGeometry.flagRingSize * s,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: 0,
                  right: 0,
                  top: -_FlagsWheelState.ringHeadroom * s,
                  bottom: -_FlagsWheelState.ringHeadroom * s,
                  child: wheel,
                ),
              ],
            ),
          ),
        ),
        SizedBox(height: AethGeometry.gapFlagsToRow * s),
        _buildCountryRow(context, strings, s),
      ],
    );

    // v5 — THE GREYSCALE LOCK replaces the v4.15 hide rule: the band is
    // ALWAYS laid out; a non-family protocol keeps it GREYSCALE + locked
    /// while disconnected (owner round 19). One constant ColorFiltered
    /// tree cross-fades the saturation (the v4.15.1 lesson — the wrapper
    /// must never change shape or the PageView's element dies mid-spin).
    final grayscale = locked && !connected;
    return FlagSaturation(
      key: const ValueKey('flag-saturation'),
      grayscale: grayscale,
      child: band,
    );
  }
}

/// v5 — the greyscale seam: ONE constant ColorFiltered tree whose
/// saturation cross-fades (1 = full colour, 0 = greyscale). The wrapper
/// NEVER changes shape — swapping it in/out would rebuild the PageView
/// subtree and kill an in-flight roulette (the v4.15.1 lesson).
class FlagSaturation extends StatelessWidget {
  const FlagSaturation({
    super.key,
    required this.grayscale,
    required this.child,
  });

  /// The TARGET saturation state (the semantic bit tests can read); the
  /// 420 ms tween is presentation only.
  final bool grayscale;
  final Widget child;

  /// The luminance-preserving saturation matrix at [s] (1 = identity).
  static List<double> matrix(double s) {
    const r = 0.2126, g = 0.7152, b = 0.0722;
    return <double>[
      r + (1 - r) * s, g - g * s, b - b * s, 0, 0, //
      r - r * s, g + (1 - g) * s, b - b * s, 0, 0, //
      r - r * s, g - g * s, b + (1 - b) * s, 0, 0, //
      0, 0, 0, 1, 0, //
    ];
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(end: grayscale ? 0.0 : 1.0),
      duration: MotionScope.of(context) == MotionStyle.off
          ? Duration.zero
          : const Duration(milliseconds: MotionDurations.saturation),
      curve: Curves.easeInOutCubic,
      builder: (context, sat, child) => ColorFiltered(
        colorFilter: ColorFilter.matrix(matrix(sat)),
        child: child,
      ),
      child: child,
    );
  }
}

/// The horizontal flag wheel — UNBOUNDED PageView (v4.13).
///
/// v4.35 (owner round 11, item 7: «تغیر حالت بین دارک مود و لایت مود روی
/// حالت پرچم‌های نمایش لوکیشن صفحه اصلی اثر میزاره») — ROOT CAUSE: the
/// falloff (size + opacity per flag) is read from the controller at item
/// BUILD time; the first build runs BEFORE the controller has dimensions,
/// so every item fell back to distance-0 (ALL flags full-size/full-opacity)
/// — and nothing rebuilt the items afterwards (the initial re-anchor jump
/// is a pixel NO-OP, so the controller never notified), leaving the wrong
/// falloff on screen until the NEXT store notification happened to rebuild
/// the tree — which is exactly what the owner saw: toggling the theme
/// suddenly changed the flags' state. The fix: one extra rebuild after the
/// first layout, so the items re-read the REAL page from the very first
/// seconds and the theme toggle can no longer be the thing that "fixes"
/// the wheel.
///
/// THE CIRCLES-SELECTOR ARRIVAL (the flutterfx round): when a flag lands
/// under the centre mark it POPS the flutterfx way — the
/// `circles_selector` demo's selected circle: a quick overshoot spring
/// (mass 2 / stiffness 600 / damping 8, verbatim) swings it up to the
/// selected size, past it a hair, and back; the ±1/±2 neighbours are
/// SHOVED outward with the demo's radial falloff while the selection
/// lives; the departing flag sags back onto its falloff size on the
/// demo's softer collapse spring (mass 2 / stiffness 150 / damping 20).
/// The RESTING geometry stays the committed Group-9 falloff exactly
/// (52/42/35, pitch 72) — the owner's pixel-verified frames own the
/// steady state; the circles-selector owns the ARRIVAL (owner: «زمانی که
/// پرچم کشور انتخابی وسط قرار گرفت انیمیشن روی پرچم‌ها … به این سبک
/// اعمال بشه»). OFF parks every spring.
class _FlagsWheel extends StatefulWidget {
  const _FlagsWheel({
    required this.codes,
    required this.bounded,
    required this.controller,
    required this.locked,
    required this.style,
    required this.onTapFlag,
    required this.onPageSettled,
    required this.onPageChanged,
  });

  final List<String> codes;

  /// A short set: one instance of each flag, no wrap (see [_LocationHeaderState._wheelSpan]).
  final bool bounded;
  final PageController controller;
  final bool locked;
  final MotionStyle style;
  final void Function(int page)? onTapFlag;
  final void Function(int page) onPageSettled;
  final void Function(int page) onPageChanged;

  @override
  State<_FlagsWheel> createState() => _FlagsWheelState();
}

class _FlagsWheelState extends State<_FlagsWheel>
    with TickerProviderStateMixin {
  /// Set after the one-shot post-layout rebuild (see the class doc).
  bool _primed = false;

  /// v6 (owner round 23: «وقتی روی دکمه تغیر حالت دارک مود و لایت مود
  /// کلیک میشه اسکیل پرچم های نمایش لوکیشن به هم میریزه و بعد از مدتی
  /// خودش درست میشه») — the LAST page the controller reported while SAFE
  /// (dimensions live, exactly one position). Any rebuild/reattach window
  /// that leaves the controller unreadable now falls back to THIS memo
  /// instead of the item's own index: the old fallback rendered EVERY
  /// visible flag at distance 0 — full-size, full-opacity, the scrambled
  /// wheel — until the next store notification happened to rebuild the
  /// tree (the self-correcting lag the owner saw). The memo keeps the
  /// REAL falloff on screen through any such window.
  double? _lastSafePage;

  /// v4.15 #3 — owner CSS «Group 9» falloff, restated from the 402 frame:
  /// centre 52 @ 1.0 · ±1 42 @ 0.5 · ±2 35 @ 0.2 (flat beyond ±2 —
  /// everything past ±2 is off the 301-wide strip anyway).
  static const List<double> _sizes = [52, 42, 35];
  static const List<double> _opacities = [1.0, 0.5, 0.2];

  // ------------------------------------------------------------------
  // The circles-selector port (flutterfx `circles_selector`, verbatim
  // springs; the grid became the 1-D wheel).
  // ------------------------------------------------------------------

  /// The demo's `quickOvershootSpring` — the arrival pop.
  static const SpringDescription _popSpring = SpringDescription(
    mass: 2,
    stiffness: 600,
    damping: 8,
  );

  /// The demo's `spring` — the release/collapse.
  static const SpringDescription _collapseSpring = SpringDescription(
    mass: 2,
    stiffness: 150,
    damping: 20,
  );

  /// Live arrival pops, keyed by CODE index (page % n) — the demo's
  /// `Map<int, AnimationController>` pattern. Bounded: a new centre
  /// retires every other entry, so at most a handful ever live.
  final Map<int, AnimationController> _pops = {};

  /// The last centre page seen (the rounded controller page) — the pop
  /// fires when it CHANGES (arrive / pass / land).
  int? _centerPage;

  /// How far past the resting size the overshoot may peak (× selected
  /// size). The demo's selected circle rests 2×; the wheel's frames own
  /// the resting 52, so the pop is the ARRIVAL and the overshoot the
  /// flourish: peak ≈ 52 × 1.08.
  static const double _overshootAmp = 0.25;

  /// The ±1 neighbours' outward shove at full pop (design px) — the
  /// demo's neighbour displacement, scaled to the 72-px pitch strip.
  static const double _pushMax = 6.0;

  /// Round 29 — vertical headroom (design px, each side) past the ring's
  /// resting 58: the pop's peak flag (≈ 56.6) + the ring gap reaches
  /// ≈ 62.6, so 3 px keeps the stroke whole through the overshoot.
  static const double ringHeadroom = 3.0;

  (double, double) _lookFor(double distance) {
    final d = distance.abs();
    if (d >= _sizes.length - 1) return (_sizes.last, _opacities.last);
    final i = d.floor();
    final t = d - i;
    return (
      _sizes[i] + (_sizes[i + 1] - _sizes[i]) * t,
      _opacities[i] + (_opacities[i + 1] - _opacities[i]) * t,
    );
  }

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onWheelScrolled);
  }

  @override
  void didUpdateWidget(covariant _FlagsWheel old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_onWheelScrolled);
      widget.controller.addListener(_onWheelScrolled);
      _centerPage = null; // re-arm against the new controller
    }
    // A family/manifest switch re-keys every pop (page % n changed its
    // meaning) — retire them all and let the next centre re-arm. CONTENT
    // comparison: the store's wheel lists are rebuilt as fresh instances
    // on every notify (same entries), and retiring on an identical set
    // would kill the live pop on every selection commit.
    if (!_sameCodes(old.codes, widget.codes)) {
      _retireAllPops();
      _centerPage = null;
    }
    // The kill-switch: OFF parks every spring.
    if (old.style != MotionStyle.off && widget.style == MotionStyle.off) {
      _retireAllPops();
    }
  }

  /// Element-wise equality (the lists are short; the store hands the
  /// wheel a freshly-built instance on every notify).
  static bool _sameCodes(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onWheelScrolled);
    for (final c in _pops.values) {
      c.dispose();
    }
    _pops.clear();
    super.dispose();
  }

  void _retireAllPops() {
    final live = Map.of(_pops);
    _pops.clear();
    for (final e in live.entries) {
      _retireController(e.key, e.value);
    }
    if (live.isNotEmpty) setState(() {});
  }

  /// The demo's deselect: collapse toward zero on the soft spring, then
  /// dispose. [key] is only used to guard the removal (a re-fired pop
  /// replaces the map entry and adopts the controller).
  void _retireController(int key, AnimationController c) {
    if (c.isAnimating) {
      // Keep rendering while it sags home.
      _pops[key] = c;
      c.animateWith(SpringSimulation(_collapseSpring, c.value, 0, -1)).then((
        _,
      ) {
        if (!mounted) {
          c.dispose();
          return;
        }
        if (_pops[key] == c) {
          setState(() => _pops.remove(key));
          c.dispose();
        }
      });
    } else {
      c.dispose();
    }
  }

  /// The centre mark moved onto a new page — the circles-selector's
  /// "tap": the new centre pops, everyone else retires.
  void _onWheelScrolled() {
    final controller = widget.controller;
    if (!controller.hasClients ||
        controller.positions.length != 1 ||
        !controller.positions.first.haveDimensions) {
      return;
    }
    final p = controller.page;
    if (p == null) return;
    final center = p.round();
    if (center == _centerPage) return;
    _centerPage = center;
    if (widget.style == MotionStyle.off) return;
    final n = widget.codes.length;
    if (n == 0) return;
    final key = center % n;

    for (final k in _pops.keys.toList()) {
      if (k == key) continue;
      final c = _pops.remove(k)!;
      _retireController(k, c);
    }

    final existing = _pops[key];
    if (existing != null) {
      // Re-centered mid-release (a bounce back / a re-tap): re-pop from
      // wherever it is now.
      existing.animateWith(SpringSimulation(_popSpring, existing.value, 1, 1));
      return;
    }
    final c = AnimationController.unbounded(vsync: this);
    _pops[key] = c;
    c.animateWith(SpringSimulation(_popSpring, 0, 1, 1));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    if (!_primed) {
      // One extra build after this frame: by then the controller has
      // dimensions and every item's falloff re-reads the REAL page.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() => _primed = true);
          _onWheelScrolled(); // arm the centre mark (the welcome pop)
        }
      });
    }
    final controller = widget.controller;
    final codes = widget.codes;

    final s = MediaQuery.sizeOf(context).width / AethGeometry.refWidth;
    final n = codes.length;

    // v4.15 #3: the greyscale ColorFiltered wrapper is RETIRED — the locked
    // band is HIDDEN while disconnected instead (see the reveal seam in the
    // parent), and a connected display shows full colour.
    return Directionality(
      textDirection: TextDirection.ltr,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (notification is ScrollEndNotification) {
            final p = controller.position.haveDimensions
                ? controller.page
                : null;
            if (p != null) widget.onPageSettled(p.round());
          }
          return false;
        },
        child: SizedBox(
          // The circles-selector overshoot peaks ≈ 9 % past the selected
          // size — the strip is the ring's resting height plus headroom
          // on both sides so neither the popping flag nor the ring it
          // carries clips against the PageView's own viewport edge. The
          // resting geometry is untouched: the flags still centre on the
          // same line and the committed frames keep their sizes.
          height: (AethGeometry.flagRingSize + 2 * ringHeadroom) * s,
          // Round 32 — the mouse drives the wheel on Windows: a click-drag
          // pans it and each wheel notch steps one flag (see
          // [DesktopHorizontalScroll]); inert on Android and while locked.
          child: DesktopHorizontalScroll(
            controller: controller,
            enabled: !widget.locked,
            animate: widget.style != MotionStyle.off,
            child: PageView.builder(
              controller: controller,
              // Owner round (2026-12-14) — smoother wheel for every
              // protocol: momentum carries a fling across several flags
              // and a critically damped spring settles on the nearest one
              // (the stock page physics snapped one flag per swipe, hard).
              pageSnapping: false,
              physics: widget.locked
                  ? const NeverScrollableScrollPhysics()
                  : FlagWheelPhysics(viewportFraction: controller.viewportFraction),
              onPageChanged: widget.onPageChanged,
              // Unbounded both directions — except a short set, which shows
              // each flag ONCE instead of repeating it across the strip.
              itemCount: widget.bounded ? n : null,
              itemBuilder: (context, page) {
                final code = codes[page % n];
                // The flutterfx reading: a neighbour's displacement is driven
                // by the SELECTED circle's controller, never its own — every
                // visible item therefore listens to the centre mark's pop as
                // well as its own (the departing sag).
                final ownPop = _pops[page % n];
                final centerKey = _centerPage == null ? null : _centerPage! % n;
                final centerPop = centerKey == null ? null : _pops[centerKey];
                final listen = <Listenable>[
                  controller,
                  ?ownPop,
                  if (centerPop != null && centerPop != ownPop) centerPop,
                ];
                return AnimatedBuilder(
                  animation: listen.length == 1
                      ? controller
                      : Listenable.merge(listen),
                  builder: (context, _) {
                    // Safe read: never touch controller.page during a
                    // multi-position rebuild window. v6 — an unsafe window
                    // falls back to the LAST SAFE page memo (never the
                    // item's own index — that rendered every flag
                    // full-size), so the falloff survives any rebind.
                    final safe =
                        controller.hasClients &&
                        controller.positions.length == 1 &&
                        controller.positions.first.haveDimensions;
                    final live = safe ? controller.page : null;
                    if (safe && live != null) _lastSafePage = live;
                    final pos = live ?? _lastSafePage ?? page.toDouble();
                    final (size, opacity) = _lookFor((pos - page).abs());
                    var sz = size;
                    var dx = 0.0;
                    if (ownPop != null || centerPop != null) {
                      // The circles-selector arrival mapped onto the wheel.
                      // The GROW rides the flag's OWN pop (only the flag
                      // under the centre mark — or the one sagging off it —
                      // owns one); the SHOVE rides the CENTRE's pop (the
                      // demo's selected circle displacing its neighbours).
                      final own = ownPop?.value ?? 0.0;
                      final v = (centerPop?.value ?? own).clamp(0.0, 1.35);
                      final d = pos - page; // signed offset from the centre
                      final u = d.abs();
                      // Grow: only the flag under the centre mark blends up
                      // to the selected size (gone by one slot out).
                      final growGate = (1.0 - (u - 0.35) / 0.5).clamp(0.0, 1.0);
                      final blend = own.clamp(0.0, 1.0) * growGate;
                      final target =
                          size + (AethGeometry.flagSizeSelected - size) * blend;
                      // The flourish: the spring's past-1 swing (and its
                      // below-0 sag on release) rides the same gate, clamped
                      // so the overshoot stays inside the strip's headroom.
                      final wobble = own > 1
                          ? (own - 1).clamp(0.0, 0.35)
                          : own < 0
                          ? own.clamp(-0.35, 0.0)
                          : 0.0;
                      sz = target * (1 + _overshootAmp * wobble * growGate);
                      // Shove: the demo's radial neighbour displacement —
                      // an ODD ramp of the signed offset (zero at the
                      // centre, full at ±1, gone by ±3).
                      final mag = u <= 1
                          ? u
                          : (1.0 - (u - 1) / 2).clamp(0.0, 1.0);
                      final ramp = d < 0 ? -mag : mag;
                      dx = -_pushMax * v * ramp;
                    }
                    // Round 29 — the selection ring belongs to THIS flag: its
                    // presence follows the flag's own distance from the
                    // centre (scroll-driven, so it moves with the finger and
                    // cross-fades onto the next flag as that one arrives),
                    // and its size tracks the flag's live size — concentric
                    // through the falloff, the shove and the arrival pop.
                    final ringT = FlagRingMotion.presenceAt(
                      pos,
                      page,
                      widget.style,
                    );
                    return Center(
                      child: Transform.translate(
                        offset: Offset(dx * s, 0),
                        child: Stack(
                          alignment: Alignment.center,
                          clipBehavior: Clip.none,
                          children: [
                            if (ringT > 0)
                              _FlagRing(
                                key: ValueKey<String>('flag-ring-$page'),
                                flagSize: sz * s,
                                scale: s,
                                presence: ringT,
                              ),
                            Opacity(
                              opacity: opacity,
                              child: _FlagItem(
                                key: ValueKey<int>(page),
                                asset: AppAssets.flag(code),
                                size: sz * s,
                                onTap: widget.onTapFlag == null
                                    ? null
                                    : () => widget.onTapFlag!(page),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// The flag wheel's scroll physics: free momentum (light friction, capped
/// at [maxPagesPerFling] flags) projected to its resting point, rounded to
/// the nearest flag, and reached on a soft critically damped spring that
/// keeps the finger's velocity — no hard snap, no bounce-back.
class FlagWheelPhysics extends ScrollPhysics {
  const FlagWheelPhysics({required this.viewportFraction, super.parent});

  final double viewportFraction;

  static const int maxPagesPerFling = 8;

  /// Friction for the fling projection (lower = travels further).
  static const double _drag = 0.02;

  @override
  FlagWheelPhysics applyTo(ScrollPhysics? ancestor) =>
      FlagWheelPhysics(viewportFraction: viewportFraction, parent: buildParent(ancestor));

  @override
  SpringDescription get spring =>
      SpringDescription.withDampingRatio(mass: 0.6, stiffness: 140, ratio: 1.0);

  @override
  double get minFlingVelocity => 60;

  @override
  Simulation? createBallisticSimulation(ScrollMetrics position, double velocity) {
    if (position.outOfRange) return super.createBallisticSimulation(position, velocity);
    final pitch = position.viewportDimension * viewportFraction;
    if (pitch <= 0) return super.createBallisticSimulation(position, velocity);
    final tol = toleranceFor(position);
    final x = position.pixels;
    // The stock page rule: any release moving past the velocity tolerance
    // commits the flag it was heading to (half a page of bias, as
    // PageScrollPhysics). A fling may travel FURTHER on its momentum, but
    // never lands short of that flag — a weak flick whose friction
    // projection rounds back must not spring to where it started.
    var page = x / pitch;
    if (velocity < -tol.velocity) {
      page -= 0.5;
    } else if (velocity > tol.velocity) {
      page += 0.5;
    }
    page = page.roundToDouble();
    if (velocity.abs() >= minFlingVelocity) {
      final cap = pitch * maxPagesPerFling;
      final end = FrictionSimulation(_drag, x, velocity).finalX.clamp(x - cap, x + cap);
      final projected = (end / pitch).roundToDouble();
      page = velocity > 0 ? math.max(page, projected) : math.min(page, projected);
    }
    var target = page * pitch;
    target = target.clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - x).abs() < tol.distance && velocity.abs() < tol.velocity) return null;
    return ScrollSpringSimulation(spring, x, target, velocity, tolerance: tol);
  }
}

class _FlagItem extends StatelessWidget {
  const _FlagItem({
    super.key,
    required this.asset,
    required this.size,
    required this.onTap,
  });

  final String asset;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    // Round 27 — rounded-rect clips on the app's element rounding.
    final flag = ClipRRect(
      borderRadius: BorderRadius.circular(size * AethShape.flagRadiusFactor),
      child: Image.asset(asset, fit: BoxFit.cover, width: size, height: size),
    );
    if (onTap == null) return flag;
    return GestureDetector(onTap: onTap, child: flag);
  }
}

/// Round 29 — one flag's selection ring: the rounded rect concentric with
/// the flag (corner = [AethGeometry.flagRingRadius] at the selected size,
/// following the flag's own corner as it grows or shrinks), its gap and
/// stroke the committed «Ellipse 74» 58/4. [presence] (0…1) fades it and
/// loosens it slightly while it hands over (see [FlagRingMotion]).
class _FlagRing extends StatelessWidget {
  const _FlagRing({
    super.key,
    required this.flagSize,
    required this.scale,
    required this.presence,
  });

  /// The flag's live, already-scaled size.
  final double flagSize;

  /// The screen scale (width / ref width).
  final double scale;
  final double presence;

  @override
  Widget build(BuildContext context) {
    final gap =
        (AethGeometry.flagRingSize - AethGeometry.flagSizeSelected) * scale;
    final side = flagSize + gap;
    // At the selected size this is exactly flagRingRadius·s; off-size it
    // stays concentric with the flag's own (size × radius factor) corner.
    // 2026-12-21 — the general form (flag corner + half the gap), so a
    // look-3 circle clip gets a circle ring too.
    final radius = flagSize * AethShape.flagRadiusFactor + gap / 2;
    final base = AethColors.flagRing;
    return IgnorePointer(
      child: Transform.scale(
        scale: FlagRingMotion.scale(presence),
        child: SizedBox(
          width: side,
          height: side,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(
                color: base.withValues(alpha: base.a * presence),
                width: AethGeometry.flagRingBorder * scale,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
