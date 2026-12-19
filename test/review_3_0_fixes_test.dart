import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/services/ai/gemini_summary_client.dart';
import 'package:sepia_reader/state/app_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/offline_updates.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('salvar draft de settings não reverte sync que chegou com a folha '
      'aberta', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    // Sheet opens: base/draft snapshot.
    final base = controller.settings;
    // A background sync lands newer settings while the sheet is open.
    await controller.updateSettings(base.copyWith(checkForUpdates: false));
    // The user only changed the reader font size in the sheet.
    final draft = base.copyWith(readerFontSize: base.readerFontSize + 2);
    await controller.updateSettingsDraft(draft, base: base);

    expect(controller.settings.readerFontSize, base.readerFontSize + 2);
    expect(
      controller.settings.checkForUpdates,
      isFalse,
      reason: 'o campo vindo do sync não pode voltar ao valor do snapshot',
    );
  });

  test('apagar do servidor desliga o sync mesmo se ele ligou com a '
      'folha aberta', () async {
    SharedPreferences.setMockInitialValues({});
    final controller = AppController(updateChecker: offlineUpdateChecker());
    await controller.initialize();

    // Sheet opens with sync off; meanwhile sync gets turned on.
    final base = controller.settings;
    expect(base.syncEnabled, isFalse);
    await controller.updateSettings(base.copyWith(syncEnabled: true));

    // The draft carries syncEnabled=false, but that equals the base,
    // so the draft merge alone would keep sync on while erasing the
    // server — and the next reconcile would re-upload everything.
    await controller.turnOffSyncAndClearServer(base, base: base);
    expect(controller.settings.syncEnabled, isFalse);
  });

  test('título gigante é cortado no prompt de resumo', () {
    final prompt = summaryPrompt(
      title: 'x' * 5000,
      localeTag: 'pt-BR',
      body: 'corpo',
    );
    expect(prompt, contains('x' * 200));
    expect(prompt, isNot(contains('x' * 201)));
  });
}
