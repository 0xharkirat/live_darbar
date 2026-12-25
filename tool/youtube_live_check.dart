// Checks which of SGPC's YouTube streams are live now, and writes the answer
// for the app: live.json, with the video streams first.
//
// Why: SGPC streams Sri Harmandir Sahib on YouTube about 5 times a day: 3
// kirtan videos, 1 Hukamnama Katha video, and an audio stream that fills the
// gaps between the videos. The app guessed from a timetable and opened the
// channel's /live page, which can open the audio stream. Hark, 7 November
// 2026: "a correct live stream link for video only, not audio only".
//
// How: the channel's streams page marks each live stream LIVE, and its /live
// page names 1 of them. The tool opens each of those streams' own page and
// believes it only when YouTube says, for that video, that it plays, that it
// is SGPC's own channel, and that it is live now. The title says the kind:
// "(Audio)" is audio only, "Katha" is the Hukamnama Katha, and the rest is
// kirtan.
//
// It never writes "nothing is live" when it could not check: a page it cannot
// read, or a stream YouTube will not show, is an error, and nothing is
// written. The file then goes stale, and the app falls back to its
// timetable (lib/src/core/youtube_live.dart).
//
// Run by .github/workflows/youtube-live.yml every 5 minutes:
//
//   dart tool/youtube_live_check.dart --out DIR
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

/// The most streams whose own page is opened in 1 check.
const kMaxChecks = 6;

/// The most lines that events.jsonl keeps, about a year of starts and ends.
/// The job clones the file every 5 minutes, so it must not grow for ever.
const kMaxEventLines = 5000;

/// How long 1 page may take. Every page of a check fits well inside the job's
/// time limit, so a stalled answer fails the step and not the whole job.
const kPageTimeout = Duration(seconds: 20);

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

/// A page that is not what the tool expects. The run fails, and nothing is
/// written.
class PageError implements Exception {
  PageError(this.message);
  final String message;
  @override
  String toString() => 'PageError: $message';
}

final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

/// The JSON that a YouTube page sets in `var [name] = {...};`.
Map<String, Object?> _pageJson(String html, String name) {
  final start = RegExp('var $name = ').firstMatch(html);
  if (start == null) throw PageError('The page has no $name.');
  // The object ends at the `;` after its last brace. Decoding from the start
  // and growing to each `};` finds it without a JSON scanner.
  var end = html.indexOf('};', start.end);
  while (end != -1) {
    try {
      return jsonDecode(html.substring(start.end, end + 1))
          as Map<String, Object?>;
    } on FormatException {
      end = html.indexOf('};', end + 2);
    }
  }
  throw PageError('The $name on the page does not end.');
}

/// The IDs of the streams that the channel's streams page marks LIVE, in
/// page order.
///
/// Throws [PageError] when the page has no list of streams at all: then the
/// page has changed, and "no live stream" would be a guess.
List<String> liveIdsOnStreamsPage(String html) {
  final data = _pageJson(html, 'ytInitialData');
  final ids = <String>[];
  var items = 0;
  void walk(Object? node) {
    if (node is Map) {
      final lockup = node['lockupViewModel'];
      final video = node['videoRenderer'];
      final tile = lockup is Map ? lockup : video;
      if (tile is Map) {
        // A tile whose id cannot be read does not count, so a list of only
        // such tiles is an error and not "nothing is live".
        final id = tile[lockup is Map ? 'contentId' : 'videoId'];
        if (id is String && _videoId.hasMatch(id)) {
          items++;
          if (_marksLive(tile) && !ids.contains(id)) ids.add(id);
        }
        return;
      }
      node.values.forEach(walk);
    } else if (node is List) {
      node.forEach(walk);
    }
  }

  walk(data);
  if (items == 0) throw PageError('The streams page lists no streams.');
  return ids;
}

/// Whether a stream's tile carries the LIVE badge.
bool _marksLive(Map<Object?, Object?> tile) {
  var live = false;
  void walk(Object? node) {
    if (live) return;
    if (node is Map) {
      final style = node['badgeStyle'] ?? node['style'];
      if (style is String && style.endsWith('_LIVE') ||
          style == 'BADGE_STYLE_TYPE_LIVE_NOW') {
        live = true;
        return;
      }
      node.values.forEach(walk);
    } else if (node is List) {
      node.forEach(walk);
    }
  }

  walk(tile);
  return live;
}

