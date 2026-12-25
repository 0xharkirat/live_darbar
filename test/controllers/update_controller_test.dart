import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:live_darbar/src/controllers/maintenance_controller.dart';
import 'package:live_darbar/src/controllers/update_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The check for a newer version that the listener asks for.
void main() {
  Map<String, dynamic> manifest(int build, {String? maintenance}) => {
        'android': {'version': '3.$build.0', 'build': build},
        if (maintenance != null) 'maintenance': maintenance,
      };

  /// [answers] is what the release file says at each read, in order. The last
  /// one stays.
  ProviderContainer launch(
    List<Map<String, dynamic>?> answers, {
    int? build = 11,
  }) {
    SharedPreferences.setMockInitialValues({});
    var reads = 0;
    final container = ProviderContainer(overrides: [
      currentBuildProvider.overrideWith((ref) async => build),
      releaseManifestProvider.overrideWith(
        (ref) async => answers[(reads++).clamp(0, answers.length - 1)],
      ),
    ]);
    addTearDown(container.dispose);
    return container;
  }

  Future<int?> dismissed() async =>
      (await SharedPreferences.getInstance()).getInt('update_dismissed_build');

  test('a release found by the check and declined is remembered', () async {
    final container = launch([manifest(12)]);
    final update = container.read(updateController.notifier);

    final found = await update.checkNow();
    await update.dismiss(shown: found);

    expect(await dismissed(), 12);
  });

  test('cannot tell from a file with no readable build', () async {
    final container = launch([
      {'android': 'soon'},
    ]);

    await expectLater(
      container.read(updateController.notifier).checkNow(),
      throwsA(isA<UpdateCheckFailed>()),
    );
  });

  test('cannot tell without a build number of its own', () async {
    final container = launch([manifest(12)], build: null);

    await expectLater(
      container.read(updateController.notifier).checkNow(),
      throwsA(isA<UpdateCheckFailed>()),
    );
  });

  test('offers a release that was declined before: the listener asked',
      () async {
    final container = launch([manifest(12)]);
    final update = container.read(updateController.notifier);
    await update.dismiss(shown: await update.checkNow());

    expect((await update.checkNow())?.build, 12);
  });

  test('a failed check keeps the maintenance message', () async {
    final container = launch([manifest(11, maintenance: 'Back soon'), null]);
    container.listen(maintenanceProvider, (_, __) {});
    expect(
      (await container.read(maintenanceProvider.future))?.en,
      'Back soon',
    );

    await expectLater(
      container.read(updateController.notifier).checkNow(),
      throwsA(isA<UpdateCheckFailed>()),
    );
    await Future<void>.delayed(Duration.zero);

    expect(
      (await container.read(maintenanceProvider.future))?.en,
      'Back soon',
    );
  });

  test('a good read with no message ends it', () async {
    final container =
        launch([manifest(11, maintenance: 'Back soon'), manifest(11)]);
    container.listen(maintenanceProvider, (_, __) {});
    await container.read(maintenanceProvider.future);

    await container.read(updateController.notifier).checkNow();
    await Future<void>.delayed(Duration.zero);

    expect(await container.read(maintenanceProvider.future), isNull);
  });
}
