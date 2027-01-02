import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'library_document.dart';
import 'syncable.dart';

final Map<String, ({String title, String content, String hash})>
_sourceHashCache = {};
const int _maxSourceHashCacheEntries = 256;

/// Fingerprint of the exact document version a summary was made from.
///
/// The title is part of it: renaming a document can change what a faithful
/// summary should call it, so a rename also marks the summary as stale.
/// Cached by document id and exact string identity so opening AI context or
/// batch sheets does not re-hash the entire library synchronously.
String documentSummarySourceHash(LibraryDocument document) {
  final cached = _sourceHashCache[document.id];
  if (cached != null &&
      identical(cached.title, document.title) &&
      identical(cached.content, document.content)) {
    return cached.hash;
  }
  final hash = sha256
      .convert(utf8.encode('${document.title}\u0000${document.content}'))
      .toString();
  _sourceHashCache.remove(document.id);
  _sourceHashCache[document.id] = (
    title: document.title,
    content: document.content,
    hash: hash,
  );
  if (_sourceHashCache.length > _maxSourceHashCacheEntries) {
    _sourceHashCache.remove(_sourceHashCache.keys.first);
  }
  return hash;
}

/// A saved AI summary of one document.
///
/// Summaries sync as their own collection instead of living inside
/// [LibraryDocument]: the document merge resolves the whole record by its
/// `updatedAt`, so saving a summary there could outrank a content edit made
/// on another device. A separate record with its own clock cannot.
class DocumentSummary implements SyncableRecord {
  const DocumentSummary({
    required this.documentId,
    required this.text,
    required this.locale,
    required this.provider,
    required this.model,
    required this.sourceHash,
    required this.createdAt,
    required this.updatedAt,
    this.deletedAt,
  });

  /// One summary per document, so the document id is also the record id.
  @override
  String get id => documentId;
  final String documentId;
  final String text;

  /// Operating-system locale the summary was requested in, as a language tag
  /// such as `pt-BR`. Kept so the window can say which language the saved
  /// text is in even after the system language changes.
  final String locale;

  /// Who produced it: `gemini` today, `local` when the on-device models land.
  final String provider;
  final String model;

  /// [documentSummarySourceHash] of the summarized version. A mismatch means
  /// the document changed after summarizing; the saved text is shown with a
  /// stale warning instead of being silently regenerated.
  final String sourceHash;
  final DateTime createdAt;
  @override
  final DateTime updatedAt;
  @override
  final DateTime? deletedAt;

  bool isStaleFor(LibraryDocument document) =>
      sourceHash != documentSummarySourceHash(document);

  DocumentSummary copyWith({DateTime? updatedAt, DateTime? deletedAt}) =>
      DocumentSummary(
        documentId: documentId,
        text: text,
        locale: locale,
        provider: provider,
        model: model,
        sourceHash: sourceHash,
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        deletedAt: deletedAt ?? this.deletedAt,
      );

  Map<String, dynamic> toJson() => {
    'id': id,
    'documentId': documentId,
    // A tombstone never carries the summary body, like documents.
    'text': isDeleted ? '' : text,
    'locale': locale,
    'provider': provider,
    'model': model,
    'sourceHash': sourceHash,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'updatedAt': updatedAt.toUtc().toIso8601String(),
    if (deletedAt != null) 'deletedAt': deletedAt!.toUtc().toIso8601String(),
  };

  factory DocumentSummary.fromJson(Map<String, dynamic> json) {
    final createdAt = DateTime.parse(json['createdAt'] as String);
    return DocumentSummary(
      documentId: json['documentId'] as String? ?? json['id'] as String,
      text: json['text'] as String? ?? '',
      locale: json['locale'] as String? ?? '',
      provider: json['provider'] as String? ?? '',
      model: json['model'] as String? ?? '',
      sourceHash: json['sourceHash'] as String? ?? '',
      createdAt: createdAt,
      updatedAt: switch (json['updatedAt']) {
        final String value => DateTime.tryParse(value) ?? createdAt,
        _ => createdAt,
      },
      deletedAt: switch (json['deletedAt']) {
        final String value => DateTime.tryParse(value),
        _ => null,
      },
    );
  }
}
