import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<bool> _noopShowNotification({
  required String title,
  required String content,
  int? progress,
  int? max,
  String? apkPath,
}) async => true;

Future<bool> _noopCancelNotification() async => true;

Future<bool> _noopBool() async => true;

void main() {
  late Directory tempDir;
  late AppUpdateInfo info;
  late ReleaseAsset apkAsset;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('app_update_mgr_test_');
    apkAsset = const ReleaseAsset(
      name: 'po0-clash-6.4.6-android-arm64-v8a.apk',
      downloadUrl: 'https://example.com/arm64.apk',
      size: 1024,
    );
    info = AppUpdateInfo(
      version: '6.4.6',
      tagName: 'v6.4.6',
      body: 'notes',
      htmlUrl: 'https://example.com/release',
      apkAsset: apkAsset,
      sha256Asset: null,
    );
  });

  tearDown(() async {
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('auto-launches installer when foreground download completes', () async {
    String? installedPath;
    var canceledCount = 0;
    final apkFile = File(p.join(tempDir.path, apkAsset.name));
    Future<String> downloadApk({
      required AppUpdateInfo info,
      required ReleaseAsset apkAsset,
      required String saveDir,
      required void Function(int received, int total) onProgress,
      CancelToken? cancelToken,
    }) async {
      await apkFile.writeAsString('apk-bytes');
      onProgress(512, 1024);
      onProgress(1024, 1024);
      return apkFile.path;
    }

    final manager = AppUpdateManager(
      getCacheDir: () async => tempDir.path,
      canInstall: _noopBool,
      openPermissionSettings: _noopBool,
      launchInstaller: (path) async {
        installedPath = path;
        return true;
      },
      showNotification: _noopShowNotification,
      cancelNotification: () async {
        canceledCount++;
        return true;
      },
      downloadApk: downloadApk,
    );
    addTearDown(manager.dispose);

    final launched = await manager.startDownload(
      info: info,
      apkAsset: apkAsset,
      title: 'Update',
      readySubtitle: 'Ready',
    );

    expect(launched, isTrue);
    expect(installedPath, apkFile.path);
    expect(canceledCount, greaterThanOrEqualTo(1));
    expect(manager.pendingForegroundInstall, isFalse);
  });

  test(
    'posts ready notification in background and installs upon resume',
    () async {
      String? notifiedApkPath;
      String? installedPath;
      final apkFile = File(p.join(tempDir.path, apkAsset.name));
      Future<bool> showNotification({
        required String title,
        required String content,
        int? progress,
        int? max,
        String? apkPath,
      }) async {
        if (apkPath != null) {
          notifiedApkPath = apkPath;
        }
        return true;
      }

      Future<String> downloadApk({
        required AppUpdateInfo info,
        required ReleaseAsset apkAsset,
        required String saveDir,
        required void Function(int received, int total) onProgress,
        CancelToken? cancelToken,
      }) async {
        await apkFile.writeAsString('apk-bytes');
        return apkFile.path;
      }

      final manager = AppUpdateManager(
        getCacheDir: () async => tempDir.path,
        canInstall: _noopBool,
        openPermissionSettings: _noopBool,
        launchInstaller: (path) async {
          installedPath = path;
          return true;
        },
        showNotification: showNotification,
        cancelNotification: _noopCancelNotification,
        downloadApk: downloadApk,
      );
      addTearDown(manager.dispose);

      manager.setAppForeground(false);
      final launchedNow = await manager.startDownload(
        info: info,
        apkAsset: apkAsset,
        title: 'Update',
        readySubtitle: 'Tap to install',
      );

      expect(launchedNow, isFalse);
      expect(installedPath, isNull);
      expect(notifiedApkPath, apkFile.path);
      expect(manager.pendingForegroundInstall, isTrue);

      manager.setAppForeground(true);
      await manager.onAppResumed();

      expect(installedPath, apkFile.path);
      expect(manager.pendingForegroundInstall, isFalse);
    },
  );

  test('opens permission settings and resumes install once granted', () async {
    var allowInstall = false;
    var openedSettings = 0;
    String? installedPath;
    final apkFile = File(p.join(tempDir.path, apkAsset.name));
    Future<String> downloadApk({
      required AppUpdateInfo info,
      required ReleaseAsset apkAsset,
      required String saveDir,
      required void Function(int received, int total) onProgress,
      CancelToken? cancelToken,
    }) async {
      await apkFile.writeAsString('apk-bytes');
      return apkFile.path;
    }

    final manager = AppUpdateManager(
      getCacheDir: () async => tempDir.path,
      canInstall: () async => allowInstall,
      openPermissionSettings: () async {
        openedSettings++;
        return true;
      },
      launchInstaller: (path) async {
        installedPath = path;
        return true;
      },
      showNotification: _noopShowNotification,
      cancelNotification: _noopCancelNotification,
      downloadApk: downloadApk,
    );
    addTearDown(manager.dispose);

    final launched = await manager.startDownload(
      info: info,
      apkAsset: apkAsset,
      title: 'Update',
      readySubtitle: 'Ready',
    );

    expect(launched, isFalse);
    expect(openedSettings, 1);
    expect(manager.phase, AppUpdatePhase.needsPermission);
    expect(installedPath, isNull);

    allowInstall = true;
    await manager.onAppResumed();

    expect(installedPath, apkFile.path);
    expect(manager.phase, AppUpdatePhase.readyToInstall);
  });

  test('canceling resets phase to idle and cancels notification', () async {
    var canceledNotifications = 0;
    final gate = Completer<void>();
    Future<String> downloadApk({
      required AppUpdateInfo info,
      required ReleaseAsset apkAsset,
      required String saveDir,
      required void Function(int received, int total) onProgress,
      CancelToken? cancelToken,
    }) async {
      final whenCancel = cancelToken?.whenCancel;
      if (whenCancel != null) {
        unawaited(
          whenCancel.then((_) {
            if (!gate.isCompleted) {
              gate.completeError(
                DioException(
                  requestOptions: RequestOptions(path: apkAsset.downloadUrl),
                  type: DioExceptionType.cancel,
                ),
              );
            }
          }),
        );
      }
      await gate.future;
      return p.join(saveDir, apkAsset.name);
    }

    final manager = AppUpdateManager(
      getCacheDir: () async => tempDir.path,
      canInstall: _noopBool,
      openPermissionSettings: _noopBool,
      launchInstaller: (_) async => true,
      showNotification: _noopShowNotification,
      cancelNotification: () async {
        canceledNotifications++;
        return true;
      },
      downloadApk: downloadApk,
    );
    addTearDown(manager.dispose);

    final future = manager.startDownload(
      info: info,
      apkAsset: apkAsset,
      title: 'Update',
      readySubtitle: 'Ready',
    );
    await Future<void>.delayed(Duration.zero);
    expect(manager.isDownloading, isTrue);

    manager.cancelDownload();
    await future;

    expect(manager.phase, AppUpdatePhase.idle);
    expect(canceledNotifications, greaterThanOrEqualTo(1));
  });
}
