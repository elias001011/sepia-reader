import 'package:flutter/material.dart';

/// A numeric setting from storage/sync, clamped to the range its
/// slider offers. A corrupt or hand-edited payload (font size 0 or
/// 10000, line height negative, NaN) must not make the reader
/// unusable or crash a slider whose value sits outside its range.
double _clampedSetting(Object? value, double fallback, double min, double max) {
  final number = value is num ? value.toDouble() : fallback;
  if (!number.isFinite) return fallback;
  return number.clamp(min, max);
}

class AppSettings {
  const AppSettings({
    this.localeCode = 'system',
    this.themeMode = ThemeMode.system,
    this.seedColor = const Color(0xFF9A6B45),
    this.appBackground = const Color(0xFFF5EFE6),
    this.darkAppBackground = const Color(0xFF171310),
    this.amoledTheme = false,
    this.readerBackground = const Color(0xFF6B4933),
    this.readerText = const Color(0xFFFFF8ED),
    this.readerFollowsTheme = false,
    this.autoHideReaderControls = false,
    this.customReaderBackground = const Color(0xFF1E1E1E),
    this.customReaderText = const Color(0xFFDAD7D0),
    this.readerFont = 'Merriweather',
    this.readerFontSize = 20,
    this.readerLineHeight = 1.75,
    this.readerWidth = 760,
    this.syncEnabled = false,
    this.syncServerUrl = '',
    this.syncToken = '',
    this.ttsEnabled = true,
    this.ttsEngine = 'system',
    this.ttsVoiceId = '',
    this.ttsNeuralVoiceId = '',
    this.ttsRate = 1,
    this.ttsPitch = 1,
    this.uiScale = 1,
    this.checkForUpdates = true,
    this.sectionedEditing = true,
    this.libraryLayout = 'standard',
    this.librarySort = 'recent',
    this.librarySortAscending = false,
    this.showLibraryIntro = false,
    this.keepScreenOn = false,
    this.settingsUpdatedAt,
  });
  final String libraryLayout;

  /// Library ordering field (a `LibrarySort` name) and its direction.
  /// 'recent' descending is the order the library always had, so the
  /// default changes nothing for existing libraries.
  final String librarySort;
  final bool librarySortAscending;
  final bool showLibraryIntro;
  final bool keepScreenOn;
  final String localeCode;
  final ThemeMode themeMode;
  final Color seedColor;
  final Color appBackground;
  final Color darkAppBackground;
  final bool amoledTheme;
  final Color readerBackground;
  final Color readerText;
  final bool readerFollowsTheme;
  final bool autoHideReaderControls;
  final Color customReaderBackground;
  final Color customReaderText;
  final String readerFont;
  final double readerFontSize;
  final double readerLineHeight;
  final double readerWidth;

  /// Whether the library is mirrored to a server. Off by default: a
  /// local-first app should not assume a server exists until one is named.
  /// Persisted locally as well as here (see `StorageService.loadSyncConfig`);
  /// the local copy always wins, so a synced settings payload can never turn
  /// a device's own sync off or repoint it at another host.
  final bool syncEnabled;

  /// Base URL of the sync server. Empty means "the origin this app was
  /// loaded from", which is the normal self-hosted setup.
  final String syncServerUrl;
  final String syncToken;

  /// Whether reading mode offers to read the document out loud.
  ///
  /// On by default. It shipped off, behind a settings screen whose only
  /// entry point was a button labelled "Aparência", and the result was
  /// exactly what you would expect: the feature was invisible. A reader
  /// control belongs in the reader; the switch is there to turn it off.
  final bool ttsEnabled;

  /// Which speech backend to use. 'system' is the platform voice; further
  /// values are reserved for the locally-run neural engine.
  final String ttsEngine;

  /// Platform-voice identifier; empty means "whatever the engine picks for
  /// the current language".
  final String ttsVoiceId;

  /// Which downloaded neural voice to use, from [neuralVoices]. Kept apart
  /// from [ttsVoiceId] so switching engines back and forth does not lose
  /// either choice.
  final String ttsNeuralVoiceId;

  /// Speaking speed as a multiplier, 1.0 being the voice's natural pace.
  final double ttsRate;

