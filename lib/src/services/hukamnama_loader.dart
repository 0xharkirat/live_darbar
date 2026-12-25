import 'package:flutter/foundation.dart';
import 'package:live_darbar/src/models/hukamnama.dart';
import 'package:live_darbar/src/models/sgpc_day.dart';
import 'package:live_darbar/src/services/hukamnama_cache.dart';
import 'package:live_darbar/src/services/hukamnama_service.dart';

/// The newest text the service has for [today], stored on disk.
///
/// Today's if it is posted, else yesterday's. When [have] is given it is the
/// fallback for every failure, so this only throws when there is nothing to
/// show. It also skips asking for yesterday when [have] is today's, or is
/// yesterday's with its line meanings, so an app opened at 03:00 IST does not
/// make a second request to learn what it holds. Yesterday's copy without them
/// is asked for again unless [askForLines] is false.
///
/// This is the one place that decides what to ask for. The Hukamnama
/// controller uses it while the app is open, and the home screen widget's
/// background refresh uses it while the app is closed, so the two cannot
/// disagree about which day's text is the best one.
Future<Hukamnama> loadLatestHukamnama({
  required HukamnamaService service,
  required HukamnamaCache cache,
  required DateTime today,
  Hukamnama? have,
  bool askForLines = true,
}) async {
  final yesterday = previousSgpcDay(today);

  try {
    try {
      return await storeHukamnama(cache, await service.fetch(today), have);
    } on HukamnamaNotPublishedException {
      // Today's copy is better than anything left to ask for. Yesterday's with
      // no line meanings is asked for again: one saved before the apps read
      // the mirror has none, and the mirror may have them now.
      if (have != null &&
          !have.date.isBefore(yesterday) &&
          (!have.date.isBefore(today) || have.shabad != null || !askForLines)) {
        return have;
      }
      return await storeHukamnama(cache, await service.fetch(yesterday), have);
    }
  } catch (e) {
    // Offline, a timeout, or an answer that could not be read.
    if (have == null) rethrow;
    if (!kReleaseMode) debugPrint('[hukamnama] keeping ${have.date}: $e');
    return have;
  }
}

/// Stores [fresh] and returns it. When the mirror gave [fresh] no line
/// meanings, it keeps those of [have], or of the copy on disk, which the app or
/// the widget's refresh may have stored in the meantime. The read and the write
/// are 1 step ([HukamnamaCache.locked]), so the other cannot write between.
@visibleForTesting
Future<Hukamnama> storeHukamnama(
  HukamnamaCache cache,
  Hukamnama fresh,
  Hukamnama? have,
) =>
    cache.locked(() async {
      var kept = fresh.keepingShabadOf(have);
      if (kept.shabad == null) {
        kept = kept.keepingShabadOf(await cache.read(fresh.date));
      }
      await cache.write(kept);
      return kept;
    });
