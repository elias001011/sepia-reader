import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../services/tts/neural_tts_engine.dart';
import '../services/tts/tts_engine.dart';
import '../services/tts/voice_catalog.dart';
import '../services/tts/voice_download_manager.dart';
import '../services/tts/voice_store.dart';
import '../widgets/sheet_choices.dart';
import '../widgets/sheet_scaffold.dart';

/// Manages the neural voices stored on the device.
///
/// Organised around the *pack*, not the voice, because that is what a
/// download actually is. Piper ships one voice per model, so the two are the
/// same thing there; Kokoro is a single 400 MB model holding dozens of
/// speakers, and offering to download it once per speaker — as this screen
/// used to — invited the user to fetch the same file eighteen times.
class VoiceDownloadsSheet extends StatefulWidget {
  const VoiceDownloadsSheet({
    super.key,
    required this.downloads,
    required this.selectedVoiceId,
    required this.onSelected,
    required this.rate,
  });

  final VoiceDownloadManager downloads;
  final String selectedVoiceId;
  final ValueChanged<String> onSelected;
  final double rate;

  @override
  State<VoiceDownloadsSheet> createState() => _VoiceDownloadsSheetState();
}

class _VoiceDownloadsSheetState extends State<VoiceDownloadsSheet> {
  late String _selected;
  final _languages = <String, String>{};

  /// Its own store, only for auditioning: the download manager is typed to
  /// the narrow storage interface, and playing a sample needs the real one.
  final VoiceStore _store = VoiceStore();

  /// Voice currently being auditioned, and the engine doing it. A neural
  /// model takes a moment to load, so the button has to say so.
  String? _previewing;
  TtsEngine? _previewEngine;

  /// Identifies the current audition. Tapping a second voice while the first
  /// is speaking used to release the engine out from under the awaited
  /// `speak()`, which then threw and showed the user an error for something
  /// they had not done.
  int _previewToken = 0;

  @override
  void initState() {
    super.initState();
    _selected = widget.selectedVoiceId;
    unawaited(widget.downloads.refreshInstalled());
  }

  @override
  void dispose() {
    unawaited(_stopPreview());
    super.dispose();
  }

  /// Ends whatever is being auditioned and hands the model back.
  ///
  /// Bumping the token is the whole point: releasing an engine completes an
  /// awaited `speak()` with an error, and without invalidating the token
  /// that error reaches the user as a failure notice for something they
  /// never asked for.
  Future<void> _stopPreview() async {
    _previewToken++;
    await _stopPreviewEngine();
  }

  /// Hands back whatever engine is loaded, without touching the token —
  /// for callers that have already claimed one.
  Future<void> _stopPreviewEngine() async {
    final engine = _previewEngine;
    _previewEngine = null;
    await engine?.release();
  }