  /// Voice pitch as a multiplier, 1.0 being unmodified.
  final double ttsPitch;

  /// Overall interface size, 1.0 being the platform default.
  ///
  /// The same layout reads as cramped on a phone and undersized on a
  /// desktop monitor, and no single default suits both. This scales the text
  /// and, through visual density, the controls sized around it.
  final double uiScale;

  /// Whether to ask GitHub for a newer release on launch.
  final bool checkForUpdates;

  /// Whether large documents are split into chapters for editing.
  ///
  /// On by default: a keystroke in a 90 000 character field costs ~42 ms
  /// versus ~10 ms in an 8 000 character slice, so sectioned editing keeps
  /// typing fast. Turning this off loads the whole document into the field,
  /// which is slower but lets you search and edit across chapter boundaries.
  final bool sectionedEditing;

  /// When the settings were last changed on this device, used as the merge
  /// clock so a stale copy from the server can no longer overwrite a newer
  /// local one (which is how appearance changes were reverting on upgrade).
  /// Null means "never changed since this key existed" — it loses every
  /// comparison against a real timestamp, and ties keep the local copy.
  final DateTime? settingsUpdatedAt;

  AppSettings copyWith({
    String? localeCode,
    ThemeMode? themeMode,
    Color? seedColor,
    Color? appBackground,
    Color? darkAppBackground,
    bool? amoledTheme,
    Color? readerBackground,
    Color? readerText,
    bool? readerFollowsTheme,
    bool? autoHideReaderControls,
    Color? customReaderBackground,
    Color? customReaderText,
    String? readerFont,
    double? readerFontSize,
    double? readerLineHeight,
    double? readerWidth,
    bool? syncEnabled,
    String? syncServerUrl,
    String? syncToken,
    bool? ttsEnabled,
    String? ttsEngine,
    String? ttsVoiceId,
    String? ttsNeuralVoiceId,
    double? ttsRate,
    double? ttsPitch,
    double? uiScale,
    bool? checkForUpdates,
    bool? sectionedEditing,
    String? libraryLayout,
    String? librarySort,
    bool? librarySortAscending,
    bool? showLibraryIntro,
    bool? keepScreenOn,
    DateTime? settingsUpdatedAt,
  }) => AppSettings(
    localeCode: localeCode ?? this.localeCode,
    themeMode: themeMode ?? this.themeMode,
    seedColor: seedColor ?? this.seedColor,
    appBackground: appBackground ?? this.appBackground,
    darkAppBackground: darkAppBackground ?? this.darkAppBackground,
    amoledTheme: amoledTheme ?? this.amoledTheme,
    readerBackground: readerBackground ?? this.readerBackground,
    readerText: readerText ?? this.readerText,
    readerFollowsTheme: readerFollowsTheme ?? this.readerFollowsTheme,
    autoHideReaderControls:
        autoHideReaderControls ?? this.autoHideReaderControls,
    customReaderBackground:
        customReaderBackground ?? this.customReaderBackground,
    customReaderText: customReaderText ?? this.customReaderText,
    readerFont: readerFont ?? this.readerFont,
    readerFontSize: readerFontSize ?? this.readerFontSize,
    readerLineHeight: readerLineHeight ?? this.readerLineHeight,
    readerWidth: readerWidth ?? this.readerWidth,
    syncEnabled: syncEnabled ?? this.syncEnabled,
    syncServerUrl: syncServerUrl ?? this.syncServerUrl,
    syncToken: syncToken ?? this.syncToken,
    ttsEnabled: ttsEnabled ?? this.ttsEnabled,
    ttsEngine: ttsEngine ?? this.ttsEngine,
    ttsVoiceId: ttsVoiceId ?? this.ttsVoiceId,
    ttsNeuralVoiceId: ttsNeuralVoiceId ?? this.ttsNeuralVoiceId,
    ttsRate: ttsRate ?? this.ttsRate,
    ttsPitch: ttsPitch ?? this.ttsPitch,
    uiScale: uiScale ?? this.uiScale,
    checkForUpdates: checkForUpdates ?? this.checkForUpdates,
    sectionedEditing: sectionedEditing ?? this.sectionedEditing,
    libraryLayout: libraryLayout ?? this.libraryLayout,
    librarySort: librarySort ?? this.librarySort,
    librarySortAscending: librarySortAscending ?? this.librarySortAscending,
    showLibraryIntro: showLibraryIntro ?? this.showLibraryIntro,
    keepScreenOn: keepScreenOn ?? this.keepScreenOn,
    settingsUpdatedAt: settingsUpdatedAt ?? this.settingsUpdatedAt,
  );

