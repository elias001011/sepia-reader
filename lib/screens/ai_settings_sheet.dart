import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../flavor.dart';
import '../l10n/l10n.dart';
import '../services/ai/ai_config.dart';
import '../services/ai/local_model_catalog.dart';
import '../services/ai/local_model_download_manager.dart';
import '../widgets/sheet_choices.dart';
import '../widgets/sheet_scaffold.dart';

/// AI summary configuration: off, on-device with a downloaded model, or
/// Gemini with the user's own key.
///
/// Saved immediately on tap, like the remote speech sheet, because the
/// configuration is device-only and does not belong to the settings draft
/// that syncs. The Lite build shows the same sheet minus the local mode:
/// Gemini over HTTPS adds no dependency, and Lite must not gain the local
/// runtime's size.
class AiSettingsSheet extends StatefulWidget {
  const AiSettingsSheet({
    super.key,
    required this.store,
    required this.downloads,
  });
  final AiSummaryConfigStore store;

  /// Lives in the app controller, above this sheet: closing the sheet
  /// leaves a model download running in the background, like the voices.
  final LocalModelDownloadManager downloads;

  @override
  State<AiSettingsSheet> createState() => _AiSettingsSheetState();
}

class _AiSettingsSheetState extends State<AiSettingsSheet> {
  final _keyController = TextEditingController();
  final _modelController = TextEditingController();
  AiSummaryMode _mode = AiSummaryMode.off;
  String _localModelId = defaultLocalSummaryModelId;
  bool _consent = false;
  bool _consentNeedsRenewal = false;
  bool _ready = false;
  bool _showKey = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _keyController.dispose();
    _modelController.dispose();
    super.dispose();
  }

  bool get _localAvailable => !appIsLite && widget.downloads.isSupported;

  Future<void> _load() async {
    AiSummaryConfig config;
    try {
      config = await widget.store.load();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ready = true;
        _error = context.l10n.remoteStorageError;
      });
      return;
    }
    if (!mounted) return;
    _keyController.text = config.geminiApiKey;
    _modelController.text = config.geminiModel;
    setState(() {
      _mode = config.mode == AiSummaryMode.local && !_localAvailable
          ? AiSummaryMode.off
          : config.mode;
      _localModelId = config.localModelId;
      // Consent to an older text loads as not given: the switch starts
      // off under the new text, and Gemini stays off until re-accepted.
      _consent = config.geminiConsent;
      _consentNeedsRenewal = config.geminiConsentNeedsRenewal;
      _ready = true;
    });
    unawaited(widget.downloads.refreshInstalled());
  }

  Future<void> _save() async {
    // Revoking consent while keeping the Gemini mode must save: the
    // config records version 0 and Gemini simply stays not-ready
    // until consent is given again. Only actually enabling Gemini
    // (consent on) requires a key.
    if (_mode == AiSummaryMode.gemini &&
        _consent &&
        _keyController.text.trim().isEmpty) {
      setState(() => _error = context.l10n.aiKeyRequired);
      return;
    }
    final model = _modelController.text.trim();
    try {
      await widget.store.save(
        AiSummaryConfig(
          mode: _mode,
          geminiApiKey: _keyController.text.trim(),
          geminiModel: model.isEmpty ? defaultGeminiSummaryModel : model,
          geminiConsentVersion: _consent ? currentGeminiConsentVersion : 0,
          localModelId: _localModelId,
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _error = context.l10n.remoteStorageError);
      }
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.aiSaved)));
    Navigator.pop(context);
  }

  /// Deleting a downloaded model is a gigabyte-scale decision:
  /// confirm first, like removing a voice pack does.
  Future<void> _removeModel(LocalSummaryModel model) async {
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.aiLocalDelete,
      message: context.l10n.aiLocalDeleteConfirm(model.label, model.sizeLabel),
      confirmLabel: context.l10n.aiLocalDelete,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    await widget.downloads.remove(model);
  }

  Future<void> _forget() async {
    await widget.store.clear();
    if (!mounted) return;
    _keyController.clear();
    _modelController.text = defaultGeminiSummaryModel;
    setState(() {
      _mode = AiSummaryMode.off;
      _consent = false;
      _consentNeedsRenewal = false;
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return SheetScaffold(
      title: context.l10n.aiSection,
      description: context.l10n.aiSectionDescription,
      footer: SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _ready ? _save : null,
          icon: const Icon(Icons.check_rounded),
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(context.l10n.aiSave),
          ),
        ),
      ),
      children: [
        if (!_ready)
          const Center(child: CircularProgressIndicator())
        else ...[
          SheetChoiceField<AiSummaryMode>(
            label: context.l10n.aiMode,
            value: _mode,
            choices: [
              SheetChoice(
                value: AiSummaryMode.off,
                label: context.l10n.aiModeOff,
                icon: Icons.block_rounded,
              ),
              if (_localAvailable)
                SheetChoice(
                  value: AiSummaryMode.local,
                  label: context.l10n.aiModeLocal,
                  icon: Icons.smartphone_rounded,
                ),
              SheetChoice(
                value: AiSummaryMode.gemini,
                label: context.l10n.aiModeGemini,
                icon: Icons.cloud_outlined,
              ),
            ],
            onChanged: (value) => setState(() {
              _mode = value;
              _error = null;
            }),
          ),
          if (_mode == AiSummaryMode.local && _localAvailable) ...[
            const SizedBox(height: 16),
            SheetChoiceField<String>(
              label: context.l10n.aiLocalModel,
              value: _localModelId,
              choices: [
                for (final model in localSummaryModels)
                  SheetChoice(
                    value: model.id,
                    label: '${model.label} · ${model.sizeLabel}',
                    icon: Icons.memory_rounded,
                  ),
              ],
              onChanged: (value) => setState(() {
                _localModelId = value;
                _error = null;
              }),
            ),
            const SizedBox(height: 8),
            Text(
              context.l10n.aiLocalHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 4),
            Text(
              '${localSummaryModelById(_localModelId).repo} · '
              '${localSummaryModelById(_localModelId).license}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            // The download lives in the controller, not in this sheet:
            // closing the sheet leaves it running, and reopening shows
            // the same progress, exactly like the voice downloads.
            ListenableBuilder(
              listenable: widget.downloads,
              builder: (context, _) {
                final model = localSummaryModelById(_localModelId);
                final job = widget.downloads.jobFor(model);
                if (job != null &&
                    job.state != LocalModelDownloadState.failed) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LinearProgressIndicator(
                        value: job.state == LocalModelDownloadState.queued
                            ? null
                            : job.fraction,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.l10n.aiLocalDownloading(
                          (job.fraction * 100).round(),
                        ),
                      ),
                      TextButton(
                        onPressed: () => widget.downloads.cancel(model),
                        child: Text(context.l10n.summaryCancel),
                      ),
                    ],
                  );
                }
                if (widget.downloads.isInstalled(model)) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.check_circle_outline_rounded,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(context.l10n.aiLocalInstalled),
                        ],
                      ),
                      TextButton.icon(
                        onPressed: () => unawaited(_removeModel(model)),
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: Text(context.l10n.aiLocalDelete),
                      ),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (job?.state == LocalModelDownloadState.failed) ...[
                      Text(
                        context.l10n.aiLocalDownloadFailed,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    FilledButton.tonalIcon(
                      onPressed: widget.downloads.hasLoadedInstalled
                          ? () => widget.downloads.enqueue(model)
                          : null,
                      icon: const Icon(Icons.download_rounded),
                      label: Text(
                        '${context.l10n.aiLocalDownload} · '
                        '${model.sizeLabel}',
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
          if (_mode == AiSummaryMode.gemini) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _keyController,
              obscureText: !_showKey,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: context.l10n.aiGeminiKey,
                suffixIcon: IconButton(
                  tooltip: _showKey
                      ? context.l10n.remoteHideKey
                      : context.l10n.remoteShowKey,
                  icon: Icon(
                    _showKey
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                  onPressed: () => setState(() => _showKey = !_showKey),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _modelController,
              autocorrect: false,
              enableSuggestions: false,
              decoration: InputDecoration(
                labelText: context.l10n.aiGeminiModel,
                helperText: context.l10n.aiGeminiModelHint,
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.aiGeminiConsent),
              subtitle: Text(context.l10n.aiGeminiConsentHint),
              value: _consent,
              onChanged: (value) => setState(() {
                _consent = value;
                _error = null;
              }),
            ),
            if (_consentNeedsRenewal && !_consent) ...[
              const SizedBox(height: 4),
              Text(
                context.l10n.aiGeminiConsentRenewal,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            kIsWeb
                ? context.l10n.remoteSessionOnly
                : context.l10n.remoteSecureStorage,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _forget,
              icon: const Icon(Icons.delete_outline_rounded),
              label: Text(context.l10n.aiForget),
            ),
          ),
        ],
      ],
    );
  }
}
