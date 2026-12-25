// Copies SGPC's Hukamnama answer for today and yesterday into a folder, so the
// web app can read it, and adds the shabad line by line from Shabad OS.
//
// Why this exists: SGPC's feed sends no CORS header, so a browser cannot read
// it. The native apps read SGPC directly and do not use this. A GitHub Actions
// job (.github/workflows/hukamnama-mirror.yml) runs this script and commits the
// files to the `hukamnama-data` branch. raw.githubusercontent.com sends
// `access-control-allow-origin: *`, so the web app reads them from there.
//
// Run it from anywhere:
//
//   dart tool/hukamnama_mirror.dart --out /path/to/folder
//
// It writes into `<out>/hukamnama/`:
// - `YYYY-MM-DD.json`: SGPC's answer for that day. The app parses it with its
//   own parser (`Hukamnama.fromSgpc`). Without `--shabados-db` the file is
//   SGPC's answer byte for byte. With it, the file is SGPC's answer plus two
//   optional keys, `shabad` and `lines`, that tool/shabad_os.dart fills. See
//   tool/hukamnama_data_README.md for their shape.
// - `latest.json`: a copy of the newest day on disk.
// The last 31 days stay and older files are deleted.
//
// Options:
// - `--out DIR`: the folder to write into. The default is the current one.
// - `--shabados-db FILE`: the Shabad OS database file. The tool downloads and
//   checks the pinned release when the file does not exist, and only when a
//   day needs it. Without this option no lines are added.
// - `--days N`: how many days to copy, today included. The default is 2,
//   today and yesterday. At most 31.
//
// With a database, a run also adds lines again to older days that do not carry
// the current stamp, a few at a time, from the SGPC answer in the day file.
//
// Exit codes:
// - 0: every day is mirrored, or SGPC has not published it yet. Today is
//   unpublished from midnight until about 05:30 IST, and that is normal. A day
//   whose lines could not be added is still mirrored, with a warning.
// - 1: SGPC gave an answer that cannot be used. Nothing bad is written.
// - 64: wrong command line.
//
// This file imports only `dart:` libraries, so CI runs it with plain `dart`
// and no `pub get`. The SGPC day rules are copied from
// lib/src/models/sgpc_day.dart for that reason, and a test keeps the two in
// step (test/tool/hukamnama_mirror_test.dart).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'shabad_os.dart';

/// The undocumented endpoint behind SGPC's archive calendar. Same URL as
/// `kHukamnamaArchiveUrl` in the app.
const kSgpcArchiveUrl = 'https://hs.sgpc.net/hssearchhukmanamaTestCalender.php';

/// How many days stay in the folder, today included.
const kKeepDays = 31;

/// The most older days that 1 run brings up to a new stamp. It keeps a run
/// well inside the job's time limit, and the runs after it do the rest.
const kBackfillDays = 5;

/// India Standard Time, which is when SGPC's day starts. Same value as
/// `kIndiaOffset` in the app.
const kIndiaOffset = Duration(hours: 5, minutes: 30);

/// The SGPC day containing [instant], as UTC midnight.
DateTime sgpcDayOf(DateTime instant) {
  final india = instant.toUtc().add(kIndiaOffset);
  return DateTime.utc(india.year, india.month, india.day);
}

/// The day before [day].
DateTime previousDay(DateTime day) =>
    DateTime.utc(day.year, day.month, day.day - 1);

/// `YYYY-MM-DD`.
String dayIso(DateTime day) {
  final d = day.toUtc();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}';
}

/// What SGPC sent for one request.
class SgpcReply {
  const SgpcReply(this.statusCode, this.body);

  final int statusCode;
  final List<int> body;
}

/// The verdict on one SGPC reply. See [checkSgpcReply].
sealed class SgpcVerdict {
  const SgpcVerdict();
}

/// A full Hukamnama for the day asked. Safe to write to the mirror.
final class Accepted extends SgpcVerdict {
  const Accepted();
}

/// SGPC answered correctly and has no Hukamnama for the day yet.
final class NotPublished extends SgpcVerdict {
  const NotPublished();
}

/// Not usable: an error, not JSON, the wrong day, or missing text.
final class Rejected extends SgpcVerdict {
  const Rejected(this.reason);

