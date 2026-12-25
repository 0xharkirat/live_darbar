import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Whether the reader colours the word before each pause (vishraam),
/// remembered between visits.
///
/// On by default: the colours tell a reader where to rest. A listener who
/// finds them busy, or cannot tell the 2 apart, turns them off in Aa.
class ReaderPausesController extends Notifier<bool> {
  static const _key = 'reader_pauses';

  /// Set once the listener changes it, so a slow read of the saved choice does
  /// not undo the change.
  bool _changed = false;

  @override
  bool build() {
    _load();
    return true;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (_changed || !ref.mounted) return;
    state = prefs.getBool(_key) ?? true;
  }

  Future<void> set(bool on) async {
    _changed = true;
    state = on;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, on);
  }
}

final readerPausesProvider = NotifierProvider<ReaderPausesController, bool>(
  ReaderPausesController.new,
);
