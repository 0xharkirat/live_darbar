import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/src/core/clock.dart';

void main() {
  group('untilNextMinute', () {
    test('on the minute, a whole minute, never 0', () {
      expect(
        untilNextMinute(DateTime.utc(2026, 11, 15, 14, 13)),
        const Duration(minutes: 1),
      );
    });

    test('the rest of the minute, to the microsecond', () {
      expect(
        untilNextMinute(DateTime.utc(2026, 11, 15, 14, 13, 59, 400)),
        const Duration(milliseconds: 600),
      );
      expect(
        untilNextMinute(DateTime.utc(2026, 11, 15, 14, 13, 59, 999, 999)),
        const Duration(microseconds: 1),
      );
    });
  });

  group('amritsarWallClock', () {
    test('is UTC plus 5:30', () {
      final there = amritsarWallClock(DateTime.utc(2026, 11, 15, 14, 13));
      expect((there.hour, there.minute), (19, 43));
    });

    test('18:30 UTC is midnight in Amritsar, on the next day', () {
      final there = amritsarWallClock(DateTime.utc(2026, 11, 15, 18, 30));
      expect((there.day, there.hour, there.minute), (16, 0, 0));
    });

    test('a time read in another zone gives the same wall clock', () {
      // A fake zone, so the test can fail on a machine that is on UTC.
      final there = amritsarWallClock(
        _ElsewhereTime(DateTime.utc(2026, 11, 15, 14, 13)),
      );
      expect((there.hour, there.minute), (19, 43));
    });
  });
}

/// A time on a clock 3 hours ahead of UTC.
class _ElsewhereTime extends Fake implements DateTime {
  _ElsewhereTime(this._instant);

  final DateTime _instant;

  @override
  DateTime toUtc() => _instant;

  @override
  DateTime add(Duration duration) =>
      _instant.add(const Duration(hours: 3)).add(duration);
}