  Future<void> _preview(VoicePack pack, NeuralVoice voice) async {
    final sample = context.l10n.ttsPreviewText;
    final wasPlaying = _previewing == voice.id;
    // Whatever was playing stops, and its own invocation learns that it is
    // no longer current from the token rather than from an exception.
    if (mounted) setState(() => _previewing = null);
    // Captured before the await, not after: read afterwards it is always the
    // current value, and the comparison below can never fail — which let a
    // tap superseded during the release resume and speak over the one that
    // replaced it.
    final token = ++_previewToken;
    await _stopPreviewEngine();
    if (wasPlaying || token != _previewToken) return;

    final engine = NeuralTtsEngine(pack: pack, voice: voice, store: _store);
    if (!mounted) return;
    setState(() {
      _previewEngine = engine;
      _previewing = voice.id;
    });
    try {
      await engine.prepare();
      await engine.configure(rate: widget.rate, pitch: 1);
      await engine.speak(sample);
    } catch (error) {
      if (mounted && token == _previewToken) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.ttsFailed('$error'))),
        );
      }
    } finally {
      // The model goes back as soon as the sample ends. Holding several
      // hundred megabytes of Kokoro for as long as this sheet happens to be
      // open is exactly what the engine is written to avoid.
      if (token == _previewToken) {
        _previewEngine = null;
        await engine.release();
        if (mounted) setState(() => _previewing = null);
      }
    }
  }

  Future<void> _remove(VoicePack pack) async {
    final confirmed = await showSheetConfirm(
      context: context,
      title: context.l10n.ttsVoiceRemove,
      message: context.l10n.ttsVoiceRemoveConfirm(pack.label),
      confirmLabel: context.l10n.ttsVoiceRemove,
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    // The voice being auditioned may be the one whose files are about to go.
    await _stopPreview();
    if (mounted) setState(() => _previewing = null);
    await widget.downloads.remove(pack);
    if (!mounted) return;
    if (pack.voices.any((voice) => voice.id == _selected)) {
      setState(() => _selected = '');
      widget.onSelected('');
    }
  }

  static final List<VoicePack> _supertonicPacks = voicePacks
      .where((pack) => pack.isSupertonic)
      .toList(growable: false);
  static final List<VoicePack> _bestPacks = voicePacks
      .where((pack) => pack.tier == NeuralVoiceTier.best)
      .toList(growable: false);
  static final List<({String language, List<VoicePack> packs})>
  _lightByLanguage = () {
    final map = <String, List<VoicePack>>{};
    for (final pack in voicePacks) {
      if (pack.tier != NeuralVoiceTier.light) continue;
      map.putIfAbsent(pack.voices.first.language, () => []).add(pack);
    }
    final languages = map.keys.toList()
      ..sort((a, b) => languageLabelFor(a).compareTo(languageLabelFor(b)));
    return [
      for (final lang in languages)
        (language: lang, packs: List<VoicePack>.unmodifiable(map[lang]!)),
    ];
  }();
  static final Map<String, Map<String, List<NeuralVoice>>>
  _packVoicesByLanguage = {
    for (final pack in voicePacks)
      if (pack.voices.length > 1)
        pack.id: () {
          final map = <String, List<NeuralVoice>>{};
          for (final voice in pack.voices) {
            map.putIfAbsent(voice.language, () => []).add(voice);
          }
          return map;
        }(),
  };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.downloads,
      builder: (context, _) {
        if (!widget.downloads.hasLoadedInstalled) {
          return SheetScaffold(
            title: context.l10n.ttsVoicesTitle,
            description: context.l10n.ttsVoicesDescription,
            children: const [
              Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          );
        }
        final selectedVoice = resolveVoice(_selected);
        final localeLanguage = Localizations.localeOf(context).languageCode;
        final items = <WidgetBuilder>[
          (ctx) => _tierHeader(
            ctx,
            ctx.l10n.ttsTierSupertonic,
            ctx.l10n.ttsTierSupertonicHint,
          ),
          for (final pack in _supertonicPacks)
            ..._multiVoicePackBuilders(
              pack,
              selectedVoice: selectedVoice,
              localeLanguage: localeLanguage,
            ),
          (ctx) => _tierHeader(
            ctx,
            ctx.l10n.ttsTierLight,
            ctx.l10n.ttsTierLightHint,
          ),
          for (final group in _lightByLanguage) ...[
            (ctx) => Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 2),
              child: Text(
                languageLabelFor(group.language),
                style: Theme.of(ctx).textTheme.labelLarge,
              ),
            ),
            for (final pack in group.packs)
              (ctx) => _packTile(ctx, pack, pack.voices.first),
          ],
          (ctx) =>
              _tierHeader(ctx, ctx.l10n.ttsTierBest, ctx.l10n.ttsTierBestHint),
          for (final pack in _bestPacks)
            ..._multiVoicePackBuilders(
              pack,
              selectedVoice: selectedVoice,
              localeLanguage: localeLanguage,
            ),
        ];
        return SheetScaffold.list(
          title: context.l10n.ttsVoicesTitle,
          description: context.l10n.ttsVoicesDescription,
          itemCount: items.length,
          itemBuilder: (ctx, index) => items[index](ctx),
        );
      },
    );
  }

  Widget _tierHeader(BuildContext context, String title, String hint) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            Text(hint, style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      );

  Future<void> _openLicense(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  /// Multi-speaker pack builders: a single download, then lazy voice rows.
  List<WidgetBuilder> _multiVoicePackBuilders(
    VoicePack pack, {
    required ({VoicePack pack, NeuralVoice voice})? selectedVoice,
    required String localeLanguage,
  }) {
    final installed = widget.downloads.isInstalled(pack);
    final byLanguage = _packVoicesByLanguage[pack.id]!;
    final initialLanguage = selectedVoice?.pack.id == pack.id
        ? selectedVoice!.voice.language
        : localeLanguage;
    final language =
        _languages[pack.id] ??
        (byLanguage.containsKey(initialLanguage)
            ? initialLanguage
            : pack.languages.first);
    return [
      (ctx) => _packTile(ctx, pack, null),
      if (pack.isSupertonic)
        (ctx) => Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                pack.prepackedSupertonic
                    ? ctx.l10n.ttsSupertonicInt8PackHint
                    : ctx.l10n.ttsSupertonicPackHint,
                style: Theme.of(ctx).textTheme.bodySmall,
              ),
              TextButton(
                onPressed: () => unawaited(_openLicense(pack.modelLicense)),
                child: Text(ctx.l10n.ttsModelLicense),
              ),
            ],
          ),
        ),
      if (installed && pack.isSupertonic) ...[
        (ctx) => SheetChoiceField<String>(
          key: ValueKey(pack.id),
          label: ctx.l10n.language,
          value: language,
          choices: [
            for (final code in byLanguage.keys)
              SheetChoice(value: code, label: languageLabelFor(code)),
          ],
          onChanged: (value) => setState(() => _languages[pack.id] = value),
        ),
        for (final voice in byLanguage[language]!)
          (ctx) => _voiceRow(ctx, pack, voice),
      ] else if (installed)
        for (final entry in byLanguage.entries) ...[
          (ctx) => Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 4, 2),
            child: Text(
              languageLabelFor(entry.key),
              style: Theme.of(ctx).textTheme.labelLarge,
            ),
          ),
          for (final voice in entry.value)
            (ctx) => _voiceRow(ctx, pack, voice, indent: 20),
        ],
    ];
  }

  /// A downloadable pack. [soleVoice] is set when the pack has exactly one,
  /// in which case the row doubles as that voice's row.
  Widget _packTile(
    BuildContext context,
    VoicePack pack,
    NeuralVoice? soleVoice,
  ) {
    final installed = widget.downloads.isInstalled(pack);
    final job = widget.downloads.jobFor(pack);
    final megabytes = (pack.approxBytes / (1024 * 1024)).round();

    if (installed && soleVoice != null) {
      return _voiceRow(context, pack, soleVoice, onRemove: () => _remove(pack));
    }

    final Widget trailing;
    if (job != null) {
      trailing = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (job.state == VoiceDownloadState.failed)
            IconButton(
              tooltip: context.l10n.ttsVoiceInstall,
              onPressed: () {
                widget.downloads.dismiss(pack);
                widget.downloads.enqueue(pack);
              },
              icon: const Icon(Icons.refresh_rounded),
            )
          else
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                value:
                    job.state == VoiceDownloadState.queued || job.fraction == 0
                    ? null
                    : job.fraction,
              ),
            ),
          IconButton(
            tooltip: context.l10n.ttsVoiceCancel,
            onPressed: () => widget.downloads.cancel(pack),
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      );
    } else if (installed) {
      trailing = IconButton(
        tooltip: context.l10n.ttsVoiceRemove,
        onPressed: () => _remove(pack),
        icon: const Icon(Icons.delete_outline_rounded),
      );
    } else {
      trailing = FilledButton.tonal(
        onPressed: () => widget.downloads.enqueue(pack),
        child: Text(context.l10n.ttsVoiceInstall),
      );
    }

    final subtitle = switch (job?.state) {
      VoiceDownloadState.queued => context.l10n.ttsVoiceQueued,
      VoiceDownloadState.running => context.l10n.ttsVoiceDownloading(
        (job!.fraction * 100).round(),
      ),
      VoiceDownloadState.failed => context.l10n.ttsVoiceInstallFailed(
        job!.error ?? '?',
      ),
      null =>
        installed
            ? context.l10n.ttsVoiceInstalled
            : pack.voices.length > 1
            ? '${context.l10n.ttsVoiceSize(megabytes)} · '
                  '${context.l10n.ttsVoiceCount(pack.isSupertonic ? 2 : pack.voices.length)}'
            : context.l10n.ttsVoiceSize(megabytes),
    };

    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        installed ? Icons.download_done_rounded : Icons.download_rounded,
        color: installed ? Theme.of(context).colorScheme.primary : null,
      ),
      title: Text(pack.label),
      subtitle: Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
      trailing: trailing,
    );
  }

  /// An installed voice: audition it, use it, and (for a one-voice pack)
  /// remove the model behind it.
  Widget _voiceRow(
    BuildContext context,
    VoicePack pack,
    NeuralVoice voice, {
    double indent = 0,
    VoidCallback? onRemove,
  }) {
    final selected = _selected == voice.id;
    final playing = _previewing == voice.id;
    return ListTile(
      contentPadding: EdgeInsets.only(left: indent),
      leading: IconButton(
        tooltip: playing ? context.l10n.ttsStop : context.l10n.ttsPreview,
        onPressed: () => _preview(pack, voice),
        icon: Icon(
          playing ? Icons.stop_circle_rounded : Icons.play_circle_rounded,
          size: 30,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
      title: Text(voice.label),
      subtitle: Text(
        selected
            ? context.l10n.ttsVoiceInUse
            : pack.id == 'supertonic/3' && voice.speakerId == 1
            ? '${voice.languageLabel} · ${context.l10n.ttsRecommended}'
            : voice.languageLabel,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (selected)
            Icon(
              Icons.check_circle_rounded,
              color: Theme.of(context).colorScheme.primary,
            )
          else
            TextButton(
              onPressed: () {
                setState(() => _selected = voice.id);
                widget.onSelected(voice.id);
              },
              child: Text(context.l10n.ttsVoiceUse),
            ),
          if (onRemove != null)
            IconButton(
              tooltip: context.l10n.ttsVoiceRemove,
              onPressed: onRemove,
              icon: const Icon(Icons.delete_outline_rounded),
            ),
        ],
      ),
    );
  }
}