  final String reason;
}

/// Decides whether [reply] is a Hukamnama that the app can show for [day].
///
/// Accepted only when all of these hold. They are the checks that
/// `Hukamnama.fromSgpc` makes in the app, plus the day check that
/// `HukamnamaService` makes after it:
/// - the HTTP status is 200;
/// - the body is UTF-8 JSON and a JSON object;
/// - `supported` is `true`;
/// - `hukamnama` is an object;
/// - `hukamnama.date` is [day] (`YYYY-MM-DD`);
/// - `hukamnama.ghukamnama`, the Gurmukhi text, is a string with some text.
/// Every other field (`ang`, headings, meanings, footers) is optional in the
/// app, so it is copied as SGPC sent it and not checked.
///
/// `supported: false` is [NotPublished], the way the app reads it.
SgpcVerdict checkSgpcReply(SgpcReply reply, String day) {
  if (reply.statusCode != 200) {
    return Rejected('HTTP ${reply.statusCode}.');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(reply.body));
  } on FormatException catch (e) {
    return Rejected('The body is not UTF-8 JSON (${e.message}).');
  }
  if (decoded is! Map<String, dynamic>) {
    return const Rejected('The body is not a JSON object.');
  }

  final supported = decoded['supported'];
  if (supported == false) return const NotPublished();
  if (supported != true) {
    return const Rejected('"supported" is missing or is not true or false.');
  }

  final hukamnama = decoded['hukamnama'];
  if (hukamnama is! Map<String, dynamic>) {
    return const Rejected('"hukamnama" is missing or is not an object.');
  }

  final date = hukamnama['date'];
  if (date is! String) return const Rejected('"hukamnama.date" is missing.');
  if (date.trim() != day) {
    return Rejected('Asked for $day but the answer is for ${date.trim()}.');
  }

  final text = hukamnama['ghukamnama'];
  if (text is! String || text.trim().isEmpty) {
    return const Rejected('"hukamnama.ghukamnama" is missing or empty.');
  }
  return const Accepted();
}

final _dayFile = RegExp(r'^(\d{4})-(\d{2})-(\d{2})\.json$');

/// The day a mirror file name stands for, or null for any other name
/// (`latest.json` included).
DateTime? dayOfFileName(String name) {
  final m = _dayFile.firstMatch(name);
  if (m == null) return null;
  final y = int.parse(m.group(1)!);
  final mo = int.parse(m.group(2)!);
  final d = int.parse(m.group(3)!);
  final day = DateTime.utc(y, mo, d);
  if (day.year != y || day.month != mo || day.day != d) return null;
  return day;
}

/// The names in [names] to delete: day files older than the [keepDays] days
/// that end at [today]. Other names are never listed.
List<String> namesToPrune(
  Iterable<String> names,
  DateTime today, {
  int keepDays = kKeepDays,
}) {
  final oldestKept = DateTime.utc(today.year, today.month, today.day)
      .subtract(Duration(days: keepDays - 1));
  return [
    for (final name in names)
      if (dayOfFileName(name) case final day? when day.isBefore(oldestKept))
        name,
  ];
}

/// What [mirror] did for one day.
enum DayOutcome { written, unchanged, notPublished, failed }

/// What [mirror] did in one run.
class MirrorReport {
  MirrorReport(this.outcomes, this.warnings, this.errors,
      [this.lineNotes = const {}]);

  /// Keyed by day, `YYYY-MM-DD`.
  final Map<String, DayOutcome> outcomes;

  /// What happened to the lines of each day that was checked for them, keyed
  /// by day. A day with no entry was not checked.
  final Map<String, String> lineNotes;

  /// Odd, but not a reason to fail the run.
  final List<String> warnings;

  /// One line for each day whose answer could not be used.
  final List<String> errors;

  /// 1 when SGPC sent an answer that cannot be used, else 0.
  int get exitCode => errors.isEmpty ? 0 : 1;
}

