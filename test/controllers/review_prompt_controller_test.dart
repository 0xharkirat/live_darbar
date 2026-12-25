import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/main.dart';
import 'package:live_darbar/src/controllers/now_playing_controller.dart';
import 'package:live_darbar/src/controllers/review_prompt_controller.dart';
import 'package:live_darbar/src/core/app_version.dart';
import 'package:live_darbar/src/core/clock.dart';
import 'package:live_darbar/src/core/platform.dart';
import 'package:live_darbar/src/models/live_playback_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Player extends Notifier<NowPlaying> {
  _Player(this.first);

  final PlayAction first;

  @override
  NowPlaying build() => _now(first);

  /// Every call is a new event, as each of the player's is.
  void set(PlayAction action) => state = _now(action);

  NowPlaying _now(PlayAction action) => NowPlaying(
        index: 0,
        action: action,
        started: true,
        live: const LivePlaybackState(status: LiveStatus.paused).copyWith(),
      );

  @override
  bool updateShouldNotify(NowPlaying previous, NowPlaying next) => true;
}

class _Store extends ReviewPlatform {
  int asks = 0;

  /// What happens while the store says whether it can ask.
  void Function()? meanwhile;

  @override
  Future<bool> requestReview({required bool Function() stillWanted}) async {
    meanwhile?.call();
    if (!stillWanted()) return false;
    asks++;
    return true;
  }
}

/// When the app asks for a rating, from the player's events.
void main() {
  late DateTime now;
  late _Store store;
  late NotifierProvider<_Player, NowPlaying> player;

  setUp(() {
    now = DateTime(2026, 11, 6, 6);
    store = _Store();
    SharedPreferences.setMockInitialValues({'review_listens': 4});
  });

  List<Object> overrides([PlayAction first = PlayAction.play]) {
    player = NotifierProvider<_Player, NowPlaying>(() => _Player(first));
    return [
      nowPlayingProvider.overrideWith((ref) => ref.watch(player)),
      clockProvider.overrideWithValue(() => now),
      isWebProvider.overrideWithValue(false),
      appVersionProvider.overrideWith((ref) async => '3.1.0 (11)'),
      appInForegroundProvider.overrideWithValue(() => true),
      reviewPlatformProvider.overrideWithValue(store),
    ];
  }

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 20));

  Future<String?> asked() async =>
      (await SharedPreferences.getInstance()).getString('review_asked_version');

  ProviderContainer launch([PlayAction first = PlayAction.play]) {
    final container = ProviderContainer(overrides: overrides(first).cast());
    addTearDown(container.dispose);
    container.listen(reviewPromptProvider, (_, __) {});
    return container;
  }

  void listenAndPause(ProviderContainer container) {
    container.read(player.notifier).set(PlayAction.stop);
    container.read(nowPlayingProvider);
    now = now.add(const Duration(minutes: 11));
    container.read(player.notifier).set(PlayAction.play);
    container.read(nowPlayingProvider);
  }

  test('asks at the pause after the 5th long listen', () async {
    final container = launch();
    listenAndPause(container);
    await settle();

    expect(store.asks, 1);
    expect(await asked(), '3.1.0 (11)');
  });

  test('the 2nd event of 1 pause does not cancel the ask', () async {
    final container = launch();
    listenAndPause(container);
    // The controller's own state follows the player's.
    container.read(player.notifier).set(PlayAction.play);
    container.read(nowPlayingProvider);
    await settle();

    expect(store.asks, 1);
  });

  test('play before the sheet cancels it, and the ask is not spent', () async {
    final container = launch();
    store.meanwhile = () {
      container.read(player.notifier).set(PlayAction.stop);
      container.read(nowPlayingProvider);
    };
    listenAndPause(container);
    await settle();

    expect(store.asks, 0);
    expect(await asked(), isNull);
  });

  test('counts a listen that was playing before it was built', () async {
    final container = launch(PlayAction.stop);
    now = now.add(const Duration(minutes: 11));
    container.read(player.notifier).set(PlayAction.play);
    container.read(nowPlayingProvider);
    await settle();

    expect(store.asks, 1);
  });

  testWidgets('hears the player while a page covers every player widget', (
    tester,
  ) async {
    final covered = ValueNotifier(false);
    addTearDown(covered.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: overrides().cast(),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Stack(
            children: [
              const _App(),
              // Home, which an opaque page pauses.
              ValueListenableBuilder(
                valueListenable: covered,
                builder: (_, isCovered, child) =>
                    TickerMode(enabled: !isCovered, child: child!),
                child: Consumer(
                  builder: (_, ref, __) {
                    ref.watch(nowPlayingProvider);
                    return const SizedBox();
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(_App)),
    );
    covered.value = true;
    await tester.pump();

    container.read(player.notifier).set(PlayAction.stop);
    await tester.pump();
    now = now.add(const Duration(minutes: 11));
    container.read(player.notifier).set(PlayAction.play);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(store.asks, 1);
  });
}

/// The top of the app, which keeps its listeners as `MyApp` does.
class _App extends ConsumerStatefulWidget {
  const _App();

  @override
  ConsumerState<_App> createState() => _AppState();
}

class _AppState extends ConsumerState<_App> {
  @override
  void initState() {
    super.initState();
    keepAppListeners(ref, widget: false);
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
