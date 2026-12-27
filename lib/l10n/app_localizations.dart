import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations)!;
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('pt'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'Sépia'**
  String get appTitle;

  /// No description provided for @appAppearance.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get appAppearance;

  /// No description provided for @appAppearanceDescription.
  ///
  /// In en, this message translates to:
  /// **'Theme, language, syncing and reading aloud. The button at the end saves everything on this screen.'**
  String get appAppearanceDescription;

  /// No description provided for @theme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get theme;

  /// No description provided for @light.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get light;

  /// No description provided for @system.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get system;

  /// No description provided for @dark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get dark;

  /// No description provided for @amoled.
  ///
  /// In en, this message translates to:
  /// **'AMOLED'**
  String get amoled;

  /// No description provided for @language.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// No description provided for @portugueseBrazil.
  ///
  /// In en, this message translates to:
  /// **'Português (Brasil)'**
  String get portugueseBrazil;

  /// No description provided for @english.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get english;

  /// No description provided for @primaryColor.
  ///
  /// In en, this message translates to:
  /// **'Primary color'**
  String get primaryColor;

  /// No description provided for @lightThemeBackground.
  ///
  /// In en, this message translates to:
  /// **'Light theme background'**
  String get lightThemeBackground;

  /// No description provided for @darkThemeBackground.
  ///
  /// In en, this message translates to:
  /// **'Dark theme background'**
  String get darkThemeBackground;

  /// No description provided for @readerThemeHint.
  ///
  /// In en, this message translates to:
  /// **'Reading colors are independent unless “Follow app theme” is enabled in Reading settings.'**
  String get readerThemeHint;

  /// No description provided for @autoHideReaderControls.
  ///
  /// In en, this message translates to:
  /// **'Hide controls while reading'**
  String get autoHideReaderControls;

  /// No description provided for @autoHideReaderControlsDescription.
  ///
  /// In en, this message translates to:
  /// **'In reading mode, hide controls after a moment or while scrolling. Tap the top to show them.'**
  String get autoHideReaderControlsDescription;

  /// No description provided for @saveAppearance.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get saveAppearance;

  /// No description provided for @readerSettings.
  ///
  /// In en, this message translates to:
  /// **'Reading settings'**
  String get readerSettings;

  /// No description provided for @readerSettingsDescription.
  ///
  /// In en, this message translates to:
  /// **'These settings apply to every document.'**
  String get readerSettingsDescription;

  /// No description provided for @followAppTheme.
  ///
  /// In en, this message translates to:
  /// **'Follow app theme'**
  String get followAppTheme;

  /// No description provided for @followAppThemeDescription.
  ///
  /// In en, this message translates to:
  /// **'Use the current app surfaces and text colors while reading.'**
  String get followAppThemeDescription;

  /// No description provided for @presets.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get presets;

  /// No description provided for @presetsLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get presetsLight;

  /// No description provided for @presetsDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get presetsDark;

  /// No description provided for @sepiaPreset.
  ///
  /// In en, this message translates to:
  /// **'Sépia'**
  String get sepiaPreset;

  /// No description provided for @artifactPreset.
  ///
  /// In en, this message translates to:
  /// **'Artifact'**
  String get artifactPreset;

  /// No description provided for @paperPreset.
  ///
  /// In en, this message translates to:
  /// **'Paper'**
  String get paperPreset;

  /// No description provided for @nightPreset.
  ///
  /// In en, this message translates to:
  /// **'Night'**
  String get nightPreset;

  /// No description provided for @parchmentPreset.
  ///
  /// In en, this message translates to:
  /// **'Parchment'**
  String get parchmentPreset;

  /// No description provided for @creamPreset.
  ///
  /// In en, this message translates to:
  /// **'Cream'**
  String get creamPreset;

  /// No description provided for @greyPreset.
  ///
  /// In en, this message translates to:
  /// **'Grey'**
  String get greyPreset;

  /// No description provided for @mintPreset.
  ///
  /// In en, this message translates to:
  /// **'Mint'**
  String get mintPreset;

  /// No description provided for @skyPreset.
  ///
  /// In en, this message translates to:
  /// **'Sky'**
  String get skyPreset;

  /// No description provided for @inkPreset.
  ///
  /// In en, this message translates to:
  /// **'Ink'**
  String get inkPreset;

  /// No description provided for @solarizedPreset.
  ///
  /// In en, this message translates to:
  /// **'Solarized'**
  String get solarizedPreset;

  /// No description provided for @nordPreset.
  ///
  /// In en, this message translates to:
  /// **'Nord'**
  String get nordPreset;

  /// No description provided for @font.
  ///
  /// In en, this message translates to:
  /// **'Font'**
  String get font;

  /// No description provided for @systemFont.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get systemFont;

  /// No description provided for @size.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get size;

  /// No description provided for @lineHeight.
  ///
  /// In en, this message translates to:
  /// **'Line height'**
  String get lineHeight;

  /// No description provided for @pageWidth.
  ///
  /// In en, this message translates to:
  /// **'Page width'**
  String get pageWidth;

  /// No description provided for @readerBackground.
  ///
  /// In en, this message translates to:
  /// **'Reading background'**
  String get readerBackground;

  /// No description provided for @textColor.
  ///
  /// In en, this message translates to:
  /// **'Text color'**
  String get textColor;

  /// No description provided for @applyReading.
  ///
  /// In en, this message translates to:
  /// **'Apply to reading'**
  String get applyReading;

  /// No description provided for @hexColor.
  ///
  /// In en, this message translates to:
  /// **'Hex color'**
  String get hexColor;

  /// No description provided for @invalidHexColor.
  ///
  /// In en, this message translates to:
  /// **'Enter six hexadecimal digits (0–9, A–F).'**
  String get invalidHexColor;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @apply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get apply;

  /// No description provided for @newLabel.
  ///
  /// In en, this message translates to:
  /// **'New'**
  String get newLabel;

  /// No description provided for @appearance.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get appearance;

  /// No description provided for @importLabel.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get importLabel;

  /// No description provided for @newDocument.
  ///
  /// In en, this message translates to:
  /// **'New document'**
  String get newDocument;

  /// No description provided for @libraryHero.
  ///
  /// In en, this message translates to:
  /// **'Your library, at your pace.'**
  String get libraryHero;

  /// No description provided for @libraryHeroDescription.
  ///
  /// In en, this message translates to:
  /// **'Read without noise. Write without leaving.'**
  String get libraryHeroDescription;

  /// No description provided for @showLibraryIntro.
  ///
  /// In en, this message translates to:
  /// **'Show the library introduction'**
  String get showLibraryIntro;

  /// No description provided for @showLibraryIntroHint.
  ///
  /// In en, this message translates to:
  /// **'Displays the welcome card on the library home screen in every layout.'**
  String get showLibraryIntroHint;

  /// No description provided for @documentSearch.
  ///
  /// In en, this message translates to:
  /// **'Find in document'**
  String get documentSearch;

  /// No description provided for @documentSearchPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get documentSearchPrevious;

  /// No description provided for @documentSearchNext.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get documentSearchNext;

  /// No description provided for @documentSearchCount.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total} matches'**
  String documentSearchCount(int current, int total);

  /// No description provided for @librarySearch.
  ///
  /// In en, this message translates to:
  /// **'Search…'**
  String get librarySearch;

  /// No description provided for @clearLibrarySearch.
  ///
  /// In en, this message translates to:
  /// **'Clear library search'**
  String get clearLibrarySearch;

  /// No description provided for @moveSelection.
  ///
  /// In en, this message translates to:
  /// **'Move selected items…'**
  String get moveSelection;

  /// No description provided for @searchHint.
  ///
  /// In en, this message translates to:
  /// **'Search by title or content…'**
  String get searchHint;

  /// No description provided for @importFiles.
  ///
  /// In en, this message translates to:
  /// **'Import files'**
  String get importFiles;

  /// No description provided for @importFolder.
  ///
  /// In en, this message translates to:
  /// **'Import folder'**
  String get importFolder;

  /// No description provided for @compatibleFilesOnly.
  ///
  /// In en, this message translates to:
  /// **'Only compatible text and code files will be added.'**
  String get compatibleFilesOnly;

  /// No description provided for @newFolder.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get newFolder;

  /// No description provided for @folderName.
  ///
  /// In en, this message translates to:
  /// **'Folder name'**
  String get folderName;

  /// No description provided for @folderNameHint.
  ///
  /// In en, this message translates to:
  /// **'Books to read'**
  String get folderNameHint;

  /// No description provided for @renameFolder.
  ///
  /// In en, this message translates to:
  /// **'Rename folder'**
  String get renameFolder;

  /// No description provided for @renameDocument.
  ///
  /// In en, this message translates to:
  /// **'Rename file'**
  String get renameDocument;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @actionsLabel.
  ///
  /// In en, this message translates to:
  /// **'Actions'**
  String get actionsLabel;

  /// No description provided for @root.
  ///
  /// In en, this message translates to:
  /// **'Library root'**
  String get root;

  /// No description provided for @expandFolder.
  ///
  /// In en, this message translates to:
  /// **'Show subfolders of {folder}'**
  String expandFolder(String folder);

  /// No description provided for @collapseFolder.
  ///
  /// In en, this message translates to:
  /// **'Hide subfolders of {folder}'**
  String collapseFolder(String folder);

  /// No description provided for @moveTo.
  ///
  /// In en, this message translates to:
  /// **'Move to…'**
  String get moveTo;

  /// No description provided for @moveDocument.
  ///
  /// In en, this message translates to:
  /// **'Move document'**
  String get moveDocument;

  /// No description provided for @openFolder.
  ///
  /// In en, this message translates to:
  /// **'Open folder'**
  String get openFolder;

  /// No description provided for @noCompatibleFiles.
  ///
  /// In en, this message translates to:
  /// **'No compatible files were found in this folder.'**
  String get noCompatibleFiles;

  /// No description provided for @folderCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{no folders} =1{1 folder} other{{count} folders}}'**
  String folderCount(int count);

  /// No description provided for @folderContents.
  ///
  /// In en, this message translates to:
  /// **'{files, plural, =1{1 file} other{{files} files}} · {folders, plural, =1{1 folder} other{{folders} folders}}'**
  String folderContents(int files, int folders);

  /// No description provided for @folderImported.
  ///
  /// In en, this message translates to:
  /// **'{imported} compatible files imported · {skipped} skipped'**
  String folderImported(int imported, int skipped);

  /// No description provided for @filesImported.
  ///
  /// In en, this message translates to:
  /// **'{imported} files imported · {skipped} skipped'**
  String filesImported(int imported, int skipped);

  /// No description provided for @dropFilesHere.
  ///
  /// In en, this message translates to:
  /// **'Drop files to import'**
  String get dropFilesHere;

  /// No description provided for @dropFilesHint.
  ///
  /// In en, this message translates to:
  /// **'Markdown, text, or code · up to 5 MB per file'**
  String get dropFilesHint;

  /// No description provided for @libraryTitle.
  ///
  /// In en, this message translates to:
  /// **'Library'**
  String get libraryTitle;

  /// No description provided for @results.
  ///
  /// In en, this message translates to:
  /// **'Results'**
  String get results;

  /// No description provided for @fileCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{no files} =1{1 file} other{{count} files}}'**
  String fileCount(int count);

  /// No description provided for @nextReading.
  ///
  /// In en, this message translates to:
  /// **'Your next read starts here'**
  String get nextReading;

  /// No description provided for @nothingFound.
  ///
  /// In en, this message translates to:
  /// **'Nothing found'**
  String get nothingFound;

  /// No description provided for @emptyLibraryHelp.
  ///
  /// In en, this message translates to:
  /// **'Create a Markdown document or import a text file.'**
  String get emptyLibraryHelp;

  /// No description provided for @emptySearchHelp.
  ///
  /// In en, this message translates to:
  /// **'Try another search term.'**
  String get emptySearchHelp;

  /// No description provided for @fileName.
  ///
  /// In en, this message translates to:
  /// **'File name'**
  String get fileName;

  /// No description provided for @fileNameHint.
  ///
  /// In en, this message translates to:
  /// **'My notes'**
  String get fileNameHint;

  /// No description provided for @format.
  ///
  /// In en, this message translates to:
  /// **'Format'**
  String get format;

  /// No description provided for @markdownFormat.
  ///
  /// In en, this message translates to:
  /// **'Markdown (.md)'**
  String get markdownFormat;

  /// No description provided for @plainTextFormat.
  ///
  /// In en, this message translates to:
  /// **'Plain text (.txt)'**
  String get plainTextFormat;

  /// No description provided for @create.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// No description provided for @importedCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file imported.} other{{count} files imported.}}'**
  String importedCount(int count);

  /// No description provided for @importFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not import: {error}'**
  String importFailed(String error);

  /// No description provided for @exported.
  ///
  /// In en, this message translates to:
  /// **'File exported.'**
  String get exported;

  /// No description provided for @exportSelectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not export the selected files.'**
  String get exportSelectionFailed;

  /// No description provided for @exportFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not export: {error}'**
  String exportFailed(String error);

  /// No description provided for @deleteFileQuestion.
  ///
  /// In en, this message translates to:
  /// **'Delete file?'**
  String get deleteFileQuestion;

  /// No description provided for @deleteFileDescription.
  ///
  /// In en, this message translates to:
  /// **'“{filename}” will be removed from the library.'**
  String deleteFileDescription(String filename);

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @favorite.
  ///
  /// In en, this message translates to:
  /// **'Favorite'**
  String get favorite;

  /// No description provided for @unfavorite.
  ///
  /// In en, this message translates to:
  /// **'Remove favorite'**
  String get unfavorite;

  /// No description provided for @exportLabel.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get exportLabel;

  /// No description provided for @emptyDocument.
  ///
  /// In en, this message translates to:
  /// **'Empty document — tap to begin.'**
  String get emptyDocument;

  /// No description provided for @wordCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 word} other{{count} words}}'**
  String wordCount(int count);

  /// No description provided for @now.
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get now;

  /// No description provided for @minutesAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} min ago'**
  String minutesAgo(int count);

  /// No description provided for @hoursAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} h ago'**
  String hoursAgo(int count);

  /// No description provided for @daysAgo.
  ///
  /// In en, this message translates to:
  /// **'{count} d ago'**
  String daysAgo(int count);

  /// No description provided for @documentNotFound.
  ///
  /// In en, this message translates to:
  /// **'Document not found.'**
  String get documentNotFound;

  /// No description provided for @untitled.
  ///
  /// In en, this message translates to:
  /// **'Untitled'**
  String get untitled;

  /// No description provided for @readingSettings.
  ///
  /// In en, this message translates to:
  /// **'Reading settings'**
  String get readingSettings;

  /// No description provided for @readingMode.
  ///
  /// In en, this message translates to:
  /// **'Reading mode'**
  String get readingMode;

  /// No description provided for @editorLabel.
  ///
  /// In en, this message translates to:
  /// **'EDITOR'**
  String get editorLabel;

  /// No description provided for @readingLabel.
  ///
  /// In en, this message translates to:
  /// **'READING'**
  String get readingLabel;

  /// No description provided for @startWriting.
  ///
  /// In en, this message translates to:
  /// **'Start writing…'**
  String get startWriting;

  /// No description provided for @edit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get edit;

  /// No description provided for @preview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get preview;

  /// No description provided for @undoSession.
  ///
  /// In en, this message translates to:
  /// **'Undo · this session only'**
  String get undoSession;

  /// No description provided for @redoSession.
  ///
  /// In en, this message translates to:
  /// **'Redo · this session only'**
  String get redoSession;

  /// No description provided for @heading.
  ///
  /// In en, this message translates to:
  /// **'Heading'**
  String get heading;

  /// No description provided for @bold.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get bold;

  /// No description provided for @italic.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get italic;

  /// No description provided for @quote.
  ///
  /// In en, this message translates to:
  /// **'Quote'**
  String get quote;

  /// No description provided for @list.
  ///
  /// In en, this message translates to:
  /// **'List'**
  String get list;

  /// No description provided for @code.
  ///
  /// In en, this message translates to:
  /// **'Code'**
  String get code;

  /// No description provided for @link.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get link;

  /// No description provided for @horizontalRule.
  ///
  /// In en, this message translates to:
  /// **'Horizontal rule'**
  String get horizontalRule;

  /// No description provided for @textPlaceholder.
  ///
  /// In en, this message translates to:
  /// **'text'**
  String get textPlaceholder;

  /// No description provided for @codePlaceholder.
  ///
  /// In en, this message translates to:
  /// **'code'**
  String get codePlaceholder;

  /// No description provided for @readingMinutes.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 min read} other{{count} min read}}'**
  String readingMinutes(int count);

  /// No description provided for @backToLibrary.
  ///
  /// In en, this message translates to:
  /// **'Back to library'**
  String get backToLibrary;

  /// No description provided for @adjustments.
  ///
  /// In en, this message translates to:
  /// **'Adjustments'**
  String get adjustments;

  /// No description provided for @exitReadingMode.
  ///
  /// In en, this message translates to:
  /// **'Exit reading mode'**
  String get exitReadingMode;

  /// No description provided for @addBookmark.
  ///
  /// In en, this message translates to:
  /// **'Bookmark this spot'**
  String get addBookmark;

  /// No description provided for @bookmarkAdded.
  ///
  /// In en, this message translates to:
  /// **'Bookmark added'**
  String get bookmarkAdded;

  /// No description provided for @bookmarks.
  ///
  /// In en, this message translates to:
  /// **'Bookmarks'**
  String get bookmarks;

  /// No description provided for @bookmarksEmpty.
  ///
  /// In en, this message translates to:
  /// **'No bookmarks yet. Tap the bookmark icon on the reading bar to save where you left off.'**
  String get bookmarksEmpty;

  /// No description provided for @removeBookmark.
  ///
  /// In en, this message translates to:
  /// **'Remove bookmark'**
  String get removeBookmark;

  /// No description provided for @goToBookmark.
  ///
  /// In en, this message translates to:
  /// **'Go to bookmark'**
  String get goToBookmark;

  /// No description provided for @syncSection.
  ///
  /// In en, this message translates to:
  /// **'Sync'**
  String get syncSection;

  /// No description provided for @syncWithServer.
  ///
  /// In en, this message translates to:
  /// **'Sync with the server'**
  String get syncWithServer;

  /// No description provided for @syncWithServerDescription.
  ///
  /// In en, this message translates to:
  /// **'Keeps the library identical on every device that opens this server.'**
  String get syncWithServerDescription;

  /// No description provided for @syncServerAddress.
  ///
  /// In en, this message translates to:
  /// **'Server address'**
  String get syncServerAddress;

  /// No description provided for @syncServerAddressHint.
  ///
  /// In en, this message translates to:
  /// **'Empty: use the address the app was opened from'**
  String get syncServerAddressHint;

  /// No description provided for @syncTestConnection.
  ///
  /// In en, this message translates to:
  /// **'Test connection'**
  String get syncTestConnection;

  /// No description provided for @syncTesting.
  ///
  /// In en, this message translates to:
  /// **'Testing…'**
  String get syncTesting;

  /// No description provided for @syncTestOkSimple.
  ///
  /// In en, this message translates to:
  /// **'Connected. The server responded normally.'**
  String get syncTestOkSimple;

  /// No description provided for @syncTestOk.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Connected. 1 document on the server.} other{Connected. {count} documents on the server.}}'**
  String syncTestOk(int count);

  /// No description provided for @syncTestFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed: {error}'**
  String syncTestFailed(String error);

  /// No description provided for @syncTestErrorMissingAddress.
  ///
  /// In en, this message translates to:
  /// **'Enter the server address'**
  String get syncTestErrorMissingAddress;

  /// No description provided for @syncTestErrorInvalidUrl.
  ///
  /// In en, this message translates to:
  /// **'Invalid URL'**
  String get syncTestErrorInvalidUrl;

  /// No description provided for @syncTestErrorUnexpectedResponse.
  ///
  /// In en, this message translates to:
  /// **'Unexpected response'**
  String get syncTestErrorUnexpectedResponse;

  /// No description provided for @syncTestErrorTimeout.
  ///
  /// In en, this message translates to:
  /// **'Timed out contacting the server'**
  String get syncTestErrorTimeout;

  /// No description provided for @syncOff.
  ///
  /// In en, this message translates to:
  /// **'Sync is off'**
  String get syncOff;

  /// No description provided for @syncNever.
  ///
  /// In en, this message translates to:
  /// **'Not synced yet'**
  String get syncNever;

  /// No description provided for @syncLast.
  ///
  /// In en, this message translates to:
  /// **'Last sync: {time}'**
  String syncLast(String time);

  /// No description provided for @syncDisabledTitle.
  ///
  /// In en, this message translates to:
  /// **'Turn syncing off'**
  String get syncDisabledTitle;

  /// No description provided for @syncDisabledBody.
  ///
  /// In en, this message translates to:
  /// **'From now on this device stops sending and receiving changes. The library that is here stays whole, whatever you choose.\n\nWhat is left to decide is the copy already on the server:\n\n• Keep on server — the copy stays there, untouched. Other devices that sync keep it, and if you turn syncing back on here the two sides merge again.\n\n• Erase from server — the server copy is emptied now. Other devices that sync will receive that deletion and lose those documents too. This device loses nothing.'**
  String get syncDisabledBody;

  /// No description provided for @syncKeepOnServer.
  ///
  /// In en, this message translates to:
  /// **'Keep on server'**
  String get syncKeepOnServer;

  /// No description provided for @syncWipeFromServer.
  ///
  /// In en, this message translates to:
  /// **'Erase from server'**
  String get syncWipeFromServer;

  /// No description provided for @saveFailed.
  ///
  /// In en, this message translates to:
  /// **'The document could not be saved. Your text is still open here.'**
  String get saveFailed;

  /// No description provided for @libraryUnreadable.
  ///
  /// In en, this message translates to:
  /// **'The library saved on this device could not be read. A copy of it was kept and the library was recreated.'**
  String get libraryUnreadable;

  /// No description provided for @syncWipeFailed.
  ///
  /// In en, this message translates to:
  /// **'Syncing is off, but the copy on the server could not be erased. It is still there.'**
  String get syncWipeFailed;

  /// No description provided for @syncWipeDone.
  ///
  /// In en, this message translates to:
  /// **'Server copy erased.'**
  String get syncWipeDone;

  /// No description provided for @syncPullDone.
  ///
  /// In en, this message translates to:
  /// **'Library synced with the server.'**
  String get syncPullDone;

  /// No description provided for @syncPullPartial.
  ///
  /// In en, this message translates to:
  /// **'Sync was partial. Some data could not be synced.'**
  String get syncPullPartial;

  /// No description provided for @syncPullFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server. Your local library is untouched.'**
  String get syncPullFailed;

  /// No description provided for @syncPullDisabled.
  ///
  /// In en, this message translates to:
  /// **'Syncing is off. Turn it on in settings to use this gesture.'**
  String get syncPullDisabled;

  /// No description provided for @deleteFolderTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete “{name}”?'**
  String deleteFolderTitle(String name);

  /// No description provided for @deleteFolderEmptyBody.
  ///
  /// In en, this message translates to:
  /// **'The folder is empty. It will be deleted.'**
  String get deleteFolderEmptyBody;

  /// No description provided for @deleteFolderBody.
  ///
  /// In en, this message translates to:
  /// **'This also deletes {documents, plural, =1{1 document} other{{documents} documents}} and {subfolders, plural, =0{no subfolders} =1{1 subfolder} other{{subfolders} subfolders}}. This cannot be undone.'**
  String deleteFolderBody(int documents, int subfolders);

  /// No description provided for @folderDeleted.
  ///
  /// In en, this message translates to:
  /// **'“{name}” was deleted.'**
  String folderDeleted(String name);

  /// No description provided for @unsupportedBinaryFiles.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file was turned away: it is not text (for example .docx or .pdf).} other{{count} files were turned away: they are not text (for example .docx or .pdf).}}'**
  String unsupportedBinaryFiles(int count);

  /// No description provided for @ttsSection.
  ///
  /// In en, this message translates to:
  /// **'Read aloud'**
  String get ttsSection;

  /// No description provided for @ttsEnable.
  ///
  /// In en, this message translates to:
  /// **'Enable reading aloud'**
  String get ttsEnable;

  /// No description provided for @ttsEnableDescription.
  ///
  /// In en, this message translates to:
  /// **'Adds a listen button to reading mode.'**
  String get ttsEnableDescription;

  /// No description provided for @ttsEngineSystem.
  ///
  /// In en, this message translates to:
  /// **'System voice'**
  String get ttsEngineSystem;

  /// No description provided for @ttsEngineSystemDescription.
  ///
  /// In en, this message translates to:
  /// **'Ultra light: uses the voice Android or your browser already has. Nothing to download, no storage used, works offline.'**
  String get ttsEngineSystemDescription;

  /// No description provided for @ttsEngineNeural.
  ///
  /// In en, this message translates to:
  /// **'On-device neural voice'**
  String get ttsEngineNeural;

  /// No description provided for @ttsEngineNeuralDescription.
  ///
  /// In en, this message translates to:
  /// **'Voices that run offline on the device, without sending text to a server. A voice download is required; performance depends on the model and device.'**
  String get ttsEngineNeuralDescription;

  /// No description provided for @ttsVoice.
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get ttsVoice;

  /// No description provided for @ttsVoiceAuto.
  ///
  /// In en, this message translates to:
  /// **'Choose automatically'**
  String get ttsVoiceAuto;

  /// No description provided for @ttsRate.
  ///
  /// In en, this message translates to:
  /// **'Speed'**
  String get ttsRate;

  /// No description provided for @ttsPitch.
  ///
  /// In en, this message translates to:
  /// **'Pitch'**
  String get ttsPitch;

  /// No description provided for @ttsPreview.
  ///
  /// In en, this message translates to:
  /// **'Play a sample'**
  String get ttsPreview;

  /// No description provided for @ttsPreviewText.
  ///
  /// In en, this message translates to:
  /// **'This is the voice that will read your documents.'**
  String get ttsPreviewText;

  /// No description provided for @ttsNoVoices.
  ///
  /// In en, this message translates to:
  /// **'No voices found on this device.'**
  String get ttsNoVoices;

  /// No description provided for @ttsLoadingVoices.
  ///
  /// In en, this message translates to:
  /// **'Looking for voices…'**
  String get ttsLoadingVoices;

  /// No description provided for @ttsPreparing.
  ///
  /// In en, this message translates to:
  /// **'Preparing the voice…'**
  String get ttsPreparing;

  /// No description provided for @ttsListen.
  ///
  /// In en, this message translates to:
  /// **'Listen'**
  String get ttsListen;

  /// No description provided for @ttsChooseChapter.
  ///
  /// In en, this message translates to:
  /// **'Listen from'**
  String get ttsChooseChapter;

  /// No description provided for @ttsWholeDocument.
  ///
  /// In en, this message translates to:
  /// **'Read the whole document'**
  String get ttsWholeDocument;

  /// No description provided for @ttsNoChapters.
  ///
  /// In en, this message translates to:
  /// **'This document has no chapters (#/##), so you can listen to all of it.'**
  String get ttsNoChapters;

  /// No description provided for @ttsChapterCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 chapter} other{{count} chapters}}'**
  String ttsChapterCount(int count);

  /// No description provided for @ttsFromHere.
  ///
  /// In en, this message translates to:
  /// **'Start where I left off'**
  String get ttsFromHere;

  /// No description provided for @ttsStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get ttsStop;

  /// No description provided for @ttsPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get ttsPause;

  /// No description provided for @ttsResume.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get ttsResume;

  /// No description provided for @ttsPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous passage'**
  String get ttsPrevious;

  /// No description provided for @ttsNext.
  ///
  /// In en, this message translates to:
  /// **'Next passage'**
  String get ttsNext;

  /// No description provided for @ttsLanguageUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The active voice model does not support the selected language.'**
  String get ttsLanguageUnavailable;

  /// No description provided for @ttsFailed.
  ///
  /// In en, this message translates to:
  /// **'Reading aloud failed: {error}'**
  String ttsFailed(String error);

  /// No description provided for @ttsNothingToRead.
  ///
  /// In en, this message translates to:
  /// **'There is no text to read in this part.'**
  String get ttsNothingToRead;

  /// No description provided for @ttsProgress.
  ///
  /// In en, this message translates to:
  /// **'{current} of {total}'**
  String ttsProgress(int current, int total);

  /// No description provided for @viewerSource.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get viewerSource;

  /// No description provided for @viewerPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get viewerPreview;

  /// No description provided for @appearanceSection.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearanceSection;

  /// No description provided for @editSectionPosition.
  ///
  /// In en, this message translates to:
  /// **'{current}/{total}'**
  String editSectionPosition(int current, int total);

  /// No description provided for @editSectionHint.
  ///
  /// In en, this message translates to:
  /// **'Large document: the editor loads one part at a time so typing stays fast. The whole document is still saved, and reading mode shows all of it.'**
  String get editSectionHint;

  /// No description provided for @editSectionPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous part'**
  String get editSectionPrevious;

  /// No description provided for @editSectionNext.
  ///
  /// In en, this message translates to:
  /// **'Next part'**
  String get editSectionNext;

  /// No description provided for @editSectionChoose.
  ///
  /// In en, this message translates to:
  /// **'Choose part'**
  String get editSectionChoose;

  /// No description provided for @editWholeDocument.
  ///
  /// In en, this message translates to:
  /// **'Turn off editing by chapter (applies to every document)'**
  String get editWholeDocument;

  /// No description provided for @editSectionPart.
  ///
  /// In en, this message translates to:
  /// **'Part {number}'**
  String editSectionPart(String number);

  /// No description provided for @ttsEngineNeuralUnavailableWeb.
  ///
  /// In en, this message translates to:
  /// **'Local neural voices require the native app. In the browser, use the system voice or remote speech.'**
  String get ttsEngineNeuralUnavailableWeb;

  /// No description provided for @ttsManageVoices.
  ///
  /// In en, this message translates to:
  /// **'Download voices'**
  String get ttsManageVoices;

  /// No description provided for @ttsVoicesTitle.
  ///
  /// In en, this message translates to:
  /// **'Voices'**
  String get ttsVoicesTitle;

  /// No description provided for @ttsVoicesDescription.
  ///
  /// In en, this message translates to:
  /// **'Download optional models for offline listening. Remove them at any time.'**
  String get ttsVoicesDescription;

  /// No description provided for @ttsVoiceInstall.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get ttsVoiceInstall;

  /// No description provided for @ttsVoiceRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get ttsVoiceRemove;

  /// No description provided for @ttsVoiceInstalled.
  ///
  /// In en, this message translates to:
  /// **'Installed'**
  String get ttsVoiceInstalled;

  /// No description provided for @ttsVoiceUse.
  ///
  /// In en, this message translates to:
  /// **'Use'**
  String get ttsVoiceUse;

  /// No description provided for @ttsVoiceInUse.
  ///
  /// In en, this message translates to:
  /// **'In use'**
  String get ttsVoiceInUse;

  /// No description provided for @ttsVoiceDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading… {percent}%'**
  String ttsVoiceDownloading(int percent);

  /// No description provided for @ttsVoiceCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get ttsVoiceCancel;

  /// No description provided for @ttsVoiceSize.
  ///
  /// In en, this message translates to:
  /// **'{size} MB'**
  String ttsVoiceSize(int size);

  /// No description provided for @ttsVoiceInstallFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not download the voice: {error}'**
  String ttsVoiceInstallFailed(String error);

  /// No description provided for @ttsVoiceRemoveConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove “{name}”? The files leave the device and can be downloaded again later.'**
  String ttsVoiceRemoveConfirm(String name);

  /// No description provided for @ttsVoiceHeavy.
  ///
  /// In en, this message translates to:
  /// **'Large model: needs plenty of space and memory. On a weaker phone, prefer the Piper voices.'**
  String get ttsVoiceHeavy;

  /// No description provided for @ttsNoNeuralVoice.
  ///
  /// In en, this message translates to:
  /// **'No neural voice installed yet.'**
  String get ttsNoNeuralVoice;

  /// No description provided for @ttsTierLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get ttsTierLight;

  /// No description provided for @ttsTierBest.
  ///
  /// In en, this message translates to:
  /// **'Multilingual'**
  String get ttsTierBest;

  /// No description provided for @ttsTierLightHint.
  ///
  /// In en, this message translates to:
  /// **'Piper · smaller models with lower memory use'**
  String get ttsTierLightHint;

  /// No description provided for @ttsTierBestHint.
  ///
  /// In en, this message translates to:
  /// **'Kokoro · one model with several voices and languages; needs more space and memory'**
  String get ttsTierBestHint;

  /// No description provided for @ttsFellBackToSystem.
  ///
  /// In en, this message translates to:
  /// **'The selected voice could not be used; reading with the system voice.'**
  String get ttsFellBackToSystem;

  /// No description provided for @ttsVoiceQueued.
  ///
  /// In en, this message translates to:
  /// **'Queued…'**
  String get ttsVoiceQueued;

  /// No description provided for @ttsVoiceCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 voice} other{{count} voices}}'**
  String ttsVoiceCount(int count);

  /// No description provided for @unsavedTitle.
  ///
  /// In en, this message translates to:
  /// **'Leave without saving?'**
  String get unsavedTitle;

  /// No description provided for @unsavedBody.
  ///
  /// In en, this message translates to:
  /// **'You changed something here and have not saved it.'**
  String get unsavedBody;

  /// No description provided for @unsavedSaveAndLeave.
  ///
  /// In en, this message translates to:
  /// **'Save and leave'**
  String get unsavedSaveAndLeave;

  /// No description provided for @unsavedDiscard.
  ///
  /// In en, this message translates to:
  /// **'Leave without saving'**
  String get unsavedDiscard;

  /// No description provided for @interfaceScale.
  ///
  /// In en, this message translates to:
  /// **'Interface size'**
  String get interfaceScale;

  /// No description provided for @interfaceScaleDescription.
  ///
  /// In en, this message translates to:
  /// **'Makes everything bigger or smaller: text, buttons and spacing.'**
  String get interfaceScaleDescription;

  /// No description provided for @interfaceScaleReset.
  ///
  /// In en, this message translates to:
  /// **'Back to default'**
  String get interfaceScaleReset;

  /// No description provided for @updateSection.
  ///
  /// In en, this message translates to:
  /// **'Updates'**
  String get updateSection;

  /// No description provided for @updateCheckAutomatically.
  ///
  /// In en, this message translates to:
  /// **'Check for updates on launch'**
  String get updateCheckAutomatically;

  /// No description provided for @updateCheckAutomaticallyDescription.
  ///
  /// In en, this message translates to:
  /// **'Asks GitHub releases when there is internet. Nothing is downloaded on its own.'**
  String get updateCheckAutomaticallyDescription;

  /// No description provided for @updateAvailable.
  ///
  /// In en, this message translates to:
  /// **'Sépia {version} available'**
  String updateAvailable(String version);

  /// No description provided for @updateCurrent.
  ///
  /// In en, this message translates to:
  /// **'You are on {version}, the latest.'**
  String updateCurrent(String version);

  /// No description provided for @updateCheckNow.
  ///
  /// In en, this message translates to:
  /// **'Check now'**
  String get updateCheckNow;

  /// No description provided for @updateChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking…'**
  String get updateChecking;

  /// No description provided for @updateFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not check for updates: {error}'**
  String updateFailed(String error);

  /// No description provided for @updateOpen.
  ///
  /// In en, this message translates to:
  /// **'View the release'**
  String get updateOpen;

  /// No description provided for @updateDownload.
  ///
  /// In en, this message translates to:
  /// **'Download APK'**
  String get updateDownload;

  /// No description provided for @updateLater.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get updateLater;

  /// No description provided for @updateWebHint.
  ///
  /// In en, this message translates to:
  /// **'This is the web build: the server hosting it is what updates.'**
  String get updateWebHint;

  /// No description provided for @updateNotes.
  ///
  /// In en, this message translates to:
  /// **'What\'s new'**
  String get updateNotes;

  /// No description provided for @voiceDownloadRunning.
  ///
  /// In en, this message translates to:
  /// **'Downloading {name} · {percent}%'**
  String voiceDownloadRunning(String name, int percent);

  /// No description provided for @voiceDownloadQueued.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 more queued} other{{count} more queued}}'**
  String voiceDownloadQueued(int count);

  /// No description provided for @voiceDownloadBackgroundHint.
  ///
  /// In en, this message translates to:
  /// **'You can close settings: the download keeps going while the app is open.'**
  String get voiceDownloadBackgroundHint;

  /// No description provided for @updateOpenFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the link. It is: {url}'**
  String updateOpenFailed(String url);

  /// No description provided for @updateInstalled.
  ///
  /// In en, this message translates to:
  /// **'Version {version} installed.'**
  String updateInstalled(String version);

  /// No description provided for @chapterNavigation.
  ///
  /// In en, this message translates to:
  /// **'Chapters'**
  String get chapterNavigation;

  /// No description provided for @chapterNavigationHere.
  ///
  /// In en, this message translates to:
  /// **'Continue reading here'**
  String get chapterNavigationHere;

  /// No description provided for @chapterSeparatorToggle.
  ///
  /// In en, this message translates to:
  /// **'Edit by chapter'**
  String get chapterSeparatorToggle;

  /// No description provided for @clearSelection.
  ///
  /// In en, this message translates to:
  /// **'Clear selection'**
  String get clearSelection;

  /// No description provided for @selectionCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 selected} other{{count} selected}}'**
  String selectionCount(int count);

  /// No description provided for @deleteSelectionTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete the selected items?'**
  String get deleteSelectionTitle;

  /// No description provided for @deleteSelectionBody.
  ///
  /// In en, this message translates to:
  /// **'This removes {documents, plural, =0{no documents} =1{1 document} other{{documents} documents}} and {folders, plural, =0{no folders} =1{1 folder} other{{folders} folders}}, along with everything the folders hold. It cannot be undone.'**
  String deleteSelectionBody(int documents, int folders);

  /// No description provided for @exportedCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{Nothing to export.} =1{1 file exported.} other{{count} files exported.}}'**
  String exportedCount(int count);

  /// No description provided for @libraryLayout.
  ///
  /// In en, this message translates to:
  /// **'Library layout'**
  String get libraryLayout;

  /// No description provided for @layoutStandard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get layoutStandard;

  /// No description provided for @layoutGrid.
  ///
  /// In en, this message translates to:
  /// **'Compact grid'**
  String get layoutGrid;

  /// No description provided for @layoutList.
  ///
  /// In en, this message translates to:
  /// **'Compact list'**
  String get layoutList;

  /// No description provided for @librarySort.
  ///
  /// In en, this message translates to:
  /// **'Sort library'**
  String get librarySort;

  /// No description provided for @sortRecent.
  ///
  /// In en, this message translates to:
  /// **'Recent (favourites first)'**
  String get sortRecent;

  /// No description provided for @sortName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get sortName;

  /// No description provided for @sortCreated.
  ///
  /// In en, this message translates to:
  /// **'Creation date'**
  String get sortCreated;

  /// No description provided for @sortEdited.
  ///
  /// In en, this message translates to:
  /// **'Last edited'**
  String get sortEdited;

  /// No description provided for @sortOpened.
  ///
  /// In en, this message translates to:
  /// **'Last opened'**
  String get sortOpened;

  /// No description provided for @sortSize.
  ///
  /// In en, this message translates to:
  /// **'Size'**
  String get sortSize;

  /// No description provided for @sortType.
  ///
  /// In en, this message translates to:
  /// **'File type'**
  String get sortType;

  /// No description provided for @sortAscending.
  ///
  /// In en, this message translates to:
  /// **'Ascending'**
  String get sortAscending;

  /// No description provided for @sortDescending.
  ///
  /// In en, this message translates to:
  /// **'Descending'**
  String get sortDescending;

  /// No description provided for @keepScreenOn.
  ///
  /// In en, this message translates to:
  /// **'Keep screen on while reading'**
  String get keepScreenOn;

  /// No description provided for @keepScreenOnHint.
  ///
  /// In en, this message translates to:
  /// **'Prevents automatic screen sleep while the reader is open.'**
  String get keepScreenOnHint;

  /// No description provided for @customTheme.
  ///
  /// In en, this message translates to:
  /// **'Custom'**
  String get customTheme;

  /// No description provided for @editMyColors.
  ///
  /// In en, this message translates to:
  /// **'Edit my colors'**
  String get editMyColors;

  /// No description provided for @charcoalPreset.
  ///
  /// In en, this message translates to:
  /// **'Charcoal'**
  String get charcoalPreset;

  /// No description provided for @rosePreset.
  ///
  /// In en, this message translates to:
  /// **'Soft rose'**
  String get rosePreset;

  /// No description provided for @olivePreset.
  ///
  /// In en, this message translates to:
  /// **'Olive'**
  String get olivePreset;

  /// No description provided for @importFont.
  ///
  /// In en, this message translates to:
  /// **'Import font (.ttf / .otf)'**
  String get importFont;

  /// No description provided for @importFontHint.
  ///
  /// In en, this message translates to:
  /// **'Use fonts you have permission to use, such as Bookerly, Georgia or Michelangelus. Saved on this device only.'**
  String get importFontHint;

  /// No description provided for @fontImportError.
  ///
  /// In en, this message translates to:
  /// **'Could not load this font (5 MB limit).'**
  String get fontImportError;

  /// No description provided for @copyDocument.
  ///
  /// In en, this message translates to:
  /// **'Copy entire document'**
  String get copyDocument;

  /// No description provided for @copiedDocument.
  ///
  /// In en, this message translates to:
  /// **'Document copied'**
  String get copiedDocument;

  /// No description provided for @copyFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not copy. Try exporting the file.'**
  String get copyFailed;

  /// No description provided for @serverToken.
  ///
  /// In en, this message translates to:
  /// **'Server token (optional)'**
  String get serverToken;

  /// No description provided for @cliEnabled.
  ///
  /// In en, this message translates to:
  /// **'Allow CLI access'**
  String get cliEnabled;

  /// No description provided for @serverConfigError.
  ///
  /// In en, this message translates to:
  /// **'Could not access server settings. Check the address, token and server version (2.5 required).'**
  String get serverConfigError;

  /// No description provided for @saveCustomTheme.
  ///
  /// In en, this message translates to:
  /// **'Save as custom theme'**
  String get saveCustomTheme;

  /// No description provided for @serverAccessRefresh.
  ///
  /// In en, this message translates to:
  /// **'Check terminal access'**
  String get serverAccessRefresh;

  /// No description provided for @removeImportedFont.
  ///
  /// In en, this message translates to:
  /// **'Remove imported font'**
  String get removeImportedFont;

  /// No description provided for @ttsSpeechSettings.
  ///
  /// In en, this message translates to:
  /// **'Speech settings'**
  String get ttsSpeechSettings;

  /// No description provided for @readingVoiceInherit.
  ///
  /// In en, this message translates to:
  /// **'Use global voice settings'**
  String get readingVoiceInherit;

  /// No description provided for @readingVoiceBackend.
  ///
  /// In en, this message translates to:
  /// **'Speech engine'**
  String get readingVoiceBackend;

  /// No description provided for @readingVoiceHint.
  ///
  /// In en, this message translates to:
  /// **'Voice, speed and pitch for this document on this device. Changing a setting creates an override.'**
  String get readingVoiceHint;

  /// No description provided for @ttsSpeechSettingsHint.
  ///
  /// In en, this message translates to:
  /// **'Applying restarts the current passage with the new settings. Paused playback stays paused.'**
  String get ttsSpeechSettingsHint;

  /// No description provided for @ttsNeuralPitchHint.
  ///
  /// In en, this message translates to:
  /// **'This engine does not support pitch adjustment. You can adjust the speed.'**
  String get ttsNeuralPitchHint;

  /// No description provided for @ttsSpeechTitle.
  ///
  /// In en, this message translates to:
  /// **'Voice & pace'**
  String get ttsSpeechTitle;

  /// No description provided for @ttsTierSupertonic.
  ///
  /// In en, this message translates to:
  /// **'Supertonic'**
  String get ttsTierSupertonic;

  /// No description provided for @ttsTierSupertonicHint.
  ///
  /// In en, this message translates to:
  /// **'Natural voices · version 2 needs less processing; version 3 offers more languages'**
  String get ttsTierSupertonicHint;

  /// No description provided for @ttsSupertonicInt8PackHint.
  ///
  /// In en, this message translates to:
  /// **'Quantized INT8 model · M1, M2, F1 and F2'**
  String get ttsSupertonicInt8PackHint;

  /// No description provided for @ttsSupertonicPackHint.
  ///
  /// In en, this message translates to:
  /// **'Original FP32 model · M1 and M2'**
  String get ttsSupertonicPackHint;

  /// No description provided for @ttsModelLicense.
  ///
  /// In en, this message translates to:
  /// **'Model license'**
  String get ttsModelLicense;

  /// No description provided for @ttsRecommended.
  ///
  /// In en, this message translates to:
  /// **'Recommended'**
  String get ttsRecommended;

  /// No description provided for @remoteTitle.
  ///
  /// In en, this message translates to:
  /// **'Voice outside this device'**
  String get remoteTitle;

  /// No description provided for @remotePrivacy.
  ///
  /// In en, this message translates to:
  /// **'The text being read leaves this device. On your Sépia server it stays with you; a cloud account may incur charges.'**
  String get remotePrivacy;

  /// No description provided for @remoteWhere.
  ///
  /// In en, this message translates to:
  /// **'Where the voice is generated'**
  String get remoteWhere;

  /// No description provided for @remoteSepiaPlain.
  ///
  /// In en, this message translates to:
  /// **'Uses the Sépia server you already sync with. Address and token are filled in when they exist.'**
  String get remoteSepiaPlain;

  /// No description provided for @remoteCloudPlain.
  ///
  /// In en, this message translates to:
  /// **'Reading is sent to the account below. Check the plan before listening to a whole book.'**
  String get remoteCloudPlain;

  /// No description provided for @remoteInstallPortuguese.
  ///
  /// In en, this message translates to:
  /// **'Install Portuguese voices'**
  String get remoteInstallPortuguese;

  /// No description provided for @remoteInstallPortugueseHint.
  ///
  /// In en, this message translates to:
  /// **'Downloads a small model on the server, about 21 MB, and starts using it.'**
  String get remoteInstallPortugueseHint;

  /// No description provided for @remoteAdvanced.
  ///
  /// In en, this message translates to:
  /// **'More options'**
  String get remoteAdvanced;

  /// No description provided for @remoteProvider.
  ///
  /// In en, this message translates to:
  /// **'Provider'**
  String get remoteProvider;

  /// No description provided for @remoteSepiaServer.
  ///
  /// In en, this message translates to:
  /// **'Sépia server'**
  String get remoteSepiaServer;

  /// No description provided for @remoteRegion.
  ///
  /// In en, this message translates to:
  /// **'Azure region'**
  String get remoteRegion;

  /// No description provided for @remoteServerUrl.
  ///
  /// In en, this message translates to:
  /// **'TTS server URL'**
  String get remoteServerUrl;

  /// No description provided for @remoteServerUrlHint.
  ///
  /// In en, this message translates to:
  /// **'Empty: uses your sync server or this page’s origin.'**
  String get remoteServerUrlHint;

  /// No description provided for @remoteServerToken.
  ///
  /// In en, this message translates to:
  /// **'Server token (optional)'**
  String get remoteServerToken;

  /// No description provided for @remoteServerTokenHint.
  ///
  /// In en, this message translates to:
  /// **'Empty: uses the sync token only when inheriting the sync server URL.'**
  String get remoteServerTokenHint;

  /// No description provided for @remoteApiKey.
  ///
  /// In en, this message translates to:
  /// **'API key'**
  String get remoteApiKey;

  /// No description provided for @remoteVoiceId.
  ///
  /// In en, this message translates to:
  /// **'Voice ID'**
  String get remoteVoiceId;

  /// No description provided for @remoteModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get remoteModel;

  /// No description provided for @remoteConsent.
  ///
  /// In en, this message translates to:
  /// **'Allow reading passages to be sent to this destination'**
  String get remoteConsent;

  /// No description provided for @remotePrefetch.
  ///
  /// In en, this message translates to:
  /// **'Prepare the next passage'**
  String get remotePrefetch;

  /// No description provided for @remotePrefetchHint.
  ///
  /// In en, this message translates to:
  /// **'May use quota even if you pause or skip. Off by default.'**
  String get remotePrefetchHint;

  /// No description provided for @remoteLoadVoices.
  ///
  /// In en, this message translates to:
  /// **'Connect and list voices'**
  String get remoteLoadVoices;

  /// No description provided for @remoteManualVoice.
  ///
  /// In en, this message translates to:
  /// **'Enter a voice ID manually'**
  String get remoteManualVoice;

  /// No description provided for @remoteRefreshVoices.
  ///
  /// In en, this message translates to:
  /// **'Refresh voice list'**
  String get remoteRefreshVoices;

  /// No description provided for @remoteVoiceListHint.
  ///
  /// In en, this message translates to:
  /// **'Connect to load voices for this provider.'**
  String get remoteVoiceListHint;

  /// No description provided for @serverVoiceModels.
  ///
  /// In en, this message translates to:
  /// **'Voices on the server'**
  String get serverVoiceModels;

  /// No description provided for @serverVoiceModelsHint.
  ///
  /// In en, this message translates to:
  /// **'Pick a voice. If it is not on the server yet, Sépia downloads it and switches to it.'**
  String get serverVoiceModelsHint;

  /// No description provided for @serverVoiceModelsError.
  ///
  /// In en, this message translates to:
  /// **'Could not open the model catalog. Check the address, token and server version.'**
  String get serverVoiceModelsError;

  /// No description provided for @serverVoiceRuntime.
  ///
  /// In en, this message translates to:
  /// **'Preparing the server dependencies…'**
  String get serverVoiceRuntime;

  /// No description provided for @serverVoiceDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading and verifying the model…'**
  String get serverVoiceDownloading;

  /// No description provided for @serverVoiceNeedsEspeak.
  ///
  /// In en, this message translates to:
  /// **'Install eSpeak NG on the server to use this model.'**
  String get serverVoiceNeedsEspeak;

  /// No description provided for @serverVoiceInstallFailed.
  ///
  /// In en, this message translates to:
  /// **'The download or setup failed. Try again or see the server installation log.'**
  String get serverVoiceInstallFailed;

  /// No description provided for @serverVoiceDisable.
  ///
  /// In en, this message translates to:
  /// **'Turn off speech on the server'**
  String get serverVoiceDisable;

  /// No description provided for @serverVoiceActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get serverVoiceActive;

  /// No description provided for @serverVoiceInstalled.
  ///
  /// In en, this message translates to:
  /// **'Installed'**
  String get serverVoiceInstalled;

  /// No description provided for @serverVoiceUse.
  ///
  /// In en, this message translates to:
  /// **'Use model'**
  String get serverVoiceUse;

  /// No description provided for @serverVoiceInstall.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get serverVoiceInstall;

  /// No description provided for @serverVoiceRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove model'**
  String get serverVoiceRemove;

  /// No description provided for @serverVoiceRemoveHint.
  ///
  /// In en, this message translates to:
  /// **'The model files will be deleted from the server. You can download them again later.'**
  String get serverVoiceRemoveHint;

  /// No description provided for @serverVoiceRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get serverVoiceRetry;

  /// No description provided for @remoteSessionOnly.
  ///
  /// In en, this message translates to:
  /// **'In the browser, this configuration and key last only for this session.'**
  String get remoteSessionOnly;

  /// No description provided for @remoteSecureStorage.
  ///
  /// In en, this message translates to:
  /// **'Configuration and key are kept in the device’s secure storage, outside the library and sync.'**
  String get remoteSecureStorage;

  /// No description provided for @remoteSetupGuide.
  ///
  /// In en, this message translates to:
  /// **'Server setup guide'**
  String get remoteSetupGuide;

  /// No description provided for @remotePricing.
  ///
  /// In en, this message translates to:
  /// **'Provider plans, quotas and terms'**
  String get remotePricing;

  /// No description provided for @remoteForget.
  ///
  /// In en, this message translates to:
  /// **'Delete this device’s remote configuration'**
  String get remoteForget;

  /// No description provided for @remoteStorageError.
  ///
  /// In en, this message translates to:
  /// **'Could not access secure storage. Check the system keyring and try again.'**
  String get remoteStorageError;

  /// No description provided for @remoteConnectionError.
  ///
  /// In en, this message translates to:
  /// **'Could not connect or obtain valid audio. Check the region, URL, voice and model.'**
  String get remoteConnectionError;

  /// No description provided for @remoteAuthenticationError.
  ///
  /// In en, this message translates to:
  /// **'Check the key or token and your account permissions.'**
  String get remoteAuthenticationError;

  /// No description provided for @remoteQuotaError.
  ///
  /// In en, this message translates to:
  /// **'Quota or request limit reached, or the server is busy. Try again later.'**
  String get remoteQuotaError;

  /// No description provided for @remoteServerUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Server speech is unavailable. The administrator must install the runtime/model and enable the feature; see the guide.'**
  String get remoteServerUnavailable;

  /// No description provided for @remoteVoiceRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter or select a voice.'**
  String get remoteVoiceRequired;

  /// No description provided for @remoteShowKey.
  ///
  /// In en, this message translates to:
  /// **'Show key'**
  String get remoteShowKey;

  /// No description provided for @remoteHideKey.
  ///
  /// In en, this message translates to:
  /// **'Hide key'**
  String get remoteHideKey;

  /// No description provided for @remoteEngine.
  ///
  /// In en, this message translates to:
  /// **'API or server voice'**
  String get remoteEngine;

  /// No description provided for @remoteEngineHint.
  ///
  /// In en, this message translates to:
  /// **'Uses the network and moves speech synthesis off the device.'**
  String get remoteEngineHint;

  /// No description provided for @remoteConfigure.
  ///
  /// In en, this message translates to:
  /// **'Configure remote speech'**
  String get remoteConfigure;

  /// No description provided for @remoteEnableServer.
  ///
  /// In en, this message translates to:
  /// **'Enable server speech'**
  String get remoteEnableServer;

  /// No description provided for @remoteElevenLanguageHint.
  ///
  /// In en, this message translates to:
  /// **'Multilingual v2 detects the language from the text. Other models receive this language when supported.'**
  String get remoteElevenLanguageHint;

  /// No description provided for @summaryAction.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get summaryAction;

  /// No description provided for @summaryTitle.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get summaryTitle;

  /// No description provided for @summaryEmpty.
  ///
  /// In en, this message translates to:
  /// **'This document has no summary yet.'**
  String get summaryEmpty;

  /// No description provided for @summaryGenerate.
  ///
  /// In en, this message translates to:
  /// **'Generate summary'**
  String get summaryGenerate;

  /// No description provided for @summaryRegenerate.
  ///
  /// In en, this message translates to:
  /// **'Generate again'**
  String get summaryRegenerate;

  /// No description provided for @summaryRegenerateConfirm.
  ///
  /// In en, this message translates to:
  /// **'Generate a new summary? The document will be sent to the AI again and the saved summary replaced.'**
  String get summaryRegenerateConfirm;

  /// No description provided for @summaryDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete summary'**
  String get summaryDelete;

  /// No description provided for @summaryDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this document\'s saved summary?'**
  String get summaryDeleteConfirm;

  /// No description provided for @summaryCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get summaryCopy;

  /// No description provided for @summaryCopied.
  ///
  /// In en, this message translates to:
  /// **'Summary copied'**
  String get summaryCopied;

  /// No description provided for @summaryGenerating.
  ///
  /// In en, this message translates to:
  /// **'Generating summary…'**
  String get summaryGenerating;

  /// No description provided for @summaryGeneratingPart.
  ///
  /// In en, this message translates to:
  /// **'Generating summary… part {done} of {total}'**
  String summaryGeneratingPart(int done, int total);

  /// No description provided for @summaryCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get summaryCancel;

  /// No description provided for @summaryStale.
  ///
  /// In en, this message translates to:
  /// **'The document changed after this summary was generated.'**
  String get summaryStale;

  /// No description provided for @summaryMeta.
  ///
  /// In en, this message translates to:
  /// **'{model} · {locale} · {date}'**
  String summaryMeta(String model, String locale, String date);

  /// No description provided for @summaryAiOff.
  ///
  /// In en, this message translates to:
  /// **'Summary AI is off. Turn it on in settings to generate summaries.'**
  String get summaryAiOff;

  /// No description provided for @summaryConfigureAi.
  ///
  /// In en, this message translates to:
  /// **'Configure AI'**
  String get summaryConfigureAi;

  /// No description provided for @summaryDocumentChanged.
  ///
  /// In en, this message translates to:
  /// **'The document changed while generating, so the summary was not saved.'**
  String get summaryDocumentChanged;

  /// No description provided for @summaryErrorNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'Configure the AI and allow sending to generate the summary.'**
  String get summaryErrorNotConfigured;

  /// No description provided for @summaryErrorEmptyDocument.
  ///
  /// In en, this message translates to:
  /// **'The document is empty; there is nothing to summarize.'**
  String get summaryErrorEmptyDocument;

  /// No description provided for @summaryErrorAuthentication.
  ///
  /// In en, this message translates to:
  /// **'The API key was refused. Check the key in the AI settings.'**
  String get summaryErrorAuthentication;

  /// No description provided for @summaryErrorQuota.
  ///
  /// In en, this message translates to:
  /// **'Gemini quota or request limit reached. Try again later.'**
  String get summaryErrorQuota;

  /// No description provided for @summaryErrorNetwork.
  ///
  /// In en, this message translates to:
  /// **'Could not reach Gemini. Check the connection and try again.'**
  String get summaryErrorNetwork;

  /// No description provided for @summaryErrorProvider.
  ///
  /// In en, this message translates to:
  /// **'Gemini refused the request. Try again or check the configured model.'**
  String get summaryErrorProvider;

  /// No description provided for @summaryErrorEmptyResult.
  ///
  /// In en, this message translates to:
  /// **'Gemini returned no summary. Nothing was saved.'**
  String get summaryErrorEmptyResult;

  /// No description provided for @summaryErrorLocalStuck.
  ///
  /// In en, this message translates to:
  /// **'Local generation got stuck. Close and reopen the app to try again.'**
  String get summaryErrorLocalStuck;

  /// No description provided for @summaryQueued.
  ///
  /// In en, this message translates to:
  /// **'Waiting in the queue for the generation ahead of it to finish.'**
  String get summaryQueued;

  /// No description provided for @summaryBatchAction.
  ///
  /// In en, this message translates to:
  /// **'Summarize selected'**
  String get summaryBatchAction;

  /// No description provided for @summaryBatchTitle.
  ///
  /// In en, this message translates to:
  /// **'Summarize several documents'**
  String get summaryBatchTitle;

  /// No description provided for @summaryBatchTotal.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 document in the selection, folders included} other{{count} documents in the selection, folders included}}'**
  String summaryBatchTotal(int count);

  /// No description provided for @summaryBatchNew.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 without a summary — will generate} other{{count} without a summary — will generate}}'**
  String summaryBatchNew(int count);

  /// No description provided for @summaryBatchStaleToggle.
  ///
  /// In en, this message translates to:
  /// **'Regenerate outdated summaries ({count})'**
  String summaryBatchStaleToggle(int count);

  /// No description provided for @summaryBatchStaleOn.
  ///
  /// In en, this message translates to:
  /// **'On: they join this batch.'**
  String get summaryBatchStaleOn;

  /// No description provided for @summaryBatchStaleOff.
  ///
  /// In en, this message translates to:
  /// **'Off: they stay as they are.'**
  String get summaryBatchStaleOff;

  /// No description provided for @summaryBatchSkipUpToDate.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 already up to date — skipped} other{{count} already up to date — skipped}}'**
  String summaryBatchSkipUpToDate(int count);

  /// No description provided for @summaryBatchSkipActive.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 already generating — skipped} other{{count} already generating — skipped}}'**
  String summaryBatchSkipActive(int count);

  /// No description provided for @summaryBatchSkipEmpty.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 empty — skipped, no call spent} other{{count} empty — skipped, no calls spent}}'**
  String summaryBatchSkipEmpty(int count);

  /// No description provided for @summaryBatchGeminiLine.
  ///
  /// In en, this message translates to:
  /// **'Gemini: about {calls, plural, =1{1 API call} other{{calls} API calls}} with your key — one per document, more for very long ones. What it costs depends on the model chosen in the settings.'**
  String summaryBatchGeminiLine(int calls);

  /// No description provided for @summaryBatchLocalLine.
  ///
  /// In en, this message translates to:
  /// **'On this device: about {parts, plural, =1{1 part} other{{parts} parts}} in total, one document at a time. It can take a while and use battery; nothing leaves the device.'**
  String summaryBatchLocalLine(int parts);

  /// No description provided for @summaryBatchCap.
  ///
  /// In en, this message translates to:
  /// **'That would be {count} to generate, above the maximum of {max} per batch. Select fewer documents to continue — nothing was cut from the list.'**
  String summaryBatchCap(int count, int max);

  /// No description provided for @summaryBatchGenerate.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Generate 1 summary} other{Generate {count} summaries}}'**
  String summaryBatchGenerate(int count);

  /// No description provided for @summaryBatchNothing.
  ///
  /// In en, this message translates to:
  /// **'Nothing to generate in this selection.'**
  String get summaryBatchNothing;

  /// No description provided for @summaryBatchTooLarge.
  ///
  /// In en, this message translates to:
  /// **'Selection too large to classify here without freezing the screen. Select fewer documents to continue — nothing was cut from the list.'**
  String get summaryBatchTooLarge;

  /// No description provided for @summaryBatchTooLargeNewOnly.
  ///
  /// In en, this message translates to:
  /// **'Selection too large to classify everything here without freezing the screen. With outdated summaries off, the new documents generate and the rest stays as it is — nothing was cut from the list.'**
  String get summaryBatchTooLargeNewOnly;

  /// No description provided for @summaryBatchStaleToggleUnknown.
  ///
  /// In en, this message translates to:
  /// **'Regenerate outdated summaries'**
  String get summaryBatchStaleToggleUnknown;

  /// No description provided for @summaryBatchDetailMore.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{+1 document in this batch} other{+{count} documents in this batch}}'**
  String summaryBatchDetailMore(int count);

  /// No description provided for @summaryBatchNoKey.
  ///
  /// In en, this message translates to:
  /// **'Gemini is chosen, but the API key is missing.'**
  String get summaryBatchNoKey;

  /// No description provided for @summaryBatchNoConsent.
  ///
  /// In en, this message translates to:
  /// **'Sending the documents to Google (Gemini) still needs your permission.'**
  String get summaryBatchNoConsent;

  /// No description provided for @summaryBatchLocalMissing.
  ///
  /// In en, this message translates to:
  /// **'The on-device model has not been downloaded on this device yet.'**
  String get summaryBatchLocalMissing;

  /// No description provided for @summaryBatchAlreadyRunning.
  ///
  /// In en, this message translates to:
  /// **'A batch of summaries is already running. One at a time, so the queue stays predictable.'**
  String get summaryBatchAlreadyRunning;

  /// No description provided for @summaryBatchOpenDetail.
  ///
  /// In en, this message translates to:
  /// **'See the running batch'**
  String get summaryBatchOpenDetail;

  /// No description provided for @summaryBatchDetailTitle.
  ///
  /// In en, this message translates to:
  /// **'Summaries in a batch'**
  String get summaryBatchDetailTitle;

  /// No description provided for @summaryBatchProgress.
  ///
  /// In en, this message translates to:
  /// **'{done} of {total} ready'**
  String summaryBatchProgress(int done, int total);

  /// No description provided for @summaryBatchQueued.
  ///
  /// In en, this message translates to:
  /// **'In the queue'**
  String get summaryBatchQueued;

  /// No description provided for @summaryBatchRunning.
  ///
  /// In en, this message translates to:
  /// **'Generating…'**
  String get summaryBatchRunning;

  /// No description provided for @summaryBatchRunningPart.
  ///
  /// In en, this message translates to:
  /// **'Generating · part {done} of {total}'**
  String summaryBatchRunningPart(int done, int total);

  /// No description provided for @summaryBatchDone.
  ///
  /// In en, this message translates to:
  /// **'Ready'**
  String get summaryBatchDone;

  /// No description provided for @summaryBatchFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get summaryBatchFailed;

  /// No description provided for @summaryBatchCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get summaryBatchCancelled;

  /// No description provided for @summaryBatchSkippedUpToDate.
  ///
  /// In en, this message translates to:
  /// **'Skipped · already up to date'**
  String get summaryBatchSkippedUpToDate;

  /// No description provided for @summaryBatchSkippedStale.
  ///
  /// In en, this message translates to:
  /// **'Skipped · outdated, left as it is'**
  String get summaryBatchSkippedStale;

  /// No description provided for @summaryBatchSkippedActive.
  ///
  /// In en, this message translates to:
  /// **'Skipped · already generating'**
  String get summaryBatchSkippedActive;

  /// No description provided for @summaryBatchSkippedEmpty.
  ///
  /// In en, this message translates to:
  /// **'Skipped · empty document'**
  String get summaryBatchSkippedEmpty;

  /// No description provided for @summaryBatchSkippedUnclassified.
  ///
  /// In en, this message translates to:
  /// **'Skipped · selection too large to classify'**
  String get summaryBatchSkippedUnclassified;

  /// No description provided for @summaryBatchCancelBatch.
  ///
  /// In en, this message translates to:
  /// **'Cancel batch'**
  String get summaryBatchCancelBatch;

  /// No description provided for @summaryBatchCancelOne.
  ///
  /// In en, this message translates to:
  /// **'Cancel this summary'**
  String get summaryBatchCancelOne;

  /// No description provided for @summaryBatchRetryFailed.
  ///
  /// In en, this message translates to:
  /// **'Retry the ones that failed ({count})'**
  String summaryBatchRetryFailed(int count);

  /// No description provided for @summaryBatchDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get summaryBatchDismiss;

  /// No description provided for @summaryBatchStopped.
  ///
  /// In en, this message translates to:
  /// **'The batch stopped here so the same failure would not repeat on every remaining document. The ones already ready stay ready.'**
  String get summaryBatchStopped;

  /// No description provided for @summaryBatchCardTitle.
  ///
  /// In en, this message translates to:
  /// **'Summarizing {done} of {total}'**
  String summaryBatchCardTitle(int done, int total);

  /// No description provided for @summaryBatchCardDone.
  ///
  /// In en, this message translates to:
  /// **'Summaries ready'**
  String get summaryBatchCardDone;

  /// No description provided for @summaryBatchCardHint.
  ///
  /// In en, this message translates to:
  /// **'Tap to see the whole batch'**
  String get summaryBatchCardHint;

  /// No description provided for @summaryBatchCardQueuedMore.
  ///
  /// In en, this message translates to:
  /// **'+{count} in the queue · tap to see everything'**
  String summaryBatchCardQueuedMore(int count);

  /// No description provided for @aiSection.
  ///
  /// In en, this message translates to:
  /// **'Summary AI'**
  String get aiSection;

  /// No description provided for @aiSectionDescription.
  ///
  /// In en, this message translates to:
  /// **'Summarizes a document and answers questions about it in a saved chat. Summary and conversation sync with the server; reopening the windows sends nothing.'**
  String get aiSectionDescription;

  /// No description provided for @aiMode.
  ///
  /// In en, this message translates to:
  /// **'Mode'**
  String get aiMode;

  /// No description provided for @aiModeOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get aiModeOff;

  /// No description provided for @aiModeGemini.
  ///
  /// In en, this message translates to:
  /// **'Gemini (cloud)'**
  String get aiModeGemini;

  /// No description provided for @aiGeminiKey.
  ///
  /// In en, this message translates to:
  /// **'Gemini API key'**
  String get aiGeminiKey;

  /// No description provided for @aiGeminiModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get aiGeminiModel;

  /// No description provided for @aiGeminiModelHint.
  ///
  /// In en, this message translates to:
  /// **'Default: the latest stable Flash-Lite when this version shipped.'**
  String get aiGeminiModelHint;

  /// No description provided for @aiGeminiConsent.
  ///
  /// In en, this message translates to:
  /// **'I allow sending content to Google (Gemini) to generate summaries and answer in the document chat'**
  String get aiGeminiConsent;

  /// No description provided for @aiGeminiConsentHint.
  ///
  /// In en, this message translates to:
  /// **'Generating a summary sends the chosen document. In the chat, each question sends the document (or its saved summary), the summaries of other documents you attached as extra context, the conversation history, the referenced passage if any, and your question — including when the question is re-asked automatically after attaching context. A question about a referenced passage sends the passage and its surroundings — and, if the AI asks and you accept, the full document; a general question sends the full document (an oversized document goes as extracts). The full document and attached summaries may be held in Google\'s context cache for up to an hour so following questions reuse them without re-uploading. Nothing is sent just by opening these windows. The key stays in this device\'s secure storage, outside sync.'**
  String get aiGeminiConsentHint;

  /// No description provided for @aiGeminiConsentRenewal.
  ///
  /// In en, this message translates to:
  /// **'You agreed to an earlier version of this text. The new text includes Google\'s context cache (the document held for up to an hour in the chat). For Gemini to work again, read the text above and agree again.'**
  String get aiGeminiConsentRenewal;

  /// No description provided for @aiSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get aiSave;

  /// No description provided for @aiForget.
  ///
  /// In en, this message translates to:
  /// **'Delete this device\'s AI configuration'**
  String get aiForget;

  /// No description provided for @aiKeyRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter the API key to use Gemini.'**
  String get aiKeyRequired;

  /// No description provided for @aiConsentRequired.
  ///
  /// In en, this message translates to:
  /// **'Allow sending to Google to use Gemini.'**
  String get aiConsentRequired;

  /// No description provided for @aiSaved.
  ///
  /// In en, this message translates to:
  /// **'AI configuration saved'**
  String get aiSaved;

  /// No description provided for @aiModeLocal.
  ///
  /// In en, this message translates to:
  /// **'On this device (local)'**
  String get aiModeLocal;

  /// No description provided for @aiLocalModel.
  ///
  /// In en, this message translates to:
  /// **'Local model'**
  String get aiLocalModel;

  /// No description provided for @aiLocalHint.
  ///
  /// In en, this message translates to:
  /// **'The document never leaves the device. The model downloads once and can be deleted anytime. Smaller models are faster but summarize worse.'**
  String get aiLocalHint;

  /// No description provided for @aiLocalInstalled.
  ///
  /// In en, this message translates to:
  /// **'Downloaded on this device'**
  String get aiLocalInstalled;

  /// No description provided for @aiLocalNotInstalled.
  ///
  /// In en, this message translates to:
  /// **'Not downloaded yet'**
  String get aiLocalNotInstalled;

  /// No description provided for @aiLocalDownload.
  ///
  /// In en, this message translates to:
  /// **'Download model'**
  String get aiLocalDownload;

  /// No description provided for @aiLocalDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete downloaded model'**
  String get aiLocalDelete;

  /// No description provided for @aiLocalDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete the downloaded model “{name}” ({size})? The file leaves the device and can be downloaded again later.'**
  String aiLocalDeleteConfirm(String name, String size);

  /// No description provided for @aiLocalDownloading.
  ///
  /// In en, this message translates to:
  /// **'Downloading… {percent}%'**
  String aiLocalDownloading(int percent);

  /// No description provided for @aiLocalDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'The download failed. Downloading again resumes where it stopped.'**
  String get aiLocalDownloadFailed;

  /// No description provided for @aiButton.
  ///
  /// In en, this message translates to:
  /// **'AI'**
  String get aiButton;

  /// No description provided for @aiChatOpen.
  ///
  /// In en, this message translates to:
  /// **'Ask the AI'**
  String get aiChatOpen;

  /// No description provided for @aiChatTitle.
  ///
  /// In en, this message translates to:
  /// **'Chat about the document'**
  String get aiChatTitle;

  /// No description provided for @aiChatEmpty.
  ///
  /// In en, this message translates to:
  /// **'Ask anything about this document. The conversation is saved here and syncs with the server.'**
  String get aiChatEmpty;

  /// No description provided for @aiChatHint.
  ///
  /// In en, this message translates to:
  /// **'Your question…'**
  String get aiChatHint;

  /// No description provided for @aiChatSend.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get aiChatSend;

  /// No description provided for @aiChatExcerpt.
  ///
  /// In en, this message translates to:
  /// **'Referenced passage'**
  String get aiChatExcerpt;

  /// No description provided for @aiChatRemoveExcerpt.
  ///
  /// In en, this message translates to:
  /// **'Remove passage'**
  String get aiChatRemoveExcerpt;

  /// No description provided for @aiChatAttachExcerpt.
  ///
  /// In en, this message translates to:
  /// **'Reference a passage'**
  String get aiChatAttachExcerpt;

  /// No description provided for @aiChatExcerptHint.
  ///
  /// In en, this message translates to:
  /// **'Paste or type the passage…'**
  String get aiChatExcerptHint;

  /// No description provided for @aiChatAskAboutSelection.
  ///
  /// In en, this message translates to:
  /// **'Ask the AI'**
  String get aiChatAskAboutSelection;

  /// No description provided for @aiChatGenerating.
  ///
  /// In en, this message translates to:
  /// **'The AI is answering…'**
  String get aiChatGenerating;

  /// No description provided for @aiChatGeneratingPart.
  ///
  /// In en, this message translates to:
  /// **'The AI is answering… part {done} of {total}'**
  String aiChatGeneratingPart(int done, int total);

  /// No description provided for @aiChatGeneratingSummaries.
  ///
  /// In en, this message translates to:
  /// **'Generating missing summaries… {done} of {total}'**
  String aiChatGeneratingSummaries(int done, int total);

  /// No description provided for @aiChatCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get aiChatCancel;

  /// No description provided for @aiChatRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get aiChatRetry;

  /// No description provided for @aiChatDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete chat'**
  String get aiChatDelete;

  /// No description provided for @aiChatDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete this document\'s saved conversation, including attached context?'**
  String get aiChatDeleteConfirm;

  /// No description provided for @aiChatNeedsContext.
  ///
  /// In en, this message translates to:
  /// **'Send additional context'**
  String get aiChatNeedsContext;

  /// No description provided for @aiChatNeedsContextHint.
  ///
  /// In en, this message translates to:
  /// **'The AI could not find the answer in the current material. You can attach summaries of other documents so it understands the context.'**
  String get aiChatNeedsContextHint;

  /// No description provided for @aiChatNeedsFullDocument.
  ///
  /// In en, this message translates to:
  /// **'Send the full document'**
  String get aiChatNeedsFullDocument;

  /// No description provided for @aiChatNeedsFullDocumentHint.
  ///
  /// In en, this message translates to:
  /// **'The AI could not find the answer in the material it received. You can send the full document so it answers again.'**
  String get aiChatNeedsFullDocumentHint;

  /// No description provided for @aiChatContextTitle.
  ///
  /// In en, this message translates to:
  /// **'Additional context'**
  String get aiChatContextTitle;

  /// No description provided for @aiChatContextDescription.
  ///
  /// In en, this message translates to:
  /// **'Choose documents to attach. What goes to the AI is each one\'s summary, never the full text. If one has no summary yet, it is generated first and saved as that document\'s normal summary.'**
  String get aiChatContextDescription;

  /// No description provided for @aiChatContextHasSummary.
  ///
  /// In en, this message translates to:
  /// **'Saved summary · will be attached'**
  String get aiChatContextHasSummary;

  /// No description provided for @aiChatContextWillGenerate.
  ///
  /// In en, this message translates to:
  /// **'No summary · will be generated and attached'**
  String get aiChatContextWillGenerate;

  /// No description provided for @aiChatContextAlready.
  ///
  /// In en, this message translates to:
  /// **'Already attached to this chat'**
  String get aiChatContextAlready;

  /// No description provided for @aiChatContextAttach.
  ///
  /// In en, this message translates to:
  /// **'Attach summaries'**
  String get aiChatContextAttach;

  /// No description provided for @aiChatContextAttached.
  ///
  /// In en, this message translates to:
  /// **'Summaries attached: {titles}'**
  String aiChatContextAttached(String titles);

  /// No description provided for @aiChatContextOverBudget.
  ///
  /// In en, this message translates to:
  /// **'Did not fit the context limit and was left out (nothing was cut): {titles}'**
  String aiChatContextOverBudget(String titles);

  /// No description provided for @aiChatContextNote.
  ///
  /// In en, this message translates to:
  /// **'Attached context (summaries): {titles}'**
  String aiChatContextNote(String titles);

  /// No description provided for @aiChatAttachedList.
  ///
  /// In en, this message translates to:
  /// **'Attached context'**
  String get aiChatAttachedList;

  /// No description provided for @aiChatAiOff.
  ///
  /// In en, this message translates to:
  /// **'AI is off. Turn it on in settings to ask about the document.'**
  String get aiChatAiOff;

  /// No description provided for @aiChatErrorEmptyDocument.
  ///
  /// In en, this message translates to:
  /// **'The document is empty; there is nothing to ask about.'**
  String get aiChatErrorEmptyDocument;

  /// No description provided for @aiChatErrorGeneric.
  ///
  /// In en, this message translates to:
  /// **'Could not get an answer. Try again.'**
  String get aiChatErrorGeneric;

  /// No description provided for @aiChatCancelled.
  ///
  /// In en, this message translates to:
  /// **'Generation cancelled.'**
  String get aiChatCancelled;

  /// No description provided for @aiChatDocumentChanged.
  ///
  /// In en, this message translates to:
  /// **'The document changed while the answer was being generated, so the answer was not saved. Ask again to answer from the current version.'**
  String get aiChatDocumentChanged;

  /// No description provided for @aiChatContextUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Could not attach because the document was deleted or changed while its summary was being generated: {titles}'**
  String aiChatContextUnavailable(String titles);

  /// No description provided for @aiChatContextDropped.
  ///
  /// In en, this message translates to:
  /// **'These attached summaries did not fit the current provider context and were left out of this answer (they stay attached to the chat): {titles}'**
  String aiChatContextDropped(String titles);

  /// No description provided for @serverUpdateChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking the server…'**
  String get serverUpdateChecking;

  /// No description provided for @serverUpdateCurrent.
  ///
  /// In en, this message translates to:
  /// **'Server on version {version}, the latest.'**
  String serverUpdateCurrent(String version);

  /// No description provided for @serverUpdateAvailable.
  ///
  /// In en, this message translates to:
  /// **'Server on version {version}. {latest} is available.'**
  String serverUpdateAvailable(String version, String latest);

  /// No description provided for @serverUpdateButton.
  ///
  /// In en, this message translates to:
  /// **'Update server'**
  String get serverUpdateButton;

  /// No description provided for @serverUpdateOldServer.
  ///
  /// In en, this message translates to:
  /// **'Server on version {version}. It predates the remote updater: it needs one last manual update before it can update itself from the app.'**
  String serverUpdateOldServer(String version);

  /// No description provided for @serverUpdateNeedsToken.
  ///
  /// In en, this message translates to:
  /// **'Remote updates need the access token configured on the server (SEPIA_TOKEN) and filled in above.'**
  String get serverUpdateNeedsToken;

  /// No description provided for @serverUpdateConfirmTitle.
  ///
  /// In en, this message translates to:
  /// **'Update the server?'**
  String get serverUpdateConfirmTitle;

  /// No description provided for @serverUpdateConfirmBody.
  ///
  /// In en, this message translates to:
  /// **'The server will download version {latest} from the official release, verify its checksum, back up the current version and restart. Your library is not touched. If the new version does not come up, it rolls back on its own.'**
  String serverUpdateConfirmBody(String latest);

  /// No description provided for @serverUpdateWorking.
  ///
  /// In en, this message translates to:
  /// **'Updating the server… it downloads, verifies and restarts.'**
  String get serverUpdateWorking;

  /// No description provided for @serverUpdateRestarting.
  ///
  /// In en, this message translates to:
  /// **'Server restarting; checking the new version answers…'**
  String get serverUpdateRestarting;

  /// No description provided for @serverUpdateDone.
  ///
  /// In en, this message translates to:
  /// **'Server updated to version {version}.'**
  String serverUpdateDone(String version);

  /// No description provided for @serverUpdateAuxiliaryWarning.
  ///
  /// In en, this message translates to:
  /// **'The server\'s optional TTS bundle ({names}) is not compatible with this server version, so server voices stay off until that bundle is updated manually. Sync is unaffected.'**
  String serverUpdateAuxiliaryWarning(String names);

  /// No description provided for @serverUpdateUnreachable.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the server to learn its version.'**
  String get serverUpdateUnreachable;

  /// No description provided for @serverUpdateUnauthorized.
  ///
  /// In en, this message translates to:
  /// **'The server refused: check the access token. With no token configured on it, remote updates stay blocked.'**
  String get serverUpdateUnauthorized;

  /// No description provided for @serverUpdateRejected.
  ///
  /// In en, this message translates to:
  /// **'The server refused the update: {error}'**
  String serverUpdateRejected(String error);

  /// No description provided for @serverUpdateTimeout.
  ///
  /// In en, this message translates to:
  /// **'The new version did not answer in time. The server may have rolled back to the previous version on its own; check the version above in a moment.'**
  String get serverUpdateTimeout;

  /// No description provided for @serverUpdateLatestFailed.
  ///
  /// In en, this message translates to:
  /// **'Server on version {version}. Could not check the latest version.'**
  String serverUpdateLatestFailed(String version);
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'pt'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
