import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/bundled_reader_fonts.dart';
import '../services/custom_fonts.dart';

import '../l10n/l10n.dart';
import '../models/app_settings.dart';
import '../state/app_controller.dart';
import '../widgets/color_field.dart';
import '../widgets/markdown_view.dart' show readerFontChoices;
import '../widgets/sheet_choices.dart';
import '../widgets/sheet_scaffold.dart';
import '../widgets/settings_slider.dart';

typedef _ReaderPreset = ({String label, Color bg, Color text});

class ReaderSettingsSheet extends StatefulWidget {
  const ReaderSettingsSheet({super.key, required this.controller});
  final AppController controller;

  @override
  State<ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<ReaderSettingsSheet> {
  late AppSettings _draft;
  late AppSettings _base;
  late bool _darkPresets;

  @override
  void initState() {
    super.initState();
    _base = widget.controller.settings;
    _draft = _base;
    _darkPresets = _draft.readerBackground.computeLuminance() < .5;
  }

  /// Whether anything here differs from what is stored.
  bool get _isDirty =>
      jsonEncode(_draft.toJson()) != jsonEncode(_base.toJson());

  /// Kept after a success so a second tap cannot pop twice; see the settings
  /// sheet for why only a failure re-enables the button.
  bool _applying = false;

  Future<void> _apply() async {
    if (_applying) return;
    setState(() => _applying = true);
    try {
      await widget.controller.updateSettingsDraft(_draft, base: _base);
    } catch (_) {
      if (mounted) setState(() => _applying = false);
      rethrow;
    }
    if (mounted) Navigator.pop(context);
  }

  /// Closing with unsaved changes asks rather than silently discarding them.
  Future<void> _requestClose() async {
    if (!_isDirty) {
      Navigator.pop(context);
      return;
    }
    final choice = await showAppSheet<String>(
      context: context,
      enableDrag: false,
      builder: (sheetContext) => SheetPrompt(
        title: sheetContext.l10n.unsavedTitle,
        content: Text(sheetContext.l10n.unsavedBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(sheetContext, 'cancel'),
            child: Text(sheetContext.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(sheetContext, 'discard'),
            child: Text(sheetContext.l10n.unsavedDiscard),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(sheetContext, 'save'),
            child: Text(sheetContext.l10n.unsavedSaveAndLeave),
          ),
        ],
      ),
    );
    if (!mounted || choice == null || choice == 'cancel') return;
    if (choice == 'save') {
      await _apply();
      return;
    }
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isDirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_requestClose());
      },
      child: SheetScaffold(
        title: context.l10n.readerSettings,
        description: context.l10n.readerSettingsDescription,
        onClose: _requestClose,
        footer: SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _applying ? null : _apply,
            icon: const Icon(Icons.check_rounded),
            label: Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(context.l10n.applyReading),
            ),
          ),
        ),
        children: [
          const SizedBox(height: 10),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.l10n.followAppTheme),
            subtitle: Text(context.l10n.followAppThemeDescription),
            value: _draft.readerFollowsTheme,
            onChanged: (value) => setState(
              () => _draft = _draft.copyWith(readerFollowsTheme: value),
            ),
          ),
          const SizedBox(height: 22),
          SegmentedButton<bool>(
            segments: [
              ButtonSegment(
                value: false,
                icon: const Icon(Icons.light_mode_outlined),
                label: Text(context.l10n.presetsLight),
              ),
              ButtonSegment(
                value: true,
                icon: const Icon(Icons.dark_mode_outlined),
                label: Text(context.l10n.presetsDark),
              ),
            ],
            selected: {_darkPresets},
            onSelectionChanged: (value) =>
                setState(() => _darkPresets = value.single),
          ),
          const SizedBox(height: 12),
          _themeList(context),
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            dense: true,
            minTileHeight: 44,
            title: Text(context.l10n.editMyColors),
            children: [
              ColorField(
                label: context.l10n.readerBackground,
                value: _draft.readerBackground,
                onChanged: (value) => setState(
                  () => _draft = _draft.copyWith(
                    readerBackground: value,
                    readerFollowsTheme: false,
                  ),
                ),
              ),
              ColorField(
                label: context.l10n.textColor,
                value: _draft.readerText,
                onChanged: (value) => setState(
                  () => _draft = _draft.copyWith(
                    readerText: value,
                    readerFollowsTheme: false,
                  ),
                ),
              ),
              TextButton.icon(
                icon: const Icon(Icons.save_outlined),
                label: Text(context.l10n.saveCustomTheme),
                onPressed: () => setState(
                  () => _draft = _draft.copyWith(
                    customReaderBackground: _draft.readerBackground,
                    customReaderText: _draft.readerText,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          SheetChoiceField<String>(
            label: context.l10n.font,
            value:
                [
                  ...readerFontChoices,
                  ...CustomFonts.families,
                ].contains(_draft.readerFont)
                ? _draft.readerFont
                : 'Sistema',
            choices: [
              for (final font in [
                ...readerFontChoices,
                ...CustomFonts.families,
              ])
                SheetChoice(
                  value: font,
                  label: font == 'Sistema' ? context.l10n.systemFont : font,
                  // Each name is drawn in its own face, so the list is a set
                  // of specimens rather than just labels.
                  textStyle:
                      font != 'Sistema' &&
                          (BundledReaderFonts.isAvailable(font) ||
                              CustomFonts.families.contains(font))
                      ? TextStyle(fontFamily: font)
                      : null,
                ),
            ],
            onChanged: _selectFont,
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: _importFont,
                icon: const Icon(Icons.file_upload_outlined),
                label: Text(context.l10n.importFont),
              ),
              if (CustomFonts.families.contains(_draft.readerFont))
                TextButton.icon(
                  onPressed: _removeFont,
                  icon: const Icon(Icons.delete_outline),
                  label: Text(context.l10n.removeImportedFont),
                ),
            ],
          ),
          Text(
            context.l10n.importFontHint,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 18),
          SettingsSlider(
            label: context.l10n.size,
            value: _draft.readerFontSize,
            min: 14,
            max: 34,
            divisions: 20,
            suffix: '${_draft.readerFontSize.round()} px',
            onChanged: (value) =>
                setState(() => _draft = _draft.copyWith(readerFontSize: value)),
          ),
          SettingsSlider(
            label: context.l10n.lineHeight,
            value: _draft.readerLineHeight,
            min: 1.2,
            max: 2.2,
            divisions: 10,
            suffix: _draft.readerLineHeight.toStringAsFixed(1),
            onChanged: (value) => setState(
              () => _draft = _draft.copyWith(readerLineHeight: value),
            ),
          ),
          SettingsSlider(
            label: context.l10n.pageWidth,
            value: _draft.readerWidth,
            min: 520,
            max: 1040,
            divisions: 13,
            suffix: '${_draft.readerWidth.round()} px',
            onChanged: (value) =>
                setState(() => _draft = _draft.copyWith(readerWidth: value)),
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  List<_ReaderPreset> _lightPresets(BuildContext context) => [
    (
      label: context.l10n.rosePreset,
      bg: const Color(0xFFF5E9E7),
      text: const Color(0xFF3C2C2B),
    ),
    (
      label: context.l10n.olivePreset,
      bg: const Color(0xFFEAEBD9),
      text: const Color(0xFF303421),
    ),
    (
      label: context.l10n.paperPreset,
      bg: const Color(0xFFFFFBF2),
      text: const Color(0xFF322720),
    ),
    (
      label: context.l10n.parchmentPreset,
      bg: const Color(0xFFF1E7D0),
      text: const Color(0xFF473A25),
    ),
    (
      label: context.l10n.creamPreset,
      bg: const Color(0xFFFBF3E4),
      text: const Color(0xFF33291D),
    ),
    (
      label: context.l10n.greyPreset,
      bg: const Color(0xFFEAEAEC),
      text: const Color(0xFF23262B),
    ),
    (
      label: context.l10n.mintPreset,
      bg: const Color(0xFFE6F0E8),
      text: const Color(0xFF1F2E24),
    ),
    (
      label: context.l10n.skyPreset,
      bg: const Color(0xFFE9EEF5),
      text: const Color(0xFF1E2A38),
    ),
  ];

  List<_ReaderPreset> _darkThemeChoices(BuildContext context) => [
    (
      label: context.l10n.charcoalPreset,
      bg: const Color(0xFF1E1E1E),
      text: const Color(0xFFDAD7D0),
    ),
    (
      label: context.l10n.sepiaPreset,
      bg: const Color(0xFF6B4933),
      text: const Color(0xFFFFF8ED),
    ),
    (
      label: context.l10n.artifactPreset,
      bg: const Color(0xFF2B211D),
      text: const Color(0xFFE7DDD2),
    ),
    (
      label: context.l10n.nightPreset,
      bg: const Color(0xFF111318),
      text: const Color(0xFFE8E2DA),
    ),
    (
      label: context.l10n.inkPreset,
      bg: const Color(0xFF1B1B1F),
      text: const Color(0xFFD7D4CE),
    ),
    (
      label: context.l10n.solarizedPreset,
      bg: const Color(0xFF002B36),
      text: const Color(0xFF93A1A1),
    ),
    (
      label: context.l10n.nordPreset,
      bg: const Color(0xFF2E3440),
      text: const Color(0xFFD8DEE9),
    ),
    (
      label: context.l10n.amoled,
      bg: Colors.black,
      text: const Color(0xFFF5F5F5),
    ),
  ];

  Future<void> _selectFont(String? font) async {
    if (font == null) return;
    try {
      await CustomFonts.ensureLoaded(font);
      await BundledReaderFonts.ensureLoaded(font);
      if (!mounted) return;
      setState(() => _draft = _draft.copyWith(readerFont: font));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.fontImportError)));
    }
  }

  Future<void> _removeFont() async {
    await CustomFonts.remove(_draft.readerFont);
    if (!mounted) return;
    setState(() => _draft = _draft.copyWith(readerFont: 'Sistema'));
  }

  Future<void> _importFont() async {
    try {
      final family = await CustomFonts.import();
      if (mounted && family != null) {
        setState(() => _draft = _draft.copyWith(readerFont: family));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.fontImportError)));
      }
    }
  }

  Widget _themeList(BuildContext context) {
    final presets = _darkPresets
        ? _darkThemeChoices(context)
        : _lightPresets(context);
    final selected = presets.indexWhere(
      (p) => p.bg == _draft.readerBackground && p.text == _draft.readerText,
    );
    return SheetChoiceField<int>(
      key: ValueKey('reader-theme-$_darkPresets-$selected'),
      label: context.l10n.presets,
      value: selected,
      choices: [
        SheetChoice(value: -1, label: context.l10n.customTheme),
        for (var i = 0; i < presets.length; i++)
          SheetChoice(
            value: i,
            label: presets[i].label,
            color: presets[i].bg,
            swatchTextColor: presets[i].text,
          ),
      ],
      onChanged: (index) {
        if (index < 0) {
          setState(
            () => _draft = _draft.copyWith(
              readerBackground: _draft.customReaderBackground,
              readerText: _draft.customReaderText,
              readerFollowsTheme: false,
            ),
          );
          return;
        }
        final preset = presets[index];
        setState(
          () => _draft = _draft.copyWith(
            readerBackground: preset.bg,
            readerText: preset.text,
            readerFollowsTheme: false,
          ),
        );
      },
    );
  }
}
