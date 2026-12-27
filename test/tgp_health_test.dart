// Telegram Proxy (Windows) — the hero's state derivation (TgProxyHealth):
// simulated launcher sequences as the page sees them (onTgProxyState
// events on every client open / idle, the 10-s stats tick read by a 3-s
// poll, upstream ok / failing, process restarts, network switches).
import 'package:aethone/connection/telegram_proxy_client.dart';
import 'package:aethone/connection/telegram_proxy_health.dart';
import 'package:flutter_test/flutter_test.dart';

final _t0 = DateTime.utc(2026, 12, 26, 12);
DateTime _at(num sec) => _t0.add(Duration(milliseconds: (sec * 1000).round()));

TgProxyStatus _s({
  String state = 'running',
  String upstream = 'ok',
  String client = 'idle',
  int up = 0,
  int down = 0,
  int pid = 77,
  int restarts = 0,
  int ifIndex = 12,
  bool quotaBlocked = false,
  bool crashLoop = false,
  Map<String, Object?> extra = const {},
}) =>
    TgProxyStatus({
      'enabled': true,
      'state': state,
      'port': 1443,
      'pid': pid,
      'upstream': upstream,
      'client': client,
      'statsUp': up,
      'statsDown': down,
      'restarts': restarts,
      'ifIndex': ifIndex,
      'quotaBlocked': quotaBlocked,
      'crashLoop': crashLoop,
      ...extra,
    });

/// A launcher simulation: each second the page gets one status (an event
/// or a poll); the byte counters move only on the 10-s stats tick.
class _Sim {
  _Sim(this.h);
  final TgProxyHealth h;
  final chips = <(double, TgProxyChip)>[];

  int up = 0, down = 0;
  String client = 'idle';
  String upstream = 'ok';
  String state = 'running';
  int pid = 77, restarts = 0, ifIndex = 12;

  /// Runs [from]..[to] (seconds, step [step]); [each] mutates the launcher
  /// state before the status at that second is observed.
  void run(double from, double to, {double step = 1, void Function(double sec)? each}) {
    for (var sec = from; sec <= to + 1e-9; sec += step) {
      each?.call(sec);
      final now = _at(sec);
      h.observe(
        _s(
          state: state,
          upstream: upstream,
          client: client,
          up: up,
          down: down,
          pid: pid,
          restarts: restarts,
          ifIndex: ifIndex,
        ),
        now,
      );
      chips.add((sec, h.chipAt(now)));
    }
  }

  Set<TgProxyChip> chipsIn(double a, double b) => {for (final c in chips) if (c.$1 >= a && c.$1 <= b) c.$2};

  /// How many times the chip changed in [a]..[b].
  int changesIn(double a, double b) {
    TgProxyChip? prev;
    var n = 0;
    for (final c in chips) {
      if (c.$1 < a || c.$1 > b) continue;
      if (prev != null && c.$2 != prev) n++;
      prev = c.$2;
    }
    return n;
  }
}

bool _tick(double sec) => sec > 0 && (sec % 10).abs() < 1e-9;

