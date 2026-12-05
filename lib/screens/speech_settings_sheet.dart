import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../models/reading_voice.dart';
import '../services/tts/reading_voice_engines.dart';
import '../services/tts/remote_speech_client.dart';
import '../services/tts/tts_engine.dart';
import '../state/app_controller.dart';
import '../widgets/sheet_choices.dart';
import '../widgets/sheet_scaffold.dart';
import '../widgets/speech_controls.dart';

class SpeechSettingsSheet extends StatefulWidget {
  const SpeechSettingsSheet({
    super.key,
    required this.controller,
    required this.documentId,
    required this.engines,
    required this.initial,
    required this.onPreview,
    required this.onStopPreview,
  });

  final AppController controller;
  final String documentId;
  final ReadingVoiceEngines engines;
  final ReadingVoice? initial;
  final Future<void> Function(ReadingVoice) onPreview;
  final Future<void> Function() onStopPreview;

  @override
  State<SpeechSettingsSheet> createState() => _SpeechSettingsSheetState();
}

class _SpeechSettingsSheetState extends State<SpeechSettingsSheet> {
  late bool _inherits = widget.initial == null;
  late ReadingVoice _draft = widget.initial ?? _global;
  final _voiceLists = <ReadingVoiceEngine, Future<List<TtsVoice>>>{};
  bool _saving = false;
  bool _previewing = false;
  bool _stoppingPreview = false;
  int _previewRevision = 0;

  ReadingVoice get _global =>
      ReadingVoice.fromGlobal(widget.controller.settings);

  bool get _needsNeuralVoice =>
      !_inherits &&
      _draft.engine == ReadingVoiceEngine.neural &&
      (_draft.voiceId.isEmpty || !widget.engines.supportsNeural);

  void _edit(ReadingVoice value) => setState(() {
    _inherits = false;
    _draft = value;
  });

  Future<void> _apply() async {
    setState(() => _saving = true);
    try {
      await widget.controller.saveReadingVoice(
        widget.documentId,
        _inherits ? null : _draft,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.saveFailed)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _sample() async {
    final revision = ++_previewRevision;
    if (_previewing) {
      setState(() => _stoppingPreview = true);
      try {
        await widget.onStopPreview();
      } finally {
        if (mounted) {
          setState(() {
            _stoppingPreview = false;
            _previewing = false;
          });
        }
      }
      return;
    }
    setState(() => _previewing = true);
    try {
      await widget.onPreview(_draft);
    } catch (error) {
      if (mounted && revision == _previewRevision) {
        final message = error == RemoteSpeechException.languageUnavailable
            ? context.l10n.ttsLanguageUnavailable
            : context.l10n.ttsFailed('$error');
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted && revision == _previewRevision) {
        setState(() => _previewing = false);
      }
    }
  }

  String _label(ReadingVoiceEngine backend) => switch (backend) {
    ReadingVoiceEngine.system => context.l10n.ttsEngineSystem,
    ReadingVoiceEngine.neural => context.l10n.ttsEngineNeural,
    ReadingVoiceEngine.remote => context.l10n.remoteEngine,
  };

  Future<void> _selectVoice(TtsVoice? voice, ReadingVoiceEngine backend) async {
    final remote = backend == ReadingVoiceEngine.remote && voice != null
        ? await widget.engines.remoteStore.load()
        : null;
    if (!mounted || _draft.engine != backend || _saving) return;
    _edit(
      _draft.copyWith(
        voiceId: voice?.id ?? '',
        language: voice?.locale ?? '',
        provider: remote?.provider ?? '',
      ),
    );
  }

  Widget _voicePicker(BuildContext context) {
    final l10n = context.l10n;
    final backend = _draft.engine;
    return FutureBuilder<List<TtsVoice>>(
      future: _voiceLists.putIfAbsent(
        backend,
        () => widget.engines.voicesFor(backend),
      ),
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Text(l10n.ttsLoadingVoices);
        }
        if (snapshot.hasError || snapshot.data?.isEmpty != false) {
          return Text(l10n.ttsNoVoices);
        }
        final voices = {for (final voice in snapshot.data!) voice.id: voice};
        return SheetChoiceField<String>(
          label: l10n.ttsVoice,
          value: _draft.voiceId,
          choices: [
            if (backend != ReadingVoiceEngine.neural)
              SheetChoice(value: '', label: l10n.ttsVoiceAuto),
            for (final voice in voices.values)
              SheetChoice(
                value: voice.id,
                label: '${voice.locale} · ${voice.name}',
              ),
          ],
          onChanged: (id) => _selectVoice(voices[id], backend),
          enabled: !_saving && !_previewing,
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final backends = [
      ReadingVoiceEngine.system,
      if (widget.engines.supportsNeural) ReadingVoiceEngine.neural,
      ReadingVoiceEngine.remote,
    ];
    return SheetScaffold(
      title: l10n.ttsSpeechTitle,
      description: l10n.readingVoiceHint,
      footer: FilledButton(
        onPressed: _saving || _needsNeuralVoice ? null : _apply,
        child: Text(l10n.apply),
      ),
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l10n.readingVoiceInherit),
          value: _inherits,
          onChanged: _saving || _previewing
              ? null
              : (value) => setState(() {
                  _inherits = value;
                  if (value) _draft = _global;
                }),
        ),
        SheetChoiceField<ReadingVoiceEngine>(
          label: l10n.readingVoiceBackend,
          value: backends.contains(_draft.engine)
              ? _draft.engine
              : ReadingVoiceEngine.system,
          choices: [
            for (final backend in backends)
              SheetChoice(value: backend, label: _label(backend)),
          ],
          enabled: !_saving && !_previewing,
          onChanged: (backend) {
            final global = _global;
            _edit(
              _draft.copyWith(
                engine: backend,
                voiceId: backend == global.engine ? global.voiceId : '',
                language: '',
                provider: '',
              ),
            );
          },
        ),
        const SizedBox(height: 8),
        _voicePicker(context),
        SpeechControls(
          rate: _draft.rate,
          pitch: _draft.pitch,
          supportsPitch:
              widget.engines.backendFor(_draft) == ReadingVoiceEngine.system,
          onRateChanged: (value) => _edit(_draft.copyWith(rate: value)),
          onPitchChanged: (value) => _edit(_draft.copyWith(pitch: value)),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: _saving || _stoppingPreview || _needsNeuralVoice
                ? null
                : _sample,
            icon: Icon(
              _previewing ? Icons.stop_rounded : Icons.play_arrow_rounded,
            ),
            label: Text(_previewing ? l10n.ttsStop : l10n.ttsPreview),
          ),
        ),
      ],
    );
  }
}