/// Mirrors SGPC's answer for today and yesterday into `<root>/hukamnama/`.
///
/// [fetch] asks SGPC for one day (`YYYY-MM-DD`). A request that throws, or an
/// answer that [checkSgpcReply] rejects, is tried up to [attempts] times in
/// all, with [pause] between tries. If it never improves, the day is
/// [DayOutcome.failed] and its file is left as it was: a good file is never
/// replaced by a bad answer.
///
/// [days] is how many days are copied, [now]'s SGPC day included (2 is today
/// and yesterday).
///
/// With a [lines] provider, each accepted day gets the `shabad` and `lines`
/// keys. See [_bodyWithLines]. A provider that fails never fails the day: the
/// day is written as SGPC sent it, and the run gets a warning.
Future<MirrorReport> mirror({
  required Directory root,
  required DateTime now,
  required Future<SgpcReply> Function(String day) fetch,
  int attempts = 3,
  Duration pause = const Duration(seconds: 5),
  int days = 2,
  LinesProvider? lines,
}) async {
  final today = sgpcDayOf(now);
  final dir = Directory('${root.path}/hukamnama')..createSync(recursive: true);
  final outcomes = <String, DayOutcome>{};
  final warnings = <String>[];
  final errors = <String>[];
  final lineNotes = <String, String>{};

  // The oldest day is asked for first and today last, so that if today fails
  // the folder is no worse. All are always asked for: one failure does not
  // skip the others.
  final wanted = [
    for (var back = days.clamp(1, kKeepDays) - 1; back >= 0; back--)
      DateTime.utc(today.year, today.month, today.day - back),
  ];
  for (final day in wanted) {
    final iso = dayIso(day);
    SgpcVerdict verdict = const Rejected('Not asked.');
    SgpcReply? reply;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        reply = await fetch(iso);
        verdict = checkSgpcReply(reply, iso);
      } on Object catch (e) {
        reply = null;
        verdict = Rejected('The request failed ($e).');
      }
      if (verdict is Accepted || verdict is NotPublished) break;
      if (attempt < attempts) await Future<void>.delayed(pause);
    }

    switch (verdict) {
      case Accepted():
        final file = File('${dir.path}/$iso.json');
        var accepted = reply!;
        if (lines != null) {
          final body = await _bodyWithLines(
            reply: accepted,
            file: file,
            provider: lines,
            warnings: warnings,
            note: (text) => lineNotes[iso] = text,
          );
          accepted = SgpcReply(200, body);
        }
        final changed = _writeIfChanged(file, accepted);
        outcomes[iso] = changed ? DayOutcome.written : DayOutcome.unchanged;
      case NotPublished():
        outcomes[iso] = DayOutcome.notPublished;
        // Today is normally unpublished until about 05:30 IST. An earlier day
        // should exist, so say so, but a day SGPC skipped must not keep the
        // job red.
        if (day != today) {
          warnings.add('SGPC has no Hukamnama for $iso, an earlier day.');
        }
      case Rejected(:final reason):
        outcomes[iso] = DayOutcome.failed;
        errors.add('$iso: $reason');
    }
  }

  if (lines != null) {
    await _backfill(
      dir: dir,
      today: today,
      done: {
        for (final MapEntry(:key, :value) in outcomes.entries)
          if (value == DayOutcome.written || value == DayOutcome.unchanged)
            '$key.json',
      },
      provider: lines,
      warnings: warnings,
      notes: lineNotes,
    );
  }

  _refreshLatest(dir);
  for (final name in namesToPrune(_names(dir), today)) {
    File('${dir.path}/$name').deleteSync();
  }
  return MirrorReport(outcomes, warnings, errors, lineNotes);
}

