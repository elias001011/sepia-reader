import '../models/library_document.dart';
import '../models/library_folder.dart';

/// How the library orders its entries. Stored by [name] in settings, so
/// an unknown value from a newer build falls back to [recent] instead of
/// breaking the library.
enum LibrarySort {
  /// The order the library always had: favourites first, then most
  /// recently edited. The default, so upgrading changes nothing.
  recent,

  /// Title, A–Z.
  name,

  /// Creation date, newest first.
  created,

  /// Last edit, newest first (favourites get no head start here).
  edited,

  /// Last time the document was opened on this device, newest first.
  /// Never-opened documents sit at the end in both directions.
  opened,

  /// Content length, largest first. Characters, not encoded bytes:
  /// encoding every body just to order the grid would tax exactly the
  /// large documents this sort is for, and the two track each other.
  size,

  /// File type (extension), then title.
  type;

  static LibrarySort parse(String? value) => values.firstWhere(
    (sort) => sort.name == value,
    orElse: () => LibrarySort.recent,
  );

  /// The direction picking this field starts in: names and types read
  /// A–Z, dates and sizes start with the biggest/newest.
  bool get naturalAscending => this == name || this == type;
}

/// Accent-folded, number-aware name order: "Água" sorts with the As,
/// not after "Zebra", and "Capítulo 2" comes before "Capítulo 10" —
/// a chapter library in Portuguese reads wrong otherwise.
int compareLibraryNames(String a, String b) {
  String fold(String value) {
    const accents = {
      'à': 'a',
      'á': 'a',
      'â': 'a',
      'ã': 'a',
      'ä': 'a',
      'å': 'a',
      'è': 'e',
      'é': 'e',
      'ê': 'e',
      'ë': 'e',
      'ì': 'i',
      'í': 'i',
      'î': 'i',
      'ï': 'i',
      'ò': 'o',
      'ó': 'o',
      'ô': 'o',
      'õ': 'o',
      'ö': 'o',
      'ù': 'u',
      'ú': 'u',
      'û': 'u',
      'ü': 'u',
      'ç': 'c',
      'ñ': 'n',
      'ý': 'y',
      'ÿ': 'y',
    };
    return value
        .toLowerCase()
        .split('')
        .map((char) => accents[char] ?? char)
        .join();
  }

  final left = fold(a);
  final right = fold(b);
  var i = 0;
  var j = 0;
  bool isDigit(String char) =>
      char.codeUnitAt(0) >= 0x30 && char.codeUnitAt(0) <= 0x39;
  while (i < left.length && j < right.length) {
    final aChar = left[i];
    final bChar = right[j];
    if (isDigit(aChar) && isDigit(bChar)) {
      var iEnd = i;
      while (iEnd < left.length && isDigit(left[iEnd])) {
        iEnd++;
      }
      var jEnd = j;
      while (jEnd < right.length && isDigit(right[jEnd])) {
        jEnd++;
      }
      final aNumber = left.substring(i, iEnd).replaceFirst(RegExp(r'^0+'), '');
      final bNumber = right.substring(j, jEnd).replaceFirst(RegExp(r'^0+'), '');
      if (aNumber.length != bNumber.length) {
        return aNumber.length.compareTo(bNumber.length);
      }
      final byNumber = aNumber.compareTo(bNumber);
      if (byNumber != 0) return byNumber;
      i = iEnd;
      j = jEnd;
      continue;
    }
    final byChar = aChar.compareTo(bChar);
    if (byChar != 0) return byChar;
    i++;
    j++;
  }
  return (left.length - i).compareTo(right.length - j);
}

int _byTitle(LibraryDocument a, LibraryDocument b) {
  final title = compareLibraryNames(a.title, b.title);
  if (title != 0) return title;
  final extension = a.extension.compareTo(b.extension);
  return extension != 0 ? extension : a.id.compareTo(b.id);
}

/// [documents] ordered by [sort], as a new list; the input (often the
/// shared library index) is never mutated. Ties always fall back to
/// title, so the order is stable and deterministic whatever the field.
/// [lastOpened] is this device's opening record, by document id.
List<LibraryDocument> sortLibraryDocuments(
  List<LibraryDocument> documents, {
  required LibrarySort sort,
  required bool ascending,
  Map<String, DateTime> lastOpened = const {},
}) {
  int primary(LibraryDocument a, LibraryDocument b) => switch (sort) {
    // Defined newest/favourite first; ascending flips it whole.
    LibrarySort.recent =>
      a.isFavorite != b.isFavorite
          ? (a.isFavorite ? -1 : 1)
          : b.updatedAt.compareTo(a.updatedAt),
    LibrarySort.name => _byTitle(a, b),
    LibrarySort.created => a.createdAt.compareTo(b.createdAt),
    LibrarySort.edited => a.updatedAt.compareTo(b.updatedAt),
    LibrarySort.opened => 0, // handled below: never-opened stays last
    LibrarySort.size => a.content.length.compareTo(b.content.length),
    LibrarySort.type => a.extension.compareTo(b.extension),
  };
  final sorted = [...documents];
  sorted.sort((a, b) {
    if (sort == LibrarySort.opened) {
      final openedA = lastOpened[a.id];
      final openedB = lastOpened[b.id];
      if (openedA == null || openedB == null) {
        if (openedA == null && openedB == null) return _byTitle(a, b);
        return openedA == null ? 1 : -1;
      }
      final order = openedA.compareTo(openedB);
      if (order != 0) return ascending ? order : -order;
      return _byTitle(a, b);
    }
    final order = primary(a, b);
    if (order != 0) {
      // `recent` is defined in its natural (descending) direction;
      // every other field's primary is ascending.
      final flip = sort == LibrarySort.recent ? ascending : !ascending;
      return flip ? -order : order;
    }
    return _byTitle(a, b);
  });
  return sorted;
}

/// [folders] ordered by the same choice, as a new list. Folders always
/// come before documents in the grid (the section chips scroll on that
/// assumption), so this only orders them among themselves. Fields a
/// folder has no value for (opened, size, type, recent) fall back to
/// name A–Z, the order folders always had.
List<LibraryFolder> sortLibraryFolders(
  List<LibraryFolder> folders, {
  required LibrarySort sort,
  required bool ascending,
}) {
  int byName(LibraryFolder a, LibraryFolder b) {
    final name = compareLibraryNames(a.name, b.name);
    return name != 0 ? name : a.id.compareTo(b.id);
  }

  final sorted = [...folders];
  sorted.sort((a, b) {
    final order = switch (sort) {
      LibrarySort.name => byName(a, b),
      LibrarySort.created => a.createdAt.compareTo(b.createdAt),
      LibrarySort.edited => a.updatedAt.compareTo(b.updatedAt),
      _ => 0,
    };
    if (order == 0) return byName(a, b);
    return ascending ? order : -order;
  });
  return sorted;
}
