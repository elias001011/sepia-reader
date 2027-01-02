import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/server_updater.dart';
import '../services/update_checker.dart';
import '../widgets/sheet_scaffold.dart';

enum _Phase { checking, ready, working, restarting, done, failed }

/// Server version + remote update, inside the sync settings.
///
/// Shown only when there is a server address to talk to. The states are
/// deliberately explicit: an old server (no updater) says it needs one
/// last manual update, a tokenless server says why the button cannot
/// work, and a timeout after restarting admits the server may have
/// rolled back instead of claiming success.
class ServerUpdateSection extends StatefulWidget {
  const ServerUpdateSection({
    super.key,
    required this.serverUrl,
    required this.token,
    required this.updates,
    this.enabled = true,
    this.updater,
    this.latestVersionLoader,
    this.checkDebounce = const Duration(milliseconds: 600),
  });

  final String serverUrl;
  final String token;
  final UpdateChecker updates;

  /// Whether sync is on. With sync off the section stays hidden and
  /// nothing is queried — neither the server nor GitHub — however much
  /// is typed in the address field.
  final bool enabled;

  /// Injectable for tests.
  final ServerUpdater? updater;
  final Future<String> Function()? latestVersionLoader;

  /// Quiet period after the address stops changing before a check
  /// runs, so typing an address is one query, not one per keystroke.
  final Duration checkDebounce;

  /// The newest published version is the same for every server and
  /// changes a few times a month; cache it (and share one in-flight
  /// query) instead of asking GitHub on every settings visit and
  /// every address edit. Failures are not cached.
  static String? _cachedLatest;
  static DateTime? _cachedLatestAt;
  static Future<String>? _latestInFlight;

  /// Which loader the cache belongs to: a different source (another
  /// repository's checker, a test fake) must not be served the
  /// previous one's answer. Method tear-offs of the same checker
  /// compare equal, so the app's one checker keeps hitting the cache.
  static Future<String> Function()? _cachedLoader;
  static const _latestCacheTtl = Duration(minutes: 30);

  @visibleForTesting
  static void resetLatestVersionCacheForTest() {
    _cachedLatest = null;
    _cachedLatestAt = null;
    _latestInFlight = null;
    _cachedLoader = null;
  }

  static Future<String> _latestVersion(Future<String> Function() loader) async {
    if (_cachedLoader != loader) {
      _cachedLoader = loader;
      _cachedLatest = null;
      _cachedLatestAt = null;
      _latestInFlight = null;
    }
    final cached = _cachedLatest;
    final cachedAt = _cachedLatestAt;
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _latestCacheTtl) {
      return cached;
    }
    final inFlight = _latestInFlight;
    if (inFlight != null) return inFlight;
    final future = loader().then((version) {
      _cachedLatest = version;
      _cachedLatestAt = DateTime.now();
      return version;
    });
    _latestInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_latestInFlight, future)) _latestInFlight = null;
    }
  }

  @override
  State<ServerUpdateSection> createState() => _ServerUpdateSectionState();
}

class _ServerUpdateSectionState extends State<ServerUpdateSection> {
  late final ServerUpdater _updater = widget.updater ?? ServerUpdater();
  _Phase _phase = _Phase.checking;
  ServerHealth? _health;
  String? _latest;
  bool _latestFailed = false;
  String? _error;
  int _generation = 0;
  Timer? _debounce;

  bool get _hasServer =>
      widget.enabled && (kIsWeb || widget.serverUrl.trim().isNotEmpty);

  @override
  void initState() {
    super.initState();
    if (_hasServer) unawaited(_check());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (widget.updater == null) _updater.close();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant ServerUpdateSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    // A token edit changes nothing the check asks: health is
    // unauthenticated and the newest version is cached. It only
    // re-enables the button, which the rebuild already reflects —
    // rechecking here would query the server and GitHub per keystroke
    // in the token field.
    if (oldWidget.serverUrl == widget.serverUrl &&
        oldWidget.enabled == widget.enabled) {
      return;
    }
    _generation++;
    _debounce?.cancel();
    _health = null;
    _latest = null;
    _latestFailed = false;
    _error = null;
    _phase = _Phase.checking;
    if (!_hasServer) return;
    // Debounce address edits: each keystroke rebuilds this section,
    // and only the address the user settles on is worth a query.
    // Turning sync back on is a deliberate action, so it checks now.
    if (!oldWidget.enabled && widget.enabled) {
      unawaited(_check());
    } else {
      _debounce = Timer(widget.checkDebounce, () {
        if (mounted && _hasServer) unawaited(_check());
      });
    }
  }