/// Adds lines again to kept days that do not carry the provider's stamp, such
/// as the days written before [kMatcherVersion] changed. It reads SGPC's answer
/// from the day file, so SGPC is not asked. The newest days go first, at most
/// [kBackfillDays] in 1 run, and it stops when the provider fails.
Future<void> _backfill({
  required Directory dir,
  required DateTime today,
  required Set<String> done,
  required LinesProvider provider,
  required List<String> warnings,
  required Map<String, String> notes,
}) async {
  final skip = {...done, ...namesToPrune(_names(dir), today)};
  final names = [
    for (final name in _names(dir))
      if (dayOfFileName(name) != null && !skip.contains(name)) name,
  ]..sort((a, b) => b.compareTo(a));
  var left = kBackfillDays;
  for (final name in names) {
    if (left == 0) return;
    final file = File('${dir.path}/$name');
    final day = _readObject(file);
    if (day == null || day['hukamnama'] is! Map) continue;
    if (_hasStamp(day, provider.stamp)) continue;
    left--;
    final failures = warnings.length;
    final body = await _bodyWithLines(
      reply: SgpcReply(200, file.readAsBytesSync()),
      file: file,
      provider: provider,
      warnings: warnings,
      note: (text) => notes[name.substring(0, 10)] = text,
    );
    if (warnings.length > failures) return;
    _writeIfChanged(file, SgpcReply(200, body));
  }
}

/// The two keys that [_bodyWithLines] adds to SGPC's answer.
const _addedKeys = ['shabad', 'lines'];

/// The bytes to write for [reply], SGPC's accepted answer, with the `shabad`
/// and `lines` keys of [provider] added.
///
/// The day is looked up once. A file that already holds the same SGPC answer
/// and the provider's stamp (see [LinesProvider.stamp]) is kept as it is, so a
/// run every 10 minutes does not read the database again. That holds for a day
/// that did not match, too: it is looked at again only when SGPC changes the
/// text, or when the database or the matching rules change.
///
/// When the provider throws, the file that is there is kept if it holds the
/// same SGPC answer, and else SGPC's answer is written as it came.
Future<List<int>> _bodyWithLines({
  required SgpcReply reply,
  required File file,
  required LinesProvider provider,
  required List<String> warnings,
  required void Function(String note) note,
}) async {
  // checkSgpcReply accepted the reply, so this is a JSON object.
  final sgpc = jsonDecode(utf8.decode(reply.body)) as Map<String, dynamic>;
  final existing = _readObject(file);
  final sameText = existing != null && _sameAnswer(existing, sgpc);

  if (sameText && _hasStamp(existing, provider.stamp)) {
    note('kept (${_describe(existing)})');
    return file.readAsBytesSync();
  }

  final iso = (sgpc['hukamnama'] as Map)['date'];
  try {
    final result = await provider.linesFor(
      Map<String, dynamic>.from(sgpc['hukamnama'] as Map),
    );
    final out = <String, Object?>{
      for (final entry in sgpc.entries)
        if (!_addedKeys.contains(entry.key)) entry.key: entry.value,
      'shabad': result.shabad,
      if (result.lines.isNotEmpty) 'lines': result.lines,
    };
    note(_describe(out));
    return utf8.encode(jsonEncode(out));
  } on Object catch (e) {
    warnings.add('$iso: the lines were left out ($e)');
    note('left out');
    return sameText ? file.readAsBytesSync() : reply.body;
  }
}

/// `matched, 10 lines` or `not matched: <reason>`, for the log.
String _describe(Map<String, dynamic> day) {
  final shabad = day['shabad'];
  if (shabad is! Map) return 'no lines';
  if (shabad['matched'] != true) return 'not matched: ${shabad['reason']}';
  final count = day['lines'] is List ? (day['lines'] as List).length : 0;
  return 'matched, $count lines, Ang ${shabad['ang']}';
}

Map<String, dynamic>? _readObject(File file) {
  if (!file.existsSync()) return null;
  try {
    final json = jsonDecode(utf8.decode(file.readAsBytesSync()));
    return json is Map<String, dynamic> ? json : null;
  } on FormatException {
    return null;
  }
}

/// Whether [a] and [b] hold the same SGPC answer, ignoring the keys that this
/// tool adds.
bool _sameAnswer(Map<String, dynamic> a, Map<String, dynamic> b) {
  String plain(Map<String, dynamic> m) => jsonEncode({
        for (final entry in m.entries)
          if (!_addedKeys.contains(entry.key)) entry.key: entry.value,
      });
  return plain(a) == plain(b);
}

/// Whether the `shabad` object of [day] carries every entry of [stamp].
bool _hasStamp(Map<String, dynamic> day, Map<String, Object?> stamp) {
  final shabad = day['shabad'];
  return shabad is Map &&
      stamp.entries.every((entry) => shabad[entry.key] == entry.value);
}

