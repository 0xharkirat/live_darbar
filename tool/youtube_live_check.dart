// Checks which of SGPC's YouTube streams are live now, and writes the answer
// for the app: live.json, with the video streams first.
//
// Why: SGPC streams Sri Harmandir Sahib on YouTube about 5 times a day: 3
// kirtan videos, 1 Hukamnama Katha video, and an audio stream that fills the
// gaps between the videos. The app guessed from a timetable and opened the
// channel's /live page, which can open the audio stream. Hark, 7 November
// 2026: "a correct live stream link for video only, not audio only".
//
// How: YouTube's own Data API. It gives the newest uploads of SGPC's channel,
// a live stream included, then says for each one which channel it is on and if
// it is live now. The title says the kind: "(Audio)" is audio only, "Katha" is
// the Hukamnama Katha, and the rest is kirtan.
//
// It read the web pages of YouTube until December 2026. From GitHub's servers
// that failed each time a stream was live: 17 of 17 runs, 26 to 31 December.
//
// A check costs 2 units of the API's 10,000 a day, so 288 checks cost 576.
// The key is in YOUTUBE_API_KEY, a secret of the repository. It goes in a
// header and never in an address, so no error message can show it.
//
// It never writes "nothing is live" when it could not check: an answer it
// cannot read is an error, and nothing is written. The file then goes stale,
// and the app falls back to its timetable (lib/src/core/youtube_live.dart).
//
// Run by .github/workflows/youtube-live.yml every 5 minutes:
//
//   YOUTUBE_API_KEY=... dart tool/youtube_live_check.dart --out DIR
//
// It writes DIR/live.json, and adds a line to DIR/events.jsonl each time a
// stream starts or ends, so the record of what was live, and when, builds up.
// After a check that failed, the job runs
//
//   dart tool/youtube_live_check.dart --alert DIR
//
// which exits 1 when it is time to tell the owner (see [alertDue]).
//
// It imports only `dart:` libraries, so it runs with plain `dart`.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// The ID of SGPC's official channel, "SGPC, Sri Amritsar" (@SGPCSriAmritsar).
/// Channels that copy it exist, so only this ID is believed.
const kSgpcChannelId = 'UCYn6UEtQ771a_OWSiNBoG8w';

/// The playlist of all uploads of [kSgpcChannelId], newest first. YouTube names
/// it with the channel's ID, with UU in place of UC.
const kSgpcUploadsId = 'UUYn6UEtQ771a_OWSiNBoG8w';

/// How many of the newest uploads 1 check looks at, the most that 1 request
/// takes. SGPC adds about 7 a day, so this is about 7 days.
const kUploads = 50;

/// The most lines that events.jsonl keeps, about a year of starts and ends.
/// The job clones the file every 5 minutes, so it must not grow for ever.
const kMaxEventLines = 5000;

/// How long 1 answer may take. Both answers of a check fit well inside the job's
/// time limit, so a stalled answer fails the step and not the whole job.
const kAnswerTimeout = Duration(seconds: 20);

/// How old the last good answer is before the owner is told.
const kAlertAge = Duration(hours: 1);

/// How long after telling the owner before telling them again.
const kAlertEvery = Duration(hours: 6);

/// What a live stream carries.
enum StreamKind {
  /// Kirtan from Sri Harmandir Sahib, with video.
  kirtan,

  /// The Hukamnama Katha from Gurdwara Sri Manji Sahib, with video.
  katha,

  /// Audio only, with a still picture.
  audio,
}

/// The kind of a stream, from its title. SGPC names the audio stream
/// "Official SGPC LIVE (Audio) | Gurbani Kirtan | ..." and the katha
/// "Hukamnama Katha (discourse) Gurdwara Sri Manji Sahib ...".
StreamKind kindOf(String title) {
  if (RegExp(r'\baudio\b', caseSensitive: false).hasMatch(title)) {
    return StreamKind.audio;
  }
  if (RegExp(r'\bkatha\b', caseSensitive: false).hasMatch(title)) {
    return StreamKind.katha;
  }
  return StreamKind.kirtan;
}

/// An answer that is not what the tool expects. The run fails, and nothing is
/// written.
class AnswerError implements Exception {
  AnswerError(this.message);
  final String message;
  @override
  String toString() => 'AnswerError: $message';
}

final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// The `items` of an API answer.
List<Object?> _items(String body, String what) {
  final Object? json;
  try {
    json = jsonDecode(body);
  } on FormatException {
    throw AnswerError('The $what answer is not JSON.');
  }
  final items = json is Map ? json['items'] : null;
  if (items is! List) throw AnswerError('The $what answer has no items.');
  return items;
}