  Map<String, dynamic> toJson() => {
    'libraryLayout': libraryLayout,
    'librarySort': librarySort,
    'librarySortAscending': librarySortAscending,
    'showLibraryIntro': showLibraryIntro,
    'keepScreenOn': keepScreenOn,
    'localeCode': localeCode,
    'themeMode': themeMode.name,
    'seedColor': seedColor.toARGB32(),
    'appBackground': appBackground.toARGB32(),
    'darkAppBackground': darkAppBackground.toARGB32(),
    'amoledTheme': amoledTheme,
    'readerBackground': readerBackground.toARGB32(),
    'readerText': readerText.toARGB32(),
    'readerFollowsTheme': readerFollowsTheme,
    'autoHideReaderControls': autoHideReaderControls,
    'customReaderBackground': customReaderBackground.toARGB32(),
    'customReaderText': customReaderText.toARGB32(),
    'readerFont': readerFont,
    'readerFontSize': readerFontSize,
    'readerLineHeight': readerLineHeight,
    'readerWidth': readerWidth,
    'syncEnabled': syncEnabled,
    'syncServerUrl': syncServerUrl,
    'syncToken': syncToken,
    'ttsEnabled': ttsEnabled,
    'ttsEngine': ttsEngine,
    'ttsVoiceId': ttsVoiceId,
    'ttsNeuralVoiceId': ttsNeuralVoiceId,
    'ttsRate': ttsRate,
    'ttsPitch': ttsPitch,
    'uiScale': uiScale,
    'checkForUpdates': checkForUpdates,
    'sectionedEditing': sectionedEditing,
    if (settingsUpdatedAt != null)
      'settingsUpdatedAt': settingsUpdatedAt!.toUtc().toIso8601String(),
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final modeName = json['themeMode'] as String? ?? 'system';
    return AppSettings(
      libraryLayout: json['libraryLayout'] as String? ?? 'standard',
      librarySort: json['librarySort'] is String
          ? json['librarySort'] as String
          : 'recent',
      librarySortAscending: json['librarySortAscending'] is bool
          ? json['librarySortAscending'] as bool
          : false,
      showLibraryIntro: json['showLibraryIntro'] == true,
      keepScreenOn: json['keepScreenOn'] as bool? ?? false,
      localeCode: json['localeCode'] as String? ?? 'system',
      themeMode: ThemeMode.values.firstWhere(
        (mode) => mode.name == modeName,
        orElse: () => ThemeMode.system,
      ),
      seedColor: Color(json['seedColor'] as int? ?? 0xFF9A6B45),
      appBackground: Color(json['appBackground'] as int? ?? 0xFFF5EFE6),
      darkAppBackground: Color(json['darkAppBackground'] as int? ?? 0xFF171310),
      amoledTheme: json['amoledTheme'] as bool? ?? false,
      readerBackground: Color(json['readerBackground'] as int? ?? 0xFF6B4933),
      readerText: Color(json['readerText'] as int? ?? 0xFFFFF8ED),
      readerFollowsTheme: json['readerFollowsTheme'] as bool? ?? false,
      autoHideReaderControls: json['autoHideReaderControls'] as bool? ?? false,
      customReaderBackground: Color(
        json['customReaderBackground'] as int? ?? 0xFF1E1E1E,
      ),
      customReaderText: Color(json['customReaderText'] as int? ?? 0xFFDAD7D0),
      readerFont: json['readerFont'] as String? ?? 'Merriweather',
      readerFontSize: _clampedSetting(json['readerFontSize'], 20, 14, 34),
      readerLineHeight: _clampedSetting(
        json['readerLineHeight'],
        1.75,
        1.2,
        2.2,
      ),
      readerWidth: _clampedSetting(json['readerWidth'], 760, 520, 1040),
      syncEnabled: json['syncEnabled'] as bool? ?? false,
      syncServerUrl: json['syncServerUrl'] as String? ?? '',
      syncToken: json['syncToken'] as String? ?? '',
      ttsEnabled: json['ttsEnabled'] as bool? ?? true,
      ttsEngine: json['ttsEngine'] as String? ?? 'system',
      ttsVoiceId: json['ttsVoiceId'] as String? ?? '',
      ttsNeuralVoiceId: json['ttsNeuralVoiceId'] as String? ?? '',
      ttsRate: _clampedSetting(json['ttsRate'], 1, 0.5, 2.0),
      ttsPitch: _clampedSetting(json['ttsPitch'], 1, 0.5, 2.0),
      uiScale: _clampedSetting(json['uiScale'], 1, 0.8, 1.6),
      checkForUpdates: json['checkForUpdates'] as bool? ?? true,
      sectionedEditing: json['sectionedEditing'] as bool? ?? true,
      settingsUpdatedAt: switch (json['settingsUpdatedAt']) {
        final String value => DateTime.tryParse(value),
        _ => null,
      },
    );
  }