List<String> _names(Directory dir) => [
      for (final entry in dir.listSync())
        if (entry is File) entry.uri.pathSegments.last,
    ];

/// Writes the body of [reply] unless the file already holds those bytes.
/// Returns whether the file changed. The write goes to a temporary file first,
/// so a run that stops half way cannot leave half a Hukamnama behind.
bool _writeIfChanged(File file, SgpcReply reply) {
  if (file.existsSync() && _sameBytes(file.readAsBytesSync(), reply.body)) {
    return false;
  }
  final temp = File('${file.path}.tmp')..writeAsBytesSync(reply.body);
  temp.renameSync(file.path);
  return true;
}

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Makes `latest.json` a copy of the newest day file on disk. Every day file
/// was checked before it was written, so the newest one is the newest
/// accepted day, even when this run could not reach SGPC for today.
void _refreshLatest(Directory dir) {
  String? newest;
  DateTime? newestDay;
  for (final name in _names(dir)) {
    final day = dayOfFileName(name);
    if (day != null && (newestDay == null || day.isAfter(newestDay))) {
      newest = name;
      newestDay = day;
    }
  }
  if (newest == null) return;

  final bytes = File('${dir.path}/$newest').readAsBytesSync();
  _writeIfChanged(File('${dir.path}/latest.json'), SgpcReply(200, bytes));
}

/// Asks SGPC for one day, the way `HukamnamaService` does: a form post with
/// `selected_date`, and the `X-Requested-With` header that SGPC requires.
/// Without that header SGPC answers 200 with an empty body.
Future<SgpcReply> fetchFromSgpc(String day) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client
        .postUrl(Uri.parse(kSgpcArchiveUrl))
        .timeout(const Duration(seconds: 20));
    request.headers
      ..set('X-Requested-With', 'XMLHttpRequest')
      ..contentType = ContentType(
        'application',
        'x-www-form-urlencoded',
        charset: 'utf-8',
      );
    request.write('selected_date=$day');
    final response = await request.close().timeout(
          const Duration(seconds: 20),
        );
    final body = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      body.add(chunk);
    }
    return SgpcReply(response.statusCode, body.takeBytes());
  } finally {
    client.close(force: true);
  }
}

Future<void> main(List<String> args) async {
  const usage = 'Usage: dart tool/hukamnama_mirror.dart [--out DIR] '
      '[--shabados-db FILE] [--days N]';
  var out = '.';
  String? database;
  var days = 2;
  for (var i = 0; i < args.length; i++) {
    final hasValue = i + 1 < args.length;
    if (args[i] == '--out' && hasValue) {
      out = args[++i];
    } else if (args[i] == '--shabados-db' && hasValue) {
      database = args[++i];
    } else if (args[i] == '--days' && hasValue) {
      final n = int.tryParse(args[++i]);
      if (n == null || n < 1 || n > kKeepDays) {
        stderr.writeln('--days takes a number from 1 to $kKeepDays.');
        exit(64);
      }
      days = n;
    } else {
      stderr.writeln(usage);
      exit(64);
    }
  }

  final report = await mirror(
    root: Directory(out),
    now: DateTime.now(),
    fetch: fetchFromSgpc,
    days: days,
    lines: database == null
        ? null
        : ShabadOsLines(ShabadOsDatabase(File(database))),
  );

  // GitHub Actions turns `::warning::` and `::error::` lines into annotations.
  final inCi = Platform.environment['GITHUB_ACTIONS'] == 'true';
  for (final entry in report.outcomes.entries) {
    final note = report.lineNotes[entry.key];
    stdout.writeln(
      '${entry.key}: ${entry.value.name}${note == null ? '' : ' (lines: $note)'}',
    );
  }
  for (final MapEntry(:key, :value) in report.lineNotes.entries) {
    if (!report.outcomes.containsKey(key)) {
      stdout.writeln('$key: an older day (lines: $value)');
    }
  }
  for (final (level, message) in [
    for (final m in report.warnings) ('warning', m),
    for (final m in report.errors) ('error', m),
  ]) {
    stdout.writeln(inCi ? '::$level::$message' : '$level: $message');
  }
  exit(report.exitCode);
}
