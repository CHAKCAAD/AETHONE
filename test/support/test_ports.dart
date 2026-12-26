import 'dart:io';
import 'dart:math';

/// Loopback port offsets for engine tests.
///
/// `flutter test` runs test FILES in parallel processes. Engine tests derive
/// every loopback listener from `TransportModes.*.socksEndpoint.port +
/// portOffset` (1819 WARP, 1820 Tor, 1821, 1822 Lantern …). Historically each
/// file hard-coded its offset, several files shared one (48000 was used by
/// three files, so all three bound 127.0.0.1:49819 at the same time), and
/// every offset sat inside the Linux ephemeral range (32768–60999) where any
/// outgoing connection of any process may already own the port. That is the
/// «Address already in use» flake of ahre_m3_adapter_test.
///
/// [reservePortOffset] picks a random offset whose derived ports all lie
/// BELOW the ephemeral ranges of Linux (32768) and Windows/macOS (49152),
/// proves every derived port is bindable right now (exclusive bind), releases
/// them and returns the offset. Each test file/process draws its own offset,
/// so collisions need two processes to draw the same of ~20 000 values AND
/// overlap in time; the bind check removes the rest.
const List<int> kEngineBasePorts = [1819, 1820, 1821, 1822, 1823, 1824];

final Random _rng = Random(
  DateTime.now().microsecondsSinceEpoch ^ (pid << 16),
);

Future<int> reservePortOffset({
  List<int> basePorts = kEngineBasePorts,
  int min = 8000,
  int max = 28000,
  int attempts = 64,
}) async {
  for (var i = 0; i < attempts; i++) {
    final off = min + _rng.nextInt(max - min);
    final held = <ServerSocket>[];
    var ok = true;
    for (final p in basePorts) {
      try {
        held.add(await ServerSocket.bind(InternetAddress.loopbackIPv4, p + off));
      } on SocketException {
        ok = false;
        break;
      }
    }
    for (final s in held) {
      await s.close();
    }
    if (ok) return off;
  }
  throw StateError('no free loopback port offset after $attempts attempts');
}
