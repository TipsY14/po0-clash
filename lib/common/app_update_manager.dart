import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

enum AppUpdatePhase {
  idle,
  downloading,
  readyToInstall,
  needsPermission,
  error,
}

typedef UpdateCacheDirFn = Future<String?> Function();
typedef CanInstallApkFn = Future<bool> Function();
typedef OpenInstallPermissionFn = Future<bool> Function();
typedef LaunchApkInstallerFn = Future<bool> Function(String path);
typedef ShowUpdateNotificationFn =
    Future<bool> Function({
      required String title,
      required String content,
      int? progress,
      int? max,
      String? apkPath,
    });
typedef CancelUpdateNotificationFn = Future<bool> Function();
typedef DownloadVerifiedApkFn =
    Future<String> Function({
      required AppUpdateInfo info,
      required ReleaseAsset apkAsset,
      required String saveDir,
      required void Function(int received, int total) onProgress,
      CancelToken? cancelToken,
    });

class AppUpdateManager extends ChangeNotifier {
  final UpdateCacheDirFn _getCacheDir;
  final CanInstallApkFn _canInstall;
  final OpenInstallPermissionFn _openPermissionSettings;
  final LaunchApkInstallerFn _launchInstaller;
  final ShowUpdateNotificationFn _showNotification;
  final CancelUpdateNotificationFn _cancelNotification;
  final DownloadVerifiedApkFn _downloadApk;

  AppUpdateManager({
    UpdateCacheDirFn? getCacheDir,
    CanInstallApkFn? canInstall,
    OpenInstallPermissionFn? openPermissionSettings,
    LaunchApkInstallerFn? launchInstaller,
    ShowUpdateNotificationFn? showNotification,
    CancelUpdateNotificationFn? cancelNotification,
    DownloadVerifiedApkFn? downloadApk,
  }) : _getCacheDir = getCacheDir ?? (() => _defaultGetCacheDir()),
       _canInstall = canInstall ?? (() => _defaultCanInstall()),
       _openPermissionSettings =
           openPermissionSettings ?? (() => _defaultOpenSettings()),
       _launchInstaller = launchInstaller ?? ((p) => _defaultInstallApk(p)),
       _showNotification = showNotification ?? _defaultShowNotification,
       _cancelNotification =
           cancelNotification ?? (() => _defaultCancelNotification()),
       _downloadApk = downloadApk ?? downloadAndVerifyApk;

  static Future<String?> _defaultGetCacheDir() async {
    if (Platform.isAndroid) {
      return await app?.getUpdateCacheDir();
    }
    if (Platform.isWindows || Platform.isMacOS) {
      final dir = await getTemporaryDirectory();
      return p.join(dir.path, 'updates');
    }
    return null;
  }

  static Future<bool> _defaultCanInstall() async {
    if (Platform.isAndroid) {
      return await app?.canRequestPackageInstalls() ?? false;
    }
    return Platform.isWindows || Platform.isMacOS;
  }

  static Future<bool> _defaultOpenSettings() async =>
      await app?.openInstallPermissionSettings() ?? false;

  static Future<bool> _defaultInstallApk(String path) async {
    if (Platform.isAndroid) {
      return await app?.installApk(path) ?? false;
    }
    if (Platform.isWindows) {
      await Process.start(path, const [], mode: ProcessStartMode.detached);
      return true;
    }
    if (Platform.isMacOS) {
      try {
        await Process.run('xattr', ['-dr', 'com.apple.quarantine', path]);
      } catch (_) {}
      await Process.start('open', [path], mode: ProcessStartMode.detached);
      return true;
    }
    return false;
  }

  static Future<bool> _defaultShowNotification({
    required String title,
    required String content,
    int? progress,
    int? max,
    String? apkPath,
  }) async {
    return await app?.showUpdateNotification(
          title: title,
          content: content,
          progress: progress,
          max: max,
          apkPath: apkPath,
        ) ??
        false;
  }

  static Future<bool> _defaultCancelNotification() async =>
      await app?.cancelUpdateNotification() ?? false;

  AppUpdatePhase _phase = AppUpdatePhase.idle;
  AppUpdateInfo? _info;
  ReleaseAsset? _apkAsset;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  String? _errorMessage;
  bool _isAppForeground = true;
  bool _pendingForegroundInstall = false;
  CancelToken? _cancelToken;

  AppUpdatePhase get phase => _phase;
  AppUpdateInfo? get info => _info;
  ReleaseAsset? get apkAsset => _apkAsset;
  int get received => _received;
  int get total => _total;
  String? get downloadedPath => _downloadedPath;
  String? get errorMessage => _errorMessage;
  bool get isAppForeground => _isAppForeground;
  bool get pendingForegroundInstall => _pendingForegroundInstall;
  bool get isDownloading => _phase == AppUpdatePhase.downloading;

  void setAppForeground(bool foreground) {
    _isAppForeground = foreground;
  }

