import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/src/core/fuzzy_search.dart';
import 'package:live_darbar/src/models/sgpc_event.dart';

/// A listener types a title 1 letter at a time. The event must not drop out of
/// the results on the way.
void main() {
  final shipped = SgpcEventTable.fromJsonString(
    File('assets/data/sgpc_events_558.json').readAsStringSync(),
  );
  final events = FuzzyIndex<SgpcEvent>(
    shipped.events,
    texts: (e) => [e.titleEn, e.titlePa],
  );

  test('every beginning of every shipped title finds its event', () {
    final lost = <String>[];
    for (final event in shipped.events) {
      for (final title in [event.titleEn, event.titlePa]) {
        if (title == null) continue;
        final typed = StringBuffer();
        for (final rune in title.runes) {
          typed.writeCharCode(rune);
          final query = typed.toString();
          // Marks and spaces alone are not a query.
          if (!RegExp(r'[A-Za-z0-9\u0A05-\u0A39\u0A59-\u0A6F]')
              .hasMatch(query)) {
            continue;
          }
          if (!events.search(query).any((e) => e.id == event.id)) {
            lost.add('${event.id} "$query"');
          }
        }
      }
    }
    expect(lost, isEmpty);
  });

  FuzzyIndex<String> names(List<String> items) =>
      FuzzyIndex(items, texts: (s) => [s]);

  test('a half-typed word finds the word it becomes', () {
    expect(names(['Mata Sahib Kaur']).search('sahib ka'), hasLength(1));
    expect(names(['Jyoti Jot']).search('jot jy'), hasLength(1));
  });

  test('2 words of the query need 2 words of the name', () {
    final index = names(['Guru Nanak', 'Guru Gaddi Guru Angad']);
    expect(index.search('guru guru'), ['Guru Gaddi Guru Angad']);
  });

  test('of 2 words that fit equally, the one beside the next word counts', () {
    final index = names([
      'Singh Sabha Banda Jathedar',
      'Singh Sabha Banda Singh',
    ]);
    // The second has "Banda Singh" side by side, after an earlier "Singh".
    expect(index.search('banda singh').first, 'Singh Sabha Banda Singh');
  });
}