  /// Value equality used by settings sheets to detect unsaved edits without
  /// serializing the entire object to JSON on every frame.
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AppSettings &&
          libraryLayout == other.libraryLayout &&
          librarySort == other.librarySort &&
          librarySortAscending == other.librarySortAscending &&
          showLibraryIntro == other.showLibraryIntro &&
          keepScreenOn == other.keepScreenOn &&
          localeCode == other.localeCode &&
          themeMode == other.themeMode &&
          seedColor.toARGB32() == other.seedColor.toARGB32() &&
          appBackground.toARGB32() == other.appBackground.toARGB32() &&
          darkAppBackground.toARGB32() == other.darkAppBackground.toARGB32() &&
          amoledTheme == other.amoledTheme &&
          readerBackground.toARGB32() == other.readerBackground.toARGB32() &&
          readerText.toARGB32() == other.readerText.toARGB32() &&
          readerFollowsTheme == other.readerFollowsTheme &&
          autoHideReaderControls == other.autoHideReaderControls &&
          customReaderBackground.toARGB32() ==
              other.customReaderBackground.toARGB32() &&
          customReaderText.toARGB32() == other.customReaderText.toARGB32() &&
          readerFont == other.readerFont &&
          readerFontSize == other.readerFontSize &&
          readerLineHeight == other.readerLineHeight &&
          readerWidth == other.readerWidth &&
          syncEnabled == other.syncEnabled &&
          syncServerUrl == other.syncServerUrl &&
          syncToken == other.syncToken &&
          ttsEnabled == other.ttsEnabled &&
          ttsEngine == other.ttsEngine &&
          ttsVoiceId == other.ttsVoiceId &&
          ttsNeuralVoiceId == other.ttsNeuralVoiceId &&
          ttsRate == other.ttsRate &&
          ttsPitch == other.ttsPitch &&
          uiScale == other.uiScale &&
          checkForUpdates == other.checkForUpdates &&
          sectionedEditing == other.sectionedEditing &&
          settingsUpdatedAt?.toUtc() == other.settingsUpdatedAt?.toUtc();

  @override
  int get hashCode => Object.hashAll([
    libraryLayout,
    librarySort,
    librarySortAscending,
    showLibraryIntro,
    keepScreenOn,
    localeCode,
    themeMode,
    seedColor.toARGB32(),
    appBackground.toARGB32(),
    darkAppBackground.toARGB32(),
    amoledTheme,
    readerBackground.toARGB32(),
    readerText.toARGB32(),
    readerFollowsTheme,
    autoHideReaderControls,
    customReaderBackground.toARGB32(),
    customReaderText.toARGB32(),
    readerFont,
    readerFontSize,
    readerLineHeight,
    readerWidth,
    syncEnabled,
    syncServerUrl,
    syncToken,
    ttsEnabled,
    ttsEngine,
    ttsVoiceId,
    ttsNeuralVoiceId,
    ttsRate,
    ttsPitch,
    uiScale,
    checkForUpdates,
    sectionedEditing,
    settingsUpdatedAt?.toUtc(),
  ]);
}