void main() {
  test('no status yet = unknown; the supervisor\'s hard states pass straight through', () {
    final h = TgProxyHealth();
    expect(h.chipAt(_t0), TgProxyChip.unknown);
    final cases = {
      _s(state: 'off'): TgProxyChip.off,
      _s(state: 'starting'): TgProxyChip.starting,
      _s(state: 'port-conflict'): TgProxyChip.portConflict,
      _s(state: 'missing-binary'): TgProxyChip.missingBinary,
      _s(state: 'crashed'): TgProxyChip.crashed,
      _s(state: 'blocked', quotaBlocked: true): TgProxyChip.blockedByLimit,
      _s(quotaBlocked: true): TgProxyChip.blockedByLimit,
      _s(state: 'weird-new-state'): TgProxyChip.unknown,
    };
    cases.forEach((s, want) {
      final x = TgProxyHealth()..observe(s, _t0);
      expect(x.chipAt(_t0), want, reason: s.stateName);
      expect(x.chipAt(_at(120)), want, reason: '${s.stateName} later');
    });
  });

  test('running, never used, Telegram not attached = waiting for Telegram (idle)', () {
    final h = TgProxyHealth()..observe(_s(), _t0);
    expect(h.chipAt(_t0), TgProxyChip.proxyRunning);
    expect(h.chipAt(_at(300)), TgProxyChip.proxyRunning);
  });

  test('flapping client events with bytes moving: «working» from the first byte, never flickers', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 120, each: (sec) {
      sim.client = sec.toInt().isEven ? 'connected' : 'idle'; // every second
      if (_tick(sec)) {
        sim.down += 400 * 1024;
        sim.up += 40 * 1024;
      }
    });
    // before the first stats tick: checking (attached, nothing proven yet)
    expect(sim.chipsIn(0, 9), {TgProxyChip.checking});
    // from the first tick on: working, without a single change
    expect(sim.chipsIn(10, 120), {TgProxyChip.telegramConnected});
    expect(sim.changesIn(10, 120), 0);
    final v = sim.h.viewAt(_at(120));
    expect(v.downRate, closeTo(40 * 1024, 1));
    expect(v.upRate, closeTo(4 * 1024, 1));
    expect(v.hasRate, isTrue);
  });

  test('every DC unreachable: flapping clients, zero bytes, errors climbing — never «connected»', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 90, each: (sec) => sim.client = sec.toInt().isEven ? 'connected' : 'idle');
    final all = sim.chipsIn(0, 90);
    expect(all.contains(TgProxyChip.telegramConnected), isFalse);
    expect(all.contains(TgProxyChip.proxyRunning), isFalse);
    // checking first, then «servers unreachable» once sustained — and it stays
    expect(sim.chipsIn(0, TgProxyHealth.triesConfirm.inSeconds - 1.0), {TgProxyChip.checking});
    expect(sim.chipsIn(TgProxyHealth.triesConfirm.inSeconds.toDouble(), 90), {TgProxyChip.upstreamFailing});
    expect(sim.changesIn(0, 90), 1);
  });

  test('the upstream flag failing with zero bytes: unreachable only after it is sustained', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 60, each: (sec) {
      if (sec >= 5) sim.upstream = 'failing';
    });
    expect(sim.chipsIn(0, 4), {TgProxyChip.proxyRunning});
    expect(sim.chipsIn(5, 16), {TgProxyChip.checking});
    expect(sim.chipsIn(17, 60), {TgProxyChip.upstreamFailing});
  });

  test('a brief failing flag (a single bad dial) never reaches «unreachable»', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 60, each: (sec) => sim.upstream = sec >= 10 && sec < 14 ? 'failing' : 'ok');
    expect(sim.chipsIn(0, 60).contains(TgProxyChip.upstreamFailing), isFalse);
  });

  test('unreachable holds through a one-success «ok» flip of the flag (hysteresis)', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 60, each: (sec) {
      // failing, then the launcher\'s monitor flips ok on one dial at 30 s
      // and back to failing at 33 s
      sim.upstream = sec >= 30 && sec < 33 ? 'ok' : 'failing';
    });
    expect(sim.chipsIn(12, 60), {TgProxyChip.upstreamFailing});
  });

  test('recovery: bytes flow again → working at once (degraded while the flag settles)', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 30, each: (_) => sim.upstream = 'failing');
    expect(sim.chips.last.$2, TgProxyChip.upstreamFailing);
    sim.run(31, 80, each: (sec) {
      sim.upstream = 'ok';
      if (_tick(sec)) sim.down += 100000;
    });
    // the first byte (40 s): off «unreachable» immediately
    expect(sim.chipsIn(40, 80).contains(TgProxyChip.upstreamFailing), isFalse);
    expect(sim.chipsIn(40, 44), {TgProxyChip.degraded});
    expect(sim.chipsIn(45, 80), {TgProxyChip.telegramConnected});
  });

  test('some DCs failing while traffic flows = degraded, steady through per-DC flapping', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 80, each: (sec) {
      // the global flag flips with whichever DC answered last
      sim.upstream = (sec ~/ 3).isEven ? 'failing' : 'ok';
      if (_tick(sec)) sim.down += 50000;
    });
    expect(sim.chipsIn(10, 80), {TgProxyChip.degraded});
  });

  test('working holds for 25 s after the last byte (stats tick every 10 s, poll every 3 s), then quiet', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 30, step: 1, each: (sec) {
      if (_tick(sec)) sim.down += 10000;
    });
    expect(sim.chipsIn(10, 30), {TgProxyChip.telegramConnected});
    // last byte at 30 s; the poll keeps reading the same counters
    sim.run(33, 90, step: 3);
    expect(sim.chipsIn(33, 54), {TgProxyChip.telegramConnected});
    expect(sim.chipsIn(57, 90), {TgProxyChip.quiet});
    expect(sim.changesIn(10, 90), 1);
    // the rate goes away with the traffic
    expect(sim.h.viewAt(_at(90)).hasRate, isFalse);
  });

  test('a VPN blip (network switch, failures, a brief silence) reads «reconnecting», never «unreachable»', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 40, each: (sec) {
      if (_tick(sec)) sim.down += 20000;
    });
    expect(sim.chips.last.$2, TgProxyChip.telegramConnected);
    // 41 s: the VPN connects — a new interface, dials fail for ~10 s
    sim.run(41, 55, each: (sec) {
      sim.ifIndex = 31;
      sim.upstream = sec < 52 ? 'failing' : 'ok';
      sim.client = sec.toInt().isEven ? 'connected' : 'idle';
    });
    expect(sim.chipsIn(41, 55), {TgProxyChip.reconnecting});
    // 60 s: bytes again
    sim.run(56, 80, each: (sec) {
      if (_tick(sec)) sim.down += 20000;
    });
    expect(sim.chipsIn(41, 80).contains(TgProxyChip.upstreamFailing), isFalse);
    expect(sim.chipsIn(60, 80), {TgProxyChip.degraded, TgProxyChip.telegramConnected});
    expect(sim.chipsIn(66, 80), {TgProxyChip.telegramConnected});
  });

  test('a network switch that does not recover: reconnecting, then unreachable after the window', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 20, each: (sec) {
      if (_tick(sec)) sim.down += 20000;
    });
    sim.run(21, 80, each: (_) {
      sim.ifIndex = 31;
      sim.upstream = 'failing';
    });
    expect(sim.chipsIn(21, 40), {TgProxyChip.reconnecting});
    expect(sim.chipsIn(45, 80), {TgProxyChip.upstreamFailing});
  });

  test('a crash under a network switch with an automatic restart: reconnecting → working', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 20, each: (sec) {
      if (_tick(sec)) sim.down += 20000;
    });
    sim.run(21, 23, each: (_) => sim.state = 'crashed');
    sim.run(24, 25, each: (_) => sim.state = 'starting');
    sim.run(26, 40, each: (sec) {
      sim.state = 'running';
      sim.pid = 78;
      sim.restarts = 1;
      // the new process counts from zero
      if (sec == 26) {
        sim.down = 0;
        sim.up = 0;
      }
      if (_tick(sec)) sim.down += 5000;
    });
    expect(sim.chipsIn(21, 29), {TgProxyChip.reconnecting});
    expect(sim.chipsIn(30, 40), {TgProxyChip.telegramConnected});
  });

  test('a crash loop is «crashed», never masked as reconnecting', () {
    final h = TgProxyHealth()
      ..observe(_s(down: 0), _t0)
      ..observe(_s(down: 100), _at(10))
      ..observe(_s(state: 'crashed', crashLoop: true), _at(11));
    expect(h.chipAt(_at(12)), TgProxyChip.crashed);
  });

  test('a new process: the counters restart without a false «traffic» or a negative rate', () {
    final h = TgProxyHealth()
      ..observe(_s(down: 5000000, up: 1000000), _t0)
      ..observe(_s(down: 120, up: 80, pid: 99, restarts: 1), _at(5));
    expect(h.chipAt(_at(5)), isNot(TgProxyChip.telegramConnected));
    expect(h.viewAt(_at(5)).downRate, 0);
  });

  test('a quiet Telegram on one open connection is not «unreachable»', () {
    final sim = _Sim(TgProxyHealth());
    sim.run(0, 20, each: (sec) {
      sim.client = 'connected';
      if (_tick(sec)) sim.down += 3000;
    });
    sim.run(21, 120); // one connection stays open, nothing moves
    expect(sim.chipsIn(21, 120).contains(TgProxyChip.upstreamFailing), isFalse);
    expect(sim.chips.last.$2, TgProxyChip.quiet);
  });

  test('newer runners: statsErrors rising with zero bytes = unreachable; statsWsActive > 0 = working', () {
    final h = TgProxyHealth();
    for (var sec = 0; sec <= 30; sec++) {
      h.observe(_s(extra: {'statsErrors': sec * 2}), _at(sec));
    }
    expect(h.chipAt(_at(10)), isNot(TgProxyChip.upstreamFailing));
    expect(h.chipAt(_at(30)), TgProxyChip.upstreamFailing);

    final w = TgProxyHealth()..observe(_s(extra: {'statsWsActive': 2}), _t0);
    expect(w.chipAt(_t0), TgProxyChip.telegramConnected);
  });

  test('turning it off forgets the run', () {
    final h = TgProxyHealth()
      ..observe(_s(down: 0), _t0)
      ..observe(_s(down: 1000), _at(10))
      ..observe(_s(state: 'off'), _at(11));
    expect(h.chipAt(_at(11)), TgProxyChip.off);
    h.observe(_s(down: 0, pid: 80), _at(20));
    expect(h.chipAt(_at(20)), TgProxyChip.proxyRunning);
  });

  test('the view carries when it was last updated', () {
    final h = TgProxyHealth()..observe(_s(), _at(3));
    expect(h.viewAt(_at(9)).updatedAt, _at(3));
  });
}
