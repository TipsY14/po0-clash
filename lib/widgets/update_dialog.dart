import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/widgets/dialog.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

class AppUpdateDialog extends StatefulWidget {
  final AppUpdateInfo info;
  final ReleaseAsset apkAsset;
  final InlineSpan changelog;
  final bool isUser;
  final AppUpdateManager? manager;

  const AppUpdateDialog({
    super.key,
    required this.info,
    required this.apkAsset,
    required this.changelog,
    required this.isUser,
    this.manager,
  });

  @override
  State<AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<AppUpdateDialog> {
  AppUpdateManager get _manager => widget.manager ?? appUpdateManager;
  bool _popped = false;

  @override
  void initState() {
    super.initState();
    _manager.addListener(_onManagerChanged);
  }

  @override
  void dispose() {
    _manager.removeListener(_onManagerChanged);
    super.dispose();
  }

  void _onManagerChanged() {
    if (!mounted) return;
    setState(() {});
  }

  bool get _tracksCurrentAsset =>
      _manager.apkAsset?.name == widget.apkAsset.name;

  AppUpdatePhase get _effectivePhase =>
      _tracksCurrentAsset ? _manager.phase : AppUpdatePhase.idle;

  Future<void> _startOrInstall(AppLocalizations appLocalizations) async {
    final readyText =
        '${widget.apkAsset.name} '
        '(${formatDownloadSize(widget.apkAsset.size)})';
    final launched = await _manager.startDownload(
      info: widget.info,
      apkAsset: widget.apkAsset,
      title: appLocalizations.discoverNewVersion,
      readySubtitle: readyText,
    );
    if (launched && mounted && !_popped) {
      _popped = true;
      Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final textTheme = Theme.of(context).textTheme;
    final colorScheme = Theme.of(context).colorScheme;
    final phase = _effectivePhase;
    final received = _tracksCurrentAsset ? _manager.received : 0;
    final total = _tracksCurrentAsset && _manager.total > 0
        ? _manager.total
        : widget.apkAsset.size;
    final progress = total > 0 ? (received / total).clamp(0.0, 1.0) : null;
    final errorMessage = _tracksCurrentAsset ? _manager.errorMessage : null;

    return PopScope(
      canPop: true,
      child: CommonDialog(
        title: appLocalizations.discoverNewVersion,
        actions: _buildActions(context, appLocalizations, phase),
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
            if (phase == AppUpdatePhase.downloading) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 6),
              Text(
                total > 0
                    ? '${formatDownloadSize(received)} / '
                          '${formatDownloadSize(total)}'
                    : formatDownloadSize(received),
                style: textTheme.bodySmall,
              ),
            ],
            if (phase == AppUpdatePhase.needsPermission) ...[
              const SizedBox(height: 8),
              Text(
                appLocalizations.settings,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.primary,
                ),
              ),
            ],
            if (phase == AppUpdatePhase.error && errorMessage != null) ...[
              const SizedBox(height: 8),
              Text(
                errorMessage,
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
    AppUpdatePhase phase,
  ) {
    if (phase == AppUpdatePhase.downloading) {
      return [
        TextButton(
          onPressed: _manager.cancelDownload,
          child: Text(appLocalizations.cancel),
        ),
        FilledButton.tonal(
          onPressed: () {
            _popped = true;
            Navigator.of(context).pop(true);
          },
          child: Text(appLocalizations.minimize),
        ),
      ];
    }
    final hasFile = _tracksCurrentAsset && _manager.downloadedPath != null;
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
        onPressed: () => _startOrInstall(appLocalizations),
        child: Text(
          phase == AppUpdatePhase.error
              ? appLocalizations.retry
              : hasFile
              ? appLocalizations.confirm
              : appLocalizations.update,
        ),
      ),
    ];
  }
}
