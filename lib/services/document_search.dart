import 'package:flutter/foundation.dart';
import 'package:markdown/markdown.dart' as md;

import '../widgets/markdown_view.dart';

typedef DocumentMatch = ({
  int chunk,
  int start,
  int end,
  int line,
  int lineStart,
});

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

final searchWhitespace = RegExp(r'\s+');

Future<List<DocumentMatch>> _scan(
  _SearchRequest request, [
  bool Function()? isCurrent,
]) async {
  final (query: query, content: content, source: source, markdown: markdown) =
      request;
  final needle = source || !markdown
      ? query.trim()
      : query.trim().replaceAll(searchWhitespace, ' ');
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
    final body = markdown && !source
        ? renderedSearchText(raw, definitions)
        : raw;
    var line = 0;
    var lineStart = 0;
    var nextBreak = source || markdown ? -1 : body.indexOf('\n');
    for (final match in pattern.allMatches(body)) {
      while (nextBreak >= 0 && nextBreak < match.start) {
        line++;
        lineStart = nextBreak + 1;
        nextBreak = body.indexOf('\n', nextBreak + 1);
      }
      matches.add((
        chunk: chunk,
        start: match.start,
        end: match.end,
        line: line,
        lineStart: lineStart,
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

String renderedSearchText(String chunk, String definitions) {
  if (isLinkDefinitionOnly(chunk)) return '';
  if (isMathBlock(chunk)) {
    return formulaBlockText(chunk).replaceAll(searchWhitespace, ' ');
  }
  final parser = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
    encodeHtml: false,
  );
  final buffer = StringBuffer();
  void append(md.Node node) {
    if (node is! md.Element) {
      buffer.write(node.textContent);
      return;
    }
    if (node.tag == 'br' || node.tag == 'img' || node.tag == 'input') {
      buffer.write(' ');
      return;
    }
    final block = _blockTags.contains(node.tag);
    if (block) buffer.write(' ');
    node.children?.forEach(append);
    if (block) buffer.write(' ');
  }

  parser.parse(markdownChunkData(chunk, definitions)).forEach(append);
  return buffer.toString().replaceAll(searchWhitespace, ' ').trim();
}

const _blockTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'blockquote',
  'li',
  'pre',
  'ul',
  'ol',
  'td',
  'th',
  'hr',
};
