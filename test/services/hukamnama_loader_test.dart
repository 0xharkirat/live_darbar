import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:live_darbar/src/models/hukamnama.dart';
import 'package:live_darbar/src/services/hukamnama_cache.dart';
import 'package:live_darbar/src/services/hukamnama_loader.dart';
import 'package:live_darbar/src/services/hukamnama_service.dart';

Map<String, dynamic> _read(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync())
        as Map<String, dynamic>;

/// The day that loads the latest text, without the controller: what it asks
/// for and what it stores.
void main() {
  final nov2 = DateTime.utc(2026, 11, 2);
  final plain = Hukamnama.fromSgpc(_read('sgpc_hukamnama_2026_11_02.json'));
  final withLines = plain.withShabad(
    Hukamnama.fromSgpc(_read('mirror_hukamnama_2026_11_02.json')).shabad,
  );

  late Directory dir;
  late HukamnamaCache cache;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hukamnama_loader_test');
    cache = HukamnamaCache(directory: () async => dir);
  });

  tearDown(() async => dir.delete(recursive: true));

  /// A service whose SGPC has posted nothing, and the days asked of it.
  (HukamnamaService, List<String>) nothingPosted() {
    final asked = <String>[];
    final service = HukamnamaService(
      isWeb: false,
      client: MockClient((request) async {
        if (request.method == 'GET') return http.Response('', 404);
        asked.add(request.bodyFields['selected_date']!);
        return http.Response('{"supported":false}', 200);
      }),
    );
    addTearDown(service.close);
    return (service, asked);
  }

  test('today\'s text is never replaced by yesterday\'s', () async {
    final (service, asked) = nothingPosted();

    final latest = await loadLatestHukamnama(
      service: service,
      cache: cache,
      today: nov2,
      have: plain,
    );

    expect(latest, same(plain));
    expect(asked, ['2026-11-02']);
  });

  test('yesterday\'s lines are not asked for when told not to', () async {
    final (service, asked) = nothingPosted();

    await loadLatestHukamnama(
      service: service,
      cache: cache,
      today: DateTime.utc(2026, 11, 3),
      have: plain,
      askForLines: false,
    );

    expect(asked, ['2026-11-03']);
  });

  test('2 writers at once keep the line meanings', () async {
    expect(withLines.shabad, isNotNull);
    for (var round = 0; round < 10; round++) {
      // The app and the widget's refresh, 1 of them with no mirror answer.
      await Future.wait([
        storeHukamnama(cache, round.isEven ? withLines : plain, null),
        storeHukamnama(cache, round.isEven ? plain : withLines, null),
      ]);

      expect((await cache.read(nov2))?.shabad, isNotNull, reason: '$round');
      expect(
        dir.listSync().map((f) => f.uri.pathSegments.last),
        ['hukamnama_2026_11_02.json'],
      );
      await File('${dir.path}/hukamnama_2026_11_02.json').delete();
    }
  });
}
