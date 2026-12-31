import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/l10n/app_localizations.dart';
import 'package:live_darbar/src/controllers/hukamnama_controller.dart';
import 'package:live_darbar/src/controllers/now_playing_controller.dart';
import 'package:live_darbar/src/controllers/reader_meanings_controller.dart';
import 'package:live_darbar/src/controllers/reader_pauses_controller.dart';
import 'package:live_darbar/src/controllers/reader_scale_controller.dart';
import 'package:live_darbar/src/controllers/sikh_date_controller.dart';
import 'package:live_darbar/src/core/app_theme.dart';
import 'package:live_darbar/src/core/clock.dart';
import 'package:live_darbar/src/models/hukamnama.dart';
import 'package:live_darbar/src/services/reminder_platform.dart';
import 'package:live_darbar/src/views/screens/home_screen.dart';
import 'package:live_darbar/src/views/screens/hukamnama_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_harness.dart';
import '../support/fake_reminder_platform.dart';

Hukamnama _read(String name) => Hukamnama.fromSgpc(
      jsonDecode(File('test/fixtures/$name').readAsStringSync())
          as Map<String, dynamic>,
    );

/// 2 November 2026 with a meaning under each line, and as SGPC alone gives it.
final _full = _read('mirror_hukamnama_2026_11_02.json');
final _plain = _full.withShabad(null);

/// Holds [first], and answers each refresh when the test completes [answer].
class _Slow extends HukamnamaController {
  _Slow(this.first);

  final Hukamnama first;
  Completer<Hukamnama> answer = Completer();

  @override
  Future<Hukamnama> build() async => first;

  @override
  Future<void> refresh() async {
    state = const AsyncLoading<Hukamnama>();
    final fresh = await answer.future;
    answer = Completer();
    state = AsyncData(fresh);
  }
}

/// SGPC posts the text, and the mirror adds the line meanings hours later. The
/// reader asked for them as it opened, and then swapped the whole page under
/// the listener. Hark, 31 December: "shows bit of jank and then populates the
/// meaning which is weird".
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final meaning = _full.shabad!.lines.first.english!;
  late _Slow feed;

  Future<void> open(WidgetTester tester, Hukamnama first) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1206, 6000);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    feed = _Slow(first);
    final container = ProviderContainer(overrides: [
      hukamnamaProvider.overrideWith(() => feed),
      // 09:00 in Amritsar on 2 November.
      clockProvider.overrideWithValue(() => DateTime.utc(2026, 11, 2, 3, 30)),
      sangrandTableProvider.overrideWith((ref) async => null),
      reminderPlatformProvider
          .overrideWithValue(FakeReminderPlatform(supported: false)),
      nowPlayingProvider.overrideWithValue(idle),
    ]);
    addTearDown(container.dispose);
    // Home holds the text before the reader opens.
    container.listen(hukamnamaProvider, (_, __) {});
    await container.read(hukamnamaProvider.future);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.material,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const HukamnamaScreen(),
        ),
      ),
    );
    await tester.pump();
  }

  final plainPage = find.text(en.meaning);

  testWidgets('waits for the line meanings, and draws the page once', (
    tester,
  ) async {
    await open(tester, _plain);
    expect(plainPage, findsNothing);

    await tester.pump(const Duration(milliseconds: 900));
    expect(plainPage, findsNothing);
    feed.answer.complete(_full);
    await tester.pump();
    await tester.pump();
    expect(find.text(meaning), findsOneWidget);
    expect(plainPage, findsNothing);
  });

  testWidgets('shows the plain page at once when there are no meanings yet', (
    tester,
  ) async {
    await open(tester, _plain);
    feed.answer.complete(_plain);
    await tester.pump();
    await tester.pump();
    expect(plainPage, findsOneWidget);
  });

  testWidgets('a slow answer never moves the page under the listener', (
    tester,
  ) async {
    await open(tester, _plain);
    await tester.pump(kLineMeaningsWait);
    await tester.pump();
    expect(plainPage, findsOneWidget);

    feed.answer.complete(_full);
    await tester.pump();
    await tester.pump();
    expect(plainPage, findsOneWidget);
    expect(find.text(meaning), findsNothing);

    // The options offer no switch that the page cannot show.
    await tester.tap(find.byKey(const ValueKey('reader-options')));
    await tester.pumpAndSettle();
    expect(find.text(en.reader_text_size), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-meaning-english')), findsNothing);
  });

  /// The full text with 1 field of SGPC's changed.
  Hukamnama changed(void Function(Map<String, dynamic> text) change) {
    final json = jsonDecode(
      File('test/fixtures/mirror_hukamnama_2026_11_02.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    change(json['hukamnama'] as Map<String, dynamic>);
    return Hukamnama.fromSgpc(json);
  }

  for (final (name, next) in [
    ('a corrected text', changed((t) => t['ang'] = '999')),
    ('a new day', changed((t) => t['date'] = '2026-11-03')),
  ]) {
    testWidgets('$name replaces the page', (tester) async {
      await open(tester, _plain);
      await tester.pump(kLineMeaningsWait);
      await tester.pump();
      expect(plainPage, findsOneWidget);

      feed.answer.complete(next);
      await tester.pump();
      await tester.pump();
      expect(find.text(meaning), findsOneWidget);
      expect(plainPage, findsNothing);
    });
  }

  testWidgets('yesterday\'s text shows at once when nothing is asked', (
    tester,
  ) async {
    await open(
      tester,
      changed((t) => t['date'] = '2026-11-01').withShabad(null),
    );
    expect(plainPage, findsOneWidget);
  });

  test('a text size that loads after its container closed throws nothing',
      () async {
    SharedPreferences.setMockInitialValues({'reader_scale': 1.5});
    final container = ProviderContainer()..read(readerScaleProvider);
    container.dispose();
    await pumpEventQueue();
  });

  testWidgets('a page that has its meanings opens with no wait', (
    tester,
  ) async {
    await open(tester, _full);
    expect(find.text(meaning), findsOneWidget);
  });

  testWidgets('Home loads the reading options before the reader opens', (
    tester,
  ) async {
    await pumpApp(tester, prefs: {
      'reader_scale': 1.5,
      'reader_meaning_english': false,
      'reader_pauses': false,
    });
    final container = ProviderScope.containerOf(
      tester.element(find.byType(HomeScreen)),
    );
    // The first read here must already have the saved choice.
    expect(container.read(readerScaleProvider), 1.5);
    expect(container.read(readerMeaningsProvider).english, isFalse);
    expect(container.read(readerPausesProvider), isFalse);
  });
}