  Future<bool> startDownload({
    required AppUpdateInfo info,
    required ReleaseAsset apkAsset,
    required String title,
    required String readySubtitle,
  }) async {
    if (_phase == AppUpdatePhase.downloading &&
        _apkAsset?.name == apkAsset.name) {
      return false;
    }
    final existingPath = _downloadedPath;
    if (existingPath != null &&
        _apkAsset?.name == apkAsset.name &&
        File(existingPath).existsSync()) {
      return installDownloaded();
    }

    _cancelToken?.cancel();
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;

    final saveDir = await _getCacheDir();
    if (saveDir == null || !identical(_cancelToken, cancelToken)) {
      return false;
    }

    _info = info;
    _apkAsset = apkAsset;
    _phase = AppUpdatePhase.downloading;
    _received = 0;
    _total = apkAsset.size;
    _downloadedPath = null;
    _errorMessage = null;
    _pendingForegroundInstall = false;
    notifyListeners();

    var lastNotifyMs = 0;
    var lastNotifyPercent = -1;
    unawaited(
      _showNotification(
        title: title,
        content: _progressContent(0, apkAsset.size),
        progress: apkAsset.size > 0 ? 0 : null,
        max: apkAsset.size > 0 ? 100 : null,
      ),
    );

    try {
      final path = await _downloadApk(
        info: info,
        apkAsset: apkAsset,
        saveDir: saveDir,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (!identical(_cancelToken, cancelToken)) return;
          _received = received;
          if (total > 0) {
            _total = total;
          }
          notifyListeners();
          final effectiveTotal = _total > 0 ? _total : apkAsset.size;
          final percent = effectiveTotal > 0
              ? ((received * 100) ~/ effectiveTotal).clamp(0, 100)
              : -1;
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final percentDelta = percent - lastNotifyPercent;
          if (nowMs - lastNotifyMs >= 1000 || percentDelta >= 2) {
            lastNotifyMs = nowMs;
            if (percent >= 0) {
              lastNotifyPercent = percent;
            }
            unawaited(
              _showNotification(
                title: title,
                content: _progressContent(received, effectiveTotal),
                progress: percent >= 0 ? percent : null,
                max: percent >= 0 ? 100 : null,
              ),
            );
          }
        },
      );
      if (!identical(_cancelToken, cancelToken)) return false;
      _downloadedPath = path;
      _phase = AppUpdatePhase.readyToInstall;
      notifyListeners();

      if (_isAppForeground) {
        await _cancelNotification();
        return await installDownloaded();
      }
      _pendingForegroundInstall = true;
      notifyListeners();
      await _showNotification(
        title: title,
        content: readySubtitle,
        apkPath: path,
      );
      return false;
    } catch (error) {
      if (!identical(_cancelToken, cancelToken)) return false;
      await _cancelNotification();
      if (error is DioException && error.type == DioExceptionType.cancel) {
        _phase = AppUpdatePhase.idle;
        _errorMessage = null;
        notifyListeners();
        return false;
      }
      _phase = AppUpdatePhase.error;
      _errorMessage = compactError(error);
      notifyListeners();
      return false;
    } finally {
      if (identical(_cancelToken, cancelToken)) {
        _cancelToken = null;
      }
    }
  }

  void cancelDownload() {
    final token = _cancelToken;
    _cancelToken = null;
    token?.cancel();
    _phase = AppUpdatePhase.idle;
    _received = 0;
    _errorMessage = null;
    _pendingForegroundInstall = false;
    notifyListeners();
    unawaited(_cancelNotification());
  }

  Future<bool> installDownloaded() async {
    final path = _downloadedPath;
    if (path == null || !File(path).existsSync()) {
      _downloadedPath = null;
      _phase = AppUpdatePhase.idle;
      _pendingForegroundInstall = false;
      notifyListeners();
      return false;
    }
    final canInstall = await _canInstall();
    if (!canInstall) {
      _phase = AppUpdatePhase.needsPermission;
      notifyListeners();
      await _openPermissionSettings();
      return false;
    }
    _pendingForegroundInstall = false;
    await _cancelNotification();
    final launched = await _launchInstaller(path);
    if (!launched) {
      _phase = AppUpdatePhase.error;
      _errorMessage = 'Failed to launch installer';
      notifyListeners();
      return false;
    }
    _phase = AppUpdatePhase.readyToInstall;
    notifyListeners();
    return true;
  }

  Future<void> onAppResumed() async {
    final path = _downloadedPath;
    if (path == null || !File(path).existsSync()) {
      return;
    }
    if (_phase == AppUpdatePhase.needsPermission) {
      if (await _canInstall()) {
        await installDownloaded();
      }
      return;
    }
    if (_pendingForegroundInstall) {
      _pendingForegroundInstall = false;
      await installDownloaded();
    }
  }

  void reset() {
    _cancelToken?.cancel();
    _cancelToken = null;
    _phase = AppUpdatePhase.idle;
    _info = null;
    _apkAsset = null;
    _received = 0;
    _total = 0;
    _downloadedPath = null;
    _errorMessage = null;
    _isAppForeground = true;
    _pendingForegroundInstall = false;
    notifyListeners();
  }

  String _progressContent(int received, int total) {
    if (total > 0) {
      return '${formatDownloadSize(received)} / ${formatDownloadSize(total)}';
    }
    return formatDownloadSize(received);
  }
}

final appUpdateManager = AppUpdateManager();