/// The IDs in an answer of `playlistItems.list`, newest first.
///
/// Throws [AnswerError] when it holds none, or when 1 cannot be read: the
/// channel has thousands of uploads, so "nothing is live" would be a guess.
List<String> uploadIds(String body) {
  final ids = <String>[
    for (final item in _items(body, 'uploads'))
      if (item case {'contentDetails': {'videoId': final String id}}
          when _videoId.hasMatch(id))
        id
      else
        throw AnswerError('An upload in the answer has a new shape.'),
  ];
  if (ids.isEmpty) throw AnswerError('The uploads answer names no video.');
  return ids;
}

/// The streams that are live now, from an answer of `videos.list`.
///
/// A video that is private or deleted is not in the answer. That is normal for
/// 1 video, but an answer with none of them is an error.
List<LiveStream> liveStreams(String body) {
  final items = _items(body, 'videos');
  if (items.isEmpty) throw AnswerError('The videos answer is empty.');
  final live = <LiveStream>[];
  for (final item in items) {
    if (item
        case {
          'id': final String id,
          'snippet': {
            'channelId': final String channel,
            'title': final String title,
            'liveBroadcastContent': final String state,
          },
        } when _videoId.hasMatch(id)) {
      // "none" is a recording or an ended stream, "upcoming" a scheduled one.
      if (state != 'live') {
        if (state == 'none' || state == 'upcoming') continue;
        throw AnswerError('$id has an unknown live state.');
      }
      final details = (item as Map)['liveStreamingDetails'];
      // The state can lag behind the end of a stream.
      if (details is Map && details['actualEndTime'] != null) continue;
      if (channel != kSgpcChannelId) {
        throw AnswerError('$id is on $channel, not SGPC.');
      }
      if (title.trim().isEmpty) throw AnswerError('$id has no title.');
      final start = details is Map ? details['actualStartTime'] : null;
      live.add(LiveStream(
        videoId: id,
        title: title.trim(),
        kind: kindOf(title),
        startedAt: start is String ? DateTime.tryParse(start)?.toUtc() : null,
      ));
    } else {
      throw AnswerError('A video in the answer has a new shape.');
    }
  }
  return live;
}

/// A stream that YouTube says is live on SGPC's channel.
class LiveStream {
  LiveStream({
    required this.videoId,
    required this.title,
    required this.kind,
    this.startedAt,
  });

  final String videoId;
  final String title;
  final StreamKind kind;
  final DateTime? startedAt;

  String get url => 'https://www.youtube.com/watch?v=$videoId';

  Map<String, Object?> toJson() => {
        'videoId': videoId,
        'kind': kind.name,
        'title': title,
        'url': url,
        if (startedAt != null) 'startedAt': _iso(startedAt!),
      };
}

/// live.json: when the check ran, and the live streams, kirtan first, then
/// katha, then audio.
Map<String, Object?> liveJson(List<LiveStream> live, DateTime checkedAt) {
  final sorted = [...live]
    ..sort((a, b) => a.kind.index.compareTo(b.kind.index));
  return {
    'checkedAt': _iso(checkedAt),
    'channelId': kSgpcChannelId,
    'live': [for (final s in sorted) s.toJson()],
  };
}

/// The lines for events.jsonl: 1 for each stream that started or ended since
/// [before], the last live.json.
List<Map<String, Object?>> events(
  Map<String, Object?>? before,
  List<LiveStream> now,
  DateTime at,
) {
  final was = <String, Map<Object?, Object?>>{
    for (final s in (before?['live'] as List?) ?? const [])
      if (s is Map && s['videoId'] is String) s['videoId'] as String: s,
  };
  final ids = {for (final s in now) s.videoId};
  return [
    for (final s in now)
      if (!was.containsKey(s.videoId))
        {'at': _iso(at), 'event': 'start', ...s.toJson()},
    for (final MapEntry(:key, :value) in was.entries)
      if (!ids.contains(key))
        {
          'at': _iso(at),
          'event': 'end',
          'videoId': key,
          'kind': value['kind'],
          'title': value['title'],
        },
  ];
}

String _iso(DateTime t) =>
    '${t.toUtc().toIso8601String().split('.').first.replaceAll('Z', '')}Z';

/// Whether to tell the owner that the check fails: the last good answer is
/// [kAlertAge] old, or there is none, and the owner was not told in the last
/// [kAlertEvery]. A good answer since then starts a new outage.
bool alertDue({
  required DateTime now,
  DateTime? lastAnswer,
  DateTime? lastAlert,
}) {
  if (lastAnswer != null && now.difference(lastAnswer) < kAlertAge) {
    return false;
  }
  return lastAlert == null ||
      (lastAnswer != null && lastAlert.isBefore(lastAnswer)) ||
      now.difference(lastAlert) >= kAlertEvery;
}

/// The object in [file], or null when it is missing or damaged.
Map<String, Object?>? _readObject(File file) {
  if (!file.existsSync()) return null;
  try {
    final json = jsonDecode(file.readAsStringSync());
    return json is Map<String, Object?> ? json : null;
  } on FormatException {
    return null;
  }
}

