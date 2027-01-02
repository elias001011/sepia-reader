import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/l10n.dart';
import '../services/tts/remote_speech_client.dart';
import '../services/tts/remote_speech_config.dart';
import '../services/tts/remote_tts_engine.dart';
import '../services/tts/tts_engine.dart';
import '../widgets/sheet_choices.dart';
import '../widgets/sheet_scaffold.dart';
import 'server_voice_models_sheet.dart';

class RemoteSpeechSheet extends StatefulWidget {
  const RemoteSpeechSheet({
    super.key,
    required this.store,
    required this.syncUrl,
    required this.syncToken,
  });
  final RemoteSpeechStore store;
  final String syncUrl, syncToken;
  @override
  State<RemoteSpeechSheet> createState() => _RemoteSpeechSheetState();
}

class _RemoteSpeechSheetState extends State<RemoteSpeechSheet> {
  final _key = TextEditingController(),
      _region = TextEditingController(),
      _voice = TextEditingController();
  final _model = TextEditingController(),
      _language = TextEditingController(),
      _url = TextEditingController();
  static const _manualVoiceChoice = 'sepia-manual-voice-id';
  String _provider = 'azure';
  bool _manualVoice = false;
  bool _showAdvanced = false;
  bool _ready = false,
      _busy = false,
      _consent = false,
      _prefetch = false,
      _showKey = false;
  List<TtsVoice> _voices = [];
  String? _error;
  RemoteTtsEngine? _preview;
  RemoteSpeechClient? _client;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final config = await widget.store.load();
      if (!mounted) return;
      _provider = config.provider;
      _key.text = config.apiKey;
      _region.text = config.region;
      _voice.text = config.voice;
      _model.text = config.model;
      _language.text = config.language;
      _url.text = config.serverUrl;
      if (_url.text.trim().isEmpty && widget.syncUrl.trim().isNotEmpty) {
        _url.text = widget.syncUrl.trim();
      }
      if (_provider == 'sepia' &&
          _key.text.trim().isEmpty &&
          widget.syncToken.isNotEmpty) {
        _key.text = widget.syncToken;
      }
      setState(() {
        _ready = true;
        _consent = config.consent;
        _prefetch = config.prefetch;
      });
      if (_consent && (_provider == 'sepia' || _key.text.isNotEmpty)) {
        unawaited(_listVoices());
      }
    } catch (_) {
      if (mounted) setState(() => _error = context.l10n.remoteStorageError);
    }
  }

  RemoteSpeechConfig get _config => RemoteSpeechConfig(
    provider: _provider,
    apiKey: _key.text.trim(),
    region: _region.text.trim(),
    voice: _voice.text.trim(),
    model: _model.text.trim(),
    language: _language.text.trim(),
    serverUrl: _url.text.trim(),
    consent: _consent,
    prefetch: _prefetch,
  );

  String _message(Object error) {
    if (error is! RemoteSpeechException) {
      return context.l10n.remoteConnectionError;
    }
    return switch (error.code) {
      'authentication' ||
      'missing-api-key' => context.l10n.remoteAuthenticationError,
      'quota-or-busy' => context.l10n.remoteQuotaError,
      'configure-remote-speech' => context.l10n.remoteConsent,
      'server-tts-disabled' ||
      'unavailable' => context.l10n.remoteServerUnavailable,
      'missing-voice' => context.l10n.remoteVoiceRequired,
      'server-language-unavailable' => context.l10n.ttsLanguageUnavailable,
      _ => context.l10n.remoteConnectionError,
    };
  }

  bool get _canListVoices =>
      _consent && (_provider == 'sepia' || _key.text.trim().isNotEmpty);

  Future<void> _listVoices() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final client = _client = RemoteSpeechClient(
      _config,
      syncUrl: widget.syncUrl,
      syncToken: widget.syncToken,
    );
    try {
      final voices = await client.voices();
      if (!mounted) return;
      setState(() {
        _voices = voices;
        if (!_manualVoice &&
            voices.isNotEmpty &&
            (_voice.text.isEmpty ||
                (_provider == 'sepia' &&
                    !voices.any((v) => v.id == _voice.text)))) {
          _chooseVoice(voices.first);
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  void _chooseVoice(TtsVoice voice) {
    _voice.text = voice.id;
    if (voice.locale.isNotEmpty) _language.text = voice.locale;
    _manualVoice = false;
  }

  Future<void> _manageServer() async {
    final client = RemoteSpeechClient(
      _config,
      syncUrl: widget.syncUrl,
      syncToken: widget.syncToken,
    );
    try {
      await showAppSheet<void>(
        context: context,
        builder: (_) => ServerVoiceModelsSheet(client: client),
      );
    } finally {
      client.close();
    }
    if (mounted && _canListVoices) await _listVoices();
  }

  Widget _chooseVoiceField(BuildContext context) {
    final l10n = context.l10n;
    final voices = {for (final voice in _voices) voice.id: voice};
    final current = _voice.text;
    return SheetChoiceField<String>(
      label: l10n.ttsVoice,
      value: _manualVoice ? _manualVoiceChoice : current,
      enabled: !_busy,
      description: _voices.isEmpty ? l10n.remoteVoiceListHint : null,
      choices: [
        if (current.isNotEmpty && !voices.containsKey(current) && !_manualVoice)
          SheetChoice(value: current, label: current),
        for (final voice in voices.values)
          SheetChoice(
            value: voice.id,
            label: voice.locale.isEmpty
                ? voice.name
                : '${voice.name} · ${voice.locale}',
          ),
        SheetChoice(
          value: _manualVoiceChoice,
          label: l10n.remoteManualVoice,
          icon: Icons.edit_outlined,
        ),
      ],
      onChanged: (id) => setState(() {
        if (id == _manualVoiceChoice) {
          _manualVoice = true;
        } else if (voices[id] case final voice?) {
          _chooseVoice(voice);
        }
      }),
    );
  }

  Future<void> _enableServer() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final client = _client = RemoteSpeechClient(
      _config,
      syncUrl: widget.syncUrl,
      syncToken: widget.syncToken,
    );
    try {
      await client.enableServer();
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _listen() async {
    final sample = context.l10n.ttsPreviewText;
    final engine = _preview = RemoteTtsEngine(
      loadConfig: () async => _config,
      syncUrl: widget.syncUrl,
      syncToken: widget.syncToken,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await engine.prepare();
      await engine.speak(sample);
    } catch (error) {
      if (mounted) setState(() => _error = _message(error));
    } finally {
      await engine.release();
      if (identical(_preview, engine)) _preview = null;
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    final client = RemoteSpeechClient(
      _config,
      syncUrl: widget.syncUrl,
      syncToken: widget.syncToken,
    );
    try {
      client.validate();
      setState(() {
        _busy = true;
        _error = null;
      });
      await widget.store.save(_config);
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is RemoteSpeechException
              ? _message(error)
              : context.l10n.remoteStorageError,
        );
      }
    } finally {
      client.close();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget() async {
    try {
      await widget.store.clear();
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) setState(() => _error = context.l10n.remoteStorageError);
    }
  }

  @override
  void dispose() {
    _client?.close();
    unawaited(_preview?.release());
    for (final controller in [_key, _region, _voice, _model, _language, _url]) {
      controller.dispose();
    }
    super.dispose();
  }

  Widget _field(
    TextEditingController controller,
    String label, {
    String? hint,
    bool secret = false,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: controller,
      enabled: !_busy,
      autocorrect: false,
      enableSuggestions: false,
      obscureText: secret && !_showKey,
      decoration: InputDecoration(
        labelText: label,
        helperText: hint,
        helperMaxLines: 4,
        suffixIcon: secret
            ? IconButton(
                tooltip: _showKey
                    ? context.l10n.remoteHideKey
                    : context.l10n.remoteShowKey,
                onPressed: () => setState(() => _showKey = !_showKey),
                icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility),
              )
            : null,
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SheetScaffold(
      title: l10n.remoteTitle,
      description: l10n.remotePrivacy,
      footer: SheetPrimaryFooter(
        label: l10n.apply,
        onPressed: _ready && !_busy ? _save : null,
      ),
      children: [
        if (!_ready && _error == null)
          const Center(child: CircularProgressIndicator()),
        if (_ready) ...[
          SheetSectionTitle(l10n.remoteWhere),
          const SizedBox(height: 8),
          SheetChoiceField<String>(
            label: l10n.remoteProvider,
            value: _provider,
            enabled: !_busy,
            choices: [
              SheetChoice(value: 'sepia', label: l10n.remoteSepiaServer),
              const SheetChoice(value: 'azure', label: 'Azure Speech'),
              const SheetChoice(value: 'elevenlabs', label: 'ElevenLabs'),
            ],
            onChanged: (value) => setState(() {
              _provider = value;
              _consent = false;
              _voices = [];
              _manualVoice = false;
              _showAdvanced = false;
              if (value == 'sepia') {
                if (_url.text.trim().isEmpty) _url.text = widget.syncUrl.trim();
                if (_key.text.trim().isEmpty) _key.text = widget.syncToken;
                if (_voice.text.isEmpty) _voice.text = 'M2';
              } else {
                _key.clear();
                _voice.text = value == 'azure' ? 'pt-BR-AntonioNeural' : '';
              }
            }),
          ),
          const SizedBox(height: 8),
          Text(
            _provider == 'sepia'
                ? l10n.remoteSepiaPlain
                : l10n.remoteCloudPlain,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          if (_provider == 'sepia') ...[
            _field(_url, l10n.remoteServerUrl, hint: l10n.remoteServerUrlHint),
            _field(
              _key,
              l10n.remoteServerToken,
              hint: l10n.remoteServerTokenHint,
              secret: true,
            ),
          ] else ...[
            if (_provider == 'azure') _field(_region, l10n.remoteRegion),
            _field(_key, l10n.remoteApiKey, secret: true),
          ],
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _consent,
            onChanged: _busy
                ? null
                : (value) => setState(() => _consent = value ?? false),
            title: Text(l10n.remoteConsent),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.tonalIcon(
                onPressed: !_busy && _consent ? _listVoices : null,
                icon: const Icon(Icons.link_rounded),
                label: Text(
                  _voices.isEmpty
                      ? l10n.remoteLoadVoices
                      : l10n.remoteRefreshVoices,
                ),
              ),
              OutlinedButton.icon(
                onPressed: !_busy && _consent ? _listen : null,
                icon: const Icon(Icons.volume_up_rounded),
                label: Text(l10n.ttsPreview),
              ),
            ],
          ),
          if (_voices.isNotEmpty || _voice.text.isNotEmpty) ...[
            const SizedBox(height: 12),
            _chooseVoiceField(context),
          ],
          if (_provider == 'sepia') ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _busy ? null : _manageServer,
              icon: const Icon(Icons.download_rounded),
              label: Text(l10n.remoteInstallPortuguese),
            ),
            Text(
              l10n.remoteInstallPortugueseHint,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() => _showAdvanced = !_showAdvanced),
              child: Text(l10n.remoteAdvanced),
            ),
          ),
          if (_showAdvanced) ...[
            if (_manualVoice) _field(_voice, l10n.remoteVoiceId),
            if (_provider == 'elevenlabs') _field(_model, l10n.remoteModel),
            _field(
              _language,
              l10n.language,
              hint: _provider == 'elevenlabs'
                  ? l10n.remoteElevenLanguageHint
                  : null,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _prefetch,
              onChanged: _busy
                  ? null
                  : (value) => setState(() => _prefetch = value),
              title: Text(l10n.remotePrefetch),
              subtitle: Text(l10n.remotePrefetchHint),
            ),
            if (_provider == 'sepia')
              TextButton(
                onPressed: !_busy && _consent ? _enableServer : null,
                child: Text(l10n.remoteEnableServer),
              ),
            TextButton(
              onPressed: () async {
                try {
                  await launchUrl(
                    Uri.parse(switch (_provider) {
                      'azure' =>
                        'https://azure.microsoft.com/pricing/details/speech/',
                      'elevenlabs' => 'https://elevenlabs.io/pricing/api',
                      _ => 'https://github.com/elias001011/sepia-reader/blob/main/docs/TTS-REMOTO.md',
                    }),
                    mode: LaunchMode.externalApplication,
                  );
                } catch (_) {}
              },
              child: Text(
                _provider == 'sepia'
                    ? l10n.remoteSetupGuide
                    : l10n.remotePricing,
              ),
            ),
          ],
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: 8),
          Text(
            kIsWeb ? l10n.remoteSessionOnly : l10n.remoteSecureStorage,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          TextButton(
            onPressed: !_busy ? _forget : null,
            child: Text(l10n.remoteForget),
          ),
        ],
        if (!_ready && _error != null)
          TextButton(onPressed: _forget, child: Text(l10n.remoteForget)),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
      ],
    );
  }
}
