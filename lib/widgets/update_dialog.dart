import 'dart:async';

import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/widgets/dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

enum _UpdatePhase { idle, downloading, readyToInstall, needsPermission, error }

class AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo info;
  final ReleaseAsset apkAsset;
  final InlineSpan changelog;
  final bool isUser;

  const AppUpdateDialog({
    super.key,
    required this.info,
    required this.apkAsset,
    required this.changelog,
    required this.isUser,
  });

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog>
    with WidgetsBindingObserver {
  _UpdatePhase _phase = _UpdatePhase.idle;
  int _received = 0;
  int _total = 0;
  String? _downloadedPath;
  String? _errorMessage;
  CancelToken? _cancelToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelToken?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        _phase == _UpdatePhase.needsPermission &&
        _downloadedPath != null) {
      unawaited(_resumeInstallAfterPermission());
    }
  }

  Future<void> _resumeInstallAfterPermission() async {
    final canInstall = await app?.canRequestPackageInstalls() ?? false;
    if (!mounted || !canInstall) return;
    await _installDownloadedApk();
  }

  Future<void> _startDownload() async {
    final cacheDir = await app?.getUpdateCacheDir();
    if (cacheDir == null || !mounted) {
      return;
    }
    final cancelToken = CancelToken();
    _cancelToken = cancelToken;
    setState(() {
      _phase = _UpdatePhase.downloading;
      _received = 0;
      _total = widget.apkAsset.size;
      _errorMessage = null;
    });
    try {
      final path = await downloadAndVerifyApk(
        info: widget.info,
        apkAsset: widget.apkAsset,
        saveDir: cacheDir,
        cancelToken: cancelToken,
        onProgress: (received, total) {
          if (!mounted) return;
          setState(() {
            _received = received;
            if (total > 0) {
              _total = total;
            }
          });
        },
      );
      if (!mounted) return;
      _downloadedPath = path;
      await _installDownloadedApk();
    } catch (error) {
      if (!mounted) return;
      if (error is DioException && error.type == DioExceptionType.cancel) {
        setState(() {
          _phase = _UpdatePhase.idle;
        });
        return;
      }
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = compactError(error);
      });
    } finally {
      if (identical(_cancelToken, cancelToken)) {
        _cancelToken = null;
      }
    }
  }

  Future<void> _installDownloadedApk() async {
    final path = _downloadedPath;
    if (path == null) return;
    final canInstall = await app?.canRequestPackageInstalls() ?? false;
    if (!mounted) return;
    if (!canInstall) {
      setState(() {
        _phase = _UpdatePhase.needsPermission;
      });
      await app?.openInstallPermissionSettings();
      return;
    }
    setState(() {
      _phase = _UpdatePhase.readyToInstall;
    });
    final launched = await app?.installApk(path) ?? false;
    if (!mounted) return;
    if (launched) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _phase = _UpdatePhase.error;
        _errorMessage = 'Failed to launch installer';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final total = _total > 0 ? _total : widget.apkAsset.size;
    final progress = total > 0 ? (_received / total).clamp(0.0, 1.0) : null;

    return PopScope(
      canPop: _phase != _UpdatePhase.downloading,
      child: CommonDialog(
        title: appLocalizations.discoverNewVersion,
        actions: _buildActions(context, appLocalizations),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              constraints: const BoxConstraints(maxHeight: 200),
              child: SingleChildScrollView(
                child: SelectableText.rich(
                  TextSpan(
                    style: textTheme.labelLarge,
                    children: [widget.changelog],
                  ),
                  style: const TextStyle(overflow: TextOverflow.visible),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '${widget.apkAsset.name} '
              '(${formatDownloadSize(widget.apkAsset.size)})',
              style: textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            if (_phase == _UpdatePhase.downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 6),
              Text(
                total > 0
                    ? '${formatDownloadSize(_received)} / '
                          '${formatDownloadSize(total)}'
                    : formatDownloadSize(_received),
                style: textTheme.bodySmall,
              ),
            ],
            if (_phase == _UpdatePhase.needsPermission) ...[
              const SizedBox(height: 8),
              Text(
                appLocalizations.settings,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
            ],
            if (_phase == _UpdatePhase.error && _errorMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorMessage!,
                style: textTheme.bodySmall?.copyWith(color: colorScheme.error),
              ),
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildActions(
    BuildContext context,
    AppLocalizations appLocalizations,
  ) {
    if (_phase == _UpdatePhase.downloading) {
      return [
        TextButton(
          onPressed: () {
            _cancelToken?.cancel();
          },
          child: Text(appLocalizations.cancel),
        ),
      ];
    }
    return [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(
          widget.isUser
              ? appLocalizations.cancel
              : appLocalizations.noLongerRemind,
        ),
      ),
      TextButton(
        onPressed: () {
          unawaited(launchUrl(Uri.parse(widget.info.htmlUrl)));
          Navigator.of(context).pop(true);
        },
        child: Text(appLocalizations.goDownload),
      ),
      FilledButton(
        onPressed: _downloadedPath != null
            ? _installDownloadedApk
            : _startDownload,
        child: Text(
          _phase == _UpdatePhase.error
              ? appLocalizations.retry
              : _downloadedPath != null
              ? appLocalizations.confirm
              : appLocalizations.update,
        ),
      ),
    ];
  }
}
