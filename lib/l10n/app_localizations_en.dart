// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Sépia';

  @override
  String get appAppearance => 'Settings';

  @override
  String get appAppearanceDescription =>
      'Theme, language, syncing and reading aloud. The button at the end saves everything on this screen.';

  @override
  String get theme => 'Theme';

  @override
  String get light => 'Light';

  @override
  String get system => 'System';

  @override
  String get dark => 'Dark';

  @override
  String get amoled => 'AMOLED';

  @override
  String get language => 'Language';

  @override
  String get portugueseBrazil => 'Português (Brasil)';

  @override
  String get english => 'English';

  @override
  String get primaryColor => 'Primary color';

  @override
  String get lightThemeBackground => 'Light theme background';

  @override
  String get darkThemeBackground => 'Dark theme background';

  @override
  String get readerThemeHint =>
      'Reading colors are independent unless “Follow app theme” is enabled in Reading settings.';

  @override
  String get autoHideReaderControls => 'Hide controls while reading';

  @override
  String get autoHideReaderControlsDescription =>
      'In reading mode, hide controls after a moment or while scrolling. Tap the top to show them.';

  @override
  String get saveAppearance => 'Save';

  @override
  String get readerSettings => 'Reading settings';

  @override
  String get readerSettingsDescription =>
      'These settings apply to every document.';

  @override
  String get followAppTheme => 'Follow app theme';

  @override
  String get followAppThemeDescription =>
      'Use the current app surfaces and text colors while reading.';

  @override
  String get presets => 'Theme';

  @override
  String get presetsLight => 'Light';

  @override
  String get presetsDark => 'Dark';

  @override
  String get sepiaPreset => 'Sépia';

  @override
  String get artifactPreset => 'Artifact';

  @override
  String get paperPreset => 'Paper';

  @override
  String get nightPreset => 'Night';

  @override
  String get parchmentPreset => 'Parchment';

  @override
  String get creamPreset => 'Cream';

  @override
  String get greyPreset => 'Grey';

  @override
  String get mintPreset => 'Mint';

  @override
  String get skyPreset => 'Sky';

  @override
  String get inkPreset => 'Ink';

  @override
  String get solarizedPreset => 'Solarized';

  @override
  String get nordPreset => 'Nord';

  @override
  String get font => 'Font';

  @override
  String get systemFont => 'System';

  @override
  String get size => 'Size';

  @override
  String get lineHeight => 'Line height';

  @override
  String get pageWidth => 'Page width';

  @override
  String get readerBackground => 'Reading background';

  @override
  String get textColor => 'Text color';

  @override
  String get applyReading => 'Apply to reading';

  @override
  String get hexColor => 'Hex color';

  @override
  String get invalidHexColor => 'Enter six hexadecimal digits (0–9, A–F).';

  @override
  String get cancel => 'Cancel';

  @override
  String get apply => 'Apply';

  @override
  String get newLabel => 'New';

  @override
  String get appearance => 'Settings';

  @override
  String get importLabel => 'Import';

  @override
  String get newDocument => 'New document';

  @override
  String get libraryHero => 'Your library, at your pace.';

  @override
  String get libraryHeroDescription =>
      'Read without noise. Write without leaving.';

  @override
  String get showLibraryIntro => 'Show the library introduction';

  @override
  String get showLibraryIntroHint =>
      'Displays the welcome card on the library home screen in every layout.';

  @override
  String get documentSearch => 'Find in document';

  @override
  String get documentSearchPrevious => 'Previous match';

  @override
  String get documentSearchNext => 'Next match';

  @override
  String documentSearchCount(int current, int total) {
    return '$current of $total matches';
  }

  @override
  String get librarySearch => 'Search…';

  @override
  String get clearLibrarySearch => 'Clear library search';

  @override
  String get moveSelection => 'Move selected items…';

  @override
  String get searchHint => 'Search by title or content…';

  @override
  String get importFiles => 'Import files';

  @override
  String get importFolder => 'Import folder';

  @override
  String get compatibleFilesOnly =>
      'Only compatible text and code files will be added.';

  @override
  String get newFolder => 'New folder';

  @override
  String get folderName => 'Folder name';

  @override
  String get folderNameHint => 'Books to read';

  @override
  String get renameFolder => 'Rename folder';

  @override
  String get renameDocument => 'Rename file';

  @override
  String get rename => 'Rename';

  @override
  String get actionsLabel => 'Actions';

  @override
  String get root => 'Library root';

  @override
  String expandFolder(String folder) {
    return 'Show subfolders of $folder';
  }

  @override
  String collapseFolder(String folder) {
    return 'Hide subfolders of $folder';
  }

  @override
  String get moveTo => 'Move to…';

  @override
  String get moveDocument => 'Move document';

  @override
  String get openFolder => 'Open folder';

  @override
  String get noCompatibleFiles =>
      'No compatible files were found in this folder.';

  @override
  String folderCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count folders',
      one: '1 folder',
      zero: 'no folders',
    );
    return '$_temp0';
  }

  @override
  String folderContents(int files, int folders) {
    String _temp0 = intl.Intl.pluralLogic(
      files,
      locale: localeName,
      other: '$files files',
      one: '1 file',
    );
    String _temp1 = intl.Intl.pluralLogic(
      folders,
      locale: localeName,
      other: '$folders folders',
      one: '1 folder',
    );
    return '$_temp0 · $_temp1';
  }

  @override
  String folderImported(int imported, int skipped) {
    return '$imported compatible files imported · $skipped skipped';
  }

  @override
  String filesImported(int imported, int skipped) {
    return '$imported files imported · $skipped skipped';
  }

  @override
  String get dropFilesHere => 'Drop files to import';

  @override
  String get dropFilesHint => 'Markdown, text, or code · up to 5 MB per file';

  @override
  String get libraryTitle => 'Library';

  @override
  String get results => 'Results';

  @override
  String fileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files',
      one: '1 file',
      zero: 'no files',
    );
    return '$_temp0';
  }

  @override
  String get nextReading => 'Your next read starts here';

  @override
  String get nothingFound => 'Nothing found';

  @override
  String get emptyLibraryHelp =>
      'Create a Markdown document or import a text file.';

  @override
  String get emptySearchHelp => 'Try another search term.';

  @override
  String get fileName => 'File name';

  @override
  String get fileNameHint => 'My notes';

  @override
  String get format => 'Format';

  @override
  String get markdownFormat => 'Markdown (.md)';

  @override
  String get plainTextFormat => 'Plain text (.txt)';

  @override
  String get create => 'Create';

  @override
  String importedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files imported.',
      one: '1 file imported.',
    );
    return '$_temp0';
  }

  @override
  String importFailed(String error) {
    return 'Could not import: $error';
  }

  @override
  String get exported => 'File exported.';

  @override
  String get exportSelectionFailed => 'Could not export the selected files.';

  @override
  String exportFailed(String error) {
    return 'Could not export: $error';
  }

  @override
  String get deleteFileQuestion => 'Delete file?';

  @override
  String deleteFileDescription(String filename) {
    return '“$filename” will be removed from the library.';
  }

  @override
  String get delete => 'Delete';

  @override
  String get favorite => 'Favorite';

  @override
  String get unfavorite => 'Remove favorite';

  @override
  String get exportLabel => 'Export';

  @override
  String get emptyDocument => 'Empty document — tap to begin.';

  @override
  String wordCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count words',
      one: '1 word',
    );
    return '$_temp0';
  }

  @override
  String get now => 'now';

  @override
  String minutesAgo(int count) {
    return '$count min ago';
  }

  @override
  String hoursAgo(int count) {
    return '$count h ago';
  }

  @override
  String daysAgo(int count) {
    return '$count d ago';
  }

  @override
  String get documentNotFound => 'Document not found.';

  @override
  String get untitled => 'Untitled';

  @override
  String get readingSettings => 'Reading settings';

  @override
  String get readingMode => 'Reading mode';

  @override
  String get editorLabel => 'EDITOR';

  @override
  String get readingLabel => 'READING';

  @override
  String get startWriting => 'Start writing…';

  @override
  String get edit => 'Edit';

  @override
  String get preview => 'Preview';

  @override
  String get undoSession => 'Undo · this session only';

  @override
  String get redoSession => 'Redo · this session only';

  @override
  String get heading => 'Heading';

  @override
  String get bold => 'Bold';

  @override
  String get italic => 'Italic';

  @override
  String get quote => 'Quote';

  @override
  String get list => 'List';

  @override
  String get code => 'Code';

  @override
  String get link => 'Link';

  @override
  String get horizontalRule => 'Horizontal rule';

  @override
  String get textPlaceholder => 'text';

  @override
  String get codePlaceholder => 'code';

  @override
  String readingMinutes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count min read',
      one: '1 min read',
    );
    return '$_temp0';
  }

  @override
  String get backToLibrary => 'Back to library';

  @override
  String get adjustments => 'Adjustments';

  @override
  String get exitReadingMode => 'Exit reading mode';

  @override
  String get addBookmark => 'Bookmark this spot';

  @override
  String get bookmarkAdded => 'Bookmark added';

  @override
  String get bookmarks => 'Bookmarks';

  @override
  String get bookmarksEmpty =>
      'No bookmarks yet. Tap the bookmark icon on the reading bar to save where you left off.';

  @override
  String get removeBookmark => 'Remove bookmark';

  @override
  String get goToBookmark => 'Go to bookmark';

  @override
  String get syncSection => 'Sync';

  @override
  String get syncWithServer => 'Sync with the server';

  @override
  String get syncWithServerDescription =>
      'Keeps the library identical on every device that opens this server.';

  @override
  String get syncServerAddress => 'Server address';

  @override
  String get syncServerAddressHint =>
      'Empty: use the address the app was opened from';

  @override
  String get syncTestConnection => 'Test connection';

  @override
  String get syncTesting => 'Testing…';

  @override
  String get syncTestOkSimple => 'Connected. The server responded normally.';

  @override
  String syncTestOk(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Connected. $count documents on the server.',
      one: 'Connected. 1 document on the server.',
    );
    return '$_temp0';
  }

  @override
  String syncTestFailed(String error) {
    return 'Failed: $error';
  }

  @override
  String get syncTestErrorMissingAddress => 'Enter the server address';

  @override
  String get syncTestErrorInvalidUrl => 'Invalid URL';

  @override
  String get syncTestErrorUnexpectedResponse => 'Unexpected response';

  @override
  String get syncTestErrorTimeout => 'Timed out contacting the server';

  @override
  String get syncOff => 'Sync is off';

  @override
  String get syncNever => 'Not synced yet';

  @override
  String syncLast(String time) {
    return 'Last sync: $time';
  }

  @override
  String get syncDisabledTitle => 'Turn syncing off';

  @override
  String get syncDisabledBody =>
      'From now on this device stops sending and receiving changes. The library that is here stays whole, whatever you choose.\n\nWhat is left to decide is the copy already on the server:\n\n• Keep on server — the copy stays there, untouched. Other devices that sync keep it, and if you turn syncing back on here the two sides merge again.\n\n• Erase from server — the server copy is emptied now. Other devices that sync will receive that deletion and lose those documents too. This device loses nothing.';

  @override
  String get syncKeepOnServer => 'Keep on server';

  @override
  String get syncWipeFromServer => 'Erase from server';

  @override
  String get saveFailed =>
      'The document could not be saved. Your text is still open here.';

  @override
  String get libraryUnreadable =>
      'The library saved on this device could not be read. A copy of it was kept and the library was recreated.';

  @override
  String get syncWipeFailed =>
      'Syncing is off, but the copy on the server could not be erased. It is still there.';

  @override
  String get syncWipeDone => 'Server copy erased.';

  @override
  String get syncPullDone => 'Library synced with the server.';

  @override
  String get syncPullPartial =>
      'Sync was partial. Some data could not be synced.';

  @override
  String get syncPullFailed =>
      'Could not reach the server. Your local library is untouched.';

  @override
  String get syncPullDisabled =>
      'Syncing is off. Turn it on in settings to use this gesture.';

  @override
  String deleteFolderTitle(String name) {
    return 'Delete “$name”?';
  }

  @override
  String get deleteFolderEmptyBody =>
      'The folder is empty. It will be deleted.';

  @override
  String deleteFolderBody(int documents, int subfolders) {
    String _temp0 = intl.Intl.pluralLogic(
      documents,
      locale: localeName,
      other: '$documents documents',
      one: '1 document',
    );
    String _temp1 = intl.Intl.pluralLogic(
      subfolders,
      locale: localeName,
      other: '$subfolders subfolders',
      one: '1 subfolder',
      zero: 'no subfolders',
    );
    return 'This also deletes $_temp0 and $_temp1. This cannot be undone.';
  }

  @override
  String folderDeleted(String name) {
    return '“$name” was deleted.';
  }

  @override
  String unsupportedBinaryFiles(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count files were turned away: they are not text (for example .docx or .pdf).',
      one:
          '1 file was turned away: it is not text (for example .docx or .pdf).',
    );
    return '$_temp0';
  }

  @override
  String get ttsSection => 'Read aloud';

  @override
  String get ttsEnable => 'Enable reading aloud';

  @override
  String get ttsEnableDescription => 'Adds a listen button to reading mode.';

  @override
  String get ttsEngineSystem => 'System voice';

  @override
  String get ttsEngineSystemDescription =>
      'Ultra light: uses the voice Android or your browser already has. Nothing to download, no storage used, works offline.';

  @override
  String get ttsEngineNeural => 'On-device neural voice';

  @override
  String get ttsEngineNeuralDescription =>
      'Voices that run offline on the device, without sending text to a server. A voice download is required; performance depends on the model and device.';

  @override
  String get ttsVoice => 'Voice';

  @override
  String get ttsVoiceAuto => 'Choose automatically';

  @override
  String get ttsRate => 'Speed';

  @override
  String get ttsPitch => 'Pitch';

  @override
  String get ttsPreview => 'Play a sample';

  @override
  String get ttsPreviewText =>
      'This is the voice that will read your documents.';

  @override
  String get ttsNoVoices => 'No voices found on this device.';

  @override
  String get ttsLoadingVoices => 'Looking for voices…';

  @override
  String get ttsPreparing => 'Preparing the voice…';

  @override
  String get ttsListen => 'Listen';

  @override
  String get ttsChooseChapter => 'Listen from';

  @override
  String get ttsWholeDocument => 'Read the whole document';

  @override
  String get ttsNoChapters =>
      'This document has no chapters (#/##), so you can listen to all of it.';

  @override
  String ttsChapterCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count chapters',
      one: '1 chapter',
    );
    return '$_temp0';
  }

  @override
  String get ttsFromHere => 'Start where I left off';

  @override
  String get ttsStop => 'Stop';

  @override
  String get ttsPause => 'Pause';

  @override
  String get ttsResume => 'Continue';

  @override
  String get ttsPrevious => 'Previous passage';

  @override
  String get ttsNext => 'Next passage';

  @override
  String get ttsLanguageUnavailable =>
      'The active voice model does not support the selected language.';

  @override
  String ttsFailed(String error) {
    return 'Reading aloud failed: $error';
  }

  @override
  String get ttsNothingToRead => 'There is no text to read in this part.';

  @override
  String ttsProgress(int current, int total) {
    return '$current of $total';
  }

  @override
  String get viewerSource => 'Source';

  @override
  String get viewerPreview => 'Preview';

  @override
  String get appearanceSection => 'Appearance';

  @override
  String editSectionPosition(int current, int total) {
    return '$current/$total';
  }

  @override
  String get editSectionHint =>
      'Large document: the editor loads one part at a time so typing stays fast. The whole document is still saved, and reading mode shows all of it.';

  @override
  String get editSectionPrevious => 'Previous part';

  @override
  String get editSectionNext => 'Next part';

  @override
  String get editSectionChoose => 'Choose part';

  @override
  String get editWholeDocument =>
      'Turn off editing by chapter (applies to every document)';

  @override
  String editSectionPart(String number) {
    return 'Part $number';
  }

  @override
  String get ttsEngineNeuralUnavailableWeb =>
      'Local neural voices require the native app. In the browser, use the system voice or remote speech.';

  @override
  String get ttsManageVoices => 'Download voices';

  @override
  String get ttsVoicesTitle => 'Voices';

  @override
  String get ttsVoicesDescription =>
      'Download optional models for offline listening. Remove them at any time.';

  @override
  String get ttsVoiceInstall => 'Download';

  @override
  String get ttsVoiceRemove => 'Remove';

  @override
  String get ttsVoiceInstalled => 'Installed';

  @override
  String get ttsVoiceUse => 'Use';

  @override
  String get ttsVoiceInUse => 'In use';

  @override
  String ttsVoiceDownloading(int percent) {
    return 'Downloading… $percent%';
  }

  @override
  String get ttsVoiceCancel => 'Cancel';

  @override
  String ttsVoiceSize(int size) {
    return '$size MB';
  }

  @override
  String ttsVoiceInstallFailed(String error) {
    return 'Could not download the voice: $error';
  }

  @override
  String ttsVoiceRemoveConfirm(String name) {
    return 'Remove “$name”? The files leave the device and can be downloaded again later.';
  }

  @override
  String get ttsVoiceHeavy =>
      'Large model: needs plenty of space and memory. On a weaker phone, prefer the Piper voices.';

  @override
  String get ttsNoNeuralVoice => 'No neural voice installed yet.';

  @override
  String get ttsTierLight => 'Light';

  @override
  String get ttsTierBest => 'Multilingual';

  @override
  String get ttsTierLightHint => 'Piper · smaller models with lower memory use';

  @override
  String get ttsTierBestHint =>
      'Kokoro · one model with several voices and languages; needs more space and memory';

  @override
  String get ttsFellBackToSystem =>
      'The selected voice could not be used; reading with the system voice.';

  @override
  String get ttsVoiceQueued => 'Queued…';

  @override
  String ttsVoiceCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count voices',
      one: '1 voice',
    );
    return '$_temp0';
  }

  @override
  String get unsavedTitle => 'Leave without saving?';

  @override
  String get unsavedBody => 'You changed something here and have not saved it.';

  @override
  String get unsavedSaveAndLeave => 'Save and leave';

  @override
  String get unsavedDiscard => 'Leave without saving';

  @override
  String get interfaceScale => 'Interface size';

  @override
  String get interfaceScaleDescription =>
      'Makes everything bigger or smaller: text, buttons and spacing.';

  @override
  String get interfaceScaleReset => 'Back to default';

  @override
  String get updateSection => 'Updates';

  @override
  String get updateCheckAutomatically => 'Check for updates on launch';

  @override
  String get updateCheckAutomaticallyDescription =>
      'Asks GitHub releases when there is internet. Nothing is downloaded on its own.';

  @override
  String updateAvailable(String version) {
    return 'Sépia $version available';
  }

  @override
  String updateCurrent(String version) {
    return 'You are on $version, the latest.';
  }

  @override
  String get updateCheckNow => 'Check now';

  @override
  String get updateChecking => 'Checking…';

  @override
  String updateFailed(String error) {
    return 'Could not check for updates: $error';
  }

  @override
  String get updateOpen => 'View the release';

  @override
  String get updateDownload => 'Download APK';

  @override
  String get updateLater => 'Not now';

  @override
  String get updateWebHint =>
      'This is the web build: the server hosting it is what updates.';

  @override
  String get updateNotes => 'What\'s new';

  @override
  String voiceDownloadRunning(String name, int percent) {
    return 'Downloading $name · $percent%';
  }

  @override
  String voiceDownloadQueued(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count more queued',
      one: '1 more queued',
    );
    return '$_temp0';
  }

  @override
  String get voiceDownloadBackgroundHint =>
      'You can close settings: the download keeps going while the app is open.';

  @override
  String updateOpenFailed(String url) {
    return 'Could not open the link. It is: $url';
  }

  @override
  String updateInstalled(String version) {
    return 'Version $version installed.';
  }

  @override
  String get chapterNavigation => 'Chapters';

  @override
  String get chapterNavigationHere => 'Continue reading here';

  @override
  String get chapterSeparatorToggle => 'Edit by chapter';

  @override
  String get clearSelection => 'Clear selection';

  @override
  String selectionCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count selected',
      one: '1 selected',
    );
    return '$_temp0';
  }

  @override
  String get deleteSelectionTitle => 'Delete the selected items?';

  @override
  String deleteSelectionBody(int documents, int folders) {
    String _temp0 = intl.Intl.pluralLogic(
      documents,
      locale: localeName,
      other: '$documents documents',
      one: '1 document',
      zero: 'no documents',
    );
    String _temp1 = intl.Intl.pluralLogic(
      folders,
      locale: localeName,
      other: '$folders folders',
      one: '1 folder',
      zero: 'no folders',
    );
    return 'This removes $_temp0 and $_temp1, along with everything the folders hold. It cannot be undone.';
  }

  @override
  String exportedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files exported.',
      one: '1 file exported.',
      zero: 'Nothing to export.',
    );
    return '$_temp0';
  }

  @override
  String get libraryLayout => 'Library layout';

  @override
  String get layoutStandard => 'Standard';

  @override
  String get layoutGrid => 'Compact grid';

  @override
  String get layoutList => 'Compact list';

  @override
  String get librarySort => 'Sort library';

  @override
  String get sortRecent => 'Recent (favourites first)';

  @override
  String get sortName => 'Name';

  @override
  String get sortCreated => 'Creation date';

  @override
  String get sortEdited => 'Last edited';

  @override
  String get sortOpened => 'Last opened';

  @override
  String get sortSize => 'Size';

  @override
  String get sortType => 'File type';

  @override
  String get sortAscending => 'Ascending';

  @override
  String get sortDescending => 'Descending';

  @override
  String get keepScreenOn => 'Keep screen on while reading';

  @override
  String get keepScreenOnHint =>
      'Prevents automatic screen sleep while the reader is open.';

  @override
  String get customTheme => 'Custom';

  @override
  String get editMyColors => 'Edit my colors';

  @override
  String get charcoalPreset => 'Charcoal';

  @override
  String get rosePreset => 'Soft rose';

  @override
  String get olivePreset => 'Olive';

  @override
  String get importFont => 'Import font (.ttf / .otf)';

  @override
  String get importFontHint =>
      'Use fonts you have permission to use, such as Bookerly, Georgia or Michelangelus. Saved on this device only.';

  @override
  String get fontImportError => 'Could not load this font (5 MB limit).';

  @override
  String get copyDocument => 'Copy entire document';

  @override
  String get copiedDocument => 'Document copied';

  @override
  String get copyFailed => 'Could not copy. Try exporting the file.';

  @override
  String get serverToken => 'Server token (optional)';

  @override
  String get cliEnabled => 'Allow CLI access';

  @override
  String get serverConfigError =>
      'Could not access server settings. Check the address, token and server version (2.5 required).';

  @override
  String get saveCustomTheme => 'Save as custom theme';

  @override
  String get serverAccessRefresh => 'Check terminal access';

  @override
  String get removeImportedFont => 'Remove imported font';

  @override
  String get ttsSpeechSettings => 'Speech settings';

  @override
  String get readingVoiceInherit => 'Use global voice settings';

  @override
  String get readingVoiceBackend => 'Speech engine';

  @override
  String get readingVoiceHint =>
      'Voice, speed and pitch for this document on this device. Changing a setting creates an override.';

  @override
  String get ttsSpeechSettingsHint =>
      'Applying restarts the current passage with the new settings. Paused playback stays paused.';

  @override
  String get ttsNeuralPitchHint =>
      'This engine does not support pitch adjustment. You can adjust the speed.';

  @override
  String get ttsSpeechTitle => 'Voice & pace';

  @override
  String get ttsTierSupertonic => 'Supertonic';

  @override
  String get ttsTierSupertonicHint =>
      'Natural voices · version 2 needs less processing; version 3 offers more languages';

  @override
  String get ttsSupertonicInt8PackHint =>
      'Quantized INT8 model · M1, M2, F1 and F2';

  @override
  String get ttsSupertonicPackHint => 'Original FP32 model · M1 and M2';

  @override
  String get ttsModelLicense => 'Model license';

  @override
  String get ttsRecommended => 'Recommended';

  @override
  String get remoteTitle => 'Voice outside this device';

  @override
  String get remotePrivacy =>
      'The text being read leaves this device. On your Sépia server it stays with you; a cloud account may incur charges.';

  @override
  String get remoteWhere => 'Where the voice is generated';

  @override
  String get remoteSepiaPlain =>
      'Uses the Sépia server you already sync with. Address and token are filled in when they exist.';

  @override
  String get remoteCloudPlain =>
      'Reading is sent to the account below. Check the plan before listening to a whole book.';

  @override
  String get remoteInstallPortuguese => 'Install Portuguese voices';

  @override
  String get remoteInstallPortugueseHint =>
      'Downloads a small model on the server, about 21 MB, and starts using it.';

  @override
  String get remoteAdvanced => 'More options';

  @override
  String get remoteProvider => 'Provider';

  @override
  String get remoteSepiaServer => 'Sépia server';

  @override
  String get remoteRegion => 'Azure region';

  @override
  String get remoteServerUrl => 'TTS server URL';

  @override
  String get remoteServerUrlHint =>
      'Empty: uses your sync server or this page’s origin.';

  @override
  String get remoteServerToken => 'Server token (optional)';

  @override
  String get remoteServerTokenHint =>
      'Empty: uses the sync token only when inheriting the sync server URL.';

  @override
  String get remoteApiKey => 'API key';

  @override
  String get remoteVoiceId => 'Voice ID';

  @override
  String get remoteModel => 'Model';

  @override
  String get remoteConsent =>
      'Allow reading passages to be sent to this destination';

  @override
  String get remotePrefetch => 'Prepare the next passage';

  @override
  String get remotePrefetchHint =>
      'May use quota even if you pause or skip. Off by default.';

  @override
  String get remoteLoadVoices => 'Connect and list voices';

  @override
  String get remoteManualVoice => 'Enter a voice ID manually';

  @override
  String get remoteRefreshVoices => 'Refresh voice list';

  @override
  String get remoteVoiceListHint => 'Connect to load voices for this provider.';

  @override
  String get serverVoiceModels => 'Voices on the server';

  @override
  String get serverVoiceModelsHint =>
      'Pick a voice. If it is not on the server yet, Sépia downloads it and switches to it.';

  @override
  String get serverVoiceModelsError =>
      'Could not open the model catalog. Check the address, token and server version.';

  @override
  String get serverVoiceRuntime => 'Preparing the server dependencies…';

  @override
  String get serverVoiceDownloading => 'Downloading and verifying the model…';

  @override
  String get serverVoiceNeedsEspeak =>
      'Install eSpeak NG on the server to use this model.';

  @override
  String get serverVoiceInstallFailed =>
      'The download or setup failed. Try again or see the server installation log.';

  @override
  String get serverVoiceDisable => 'Turn off speech on the server';

  @override
  String get serverVoiceActive => 'Active';

  @override
  String get serverVoiceInstalled => 'Installed';

  @override
  String get serverVoiceUse => 'Use model';

  @override
  String get serverVoiceInstall => 'Download';

  @override
  String get serverVoiceRemove => 'Remove model';

  @override
  String get serverVoiceRemoveHint =>
      'The model files will be deleted from the server. You can download them again later.';

  @override
  String get serverVoiceRetry => 'Try again';

  @override
  String get remoteSessionOnly =>
      'In the browser, this configuration and key last only for this session.';

  @override
  String get remoteSecureStorage =>
      'Configuration and key are kept in the device’s secure storage, outside the library and sync.';

  @override
  String get remoteSetupGuide => 'Server setup guide';

  @override
  String get remotePricing => 'Provider plans, quotas and terms';

  @override
  String get remoteForget => 'Delete this device’s remote configuration';

  @override
  String get remoteStorageError =>
      'Could not access secure storage. Check the system keyring and try again.';

  @override
  String get remoteConnectionError =>
      'Could not connect or obtain valid audio. Check the region, URL, voice and model.';

  @override
  String get remoteAuthenticationError =>
      'Check the key or token and your account permissions.';

  @override
  String get remoteQuotaError =>
      'Quota or request limit reached, or the server is busy. Try again later.';

  @override
  String get remoteServerUnavailable =>
      'Server speech is unavailable. The administrator must install the runtime/model and enable the feature; see the guide.';

  @override
  String get remoteVoiceRequired => 'Enter or select a voice.';

  @override
  String get remoteShowKey => 'Show key';

  @override
  String get remoteHideKey => 'Hide key';

  @override
  String get remoteEngine => 'API or server voice';

  @override
  String get remoteEngineHint =>
      'Uses the network and moves speech synthesis off the device.';

  @override
  String get remoteConfigure => 'Configure remote speech';

  @override
  String get remoteEnableServer => 'Enable server speech';

  @override
  String get remoteElevenLanguageHint =>
      'Multilingual v2 detects the language from the text. Other models receive this language when supported.';

  @override
  String get summaryAction => 'Summary';

  @override
  String get summaryTitle => 'Summary';

  @override
  String get summaryEmpty => 'This document has no summary yet.';

  @override
  String get summaryGenerate => 'Generate summary';

  @override
  String get summaryRegenerate => 'Generate again';

  @override
  String get summaryRegenerateConfirm =>
      'Generate a new summary? The document will be sent to the AI again and the saved summary replaced.';

  @override
  String get summaryDelete => 'Delete summary';

  @override
  String get summaryDeleteConfirm => 'Delete this document\'s saved summary?';

  @override
  String get summaryCopy => 'Copy';

  @override
  String get summaryCopied => 'Summary copied';

  @override
  String get summaryGenerating => 'Generating summary…';

  @override
  String summaryGeneratingPart(int done, int total) {
    return 'Generating summary… part $done of $total';
  }

  @override
  String get summaryCancel => 'Cancel';

  @override
  String get summaryStale =>
      'The document changed after this summary was generated.';

  @override
  String summaryMeta(String model, String locale, String date) {
    return '$model · $locale · $date';
  }

  @override
  String get summaryAiOff =>
      'Summary AI is off. Turn it on in settings to generate summaries.';

  @override
  String get summaryConfigureAi => 'Configure AI';

  @override
  String get summaryDocumentChanged =>
      'The document changed while generating, so the summary was not saved.';

  @override
  String get summaryErrorNotConfigured =>
      'Configure the AI and allow sending to generate the summary.';

  @override
  String get summaryErrorEmptyDocument =>
      'The document is empty; there is nothing to summarize.';

  @override
  String get summaryErrorAuthentication =>
      'The API key was refused. Check the key in the AI settings.';

  @override
  String get summaryErrorQuota =>
      'Gemini quota or request limit reached. Try again later.';

  @override
  String get summaryErrorNetwork =>
      'Could not reach Gemini. Check the connection and try again.';

  @override
  String get summaryErrorProvider =>
      'Gemini refused the request. Try again or check the configured model.';

  @override
  String get summaryErrorEmptyResult =>
      'Gemini returned no summary. Nothing was saved.';

  @override
  String get summaryErrorLocalStuck =>
      'Local generation got stuck. Close and reopen the app to try again.';

  @override
  String get summaryQueued =>
      'Waiting in the queue for the generation ahead of it to finish.';

  @override
  String get summaryBatchAction => 'Summarize selected';

  @override
  String get summaryBatchTitle => 'Summarize several documents';

  @override
  String summaryBatchTotal(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count documents in the selection, folders included',
      one: '1 document in the selection, folders included',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchNew(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count without a summary — will generate',
      one: '1 without a summary — will generate',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchStaleToggle(int count) {
    return 'Regenerate outdated summaries ($count)';
  }

  @override
  String get summaryBatchStaleOn => 'On: they join this batch.';

  @override
  String get summaryBatchStaleOff => 'Off: they stay as they are.';

  @override
  String summaryBatchSkipUpToDate(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count already up to date — skipped',
      one: '1 already up to date — skipped',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchSkipActive(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count already generating — skipped',
      one: '1 already generating — skipped',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchSkipEmpty(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count empty — skipped, no calls spent',
      one: '1 empty — skipped, no call spent',
    );
    return '$_temp0';
  }

  @override
  String summaryBatchGeminiLine(int calls) {
    String _temp0 = intl.Intl.pluralLogic(
      calls,
      locale: localeName,
      other: '$calls API calls',
      one: '1 API call',
    );
    return 'Gemini: about $_temp0 with your key — one per document, more for very long ones. What it costs depends on the model chosen in the settings.';
  }

  @override
  String summaryBatchLocalLine(int parts) {
    String _temp0 = intl.Intl.pluralLogic(
      parts,
      locale: localeName,
      other: '$parts parts',
      one: '1 part',
    );
    return 'On this device: about $_temp0 in total, one document at a time. It can take a while and use battery; nothing leaves the device.';
  }

  @override
  String summaryBatchCap(int count, int max) {
    return 'That would be $count to generate, above the maximum of $max per batch. Select fewer documents to continue — nothing was cut from the list.';
  }

  @override
  String summaryBatchGenerate(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Generate $count summaries',
      one: 'Generate 1 summary',
    );
    return '$_temp0';
  }

  @override
  String get summaryBatchNothing => 'Nothing to generate in this selection.';

  @override
  String get summaryBatchTooLarge =>
      'Selection too large to classify here without freezing the screen. Select fewer documents to continue — nothing was cut from the list.';

  @override
  String get summaryBatchTooLargeNewOnly =>
      'Selection too large to classify everything here without freezing the screen. With outdated summaries off, the new documents generate and the rest stays as it is — nothing was cut from the list.';

  @override
  String get summaryBatchStaleToggleUnknown => 'Regenerate outdated summaries';

  @override
  String summaryBatchDetailMore(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '+$count documents in this batch',
      one: '+1 document in this batch',
    );
    return '$_temp0';
  }

  @override
  String get summaryBatchNoKey =>
      'Gemini is chosen, but the API key is missing.';

  @override
  String get summaryBatchNoConsent =>
      'Sending the documents to Google (Gemini) still needs your permission.';

  @override
  String get summaryBatchLocalMissing =>
      'The on-device model has not been downloaded on this device yet.';

  @override
  String get summaryBatchAlreadyRunning =>
      'A batch of summaries is already running. One at a time, so the queue stays predictable.';

  @override
  String get summaryBatchOpenDetail => 'See the running batch';

  @override
  String get summaryBatchDetailTitle => 'Summaries in a batch';

  @override
  String summaryBatchProgress(int done, int total) {
    return '$done of $total ready';
  }

  @override
  String get summaryBatchQueued => 'In the queue';

  @override
  String get summaryBatchRunning => 'Generating…';

  @override
  String summaryBatchRunningPart(int done, int total) {
    return 'Generating · part $done of $total';
  }

  @override
  String get summaryBatchDone => 'Ready';

  @override
  String get summaryBatchFailed => 'Failed';

  @override
  String get summaryBatchCancelled => 'Cancelled';

  @override
  String get summaryBatchSkippedUpToDate => 'Skipped · already up to date';

  @override
  String get summaryBatchSkippedStale => 'Skipped · outdated, left as it is';

  @override
  String get summaryBatchSkippedActive => 'Skipped · already generating';

  @override
  String get summaryBatchSkippedEmpty => 'Skipped · empty document';

  @override
  String get summaryBatchSkippedUnclassified =>
      'Skipped · selection too large to classify';

  @override
  String get summaryBatchCancelBatch => 'Cancel batch';

  @override
  String get summaryBatchCancelOne => 'Cancel this summary';

  @override
  String summaryBatchRetryFailed(int count) {
    return 'Retry the ones that failed ($count)';
  }

  @override
  String get summaryBatchDismiss => 'Dismiss';

  @override
  String get summaryBatchStopped =>
      'The batch stopped here so the same failure would not repeat on every remaining document. The ones already ready stay ready.';

  @override
  String summaryBatchCardTitle(int done, int total) {
    return 'Summarizing $done of $total';
  }

  @override
  String get summaryBatchCardDone => 'Summaries ready';

  @override
  String get summaryBatchCardHint => 'Tap to see the whole batch';

  @override
  String summaryBatchCardQueuedMore(int count) {
    return '+$count in the queue · tap to see everything';
  }

  @override
  String get aiSection => 'Summary AI';

  @override
  String get aiSectionDescription =>
      'Summarizes a document and answers questions about it in a saved chat. Summary and conversation sync with the server; reopening the windows sends nothing.';

  @override
  String get aiMode => 'Mode';

  @override
  String get aiModeOff => 'Off';

  @override
  String get aiModeGemini => 'Gemini (cloud)';

  @override
  String get aiGeminiKey => 'Gemini API key';

  @override
  String get aiGeminiModel => 'Model';

  @override
  String get aiGeminiModelHint =>
      'Default: the latest stable Flash-Lite when this version shipped.';

  @override
  String get aiGeminiConsent =>
      'I allow sending content to Google (Gemini) to generate summaries and answer in the document chat';

  @override
  String get aiGeminiConsentHint =>
      'Generating a summary sends the chosen document. In the chat, each question sends the document (or its saved summary), the summaries of other documents you attached as extra context, the conversation history, the referenced passage if any, and your question — including when the question is re-asked automatically after attaching context. A question about a referenced passage sends the passage and its surroundings — and, if the AI asks and you accept, the full document; a general question sends the full document (an oversized document goes as extracts). The full document and attached summaries may be held in Google\'s context cache for up to an hour so following questions reuse them without re-uploading. Nothing is sent just by opening these windows. The key stays in this device\'s secure storage, outside sync.';

  @override
  String get aiGeminiConsentRenewal =>
      'You agreed to an earlier version of this text. The new text includes Google\'s context cache (the document held for up to an hour in the chat). For Gemini to work again, read the text above and agree again.';

  @override
  String get aiSave => 'Save';

  @override
  String get aiForget => 'Delete this device\'s AI configuration';

  @override
  String get aiKeyRequired => 'Enter the API key to use Gemini.';

  @override
  String get aiConsentRequired => 'Allow sending to Google to use Gemini.';

  @override
  String get aiSaved => 'AI configuration saved';

  @override
  String get aiModeLocal => 'On this device (local)';

  @override
  String get aiLocalModel => 'Local model';

  @override
  String get aiLocalHint =>
      'The document never leaves the device. The model downloads once and can be deleted anytime. Smaller models are faster but summarize worse.';

  @override
  String get aiLocalInstalled => 'Downloaded on this device';

  @override
  String get aiLocalNotInstalled => 'Not downloaded yet';

  @override
  String get aiLocalDownload => 'Download model';

  @override
  String get aiLocalDelete => 'Delete downloaded model';

  @override
  String aiLocalDeleteConfirm(String name, String size) {
    return 'Delete the downloaded model “$name” ($size)? The file leaves the device and can be downloaded again later.';
  }

  @override
  String aiLocalDownloading(int percent) {
    return 'Downloading… $percent%';
  }

  @override
  String get aiLocalDownloadFailed =>
      'The download failed. Downloading again resumes where it stopped.';

  @override
  String get aiButton => 'AI';

  @override
  String get aiChatOpen => 'Ask the AI';

  @override
  String get aiChatTitle => 'Chat about the document';

  @override
  String get aiChatEmpty =>
      'Ask anything about this document. The conversation is saved here and syncs with the server.';

  @override
  String get aiChatHint => 'Your question…';

  @override
  String get aiChatSend => 'Send';

  @override
  String get aiChatExcerpt => 'Referenced passage';

  @override
  String get aiChatRemoveExcerpt => 'Remove passage';

  @override
  String get aiChatAttachExcerpt => 'Reference a passage';

  @override
  String get aiChatExcerptHint => 'Paste or type the passage…';

  @override
  String get aiChatAskAboutSelection => 'Ask the AI';

  @override
  String get aiChatGenerating => 'The AI is answering…';

  @override
  String aiChatGeneratingPart(int done, int total) {
    return 'The AI is answering… part $done of $total';
  }

  @override
  String aiChatGeneratingSummaries(int done, int total) {
    return 'Generating missing summaries… $done of $total';
  }

  @override
  String get aiChatCancel => 'Cancel';

  @override
  String get aiChatRetry => 'Try again';

  @override
  String get aiChatDelete => 'Delete chat';

  @override
  String get aiChatDeleteConfirm =>
      'Delete this document\'s saved conversation, including attached context?';

  @override
  String get aiChatNeedsContext => 'Send additional context';

  @override
  String get aiChatNeedsContextHint =>
      'The AI could not find the answer in the current material. You can attach summaries of other documents so it understands the context.';

  @override
  String get aiChatNeedsFullDocument => 'Send the full document';

  @override
  String get aiChatNeedsFullDocumentHint =>
      'The AI could not find the answer in the material it received. You can send the full document so it answers again.';

  @override
  String get aiChatContextTitle => 'Additional context';

  @override
  String get aiChatContextDescription =>
      'Choose documents to attach. What goes to the AI is each one\'s summary, never the full text. If one has no summary yet, it is generated first and saved as that document\'s normal summary.';

  @override
  String get aiChatContextHasSummary => 'Saved summary · will be attached';

  @override
  String get aiChatContextWillGenerate =>
      'No summary · will be generated and attached';

  @override
  String get aiChatContextAlready => 'Already attached to this chat';

  @override
  String get aiChatContextAttach => 'Attach summaries';

  @override
  String aiChatContextAttached(String titles) {
    return 'Summaries attached: $titles';
  }

  @override
  String aiChatContextOverBudget(String titles) {
    return 'Did not fit the context limit and was left out (nothing was cut): $titles';
  }

  @override
  String aiChatContextNote(String titles) {
    return 'Attached context (summaries): $titles';
  }

  @override
  String get aiChatAttachedList => 'Attached context';

  @override
  String get aiChatAiOff =>
      'AI is off. Turn it on in settings to ask about the document.';

  @override
  String get aiChatErrorEmptyDocument =>
      'The document is empty; there is nothing to ask about.';

  @override
  String get aiChatErrorGeneric => 'Could not get an answer. Try again.';

  @override
  String get aiChatCancelled => 'Generation cancelled.';

  @override
  String get aiChatDocumentChanged =>
      'The document changed while the answer was being generated, so the answer was not saved. Ask again to answer from the current version.';

  @override
  String aiChatContextUnavailable(String titles) {
    return 'Could not attach because the document was deleted or changed while its summary was being generated: $titles';
  }

  @override
  String aiChatContextDropped(String titles) {
    return 'These attached summaries did not fit the current provider context and were left out of this answer (they stay attached to the chat): $titles';
  }

  @override
  String get serverUpdateChecking => 'Checking the server…';

  @override
  String serverUpdateCurrent(String version) {
    return 'Server on version $version, the latest.';
  }

  @override
  String serverUpdateAvailable(String version, String latest) {
    return 'Server on version $version. $latest is available.';
  }

  @override
  String get serverUpdateButton => 'Update server';

  @override
  String serverUpdateOldServer(String version) {
    return 'Server on version $version. It predates the remote updater: it needs one last manual update before it can update itself from the app.';
  }

  @override
  String get serverUpdateNeedsToken =>
      'Remote updates need the access token configured on the server (SEPIA_TOKEN) and filled in above.';

  @override
  String get serverUpdateConfirmTitle => 'Update the server?';

  @override
  String serverUpdateConfirmBody(String latest) {
    return 'The server will download version $latest from the official release, verify its checksum, back up the current version and restart. Your library is not touched. If the new version does not come up, it rolls back on its own.';
  }

  @override
  String get serverUpdateWorking =>
      'Updating the server… it downloads, verifies and restarts.';

  @override
  String get serverUpdateRestarting =>
      'Server restarting; checking the new version answers…';

  @override
  String serverUpdateDone(String version) {
    return 'Server updated to version $version.';
  }

  @override
  String serverUpdateAuxiliaryWarning(String names) {
    return 'The server\'s optional TTS bundle ($names) is not compatible with this server version, so server voices stay off until that bundle is updated manually. Sync is unaffected.';
  }

  @override
  String get serverUpdateUnreachable =>
      'Could not reach the server to learn its version.';

  @override
  String get serverUpdateUnauthorized =>
      'The server refused: check the access token. With no token configured on it, remote updates stay blocked.';

  @override
  String serverUpdateRejected(String error) {
    return 'The server refused the update: $error';
  }

  @override
  String get serverUpdateTimeout =>
      'The new version did not answer in time. The server may have rolled back to the previous version on its own; check the version above in a moment.';

  @override
  String serverUpdateLatestFailed(String version) {
    return 'Server on version $version. Could not check the latest version.';
  }
}