/// The video that the channel's /live page shows, from its canonical link,
/// or null when it shows the channel instead.
///
/// Throws [PageError] for a page that is neither, such as a consent or robot
/// page.
String? idOnLivePage(String html) {
  final canonical = RegExp(
    r'<link rel="canonical" href="https://www\.youtube\.com/'
    r'(?:watch\?v=([A-Za-z0-9_-]{11})"|channel/)',
  ).firstMatch(html);
  if (canonical == null) {
    throw PageError('The /live page shows no video and no channel.');
  }
  return canonical.group(1);
}

/// A stream that its own page confirms is live on SGPC's channel.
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

/// What a stream's own page says about it: the stream when it is live on
/// SGPC's channel now, or null when it is not live (any more).
///
/// Throws [PageError] when the page cannot say: YouTube did not show the
/// video (a sign-in or robot check, for example), or the page is not about
/// [videoId]. A stream on another channel is an error too, because the
/// streams page of SGPC's channel named it.
LiveStream? checkWatchPage(String html, String videoId) {
  final player = _pageJson(html, 'ytInitialPlayerResponse');
  final status = (player['playabilityStatus'] as Map?)?['status'];
  final details = player['videoDetails'];
  // A stream that is scheduled and has not started: /live can name one.
  final waits = status == 'LIVE_STREAM_OFFLINE' &&
      details is Map &&
      details['isUpcoming'] == true;
  if (status != 'OK' && !waits || details is! Map) {
    throw PageError('YouTube did not show $videoId: status $status.');
  }
  if (details['videoId'] != videoId) {
    throw PageError('The page for $videoId is about ${details['videoId']}.');
  }
  if (details['channelId'] != kSgpcChannelId) {
    throw PageError('$videoId is on ${details['channelId']}, not SGPC.');
  }
  if (waits) return null;
  final broadcast =
      ((player['microformat'] as Map?)?['playerMicroformatRenderer']
          as Map?)?['liveBroadcastDetails'] as Map?;
  final live = details['isLive'] == true && broadcast?['isLiveNow'] != false;
  if (!live) return null;
  final title = details['title'];
  if (title is! String || title.trim().isEmpty) {
    throw PageError('$videoId has no title.');
  }
  final start = broadcast?['startTimestamp'];
  return LiveStream(
    videoId: videoId,
    title: title.trim(),
    kind: kindOf(title),
    startedAt: start is String ? DateTime.tryParse(start)?.toUtc() : null,
  );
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
  const channel = 'https://www.youtube.com/channel/$kSgpcChannelId';
  final marked = liveIdsOnStreamsPage(await fetch('$channel/streams'));
  // The /live page is a second opinion. When it shows a stream that the
  // streams page did not mark, the badge has changed shape, and the page's
  // own check below still decides. It goes first, so the limit keeps it.
  final fromLive = idOnLivePage(await fetch('$channel/live'));
  final ids = <String>{if (fromLive != null) fromLive, ...marked}.toList();
  if (ids.length > kMaxChecks) {
    stderr.writeln('Not checked: ${ids.skip(kMaxChecks).join(', ')}.');
  }

  final live = <LiveStream>[];
  for (final id in ids.take(kMaxChecks)) {
    final stream = checkWatchPage(
      await fetch('https://www.youtube.com/watch?v=$id'),
      id,
    );
    stdout.writeln(stream == null
        ? '$id: not live'
        : '$id: live, ${stream.kind.name}, "${stream.title}"');
    if (stream != null) live.add(stream);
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

Future<String> _get(HttpClient client, String url) async {
  final request = await client.getUrl(Uri.parse(url));
  request.headers
    ..set(HttpHeaders.acceptLanguageHeader, 'en')
    // Declines YouTube's cookie banner, which some regions show first.
    ..set(HttpHeaders.cookieHeader, 'SOCS=CAI');
  final response = await request.close();
  final body = await response.transform(utf8.decoder).join();
  if (response.statusCode != 200) {
    throw PageError('$url answered ${response.statusCode}.');
  }
  return body;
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
  final client = HttpClient()
    ..userAgent = 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 '
        '(KHTML, like Gecko) Chrome/130.0 Safari/537.36'
    ..connectionTimeout = kPageTimeout;
  try {
    await check(
      fetch: (url) => _get(client, url).timeout(kPageTimeout),
      out: Directory(args[1]),
      now: DateTime.now().toUtc(),
    );
  } on PageError catch (e) {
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
