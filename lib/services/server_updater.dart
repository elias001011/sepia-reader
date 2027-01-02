import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'server_connection.dart';

/// What a sync server says about itself on `/healthz`.
class ServerHealth {
  const ServerHealth({
    required this.version,
    required this.selfUpdate,
    required this.selfUpdateEnabled,
    required this.authentication,
    this.incompatibleAuxiliaries = const [],
  });

  final String version;

  /// Whether the server can update itself remotely. Servers older than
  /// the updater do not advertise this; they need one last manual update.
  final bool selfUpdate;

  /// Whether remote update is actually usable: the server requires a
  /// configured SEPIA_TOKEN for it, always (loopback behind a reverse
  /// proxy proves nothing). False means the button must stay blocked
  /// with an explanation, however the app is configured.
  final bool selfUpdateEnabled;

  /// Whether the server requires the access token.
  final bool authentication;

  /// Optional TTS bundles sitting next to the server script that
  /// this server version cannot call (present but incompatible or
  /// broken). The update endpoint has always reported these; the
  /// app never read them, so TTS vanished after an update with no
  /// explanation anywhere.
  final List<String> incompatibleAuxiliaries;
}

/// Names of the auxiliaries a healthz/update payload reports as
/// present but incompatible, sorted for a stable message. Null
/// when the payload says nothing about auxiliaries at all (an
/// older server, an ambiguous answer): that is "unknown", not
/// "compatible", and the caller must not read it as the warning
/// having cleared.
List<String>? _incompatibleAuxiliaries(Object? decoded) {
  if (decoded is! Map) return null;
  final auxiliaries = decoded['auxiliaries'];
  if (auxiliaries is! Map) return null;
  return [
    for (final entry in auxiliaries.entries)
      if (entry.value is Map &&
          (entry.value as Map)['present'] == true &&
          (entry.value as Map)['compatible'] != true)
        '${entry.key}',
  ]..sort();
}

enum ServerUpdateErrorKind {
  /// The server could not be reached at all.
  unreachable,

  /// The server predates the remote updater.
  oldServer,

  /// The token was refused, or the server demands one for admin actions.
  unauthorized,

  /// The server refused for a stated reason (checksum, downgrade, ...).
  rejected,

  /// The update was accepted but the new version never answered.
  timeout,
}

class ServerUpdateException implements Exception {
  const ServerUpdateException(this.kind, [this.message]);

  final ServerUpdateErrorKind kind;

  /// The server's own explanation, when it sent one.
  final String? message;

  @override
  String toString() => 'ServerUpdateException($kind, $message)';
}

