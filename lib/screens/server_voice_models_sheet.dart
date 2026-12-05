import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/tts/remote_speech_client.dart';
import '../widgets/sheet_scaffold.dart';

class ServerVoiceModelsSheet extends StatefulWidget {
  const ServerVoiceModelsSheet({super.key, required this.client});
  final RemoteSpeechClient client;

  @override
  State<ServerVoiceModelsSheet> createState() => _ServerVoiceModelsSheetState();
}

class _ServerVoiceModelsSheetState extends State<ServerVoiceModelsSheet> {
  Map<String, dynamic>? _status;
  Timer? _poll;
  bool _busy = false;
  bool _error = false;

  bool get _installing => switch (_status?['job']?['phase']) {
    'runtime' || 'downloading' => true,
    _ => false,
  };

  Map<dynamic, dynamic>? get _portuguese {
    for (final row in _status?['models'] as List? ?? const []) {
      if (row is Map && row['id'] == 'tiny-voca' && row['active'] != true) {
        return row;
      }
    }
    return null;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _load({String? action, String? model}) async {
    if (_busy) return;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _error = false;
    });
    try {
      final status = await widget.client.serverModels(
        action: action,
        model: model,
      );
      if (mounted) setState(() => _status = status);
    } catch (_) {
      if (mounted) setState(() => _error = true);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_installing) {
          _poll = Timer(const Duration(seconds: 2), () => unawaited(_load()));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final job = _status?['job'];
    return SheetScaffold(
      title: l10n.serverVoiceModels,
      description: l10n.serverVoiceModelsHint,
      children: [
        if (_status == null && _busy) const LinearProgressIndicator(),
        if (_error) ...[
          Text(l10n.serverVoiceModelsError),
          TextButton(onPressed: _load, child: Text(l10n.serverVoiceRetry)),
        ],
        if (job is Map && _installing) ...[
          Text(
            job['phase'] == 'runtime'
                ? l10n.serverVoiceRuntime
                : l10n.serverVoiceDownloading,
          ),
          const LinearProgressIndicator(),
        ],
        if (job is Map && job['phase'] == 'failed')
          Text(
            job['error'] == 'missing-espeak'
                ? l10n.serverVoiceNeedsEspeak
                : l10n.serverVoiceInstallFailed,
          ),
        if (_portuguese case final portuguese?)
          FilledButton.icon(
            onPressed: _busy || _installing
                ? null
                : () => _load(
                    action: portuguese['ready'] == true
                        ? 'activate'
                        : 'install',
                    model: 'tiny-voca',
                  ),
            icon: const Icon(Icons.record_voice_over_rounded),
            label: Text(
              portuguese['ready'] == true
                  ? l10n.serverVoiceUse
                  : l10n.remoteInstallPortuguese,
            ),
          ),
        for (final row in (_status?['models'] as List? ?? const []))
          _model(context, row as Map),
        if (_status?['enabled'] == true)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _busy || _installing
                  ? null
                  : () => _load(action: 'disable'),
              child: Text(l10n.serverVoiceDisable),
            ),
          ),
      ],
    );
  }

  Widget _model(BuildContext context, Map row) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final id = row['id'] as String;
    final active = row['active'] == true;
    final ready = row['ready'] == true;
    final disabled = _busy || _installing;
    final megabytes = ((row['bytes'] as num) / 1000000).round();
    final voices = (row['voices'] as List?)?.whereType<String>().join(' · ');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(row['name'] as String, style: theme.textTheme.titleMedium),
            if (voices != null && voices.isNotEmpty) Text(voices),
            Text(
              active
                  ? l10n.serverVoiceActive
                  : ready
                  ? l10n.serverVoiceInstalled
                  : '$megabytes MB',
            ),
            if (row['needsEspeak'] == true) Text(l10n.serverVoiceNeedsEspeak),
            Wrap(
              spacing: 8,
              children: [
                if (!active)
                  FilledButton.tonal(
                    onPressed: disabled || row['needsEspeak'] == true
                        ? null
                        : () => _load(
                            action: ready ? 'activate' : 'install',
                            model: id,
                          ),
                    child: Text(
                      ready ? l10n.serverVoiceUse : l10n.serverVoiceInstall,
                    ),
                  ),
                if (!active && row['removable'] == true)
                  TextButton(
                    onPressed: disabled
                        ? null
                        : () async {
                            final confirmed = await showSheetConfirm(
                              context: context,
                              title: l10n.serverVoiceRemove,
                              message: l10n.serverVoiceRemoveHint,
                              confirmLabel: l10n.delete,
                              destructive: true,
                            );
                            if (confirmed && mounted) {
                              await _load(action: 'remove', model: id);
                            }
                          },
                    child: Text(l10n.serverVoiceRemove),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
