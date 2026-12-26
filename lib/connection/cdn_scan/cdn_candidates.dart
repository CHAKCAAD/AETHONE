/// Psiphon CDN-only scanner — candidate generation.
///
/// Addresses are drawn at RANDOM across subnets (never a sequential sweep):
/// a censor blocks edges by address and by block, so a spread sample finds
/// the reachable ones much faster than walking one range. Each source keeps
/// a running hit rate and the next draw favours the sources that answer on
/// THIS network (a smoothed bandit with a floor, so no source starves).
library;

import 'dart:math';

import 'cdn_edge_catalog.dart';

class CdnCandidate {
  const CdnCandidate(this.ip, this.source);
  final String ip;
  final CdnSource source;
  CdnFamily get family => source.family;
  @override
  String toString() => '$ip(${source.name})';
}

int _ipToInt(String ip) {
  final p = ip.split('.').map(int.parse).toList();
  return (p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3];
}

String _intToIp(int v) =>
    '${(v >> 24) & 255}.${(v >> 16) & 255}.${(v >> 8) & 255}.${v & 255}';

/// An IPv4 block `a.b.c.d/len` as [first, first+size).
class CdnBlock {
  CdnBlock(String cidr)
      : first = _ipToInt(cidr.split('/')[0]) &
            (cidr.split('/').length == 2
                ? (0xFFFFFFFF << (32 - int.parse(cidr.split('/')[1]))) &
                    0xFFFFFFFF
                : 0xFFFFFFFF),
        size = cidr.split('/').length == 2
            ? 1 << (32 - int.parse(cidr.split('/')[1]))
            : 1;
  final int first;
  final int size;
}

/// True for a syntactically valid dotted IPv4 address.
bool isCdnIpv4(String s) {
  final parts = s.split('.');
  if (parts.length != 4) return false;
  for (final p in parts) {
    if (p.isEmpty || p.length > 3) return false;
    final v = int.tryParse(p);
    if (v == null || v < 0 || v > 255) return false;
  }
  return true;
}

class CdnCandidateSampler {
  CdnCandidateSampler({
    Random? random,
    Set<CdnFamily> families = const {CdnFamily.akamai, CdnFamily.bunny},
    List<String> akamaiSeeds = kAkamaiSeedEdges,
    List<String> akamaiPsiphonBlocks = kAkamaiPsiphonBlocks,
    List<String> akamaiBroadBlocks = kAkamaiBroadBlocks,
    List<String> bunnyEdges = kBunnyEdges,
    Iterable<String> exclude = const [],
  })  : _rnd = random ?? Random(),
        _families = {...families},
        _seeds = [...akamaiSeeds],
        _seedPool = [...akamaiSeeds],
        _bunnyPool = [...bunnyEdges],
        _psiphon = akamaiPsiphonBlocks.map(CdnBlock.new).toList(),
        _broad = akamaiBroadBlocks.map(CdnBlock.new).toList() {
    _seen.addAll(exclude);
    _broadWeights = _broad.map((b) => sqrt(b.size.toDouble())).toList();
  }

  final Random _rnd;
  final Set<CdnFamily> _families;
  final List<String> _seeds;
  final List<String> _seedPool;
  final List<String> _bunnyPool;
  final List<CdnBlock> _psiphon;
  final List<CdnBlock> _broad;
  late final List<double> _broadWeights;
  final Set<String> _seen = {};
  final Map<int, int> _per24 = {};

  /// How many addresses of one /24 a scan draws at most (spread).
  static const int maxPer24 = 2;

  /// Prior weight of each source (before any outcome is known).
  static const Map<CdnSource, double> prior = {
    CdnSource.akamaiSeed: 3,
    CdnSource.akamaiNeighbor: 3,
    CdnSource.akamaiPsiphon: 1.5,
    CdnSource.akamaiBroad: 2,
    CdnSource.bunnyEdge: 1.5,
  };

  final Map<CdnSource, int> _tries = {};
  final Map<CdnSource, int> _hits = {};

  /// Feeds one probe outcome back (raises or lowers that source's share).
  void record(CdnSource source, bool ok) {
    _tries[source] = (_tries[source] ?? 0) + 1;
    if (ok) _hits[source] = (_hits[source] ?? 0) + 1;
  }