/// Talks to the sync server's remote self-update endpoint.
///
/// The app only ever names a version. The server downloads the official
/// release itself, verifies its checksum, backs up, swaps and restarts —
/// no URL or code ever travels from here, which is what makes an endpoint
/// that replaces code acceptable to expose to an authenticated admin.
class ServerUpdater {
  ServerUpdater({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;

  /// True when the last [requestUpdate] call already waited for the server to
  /// come back as the target version (after a timeout or proxy 502/504), so
  /// callers do not need to poll [waitForVersion] a second time.
  bool lastUpdateConfirmed = false;

  void close() {
    if (_ownsClient) _client.close();
  }

  Uri _uri(String serverUrl, String path) {
    final uri = serverUri(serverUrl, path);
    if (uri == null) {
      throw const ServerUpdateException(ServerUpdateErrorKind.unreachable);
    }
    return uri;
  }

  /// Reads `/healthz`. Throws [ServerUpdateException] when unreachable or
  /// when whatever answered is not a Sépia server.
  Future<ServerHealth> fetchHealth(String serverUrl) async {
    final http.Response response;
    try {
      response = await serverRequest(
        _client,
        'GET',
        _uri(serverUrl, '/healthz'),
      ).timeout(const Duration(seconds: 10));
    } on ServerUpdateException {
      rethrow;
    } catch (_) {
      throw const ServerUpdateException(ServerUpdateErrorKind.unreachable);
    }
    if (response.statusCode == 404) {
      // A server old enough to lack /healthz certainly lacks the updater.
      throw const ServerUpdateException(ServerUpdateErrorKind.oldServer);
    }
    if (response.statusCode != 200) {
      throw const ServerUpdateException(ServerUpdateErrorKind.unreachable);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw const ServerUpdateException(ServerUpdateErrorKind.unreachable);
    }
    if (decoded is! Map || decoded['ok'] != true) {
      throw const ServerUpdateException(ServerUpdateErrorKind.unreachable);
    }
    // Defensive types: whatever answered on that address may not be a
    // well-behaved Sépia server (a proxy, another service, a future
    // schema). A non-string version or flag must degrade to "unknown /
    // unsupported", never throw a cast error that leaves the UI
    // spinning on a check that will never finish.
    final version = decoded['version'];
    return ServerHealth(
      version: version is String && version.isNotEmpty ? version : '?',
      selfUpdate: decoded['self_update'] == true,
      // Servers predating the explicit flag: a configured token is
      // exactly what enabled meant there too.
      selfUpdateEnabled:
          decoded['self_update_enabled'] == true ||
          (decoded['self_update_enabled'] == null &&
              decoded['authentication'] == true),
      authentication: decoded['authentication'] == true,
      incompatibleAuxiliaries: _incompatibleAuxiliaries(decoded) ?? const [],
    );
  }

  /// Asks the server to update itself to [version]. Returns the
  /// incompatible auxiliary bundles the server reported with its
  /// acceptance: empty when it reported its bundles compatible (or
  /// absent), null when the acceptance said nothing about them —
  /// an older server, or an ambiguous answer the version wait
  /// below confirmed instead. Only the null case may fall back to
  /// the pre-update health check; an acceptance that says
  /// "compatible" must not resurrect that older warning. Returns
  /// once the server accepted and is restarting; the download and
  /// checksum happen server-side before it answers, so this can
  /// take a while on a slow connection.
  ///
  /// That synchronous download can outlast this request's timeout or a
  /// reverse proxy's (502/504) while the server carries on updating.
  /// Reporting failure then is wrong — the update lands anyway — so an
  /// ambiguous answer (timeout, or 502/504 with no error body from the
  /// server itself; the server's own refusals always carry one) falls
  /// through to [waitForVersion] instead of failing. Only if the new
  /// version never answers does this throw, as a timeout.
  Future<List<String>?> requestUpdate(
    String serverUrl, {
    required String token,
    required String version,
    Duration requestTimeout = const Duration(minutes: 3),
    Duration ambiguousWaitTimeout = const Duration(minutes: 10),
    Duration waitInterval = const Duration(seconds: 2),
  }) async {
    lastUpdateConfirmed = false;
    final http.Response response;
    try {
      response = await serverRequest(
        _client,
        'POST',
        _uri(serverUrl, '/api/server-update'),
        headers: {
          'Content-Type': 'application/json',
          if (token.isNotEmpty) 'Authorization': 'Bearer $token',
        },
        body: jsonEncode({'version': version}),
      ).timeout(requestTimeout);
    } on ServerUpdateException {
      rethrow;
    } on TimeoutException {
      // Maybe still downloading server-side. Wait for the new version
      // rather than telling the user it failed.
      await waitForVersion(
        serverUrl,
        version,
        timeout: ambiguousWaitTimeout,
        interval: waitInterval,
      );
      lastUpdateConfirmed = true;
      return null;
    } catch (_) {
      throw const ServerUpdateException(ServerUpdateErrorKind.unreachable);
    }
    String? message;
    List<String>? incompatible;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map && decoded['error'] is String) {
        message = decoded['error'] as String;
      }
      incompatible = _incompatibleAuxiliaries(decoded);
    } catch (_) {
      // The status alone still maps to a clear message in the UI.
    }
    if (response.statusCode == 202 || response.statusCode == 200) {
      return incompatible;
    }
    if ((response.statusCode == 502 || response.statusCode == 504) &&
        message == null) {
      // A proxy gave up waiting for the synchronous download; the
      // server may still be updating. Same fall-through as a timeout.
      await waitForVersion(
        serverUrl,
        version,
        timeout: ambiguousWaitTimeout,
        interval: waitInterval,
      );
      lastUpdateConfirmed = true;
      return null;
    }
    throw ServerUpdateException(switch (response.statusCode) {
      401 || 403 => ServerUpdateErrorKind.unauthorized,
      404 => ServerUpdateErrorKind.oldServer,
      _ => ServerUpdateErrorKind.rejected,
    }, message);
  }

  /// Polls `/healthz` until the server answers as [version].
  ///
  /// The server is unreachable for a few seconds while it restarts; that
  /// is expected, not an error. Only the timeout is: by then either the
  /// update rolled back to the old version or something needs a human,
  /// and the message must say so honestly instead of spinning forever.
  Future<void> waitForVersion(
    String serverUrl,
    String version, {
    Duration timeout = const Duration(minutes: 2),
    Duration interval = const Duration(seconds: 2),
  }) async {
    final deadline = DateTime.now().add(timeout);
    // Two consecutive answers as the new version, not one: a single
    // healthz can come from a process that is about to die again
    // (crash-looping new build, supervisor mid-restart), and
    // declaring success on it would be a false "updated".
    var consecutive = 0;
    while (true) {
      try {
        final health = await fetchHealth(serverUrl);
        if (health.version == version) {
          if (++consecutive >= 2) return;
        } else {
          consecutive = 0;
        }
      } on ServerUpdateException {
        // Restarting, or briefly gone. Keep waiting until the deadline.
        consecutive = 0;
      }
      if (DateTime.now().add(interval).isAfter(deadline)) {
        throw const ServerUpdateException(ServerUpdateErrorKind.timeout);
      }
      await Future<void>.delayed(interval);
    }
  }
}
