/// The updater's HTTP seam: dart:io's HttpClient (the egress_locations /
/// ip_location precedent — no new package), wrapped so tests inject a fake.
///
/// Redirects are followed MANUALLY so every hop is checked: https only,
/// GitHub hosts only (github.com, api.github.com, *.githubusercontent.com).
/// Integrity never rests on this (the SHA-256 + signer checks do), it is
/// defense in depth. Plain app networking: it works with or without an
/// active tunnel.
library;

import 'dart:async';
import 'dart:io';

class UpdateHttpResponse {
  UpdateHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.body,
    this.contentLength = -1,
  });

  final int statusCode;

  /// Lower-cased header names → first value.
  final Map<String, String> headers;
  final Stream<List<int>> body;
  final int contentLength;

  /// Reads the whole body (capped; throws past [maxBytes]).
  Future<List<int>> readAll({int maxBytes = 1 << 20}) async {
    final out = <int>[];
    await for (final chunk in body) {
      out.addAll(chunk);
      if (out.length > maxBytes) {
        throw const HttpException('response too large');
      }
    }
    return out;
  }
}

abstract class UpdateHttp {
  /// One GET; the body is a stream the caller drains or cancels.
  Future<UpdateHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  });

  void close();
}

bool isAllowedUpdateHost(Uri u) {
  if (u.scheme != 'https') return false;
  final h = u.host.toLowerCase();
  return h == 'github.com' ||
      h == 'api.github.com' ||
      h == 'githubusercontent.com' ||
      h.endsWith('.githubusercontent.com');
}

class IoUpdateHttp implements UpdateHttp {
  IoUpdateHttp({HttpClient? client})
    : _client =
          client ??
          (HttpClient()
            ..connectionTimeout = const Duration(seconds: 15)
            ..idleTimeout = const Duration(seconds: 15));

  final HttpClient _client;

  static const int _maxRedirects = 6;

  @override
  Future<UpdateHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    var current = uri;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      if (!isAllowedUpdateHost(current)) {
        throw HttpException('host not allowed: ${current.host}');
      }
      final req = await _client.getUrl(current).timeout(timeout);
      req.followRedirects = false;
      // The API host gets the JSON accept header the caller set; the CDN
      // hop must not receive an Authorization (we never send one anyway).
      headers.forEach(req.headers.set);
      final res = await req.close().timeout(timeout);
      if (res.isRedirect ||
          const {301, 302, 303, 307, 308}.contains(res.statusCode)) {
        final loc = res.headers.value(HttpHeaders.locationHeader);
        await res.drain<void>().catchError((_) {});
        if (loc == null) throw const HttpException('redirect without Location');
        current = current.resolve(loc);
        continue;
      }
      final h = <String, String>{};
      res.headers.forEach((name, values) {
        if (values.isNotEmpty) h[name.toLowerCase()] = values.first;
      });
      return UpdateHttpResponse(
        statusCode: res.statusCode,
        headers: h,
        body: res,
        contentLength: res.contentLength,
      );
    }
    throw const HttpException('too many redirects');
  }

  @override
  void close() => _client.close(force: true);
}
