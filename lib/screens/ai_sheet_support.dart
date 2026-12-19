import 'package:flutter/widgets.dart';

import '../l10n/l10n.dart';
import '../services/ai/ai_config.dart';
import '../services/ai/gemini_summary_client.dart';
import '../services/ai/local_model_catalog.dart';
import '../services/ai/local_summary_engine.dart';
import '../state/app_controller.dart';
import '../widgets/sheet_scaffold.dart';
import 'ai_settings_sheet.dart';

/// The AI-configuration block the summary and chat sheets share:
/// loading the saved config, knowing whether generation can run,
/// opening the settings sheet, and wording a generation failure.
/// It lived as two copies that had to be kept in step by hand.
///
/// The sheet supplies its controller and its (test-injectable) local
/// engine; everything else is the same in both windows.
mixin AiSheetSupport<T extends StatefulWidget> on State<T> {
  AppController get aiController;
  LocalSummaryEngine? get aiLocalEngine;

  AiSummaryConfig? aiConfig;
  bool localModelInstalled = false;

  LocalSummaryEngine get localEngine =>
      aiLocalEngine ?? createLocalSummaryEngine();

  bool get aiReady {
    final config = aiConfig;
    if (config == null) return false;
    return config.geminiReady ||
        (config.mode == AiSummaryMode.local && localModelInstalled);
  }

  /// Called inside the same [setState] that falls back to a default
  /// config when the saved one cannot be read, for sheets that also
  /// surface the failure.
  void onAiConfigLoadError() {}

  Future<void> loadAiConfig() async {
    AiSummaryConfig config;
    try {
      config = await aiController.aiSummaryConfig.load();
    } catch (_) {
      if (mounted) {
        setState(() {
          aiConfig = const AiSummaryConfig();
          onAiConfigLoadError();
        });
      }
      return;
    }
    var installed = false;
    if (config.mode == AiSummaryMode.local) {
      installed = await localEngine.isInstalled(
        localSummaryModelById(config.localModelId),
      );
    }
    if (mounted) {
      setState(() {
        aiConfig = config;
        localModelInstalled = installed;
      });
    }
  }

  Future<void> configureAi() async {
    await showAppSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => AiSettingsSheet(
        store: aiController.aiSummaryConfig,
        downloads: aiController.localModelDownloads,
      ),
    );
    await loadAiConfig();
  }

  /// Wording for a generation failure. The two sheets differ only in
  /// how they phrase an empty document and an empty result, so those
  /// come in as parameters; the rest is shared.
  String aiFailureText(
    SummaryFailure failure, {
    required String emptyDocument,
    required String emptyResult,
  }) => switch (failure) {
    SummaryFailure.notConfigured => context.l10n.summaryErrorNotConfigured,
    SummaryFailure.emptyDocument => emptyDocument,
    SummaryFailure.authentication => context.l10n.summaryErrorAuthentication,
    SummaryFailure.quota => context.l10n.summaryErrorQuota,
    SummaryFailure.network => context.l10n.summaryErrorNetwork,
    SummaryFailure.provider => context.l10n.summaryErrorProvider,
    SummaryFailure.emptyResult => emptyResult,
    SummaryFailure.localStuck => context.l10n.summaryErrorLocalStuck,
    SummaryFailure.cancelled => '',
  };
}
