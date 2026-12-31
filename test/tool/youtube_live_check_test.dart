import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/youtube_live_check.dart';

/// The check that tells the app which of SGPC's YouTube streams are live.
///
/// The fixtures in test/fixtures/youtube are real answers of the YouTube Data
/// API from 31 December 2026, 11:50 India time, with the first 5 videos and the
/// fields that the check reads. Then only the audio stream was live.
void main() {
  Map<String, Object?> video(
    String id, {
    String state = 'none',
    String title = 'Official SGPC LIVE (Audio) | Gurbani Kirtan',
    String channel = kSgpcChannelId,
    String? start,
  }) =>
      {
        'id': id,
        'snippet': {
          'channelId': channel,
          'title': title,
          'liveBroadcastContent': state,
        },
        if (start != null) 'liveStreamingDetails': {'actualStartTime': start},
      };
  String videos(List<Object?> items) => jsonEncode({'items': items});
  String uploads(List<String> ids) => jsonEncode({
        'items': [
          for (final id in ids)
            {
              'contentDetails': {'videoId': id},
            },
        ],
      });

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

  group('the uploads', () {
    test('are of SGPC\'s own channel', () {
      expect(kSgpcUploadsId, kSgpcChannelId.replaceFirst('UC', 'UU'));
    });

    test('give their IDs in order', () {
      expect(uploadIds(uploads(['7M4WO8CokSA', 'WIfllmGspFM'])),
          ['7M4WO8CokSA', 'WIfllmGspFM']);
    });

    test('are an error when none can be read, not "nothing is live"', () {
      for (final body in [
        '<html>',
        '[]',
        '{}',
        '{"items": []}',
        '{"items": [{"id": 1}]}'
      ]) {
        expect(() => uploadIds(body), throwsA(isA<AnswerError>()),
            reason: body);
      }
    });
  });

  group('the videos', () {
    test('give the live streams, and no ended or scheduled one', () {
      final live = liveStreams(videos([
        video('7M4WO8CokSA', state: 'live', start: '2026-11-07T08:58:59Z'),
        video('WIfllmGspFM'),
        video('CCCCCCCCCCC', state: 'upcoming'),
      ])).single;
      expect(live.videoId, '7M4WO8CokSA');
      expect(live.kind, StreamKind.audio);
      expect(live.startedAt, DateTime.utc(2026, 11, 7, 8, 58, 59));
      expect(live.url, 'https://www.youtube.com/watch?v=7M4WO8CokSA');
    });

    test('give nothing when no stream is live', () {
      expect(liveStreams(videos([video('WIfllmGspFM')])), isEmpty);
    });

    test('are an error when they are empty or have a new shape', () {
      for (final body in [
        videos([]),
        videos([
          {'id': 'WIfllmGspFM'}
        ]),
        '{"error": {}}',
      ]) {
        expect(() => liveStreams(body), throwsA(isA<AnswerError>()),
            reason: body);
      }
    });

    test('are an error for a live stream on another channel', () {
      expect(
        () => liveStreams(videos([
          video('7M4WO8CokSA',
              state: 'live', channel: 'UCxxxxxxxxxxxxxxxxxxxxxx'),
        ])),
        throwsA(isA<AnswerError>()),
      );
    });
  });

  test('reads real answers of the API', () {
    String fixture(String name) =>
        File('test/fixtures/youtube/$name.json').readAsStringSync();
    expect(uploadIds(fixture('uploads')), hasLength(5));
    final live = liveStreams(fixture('videos')).single;
    expect(live.videoId, 'P6KpeKxgflI');
    expect(live.kind, StreamKind.audio);
    expect(live.startedAt, DateTime.utc(2026, 12, 31, 2, 13, 1));
  });

  test('leaves out a stream that has ended but still says live', () {
    final ended = {
      ...video('7M4WO8CokSA', state: 'live'),
      'liveStreamingDetails': {'actualEndTime': '2026-11-07T09:00:00Z'},
    };
    expect(liveStreams(videos([ended])), isEmpty);
  });

  test('is an error for what it does not know', () {
    for (final item in [
      video('7M4WO8CokSA', state: 'paused'),
      video('7M4WO8CokSA', state: 'live', title: ' '),
    ]) {
      expect(() => liveStreams(videos([item])), throwsA(isA<AnswerError>()));
    }
    expect(
        () => uploadIds('{"items": [{"contentDetails": {"videoId": '
            '"7M4WO8CokSA"}}, {}]}'),
        throwsA(isA<AnswerError>()));
  });

  group('asking YouTube', () {
    late HttpServer server;
    final keys = <String?>[];
    setUp(() async {
      keys.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        keys.add(request.headers.value('X-Goog-Api-Key'));
        final bad = request.uri.path == '/bad';
        request.response
          ..statusCode = bad ? 403 : 200
          ..write(bad ? '{"error": {"message": "No quota."}}' : 'body')
          ..close();
      });
    });

    test('sends the key in a header, and names no key in an error', () async {
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final base = 'http://localhost:${server.port}';
      expect(await getAnswer(client, '$base/ok', 'k-1'), 'body');
      expect(keys, ['k-1']);
      await expectLater(
        getAnswer(client, '$base/bad', 'k-1'),
        throwsA(isA<AnswerError>().having((e) => e.message, 'message',
            allOf(contains('403: No quota.'), isNot(contains('k-1'))))),
      );
    });
  });

  test('says what YouTube says is wrong', () {
    expect(apiMessage('{"error": {"message": "API key\\nnot valid."}}'),
        'API key not valid.');
    expect(apiMessage('<html>'), 'no reason given.');
  });

  group('a check', () {
    late Directory out;
    setUp(() {
      out = Directory.systemTemp.createTempSync('youtube_live_test');
      addTearDown(() => out.deleteSync(recursive: true));
    });

    File file(String name) => File('${out.path}/$name');
    final at = DateTime.utc(2026, 11, 7, 11, 30);

    Future<String> Function(String) answers({
      String? videosBody,
      List<String>? asked,
    }) =>
        (url) async {
          asked?.add(url);
          if (url.contains('/playlistItems?')) {
            return uploads(['7M4WO8CokSA', 'WIfllmGspFM']);
          }
          return videosBody ??
              videos([
                video('7M4WO8CokSA', state: 'live'),
                video('WIfllmGspFM'),
              ]);
        };

    test('asks about every upload in 2 requests', () async {
      final asked = <String>[];
      await check(fetch: answers(asked: asked), out: out, now: at);
      expect(asked, hasLength(2));
      expect(Uri.parse(asked.first).queryParameters, {
        'part': 'contentDetails',
        'playlistId': kSgpcUploadsId,
        'maxResults': '50',
      });
      expect(Uri.parse(asked.last).queryParameters, {
        'part': 'snippet,liveStreamingDetails',
        'id': '7M4WO8CokSA,WIfllmGspFM',
      });
    });

    test('writes the answer and appends the start of a stream', () async {
      file('events.jsonl').writeAsStringSync('{"old":1}\n');
      await check(fetch: answers(), out: out, now: at);

      expect(file('live.json').readAsStringSync(), contains('7M4WO8CokSA'));
      final events = file('events.jsonl').readAsLinesSync();
      expect(events, hasLength(2));
      expect(events.first, '{"old":1}');
      expect(events.last, contains('"start"'));
    });

    test('keeps only the newest events', () async {
      file('events.jsonl').writeAsStringSync('{"old":1}\n' * kMaxEventLines);
      await check(fetch: answers(), out: out, now: at);

      final events = file('events.jsonl').readAsLinesSync();
      expect(events, hasLength(kMaxEventLines));
      expect(events.last, contains('"start"'));
    });

    test('reads past a damaged earlier answer', () async {
      file('live.json').writeAsStringSync('[1]');
      await check(fetch: answers(), out: out, now: at);
      expect(file('live.json').readAsStringSync(), contains('checkedAt'));
    });

    test('writes nothing when an answer cannot be read', () async {
      await expectLater(
        check(fetch: answers(videosBody: '<html></html>'), out: out, now: at),
        throwsA(isA<AnswerError>()),
      );
      expect(out.listSync(), isEmpty);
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
      expect(
          alertDue(now: now, lastAnswer: ago(90), lastAlert: ago(120)), isTrue);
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
