import 'package:fake_async/fake_async.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:live_darbar/src/controllers/youtube_live_controller.dart';
import 'package:live_darbar/src/services/youtube_live_service.dart';

const _file = '''
{"checkedAt":"2026-11-07T11:31:05Z","channelId":"UCYn6UEtQ771a_OWSiNBoG8w",
 "live":[]}
''';

/// The poll of the published file of live streams.
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();

  void onFakeTime(
    void Function(FakeAsync, ProviderContainer, List<int> status) body,
  ) {
    fakeAsync((async) {
      // The next answer's status, then how many requests were made.
      final status = [200, 0];
      final service = YoutubeLiveService(
        client: MockClient((_) async {
          status[1]++;
          return http.Response(_file, status[0]);
        }),
      );
      final container = ProviderContainer(overrides: [
        youtubeLiveServiceProvider.overrideWithValue(service),
      ]);
      container.listen(youtubeLiveCheckProvider, (_, __) {});
      async.flushMicrotasks();
      body(async, container, status);
      container.dispose();
      service.close();
    });
  }

  test('a failed ask keeps the last answer', () {
    onFakeTime((async, container, status) {
      final first = container.read(youtubeLiveCheckProvider).value;
      expect(first, isNotNull);

      status[0] = 500;
      async.elapse(kYoutubeLiveCheckEvery);
      expect(status[1], 2);
      expect(container.read(youtubeLiveCheckProvider).value, same(first));
    });
  });

  test('goes on asking after a turn that came while the app was hidden', () {
    onFakeTime((async, container, status) {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      async.elapse(kYoutubeLiveCheckEvery);
      expect(status[1], 1, reason: 'a hidden app asks nothing');

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      async.elapse(kYoutubeLiveCheckEvery);
      expect(status[1], 2);
    });
  });

  test('asks while the window is on screen without the focus', () {
    onFakeTime((async, container, status) {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      async.elapse(kYoutubeLiveCheckEvery);
      expect(status[1], 2);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    });
  });
}
