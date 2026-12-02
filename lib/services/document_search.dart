import 'package:flutter/foundation.dart';
import 'package:markdown/markdown.dart' as md;

import '../widgets/markdown_view.dart';

typedef DocumentMatch = ({int chunk, int start, int end, int line});

/// A source search reports offsets into the whole draft. A rendered search
/// preserves the view's chunk indices, even when Markdown syntax is removed.
Future<List<DocumentMatch>> findInDocument({
  required String query,
  required String content,
  required bool source,
  required bool markdown,
  bool Function()? isCurrent,
}) {
  final request = (
    query: query,
    content: content,
    source: source,
    markdown: markdown,
  );
  if (!kIsWeb && content.length >= 50000) {
    return compute(_scan, request);
  }
  return _scan(request, isCurrent);
}

typedef _SearchRequest = ({
  String query,
  String content,
  bool source,
  bool markdown,
});

final _space = RegExp(r'\s+');

Future<List<DocumentMatch>> _scan(
  _SearchRequest request, [
  bool Function()? isCurrent,
]) async {
  final (query: query, content: content, source: source, markdown: markdown) =
      request;
  final needle = source || !markdown
      ? query.trim()
      : query.trim().replaceAll(_space, ' ');
  if (needle.isEmpty) return const [];
  final pattern = RegExp(
    RegExp.escape(needle),
    caseSensitive: false,
    unicode: true,
  );
  final chunks = source
      ? [content]
      : markdown
      ? splitMarkdownBlocks(content)
      : splitPlainTextChunks(content);
  final definitions = markdown && !source
      ? collectLinkDefinitions(content)
      : '';
  final matches = <DocumentMatch>[];
  final clock = kIsWeb ? (Stopwatch()..start()) : null;

  for (var chunk = 0; chunk < chunks.length; chunk++) {
    if (clock != null && clock.elapsedMilliseconds >= 8) {
      await Future<void>.delayed(Duration.zero);
      if (isCurrent?.call() == false) return const [];
      clock.reset();
    }
    final raw = chunks[chunk];
    final body = markdown && !source ? _renderedText(raw, definitions) : raw;
    var line = 0;
    var nextBreak = source || markdown ? -1 : body.indexOf('\n');
    for (final match in pattern.allMatches(body)) {
      while (nextBreak >= 0 && nextBreak < match.start) {
        line++;
        nextBreak = body.indexOf('\n', nextBreak + 1);
      }
      matches.add((
        chunk: chunk,
        start: match.start,
        end: match.end,
        line: line,
      ));
      if (clock != null &&
          matches.length % 512 == 0 &&
          clock.elapsedMilliseconds >= 8) {
        await Future<void>.delayed(Duration.zero);
        if (isCurrent?.call() == false) return const [];
        clock.reset();
      }
    }
  }
  return matches;
}

String _renderedText(String chunk, String definitions) {
  if (isLinkDefinitionOnly(chunk)) return '';
  if (isMathBlock(chunk)) return chunk;
  final parser = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  final data = chunk.contains('[')
      ? '${rewriteFootnotes(chunk)}$definitions'
      : chunk;
  return parser
      .parse(data)
      .map((node) => node.textContent)
      .join('\n')
      .replaceAll(_space, ' ');
}
