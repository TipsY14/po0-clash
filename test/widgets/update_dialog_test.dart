import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/providers/action.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/widgets/update_dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../helpers/test_app.dart';

const _runningVersion = '0.8.95';

const _payload =
    '{"schemaVersion":2,"versions":[{"version":"0.8.96","tag":"v0.8.96",'
    '"date":"2026-08-16","prerelease":false,"groups":['
    '{"type":"breaking","entries":[{"id":"af20769","text":'
    '"Re-import backups"}]},'
    '{"type":"feat","entries":[{"id":"1a2b3c4","text":'
    '"Override scripts"}]}]}]}';

const _bulletsOnly =
    '<!-- flclash:changelog:begin -->\n'
    '- Override scripts\n'
    '<!-- flclash:changelog:end -->\n';

String _bodyWith(String payload) =>
    '$_bulletsOnly\n<!-- flclash:changelog:json\n$payload\n-->\n';

Map<String, dynamic> release(String? body) => <String, dynamic>{
  'tag_name': 'v0.8.96',
  'body': body,
};

Future<ProviderContainer> pumpApp(WidgetTester tester, {Locale? locale}) async {
  final container = ProviderContainer();
  addTearDown(container.dispose);
  globalState.container = container;
  // appSettingProvider is autoDispose; in the app `configProvider` keeps it
  // alive, so the test has to hold a listener or edits are dropped.
  container.listen(appSettingProvider, (_, _) {}, fireImmediately: true);
  container
      .read(viewSizeProvider.notifier)
      .update((_) => const Size(1200, 800));

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: TestApp(
        locale: locale,
        child: const Scaffold(body: SizedBox.shrink()),
      ),
    ),
  );
  await tester.pump();
  return container;
}

/// The dialog blocks until the user answers, so tests must close it before
/// awaiting the call that opened it.
Future<void> tapCancel(WidgetTester tester) async {
  await tester.tap(find.byType(TextButton).first);
  await tester.pumpAndSettle();
}

void main() {
  setUp(() {
    appUpdateManager.reset();
  });

  setUpAll(() {
    globalState.packageInfo = PackageInfo(
      appName: 'po0-clash',
      packageName: 'io.github.yuuukicreation.po0clash',
      version: _runningVersion,
      buildNumber: '1',
    );
  });

  testWidgets('renders the grouped notes carried by the release', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bodyWith(_payload)));
    await tester.pumpAndSettle();

    expect(find.textContaining('v0.8.96'), findsOneWidget);
    expect(find.textContaining('Re-import backups'), findsOneWidget);
    expect(find.textContaining('Override scripts'), findsOneWidget);
    expect(find.textContaining('Breaking changes'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('localizes the group titles but not the entries', (tester) async {
    final container = await pumpApp(tester, locale: const Locale('zh', 'CN'));

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bodyWith(_payload)));
    await tester.pumpAndSettle();

    // Entry copy comes from the release payload and is English only; the group
    // headings still follow the app locale.
    expect(find.textContaining('新功能'), findsOneWidget);
    expect(find.textContaining('Override scripts'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('falls back to the bullets of a release without a payload', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bulletsOnly));
    await tester.pumpAndSettle();

    expect(find.textContaining('- Override scripts'), findsOneWidget);

    await tapCancel(tester);
    await shown;
  });

  testWidgets('stops reminding when an automatic check is dismissed', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(data: release(_bodyWith(_payload)));
    await tester.pumpAndSettle();
    await tapCancel(tester);
    await shown;

    expect(container.read(appSettingProvider).autoCheckUpdate, isFalse);
  });

  testWidgets('a manual check keeps the setting and reports a failure', (
    tester,
  ) async {
    final container = await pumpApp(tester);

    final shown = container
        .read(commonActionProvider.notifier)
        .checkUpdateResultHandle(isUser: true);
    await tester.pumpAndSettle();

    expect(find.text('Check for updates'), findsOneWidget);

    await tapCancel(tester);
    await shown;
    expect(container.read(appSettingProvider).autoCheckUpdate, isTrue);
  });

  group('AppUpdateDialog', () {
    const asset = ReleaseAsset(
      name: 'po0-clash-6.4.5-android-arm64-v8a.apk',
      downloadUrl: 'https://example.com/arm64.apk',
      size: 20 * 1024 * 1024,
    );
    const info = AppUpdateInfo(
      version: '6.4.5',
      tagName: 'v6.4.5',
      body: 'OTA release',
      htmlUrl: 'https://example.com/release',
      apkAsset: asset,
      sha256Asset: null,
    );

    testWidgets('renders asset info and dismisses cleanly for user check', (
      tester,
    ) async {
      await pumpApp(tester);
      final future = dialogs.showCommonDialog<bool>(
        child: const AppUpdateDialog(
          info: info,
          apkAsset: asset,
          changelog: TextSpan(text: 'v6.4.5 notes'),
          isUser: true,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('v6.4.5 notes'), findsOneWidget);
      expect(
        find.text('po0-clash-6.4.5-android-arm64-v8a.apk (20.0 MB)'),
        findsOneWidget,
      );
      expect(find.text('Cancel'), findsOneWidget);

      await tapCancel(tester);
      expect(await future, isFalse);
    });

    testWidgets('shows do-not-remind for automatic check and pops false', (
      tester,
    ) async {
      await pumpApp(tester);
      final future = dialogs.showCommonDialog<bool>(
        child: const AppUpdateDialog(
          info: info,
          apkAsset: asset,
          changelog: TextSpan(text: 'Auto update notes'),
          isUser: false,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Auto update notes'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);

      await tapCancel(tester);
      expect(await future, isFalse);
    });

    testWidgets('minimizing keeps background download running', (tester) async {
      final gate = Completer<String>();
      Future<String> downloadApk({
        required AppUpdateInfo info,
        required ReleaseAsset apkAsset,
        required String saveDir,
        required void Function(int received, int total) onProgress,
        CancelToken? cancelToken,
      }) => gate.future;

      Future<bool> showNotification({
        required String title,
        required String content,
        int? progress,
        int? max,
        String? apkPath,
      }) async => true;

      final manager = AppUpdateManager(
        getCacheDir: () async => '/tmp/updates',
        downloadApk: downloadApk,
        showNotification: showNotification,
        cancelNotification: () async => true,
      );
      addTearDown(manager.dispose);

      await pumpApp(tester);
      final dialogFuture = dialogs.showCommonDialog<bool>(
        child: AppUpdateDialog(
          info: info,
          apkAsset: asset,
          changelog: const TextSpan(text: 'Downloading'),
          isUser: true,
          manager: manager,
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byType(FilledButton));
      await tester.pump();
      expect(manager.isDownloading, isTrue);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);

      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();

      expect(await dialogFuture, isTrue);
      expect(manager.isDownloading, isTrue);
    });
  });
}