/// The `--alert` step, after a check that failed. Returns 1 and notes the time
/// in alert.json when [alertDue], else 0.
int alert(Directory out, DateTime now) {
  DateTime? timeIn(String name, String key) =>
      DateTime.tryParse('${_readObject(File('${out.path}/$name'))?[key]}');
  final lastAnswer = timeIn('live.json', 'checkedAt');
  final age = lastAnswer == null
      ? 'There is no good answer yet.'
      : 'The last good answer is ${now.difference(lastAnswer).inMinutes} '
          'minutes old.';
  stdout.writeln('::warning::YouTube could not be checked. $age '
      'See the "Check YouTube" step.');
  final due = alertDue(
    now: now,
    lastAnswer: lastAnswer,
    lastAlert: timeIn('alert.json', 'alertedAt'),
  );
  if (!due) return 0;
  out.createSync(recursive: true);
  File('${out.path}/alert.json')
      .writeAsStringSync('${jsonEncode({'alertedAt': _iso(now)})}\n');
  return 1;
}

/// Adds [lines] to [file], and drops the oldest ones past [kMaxEventLines].
void _appendEvents(File file, List<Map<String, Object?>> lines) {
  if (lines.isEmpty) return;
  final all = [
    if (file.existsSync())
      ...const LineSplitter().convert(file.readAsStringSync()),
    for (final line in lines) jsonEncode(line),
  ];
  final from = all.length > kMaxEventLines ? all.length - kMaxEventLines : 0;
  file.writeAsStringSync(all.skip(from).map((l) => '$l\n').join());
}

/// 1 check: asks YouTube by [fetch] and writes the answer into [out]. Throws,
/// and writes nothing, when it cannot check.
Future<void> check({
  required Future<String> Function(String url) fetch,
  required Directory out,
  required DateTime now,
}) async {
  const api = 'https://www.googleapis.com/youtube/v3';
  final ids = uploadIds(await fetch('$api/playlistItems?part=contentDetails'
      '&playlistId=$kSgpcUploadsId&maxResults=$kUploads'));
  final live = liveStreams(await fetch('$api/videos'
      '?part=snippet,liveStreamingDetails&id=${ids.join(',')}'));
  for (final stream in live) {
    stdout.writeln(
        '${stream.videoId}: live, ${stream.kind.name}, "${stream.title}"');
  }

  final file = File('${out.path}/live.json');
  final lines = events(_readObject(file), live, now);
  out.createSync(recursive: true);
  // The events go first: live.json is what the next run compares with, so
  // writing it first would lose them when the append fails.
  _appendEvents(File('${out.path}/events.jsonl'), lines);
  file.writeAsStringSync(
    '${const JsonEncoder.withIndent('  ').convert(liveJson(live, now))}\n',
  );
  stdout.writeln(
      'Live: ${live.isEmpty ? 'nothing' : live.map((s) => s.kind.name).join(', ')}. '
      '${lines.length} start or end events.');
}

/// The body of [url], asked with [key].
Future<String> getAnswer(HttpClient client, String url, String key) async {
  final request = await client.getUrl(Uri.parse(url));
  request.headers.set('X-Goog-Api-Key', key);
  final response = await request.close();
  final body = await response.transform(utf8.decoder).join();
  if (response.statusCode != 200) {
    throw AnswerError(
        'YouTube answered ${response.statusCode}: ${apiMessage(body)}');
  }
  return body;
}

/// What YouTube says is wrong, on 1 line: a bad key, or no quota left.
String apiMessage(String body) {
  try {
    if (jsonDecode(body) case {'error': {'message': final String message}}) {
      return message.replaceAll(RegExp(r'\s+'), ' ');
    }
  } on FormatException {
    // Not the API's own answer.
  }
  return 'no reason given.';
}

Future<void> main(List<String> args) async {
  if (args.length == 2 && args[0] == '--alert') {
    exitCode = alert(Directory(args[1]), DateTime.now().toUtc());
    return;
  }
  if (args.length != 2 || args[0] != '--out') {
    stderr.writeln(
        'usage: dart tool/youtube_live_check.dart --out DIR | --alert DIR');
    exitCode = 64;
    return;
  }
  final key = (Platform.environment['YOUTUBE_API_KEY'] ?? '').trim();
  if (key.isEmpty) {
    stderr.writeln('YOUTUBE_API_KEY is not set.');
    exitCode = 1;
    return;
  }
  final client = HttpClient()..connectionTimeout = kAnswerTimeout;
  try {
    await check(
      fetch: (url) => getAnswer(client, url, key).timeout(kAnswerTimeout),
      out: Directory(args[1]),
      now: DateTime.now().toUtc(),
    );
  } on AnswerError catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  } on TimeoutException {
    stderr.writeln('YouTube took too long to answer.');
    exitCode = 1;
  } on FileSystemException catch (e) {
    stderr.writeln('Could not read or write the answer: $e');
    exitCode = 1;
  } on IOException catch (e) {
    stderr.writeln('Could not reach YouTube: $e');
    exitCode = 1;
  } finally {
    client.close(force: true);
  }
}
