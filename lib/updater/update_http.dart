/// The updater's HTTP seam: dart:io's HttpClient (the egress_locations /
/// ip_location precedent — no new package), wrapped so tests inject a fake.
///
/// Phase 2 transport policy (docs/updater.md «Network policy»):
///  * HTTPS on port 443 only, no user-info in the URL, and the host must be
///    on [updateHostAllowlist] — a minimal list measured against the real
///    v1.0.5 release (2026-12-13): the API lives on api.github.com, asset
///    links are github.com/…/releases/download/… which 302 to
///    objects.githubusercontent.com (browser_download_url) or
///    release-assets.githubusercontent.com (API asset URL).
///  * Redirects are followed MANUALLY ([UpdateHttpCore]); every hop is
///    re-validated against the same policy, at most [maxUpdateRedirects]
///    hops, never https→http, and credential headers (authorization,
///    cookie, proxy-authorization) are never forwarded to a redirect target
///    (the updater sends none in the first place).
///  * No transparent decompression: `accept-encoding: identity` is always
///    sent and the client's autoUncompress is off, so byte counts and
///    Content-Range offsets are the bytes on disk.
///
/// Integrity never rests on this (the SHA-256 + signer checks do); it is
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

  /// Reads the whole body (capped; throws past [maxBytes], also up-front
  /// when the declared Content-Length is already larger).
  Future<List<int>> readAll({int maxBytes = 1 << 20}) async {
    if (contentLength > maxBytes) {
      await drain();
      throw const HttpException('response too large');
    }
    final out = <int>[];
    await for (final chunk in body) {
      out.addAll(chunk);
      if (out.length > maxBytes) {
        throw const HttpException('response too large');
      }
    }
    return out;
  }

  /// Discards the body (errors ignored).
  Future<void> drain() => body.drain<void>().catchError((_) {});
}

/// A redirect target that failed the transport policy. Not retryable.
class DisallowedUpdateUrl extends HttpException {
  const DisallowedUpdateUrl(super.message, {super.uri});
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

/// The only hosts the updater ever talks to.
const Set<String> updateHostAllowlist = {
  'api.github.com',
  'github.com',
  'objects.githubusercontent.com',
  'release-assets.githubusercontent.com',
};

const int maxUpdateRedirects = 5;

/// Headers that must never cross a hop.
const Set<String> _credentialHeaders = {
  'authorization',
  'cookie',
  'proxy-authorization',
};

bool isAllowedUpdateHost(Uri u) {
  if (u.scheme != 'https') return false;
  if (u.userInfo.isNotEmpty) return false;
  if (u.port != 443) return false; // Uri reports 443 for an implicit https port
  return updateHostAllowlist.contains(u.host.toLowerCase());
}

/// Resolves a `Location` header against [current] and applies the policy.
/// Throws [DisallowedUpdateUrl] for a missing / disallowed target.
Uri resolveUpdateRedirect(Uri current, String? location) {
  if (location == null || location.trim().isEmpty) {
    throw DisallowedUpdateUrl('redirect without Location', uri: current);
  }
  final Uri next;
  try {
    next = current.resolve(location.trim());
  } on FormatException {
    throw DisallowedUpdateUrl('malformed redirect', uri: current);
  }
  if (!isAllowedUpdateHost(next)) {
    throw DisallowedUpdateUrl('redirect target not allowed: ${next.host}', uri: next);
  }
  return next;
}

/// Headers for the next hop: credentials stripped, identity encoding kept.
Map<String, String> headersForHop(Map<String, String> h) {
  final out = <String, String>{};
  h.forEach((k, v) {
    final key = k.toLowerCase();
    if (_credentialHeaders.contains(key)) return; // never sent, never forwarded
    out[key] = v;
  });
  out['accept-encoding'] = 'identity';
  return out;
}

/// One raw request without redirect handling (the injectable part).
typedef UpdateHop = Future<UpdateHttpResponse> Function(
  Uri uri,
  Map<String, String> headers,
  Duration timeout,
);

const Set<int> _redirectCodes = {301, 302, 303, 307, 308};

/// The redirect / policy loop, independent of dart:io so tests drive it.
class UpdateHttpCore implements UpdateHttp {
  UpdateHttpCore(this._hop, [this._onClose]);

  final UpdateHop _hop;
  final void Function()? _onClose;

  @override
  Future<UpdateHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) async {
    if (!isAllowedUpdateHost(uri)) {
      throw DisallowedUpdateUrl('url not allowed: ${uri.host}', uri: uri);
    }
    var current = uri;
    for (var hop = 0; hop <= maxUpdateRedirects; hop++) {
      final res = await _hop(
        current,
        headersForHop(headers),
        timeout,
      );
      if (!_redirectCodes.contains(res.statusCode)) return res;
      final loc = res.headers['location'];
      await res.drain();
      current = resolveUpdateRedirect(current, loc);
    }
    throw DisallowedUpdateUrl('too many redirects', uri: current);
  }

  @override
  void close() => _onClose?.call();
}

class IoUpdateHttp implements UpdateHttp {
  IoUpdateHttp({HttpClient? client})
    : _client =
          client ??
          (HttpClient()
            ..connectionTimeout = const Duration(seconds: 15)
            ..idleTimeout = const Duration(seconds: 15)) {
    _client.autoUncompress = false;
    _core = UpdateHttpCore(_rawHop, () => _client.close(force: true));
  }

  final HttpClient _client;
  late final UpdateHttpCore _core;

  Future<UpdateHttpResponse> _rawHop(
    Uri uri,
    Map<String, String> headers,
    Duration timeout,
  ) async {
    final req = await _client.getUrl(uri).timeout(timeout);
    req.followRedirects = false;
    req.maxRedirects = 0;
    headers.forEach(req.headers.set);
    final res = await req.close().timeout(timeout);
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

  @override
  Future<UpdateHttpResponse> get(
    Uri uri, {
    Map<String, String> headers = const {},
    Duration timeout = const Duration(seconds: 20),
  }) => _core.get(uri, headers: headers, timeout: timeout);

  @override
  void close() => _core.close();
}