  Future<void> _check() async {
    final generation = ++_generation;
    setState(() {
      _phase = _Phase.checking;
      _error = null;
    });
    try {
      final health = await _updater.fetchHealth(widget.serverUrl);
      if (!mounted || generation != _generation) return;
      setState(() => _health = health);
      if (!health.selfUpdate) {
        setState(() => _phase = _Phase.ready);
        return;
      }
      try {
        final latest = await ServerUpdateSection._latestVersion(
          widget.latestVersionLoader ?? widget.updates.latestReleaseVersion,
        );
        if (!mounted || generation != _generation) return;
        setState(() {
          _latest = latest;
          _phase = _Phase.ready;
        });
      } catch (_) {
        if (!mounted || generation != _generation) return;
        setState(() {
          _latestFailed = true;
          _phase = _Phase.ready;
        });
      }
    } on ServerUpdateException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _phase = _Phase.failed;
        _error = error.kind == ServerUpdateErrorKind.oldServer
            ? context.l10n.serverUpdateOldServer('?')
            : context.l10n.serverUpdateUnreachable;
      });
    } catch (_) {
      // Anything unexpected (a malformed healthz, a cast in a future
      // schema) must end the spinner with an honest failure, not
      // leave "checking" up forever.
      if (!mounted || generation != _generation) return;
      setState(() {
        _phase = _Phase.failed;
        _error = context.l10n.serverUpdateUnreachable;
      });
    }
  }

  bool get _updateAvailable {
    final health = _health;
    final latest = _latest;
    return health != null &&
        health.selfUpdate &&
        latest != null &&
        compareVersions(latest, health.version) > 0;
  }

  /// Blocked when the server has no token configured (remote update is
  /// off there, whatever the app sends) or when the app has none to send.
  bool get _needsToken =>
      _health?.selfUpdateEnabled != true || widget.token.trim().isEmpty;

  Future<void> _update() async {
    final latest = _latest;
    if (latest == null) return;
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.serverUpdateConfirmTitle,
      message: context.l10n.serverUpdateConfirmBody(latest),
      confirmLabel: context.l10n.serverUpdateButton,
    );
    if (!confirmed || !mounted) return;
    final generation = ++_generation;
    setState(() {
      _phase = _Phase.working;
      _error = null;
    });
    try {
      final incompatible = await _updater.requestUpdate(
        widget.serverUrl,
        token: widget.token.trim(),
        version: latest,
      );
      if (!mounted || generation != _generation) return;
      if (!_updater.lastUpdateConfirmed) {
        setState(() => _phase = _Phase.restarting);
        await _updater.waitForVersion(widget.serverUrl, latest);
        if (!mounted || generation != _generation) return;
      }
      setState(() {
        _phase = _Phase.done;
        _health = ServerHealth(
          version: latest,
          selfUpdate: true,
          selfUpdateEnabled: _health?.selfUpdateEnabled ?? false,
          authentication: _health?.authentication ?? false,
          // The acceptance answer's word on the bundles, when it
          // gave one — including "compatible", which clears the
          // warning. Only an acceptance that said nothing falls
          // back to the health check from before the update.
          incompatibleAuxiliaries:
              incompatible ?? _health?.incompatibleAuxiliaries ?? const [],
        );
      });
    } on ServerUpdateException catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _phase = _Phase.failed;
        _error = switch (error.kind) {
          ServerUpdateErrorKind.unauthorized =>
            context.l10n.serverUpdateUnauthorized,
          ServerUpdateErrorKind.oldServer => context.l10n.serverUpdateOldServer(
            _health?.version ?? '?',
          ),
          ServerUpdateErrorKind.timeout => context.l10n.serverUpdateTimeout,
          ServerUpdateErrorKind.unreachable =>
            context.l10n.serverUpdateUnreachable,
          ServerUpdateErrorKind.rejected => context.l10n.serverUpdateRejected(
            error.message ?? '?',
          ),
        };
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _phase = _Phase.failed;
        _error = context.l10n.serverUpdateUnreachable;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasServer) return const SizedBox.shrink();
    final health = _health;
    final busy =
        _phase == _Phase.checking ||
        _phase == _Phase.working ||
        _phase == _Phase.restarting;
    final String status = switch (_phase) {
      _Phase.checking => context.l10n.serverUpdateChecking,
      _Phase.working => context.l10n.serverUpdateWorking,
      _Phase.restarting => context.l10n.serverUpdateRestarting,
      _Phase.done => context.l10n.serverUpdateDone(_health?.version ?? '?'),
      _Phase.failed => _error ?? context.l10n.serverUpdateUnreachable,
      _Phase.ready =>
        health == null
            ? context.l10n.serverUpdateUnreachable
            : !health.selfUpdate
            ? context.l10n.serverUpdateOldServer(health.version)
            : _latestFailed
            ? context.l10n.serverUpdateLatestFailed(health.version)
            : _updateAvailable
            ? context.l10n.serverUpdateAvailable(health.version, _latest ?? '?')
            : context.l10n.serverUpdateCurrent(health.version),
    };
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else
                const Icon(Icons.dns_rounded, size: 18),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(
                  status,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (_phase == _Phase.ready && _updateAvailable)
                FilledButton.tonalIcon(
                  onPressed: _needsToken ? null : _update,
                  icon: const Icon(Icons.system_update_rounded),
                  label: Text(context.l10n.serverUpdateButton),
                ),
              if (_phase == _Phase.failed)
                OutlinedButton.icon(
                  onPressed: _check,
                  icon: const Icon(Icons.refresh_rounded),
                  label: Text(context.l10n.updateCheckNow),
                ),
            ],
          ),
          if (_phase == _Phase.ready && _updateAvailable && _needsToken) ...[
            const SizedBox(height: 8),
            Text(
              context.l10n.serverUpdateNeedsToken,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          if ((health?.incompatibleAuxiliaries ?? const []).isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              context.l10n.serverUpdateAuxiliaryWarning(
                health!.incompatibleAuxiliaries.join(', '),
              ),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: Theme.of(context).colorScheme.error),
            ),
          ],
        ],
      ),
    );
  }
}
