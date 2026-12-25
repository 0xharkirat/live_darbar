import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/src/controllers/reader_meanings_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('a toggle before the saved choice loads keeps the other language',
      () async {
    SharedPreferences.setMockInitialValues({'reader_meaning_english': false});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.listen(readerMeaningsProvider, (_, __) {});

    await container.read(readerMeaningsProvider.notifier).setPunjabi(false);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(
      container.read(readerMeaningsProvider),
      const ReaderMeanings(punjabi: false, english: false),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('reader_meaning_english'), isFalse);
  });
}
