import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/youtube_live_check.dart';

/// The check that tells the app which of SGPC's YouTube streams are live.
///
/// The fixtures in test/fixtures/youtube are real pages from 7 November 2026,
/// 16:20 India time, cut down to the parts the check reads, with their real
/// shapes. Then the audio stream was live, and the midday kirtan had ended.
void main() {
  String page(String name) =>
      File('test/fixtures/youtube/$name.html').readAsStringSync();

  group('kindOf', () {
    test('reads the kind from SGPC\'s titles', () {
      expect(
        kindOf('Official SGPC LIVE (Audio) | Gurbani Kirtan | Sachkhand Sri '
            'Harmandir Sahib, Sri Amritsar 07.11.2026'),
        StreamKind.audio,
      );
      expect(
        kindOf('Hukamnama Katha (discourse) Gurdwara Sri Manji Sahib Diwan '
            'Hall, Sri Amritsar'),
        StreamKind.katha,
      );
      expect(
        kindOf('Official SGPC LIVE | Gurbani Kirtan | Sachkhand Sri Harmandir '
            'Sahib, Sri Amritsar 07.11.2026'),
        StreamKind.kirtan,
      );
    });

    test('matches whole words only', () {
      expect(kindOf('Audiovisual archive'), StreamKind.kirtan);
    });
  });

  group('the streams page', () {
    test('gives the streams it marks LIVE, and no ended one', () {
      expect(liveIdsOnStreamsPage(page('streams_page')), ['7M4WO8CokSA']);
    });

    test('is an error when it lists no streams, not "nothing is live"', () {
      expect(
        () => liveIdsOnStreamsPage(
            '<script>var ytInitialData = {"contents": {}};</script>'),
        throwsA(isA<PageError>()),
      );
      expect(
        () => liveIdsOnStreamsPage('<html>Before you continue</html>'),
        throwsA(isA<PageError>()),
      );
    });
  });

  group('the streams page tiles', () {
    String streams(List<String> tiles) => '<script>var ytInitialData = '
        '{"contents": [${tiles.join(',')}]};</script>';
    String renderer(String id, String badge) =>
        '{"videoRenderer": {"videoId": "$id", "badges": [{"style": "$badge"}]}}';

    test('reads a videoRenderer with the LIVE_NOW badge, once', () {
      final live = renderer('AAAAAAAAAAA', 'BADGE_STYLE_TYPE_LIVE_NOW');
      expect(
        liveIdsOnStreamsPage(streams(
            [live, renderer('BBBBBBBBBBB', 'BADGE_STYLE_TYPE_SIMPLE'), live])),
        ['AAAAAAAAAAA'],
      );
    });

    test('is an error when no tile has an id that can be read', () {
      expect(
        () => liveIdsOnStreamsPage(streams([
          '{"lockupViewModel": {"newId": "AAAAAAAAAAA"}}',
          '{"videoRenderer": {}}',
        ])),
        throwsA(isA<PageError>()),
      );
    });
  });

  group('a check', () {
    late Directory out;
    setUp(() {
      out = Directory.systemTemp.createTempSync('youtube_live_test');
      addTearDown(() => out.deleteSync(recursive: true));
    });

    File file(String name) => File('${out.path}/$name');
    final at = DateTime.utc(2026, 11, 7, 11, 30);

    Future<String> Function(String) pages({
      String? streams,
      String? live,
      String? watch,
      List<String>? asked,
    }) =>
        (url) async {
          asked?.add(url);
          if (url.endsWith('/streams')) return streams ?? page('streams_page');
          if (url.endsWith('/live')) return live ?? page('live_page');
          return watch ?? page('watch_audio_page');
        };

    test('writes the answer and appends the start of a stream', () async {
      file('events.jsonl').writeAsStringSync('{"old":1}\n');
      await check(fetch: pages(), out: out, now: at);

      expect(file('live.json').readAsStringSync(), contains('7M4WO8CokSA'));
      final events = file('events.jsonl').readAsLinesSync();
      expect(events, hasLength(2));
      expect(events.first, '{"old":1}');
      expect(events.last, contains('"start"'));
    });

    test('keeps only the newest events', () async {
      file('events.jsonl')
          .writeAsStringSync('{"old":1}\n' * kMaxEventLines);
      await check(fetch: pages(), out: out, now: at);

      final events = file('events.jsonl').readAsLinesSync();
      expect(events, hasLength(kMaxEventLines));
      expect(events.last, contains('"start"'));
    });

    test('reads past a damaged earlier answer', () async {
      file('live.json').writeAsStringSync('[1]');
      await check(fetch: pages(), out: out, now: at);
      expect(file('live.json').readAsStringSync(), contains('checkedAt'));
    });

    test('writes nothing when a page cannot be read', () async {
      await expectLater(
        check(fetch: pages(watch: '<html></html>'), out: out, now: at),
        throwsA(isA<PageError>()),
      );
      expect(out.listSync(), isEmpty);
    });

    test('adds the stream of /live to those of the streams page, first',
        () async {
      final asked = <String>[];
      // The streams page marks another stream, whose page is about the wrong
      // video, so the check stops there.
      final other =
          page('streams_page').replaceAll('7M4WO8CokSA', 'BBBBBBBBBBB');
      await expectLater(
        check(fetch: pages(streams: other, asked: asked), out: out, now: at),
        throwsA(isA<PageError>()),
      );
      expect(asked.skip(2), [
        endsWith('v=7M4WO8CokSA'),
        endsWith('v=BBBBBBBBBBB'),
      ]);
    });

    test('a scheduled stream on /live does not fail the run', () async {
      // The shape of a real scheduled stream's page, 25 December 2026.
      const waiting = '<script>var ytInitialPlayerResponse = '
          '{"playabilityStatus": {"status": "LIVE_STREAM_OFFLINE"}, '
          '"videoDetails": {"videoId": "CCCCCCCCCCC", "isUpcoming": true, '
          '"channelId": "$kSgpcChannelId"}};</script>';
      await check(
        fetch: (url) async {
          if (url.contains('v=CCCCCCCCCCC')) return waiting;
          if (url.endsWith('/live')) {
            return '<link rel="canonical" '
                'href="https://www.youtube.com/watch?v=CCCCCCCCCCC">';
          }
          return pages()(url);
        },
        out: out,
        now: at,
      );
      final answer = file('live.json').readAsStringSync();
      expect(answer, contains('7M4WO8CokSA'));
      expect(answer, isNot(contains('CCCCCCCCCCC')));
    });
  });

  group('telling the owner', () {
    final now = DateTime.utc(2026, 11, 7, 12);
    DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));

    test('starts when the answer is 1 hour old, or when there is none', () {
      expect(alertDue(now: now, lastAnswer: ago(59)), isFalse);
      expect(alertDue(now: now, lastAnswer: ago(60)), isTrue);
      expect(alertDue(now: now, lastAnswer: ago(600)), isTrue);
      expect(alertDue(now: now), isTrue);
    });

    test('comes again each 6 hours, and at once for a new outage', () {
      expect(alertDue(now: now, lastAlert: ago(359)), isFalse);
      expect(alertDue(now: now, lastAlert: ago(360)), isTrue);
      expect(alertDue(now: now, lastAnswer: ago(90), lastAlert: ago(120)),
          isTrue);
      expect(alertDue(now: now, lastAnswer: ago(400), lastAlert: ago(30)),
          isFalse);
    });

    test('notes the time, so the next run stays quiet', () {
      final out = Directory.systemTemp.createTempSync('youtube_alert_test');
      addTearDown(() => out.deleteSync(recursive: true));
      expect(alert(out, now), 1);
      expect(alert(out, now.add(const Duration(minutes: 5))), 0);
      expect(alert(out, now.add(const Duration(hours: 6))), 1);
    });
  });

  group('the /live page', () {
    test('names the stream it shows', () {
      expect(idOnLivePage(page('live_page')), '7M4WO8CokSA');
    });

    test('is an error for a page that shows neither', () {
      expect(() => idOnLivePage('<html>Before you continue</html>'),
          throwsA(isA<PageError>()));
    });

    test('names none when it shows the channel', () {
      expect(
        idOnLivePage('<link rel="canonical" '
            'href="https://www.youtube.com/channel/UCYn6UEtQ771a_OWSiNBoG8w">'),
        isNull,
      );
    });
  });

  group('a stream\'s own page', () {
    test('confirms a live stream on SGPC\'s channel, with its kind', () {
      final stream = checkWatchPage(page('watch_audio_page'), '7M4WO8CokSA')!;
      expect(stream.kind, StreamKind.audio);
      expect(stream.url, 'https://www.youtube.com/watch?v=7M4WO8CokSA');
      expect(stream.startedAt, DateTime.utc(2026, 11, 7, 8, 58, 59));
      expect(stream.title, startsWith('Official SGPC LIVE (Audio)'));
    });

    test('says an ended stream is not live', () {
      expect(checkWatchPage(page('watch_ended_page'), 'WIfllmGspFM'), isNull);
    });

    test('is an error when YouTube will not show the video', () {
      // A robot check answers with LOGIN_REQUIRED, for example.
      final blocked = page('watch_audio_page')
          .replaceFirst('"status":"OK"', '"status":"LOGIN_REQUIRED"');
      expect(() => checkWatchPage(blocked, '7M4WO8CokSA'),
          throwsA(isA<PageError>()));
    });

    test('is an error for another channel, or another video', () {
      final copy = page('watch_audio_page')
          .replaceAll('UCYn6UEtQ771a_OWSiNBoG8w', 'UCxxxxxxxxxxxxxxxxxxxxxx');
      expect(
          () => checkWatchPage(copy, '7M4WO8CokSA'), throwsA(isA<PageError>()));
      expect(() => checkWatchPage(page('watch_audio_page'), 'WIfllmGspFM'),
          throwsA(isA<PageError>()));
    });

    test('reads a title that holds the end of a JSON object', () {
      final odd = page('watch_audio_page').replaceFirst(
          '"title":"Official SGPC LIVE (Audio)', '"title":"Kirtan {x}; LIVE');
      expect(checkWatchPage(odd, '7M4WO8CokSA')!.kind, StreamKind.kirtan);
    });
  });

  group('live.json', () {
    LiveStream stream(String id, StreamKind kind) =>
        LiveStream(videoId: id, title: '$kind', kind: kind);

    test('puts kirtan first, then katha, then audio', () {
      final json = liveJson(
        [
          stream('AAAAAAAAAAA', StreamKind.audio),
          stream('BBBBBBBBBBB', StreamKind.katha),
          stream('CCCCCCCCCCC', StreamKind.kirtan),
        ],
        DateTime.utc(2026, 11, 7, 11, 31, 5, 123),
      );
      expect(json['checkedAt'], '2026-11-07T11:31:05Z');
      expect(json['channelId'], kSgpcChannelId);
      expect([for (final s in json['live']! as List) (s as Map)['kind']],
          ['kirtan', 'katha', 'audio']);
      expect((json['live']! as List).first,
          containsPair('url', 'https://www.youtube.com/watch?v=CCCCCCCCCCC'));
    });

    test('holds an empty list when nothing is live', () {
      expect(liveJson([], DateTime.utc(2026, 11, 7))['live'], isEmpty);
    });
  });

  group('events', () {
    final at = DateTime.utc(2026, 11, 7, 11, 30);
    final audio = LiveStream(
        videoId: '7M4WO8CokSA', title: 'Audio', kind: StreamKind.audio);
    final kirtan = LiveStream(
        videoId: 'CCCCCCCCCCC', title: 'Kirtan', kind: StreamKind.kirtan);

    test('records each stream that starts and ends', () {
      final before = liveJson([audio], at);
      final lines = events(before, [kirtan], at);
      expect(lines, hasLength(2));
      expect(lines[0], containsPair('event', 'start'));
      expect(lines[0], containsPair('videoId', 'CCCCCCCCCCC'));
      expect(lines[1], containsPair('event', 'end'));
      expect(lines[1], containsPair('videoId', '7M4WO8CokSA'));
      expect(lines[1], containsPair('kind', 'audio'));
    });

    test('records nothing when the same streams are live', () {
      expect(events(liveJson([audio], at), [audio], at), isEmpty);
    });

    test('records starts on the first run', () {
      expect(events(null, [audio], at).single, containsPair('event', 'start'));
    });
  });
}