  /// Turns a family off for the rest of the scan (e.g. none of its server
  /// names gets through on this network).
  void disable(CdnFamily f) => _families.remove(f);

  bool enabled(CdnFamily f) => _families.contains(f);

  /// The current draw weight of [s] (0 = exhausted or disabled).
  double weightOf(CdnSource s) {
    if (!_families.contains(s.family)) return 0;
    if (s == CdnSource.akamaiSeed && _seedPool.isEmpty) return 0;
    if (s == CdnSource.bunnyEdge && _bunnyPool.isEmpty) return 0;
    if (s == CdnSource.akamaiNeighbor && _seeds.isEmpty) return 0;
    if (s == CdnSource.akamaiPsiphon && _psiphon.isEmpty) return 0;
    if (s == CdnSource.akamaiBroad && _broad.isEmpty) return 0;
    final t = _tries[s] ?? 0;
    final h = _hits[s] ?? 0;
    final rate = (h + 1) / (t + 3);
    return prior[s]! * max(0.12, rate);
  }

  /// The next fresh address, or null when every source is spent.
  CdnCandidate? next() {
    for (var attempt = 0; attempt < 64; attempt++) {
      final source = _pickSource();
      if (source == null) return null;
      final ip = _draw(source);
      if (ip == null) continue;
      if (_seen.contains(ip)) continue;
      final block = _ipToInt(ip) >> 8;
      final used = _per24[block] ?? 0;
      // Known edges are exempt: the seed list is a curated pick already.
      if (source != CdnSource.akamaiSeed &&
          source != CdnSource.bunnyEdge &&
          used >= maxPer24) {
        continue;
      }
      _per24[block] = used + 1;
      _seen.add(ip);
      return CdnCandidate(ip, source);
    }
    return null;
  }

  /// [n] known edges of [family] for the server-name check (drawn from the
  /// seed lists; they are NOT marked seen, the sweep may test them again).
  List<String> warmupEdges(CdnFamily family, int n) {
    final pool = [...(family == CdnFamily.akamai ? _seeds : _bunnyPool)];
    pool.shuffle(_rnd);
    return pool.take(n).toList();
  }

  CdnSource? _pickSource() {
    final ws = {for (final s in CdnSource.values) s: weightOf(s)};
    final total = ws.values.fold<double>(0, (a, b) => a + b);
    if (total <= 0) return null;
    var r = _rnd.nextDouble() * total;
    for (final e in ws.entries) {
      if (e.value <= 0) continue;
      r -= e.value;
      if (r <= 0) return e.key;
    }
    return ws.entries.lastWhere((e) => e.value > 0).key;
  }

  String? _draw(CdnSource s) {
    switch (s) {
      case CdnSource.akamaiSeed:
        return _seedPool.removeAt(_rnd.nextInt(_seedPool.length));
      case CdnSource.bunnyEdge:
        return _bunnyPool.removeAt(_rnd.nextInt(_bunnyPool.length));
      case CdnSource.akamaiNeighbor:
        final seed = _ipToInt(_seeds[_rnd.nextInt(_seeds.length)]);
        return _intToIp((seed & 0xFFFFFF00) | (1 + _rnd.nextInt(254)));
      case CdnSource.akamaiPsiphon:
        return _inBlock(_psiphon[_rnd.nextInt(_psiphon.length)]);
      case CdnSource.akamaiBroad:
        final total = _broadWeights.fold<double>(0, (a, b) => a + b);
        var r = _rnd.nextDouble() * total;
        var i = 0;
        for (; i < _broad.length - 1; i++) {
          r -= _broadWeights[i];
          if (r <= 0) break;
        }
        return _inBlock(_broad[i]);
    }
  }

  String _inBlock(CdnBlock b) {
    if (b.size <= 1) return _intToIp(b.first);
    // A random /24 inside the block, then a host 1..254 in it.
    final subnets = max(1, b.size >> 8);
    final base = b.first + (_rnd.nextInt(subnets) << 8);
    final host = b.size >= 256 ? 1 + _rnd.nextInt(254) : _rnd.nextInt(b.size);
    return _intToIp(base + host);
  }
}
