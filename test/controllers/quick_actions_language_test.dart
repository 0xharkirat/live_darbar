import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/main.dart';
import 'package:live_darbar/src/controllers/locale_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The long-press menu follows the app's language.
void main() {
  testWidgets('a language change writes the quick actions again', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final written = <String>[];
    await tester.pumpWidget(ProviderScope(child: _App(written.add)));
    await tester.pumpAndSettle();
    final first = written.length;

    final container = ProviderScope.containerOf(
      tester.element(find.byType(_App)),
    );
    final next = container.read(localeController) == 'pa' ? 'en' : 'pa';
    await container.read(localeController.notifier).changeLocale(next);
    await tester.pump();

    expect(first, 1);
    expect(written.sublist(first), [next]);
  });
}

/// The top of the app, which keeps the menu as `MyApp` does.
class _App extends ConsumerStatefulWidget {
  const _App(this.write);

  final void Function(String locale) write;

  @override
  ConsumerState<_App> createState() => _AppState();
}

class _AppState extends ConsumerState<_App> {
  @override
  void initState() {
    super.initState();
    keepQuickActions(ref, widget.write);
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}
