import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/src/core/share.dart';

/// The clipboard, for a phone or browser with no share sheet.
void main() {
  /// Shares "text" from a button, with a sheet that answers as [sheet] says.
  /// Returns what reached the clipboard.
  Future<List<String>> pump(
    WidgetTester tester,
    Future<Object?> Function() sheet,
  ) async {
    final copied = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    const share = MethodChannel('dev.fluttercommunity.plus/share');
    messenger.setMockMethodCallHandler(share, (_) => sheet());
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        copied.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(share, null);
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => shareText(context, 'text', copied: 'Copied'),
              child: const Text('Share'),
            ),
          ),
        ),
      ),
    );
    return copied;
  }

  testWidgets('with no share sheet, the text is copied and a note says so', (
    tester,
  ) async {
    final copied = await pump(
      tester,
      () async => throw PlatformException(code: 'none'),
    );

    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(copied, ['text']);
    expect(find.text('Copied'), findsOneWidget);
  });

  testWidgets('a 2nd tap while the sheet is open copies nothing', (
    tester,
  ) async {
    final open = Completer<Object?>();
    var taps = 0;
    final copied = await pump(tester, () {
      if (taps++ == 0) return open.future;
      throw PlatformException(code: 'InvalidStateError');
    });

    await tester.tap(find.text('Share'));
    await tester.tap(find.text('Share'));
    await tester.pumpAndSettle();

    expect(copied, isEmpty);
    expect(find.text('Copied'), findsNothing);
    open.complete('shared');
    await tester.pumpAndSettle();
  });
}
