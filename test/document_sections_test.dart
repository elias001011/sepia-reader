import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sepia_reader/l10n/app_localizations.dart';
import 'package:sepia_reader/models/library_document.dart';
import 'package:sepia_reader/screens/chapter_navigation_sheet.dart';
import 'package:sepia_reader/services/document_sections.dart';

LibraryDocument doc(String content, {String extension = 'md'}) =>
    LibraryDocument(
      id: 'd',
      title: 'Minha fic',
      content: content,
      extension: extension,
      createdAt: DateTime(2026),
      updatedAt: DateTime(2026),
    );

void main() {
  group('sectionsOf', () {
    test('divide por #, ## e ### e ignora títulos mais profundos', () {
      final sections = sectionsOf(
        doc('''
# Trinta e Um

## Parte 1 — O Último Dia

### A primeira vez

Texto.

#### Um detalhe

Mais texto.

### A segunda vez

Texto.

## Parte 2 — O Dia de Cor

Fim.
'''),
      );
      expect(sections.map((s) => (s.level, s.title)).toList(), [
        (1, 'Trinta e Um'),
        (2, 'Parte 1 — O Último Dia'),
        (3, 'A primeira vez'),
        (3, 'A segunda vez'),
        (2, 'Parte 2 — O Dia de Cor'),
      ]);
      expect(hasChapters(sections), isTrue);
      // A contagem anunciada é de capítulos, sem inflar com subcapítulos.
      expect(chapterCountOf(sections), 3);
      expect(sections.first.startChunk, 0);
      // Ouvir a Parte 1 atravessa as voltas: só para na Parte 2.
      final parte1 = sections[1];
      expect(parte1.endChunk, sections.last.startChunk);
      // E ouvir uma volta para na volta seguinte.
      expect(sections[2].endChunk, sections[3].startChunk);
      expect(sections[3].endChunk, sections.last.startChunk);
    });

    test('documento só com ### conta os subcapítulos', () {
      final sections = sectionsOf(doc('### Um\n\nx\n\n### Dois\n\ny'));
      expect(sections.map((s) => s.level).toList(), [3, 3]);
      expect(hasChapters(sections), isTrue);
      expect(chapterCountOf(sections), 2);
    });

    test('um # de título sobre só ### conta os subcapítulos', () {
      final sections = sectionsOf(
        doc(
          '# Trinta e Um\n\n'
          '${[for (var i = 1; i <= 10; i++) '### Volta $i\n\nTexto.'].join('\n\n')}',
        ),
      );
      // Not "1 capítulo" over a list of ten subchapters.
      expect(chapterCountOf(sections), 10);
    });

    test('texto antes do primeiro título vira uma seção de abertura', () {
      final sections = sectionsOf(
        doc('Nota do autor.\n\n# Capítulo um\n\nTexto.'),
      );
      expect(sections.first.level, 0);
      expect(sections.first.title, 'Minha fic');
      expect(sections[1].title, 'Capítulo um');
    });

    test('documento sem títulos vira uma seção única', () {
      final sections = sectionsOf(doc('Só texto corrido.\n\nOutro parágrafo.'));
      expect(sections, hasLength(1));
      expect(hasChapters(sections), isFalse);
      expect(sections.single.startChunk, 0);
    });

    test('as seções cobrem o documento inteiro sem buracos', () {
      final sections = sectionsOf(
        doc('# A\n\nx\n\n## B\n\ny\n\n### C\n\nz\n\n# D\n\nw'),
      );
      // Começos em ordem e cada seção contendo as filhas, sem buraco entre
      // irmãs: o fim de uma é o começo da próxima do mesmo nível ou acima.
      for (var i = 0; i + 1 < sections.length; i++) {
        expect(sections[i].startChunk, lessThan(sections[i + 1].startChunk));
        expect(
          sections[i].endChunk,
          greaterThanOrEqualTo(sections[i + 1].startChunk),
        );
      }
      expect(sections.first.startChunk, 0);
      expect(sections.first.endChunk, sections.last.startChunk);
      expect(sections[1].endChunk, sections.last.startChunk);
    });

    test('marcação no título é removida', () {
      final sections = sectionsOf(doc('## **Capítulo _sete_**\n\nx'));
      expect(sections.single.title, 'Capítulo sete');
    });
  });

  testWidgets('lista de capítulos indenta ### e salta pra ele', (tester) async {
    final sections = sectionsOf(
      doc('# Trinta e Um\n\n## Parte 1\n\n### A quarta vez\n\nTexto.'),
    );
    DocumentSection? picked;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('pt', 'BR'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ChapterNavigationSheet(
            sections: sections,
            currentChunkIndex: 0,
            onPick: (section) => picked = section,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Contagem de capítulos sem contar o subcapítulo.
    expect(find.text('2 capítulos'), findsOneWidget);
    final parte = tester.getTopLeft(find.text('Parte 1')).dx;
    final volta = tester.getTopLeft(find.text('A quarta vez')).dx;
    expect(volta, greaterThan(parte));
    await tester.tap(find.text('A quarta vez'));
    expect(picked?.title, 'A quarta vez');
    expect(picked?.level, 3);
  });

  group('speakableText', () {
    test('remove sintaxe em vez de soletrá-la', () {
      final spoken = speakableText('''
# Capítulo um

Ele disse **muito** alto, com um [link](https://exemplo.com) no meio.

- primeiro
- segundo

> uma citação

![um gato dormindo](gato.png)
''');
      expect(spoken, contains('Capítulo um'));
      expect(spoken, contains('Ele disse muito alto, com um link no meio.'));
      expect(spoken, contains('primeiro'));
      expect(spoken, contains('uma citação'));
      expect(spoken, contains('um gato dormindo'));
      expect(spoken, isNot(contains('#')));
      expect(spoken, isNot(contains('**')));
      expect(spoken, isNot(contains('https://')));
      expect(spoken, isNot(contains('![')));
    });

    test('blocos de código não são lidos', () {
      final spoken = speakableText(
        'Antes.\n\n```dart\nvoid main() {}\n```\n\nDepois.',
      );
      expect(spoken, contains('Antes.'));
      expect(spoken, contains('Depois.'));
      expect(spoken, isNot(contains('void main')));
    });
  });

  group('utterancesFor', () {
    test('parágrafos curtos viram uma fala cada', () {
      expect(utterancesFor('Um.\n\nDois.\n\nTrês.'), ['Um.', 'Dois.', 'Três.']);
    });

    test('parágrafo longo é quebrado em frases, sem cortar palavra', () {
      final long = List.filled(40, 'Uma frase de teste aqui.').join(' ');
      final parts = utterancesFor(long);
      expect(parts.length, greaterThan(1));
      for (final part in parts) {
        expect(part.length, lessThanOrEqualTo(260));
      }
      // Nothing is lost: every word survives the split.
      final rejoined = parts.join(' ');
      expect(rejoined.split(' ').length, long.split(' ').length);
    });

    test('não devolve falas vazias', () {
      expect(utterancesFor('\n\n   \n\n'), isEmpty);
    });
  });
}
