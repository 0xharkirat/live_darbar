import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/l10n/app_localizations.dart';
import 'package:live_darbar/src/controllers/hukamnama_controller.dart';
import 'package:live_darbar/src/controllers/review_prompt_controller.dart';
import 'package:live_darbar/src/controllers/update_controller.dart';
import 'package:live_darbar/src/core/app_theme.dart';
import 'package:live_darbar/src/core/app_version.dart';
import 'package:live_darbar/src/core/store_links.dart';
import 'package:live_darbar/src/models/hukamnama.dart';
import 'package:live_darbar/src/models/sikh_date.dart';
import 'package:live_darbar/src/services/hukamnama_service.dart';
import 'package:live_darbar/src/views/app_router.dart';
import 'package:live_darbar/src/views/browser_title.dart';
import 'package:live_darbar/src/views/screens/about_screen.dart';
import 'package:live_darbar/src/views/screens/hukamnama_screen.dart';
import 'package:live_darbar/src/views/widgets/demo_film.dart';
import 'package:live_darbar/src/views/widgets/pressable.dart';
import 'package:live_darbar/src/views/widgets/update_setting.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/app_harness.dart';
import '../support/fake_film_player.dart';

/// The 3.1 review findings in the views.
void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final table = SangrandTable.fromJsonString(
    File('assets/data/sgpc_sangrands.json').readAsStringSync(),
  );

  /// 10:00 IST on 7 November 2026.
  final now = DateTime.utc(2026, 11, 7, 4, 30);

  /// 1 Katak 558, a Sangrand.
  const sangrandRoute = '/hukamnama/2026-10-17';

  List<String?> launchNames(String address) => [
        for (final route in AppRoutes.initialRoutes(
          home: const SizedBox(),
          web: true,
        )(address))
          route.settings.name,
      ];

  group('an address', () {
    test('keeps its page with a query or a trailing slash', () {
      expect(launchNames('/about?x=1'), ['/', '/about']);
      expect(launchNames('/about/'), ['/', '/about']);
      expect(
        launchNames('/hukamnama/2026-11-01/?utm=a'),
        ['/', '/hukamnama/2026-11-01'],
      );
    });

    test('puts no reader under a dated or a bad one', () {
      expect(
        launchNames('/hukamnama/2026-11-01'),
        ['/', '/hukamnama/2026-11-01'],
      );
      expect(launchNames('/hukamnama/garbage'), ['/', '/hukamnama']);
      expect(launchNames('/nothing'), ['/']);
      expect(launchNames('/'), ['/']);
    });

    test('names the Sangrand page in the tab', () {
      expect(
        browserTitleFor(AppRoutes.sangrand, en),
        '${en.sangrand_title} · ${en.app_title}',
      );
    });
  });

  Future<void> open(
    WidgetTester tester,
    String route, {
    bool web = false,
    Future<Hukamnama> Function(DateTime day)? earlierDay,
  }) async {
    await pumpApp(
      tester,
      initialRoute: route,
      clock: now,
      web: web,
      size: const Size(1206, 9000),
      sangrandTable: table,
      earlierDay: earlierDay,
    );
    await tester.pumpAndSettle();
  }

  SemanticsFinder tappable(String label) => find.semantics.byPredicate(
        (node) =>
            node.label == label &&
            node.getSemanticsData().hasAction(SemanticsAction.tap),
      );

  testWidgets('a screen reader can press Aa, A- and A+', (tester) async {
    final handle = tester.ensureSemantics();
    await open(tester, AppRoutes.hukamnama);

    expect(tappable(en.reader_options), findsOne);
    tester.semantics.tap(tappable(en.reader_options));
    await tester.pumpAndSettle();

    // At the smallest size there is nothing to shrink, so A- has no tap.
    expect(tappable(en.larger_text), findsOne);
    expect(tappable(en.smaller_text), findsNothing);
    tester.semantics.tap(tappable(en.larger_text));
    await tester.pumpAndSettle();
    expect(tappable(en.smaller_text), findsOne);
    handle.dispose();
  });

  testWidgets('Sangrand with SGPC text only: switches, credit and order', (
    tester,
  ) async {
    await open(tester, sangrandRoute);

    // The pauri is under SGPC's meaning of the Hukamnama, not between them.
    final meaning = tester.getTopLeft(find.text(en.meaning)).dy;
    expect(
        meaning, lessThan(tester.getTopLeft(find.text(en.sangrand_title)).dy));
    expect(find.textContaining('Shabad OS'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reader-options')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-pauses')), findsOneWidget);
    expect(
        find.byKey(const ValueKey('reader-meaning-english')), findsOneWidget);
  });

  testWidgets('Share of yesterday\'s text links to that day', (tester) async {
    const channel = MethodChannel('dev.fluttercommunity.plus/share');
    final shared = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        shared.add((call.arguments as Map)['text'] as String);
        return 'dev.fluttercommunity.plus/share/unavailable';
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null),
    );
    // The harness text is of 2 November, and today is the 7th.
    await open(tester, AppRoutes.hukamnama);

    await tester.tap(find.text(en.share));
    await tester.pumpAndSettle();

    expect(
      shared.single,
      endsWith(
        '${en.share_hukamnama_footer_day} $kHukamnamaWebUrl/2026-11-02',
      ),
    );
  });

  Future<Hukamnama> none(DateTime day) async =>
      throw HukamnamaNotPublishedException(day);

  testWidgets('the web does not say an old day has no Hukamnama', (
    tester,
  ) async {
    await open(tester, '/hukamnama/2026-09-01', web: true, earlierDay: none);

    expect(find.text(en.archive_none_web), findsOneWidget);
    expect(find.text(en.archive_none), findsNothing);
  });

  testWidgets('a day the web keeps, with no text, says there is none', (
    tester,
  ) async {
    await open(tester, '/hukamnama/2026-11-01', web: true, earlierDay: none);

    expect(find.text(en.archive_none), findsOneWidget);
  });

  testWidgets('opening the reader asks for line meanings', (tester) async {
    _Asks.count = 0;
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [hukamnamaProvider.overrideWith(_Asks.new)],
        child: MaterialApp(
          theme: AppTheme.material,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const HukamnamaScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(_Asks.count, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 3));
  });

  testWidgets('Reduce Motion while a step is lit throws nothing', (
    tester,
  ) async {
    final films = FakeFilmPlayers();
    int? lit;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [filmPlayerFactoryProvider.overrideWithValue(films.call)],
        child: MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => DemoFilmView(
                film: DemoFilm.android,
                width: 172,
                onStep: (step) => setState(() => lit = step),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    films.last!.playAt(2);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(lit, 1);

    reduceMotion(tester);
    await tester.pump();
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(lit, isNull);
  });

  testWidgets('About: Share is there, Rate is for the apps only', (
    tester,
  ) async {
    for (final web in [false, true]) {
      await pumpApp(
        tester,
        initialRoute: AppRoutes.about,
        web: web,
        size: const Size(1206, 9000),
      );
      await tester.pumpAndSettle();
      expect(find.text(en.share_app), findsOneWidget);
      expect(find.text(en.rate_app), web ? findsNothing : findsOneWidget);

      // A row of a group draws its focus ring inside, where the group's clip
      // leaves it whole.
      final rows = tester
          .widgetList<Pressable>(
            find.descendant(
              of: find.byType(AboutScreen),
              matching: find.byType(Pressable),
            ),
          )
          .where((row) => row.scale == 0.99);
      expect(rows, isNotEmpty);
      expect(rows.every((row) => row.focusInside), isTrue);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('About: Rate opens the store', (tester) async {
    final store = _Store();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [reviewPlatformProvider.overrideWithValue(store)],
        child: MaterialApp(
          theme: AppTheme.material,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const AboutScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(en.rate_app));
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.rate_app));
    expect(store.opened, 1);
  });

  testWidgets('a check that breaks leaves the update row ready, and says so', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        retry: (_, __) => null,
        overrides: [
          currentBuildProvider
              .overrideWith((ref) async => throw PlatformException(code: 'x')),
          appVersionProvider.overrideWith((ref) async => '3.1.0 (11)'),
        ],
        child: MaterialApp(
          theme: AppTheme.material,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: UpdateSetting()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(en.update_check_title));
    await tester.pumpAndSettle();

    expect(find.text(en.update_check_failed), findsOneWidget);
    final row = tester.getSemantics(find.byType(Pressable));
    expect(row.label, contains(en.update_check_failed));
    expect(row.flagsCollection.isLiveRegion, isTrue);
    expect(tester.widget<Pressable>(find.byType(Pressable)).onTap, isNotNull);
    handle.dispose();
  });
}

class _Store extends ReviewPlatform {
  var opened = 0;

  @override
  Future<void> openStoreListing() async => opened++;
}

class _Asks extends FixtureHukamnama {
  static var count = 0;

  @override
  void refreshForLines() => count++;
}
