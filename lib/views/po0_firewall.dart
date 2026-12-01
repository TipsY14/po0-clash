import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/po0_firewall.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _maxContentWidth = 720.0;

typedef WhitelistOverview = ({IconData icon, GlassTone tone, String title});

WhitelistOverview whitelistOverviewOf(
  AppLocalizations appLocalizations, {
  required WhitelistSummary summary,
}) {
  if (!summary.enabled) {
    return (
      icon: Icons.shield_outlined,
      tone: GlassTone.neutral,
      title: appLocalizations.po0StatusOff,
    );
  }
  if (summary.total == 0) {
    return (
      icon: Icons.key_off_rounded,
      tone: GlassTone.warning,
      title: appLocalizations.whitelistNoEntries,
    );
  }
  if (summary.isRunning) {
    return (
      icon: Icons.sync_rounded,
      tone: GlassTone.accent,
      title: appLocalizations.po0Running,
    );
  }
  if (summary.applied == 0 && summary.waiting == summary.total) {
    return (
      icon: Icons.schedule_rounded,
      tone: GlassTone.neutral,
      title: appLocalizations.po0StatusWaiting,
    );
  }
  if (summary.applied == summary.total) {
    return (
      icon: Icons.verified_user_rounded,
      tone: GlassTone.success,
      title: appLocalizations.po0StatusApplied,
    );
  }
  return (
    icon: Icons.gpp_maybe_rounded,
    tone: summary.applied == 0 ? GlassTone.danger : GlassTone.warning,
    title: appLocalizations.po0StatusPartial(summary.applied, summary.total),
  );
}

GlassTone _toneOf(Po0ResultType type) => switch (type) {
  Po0ResultType.applied => GlassTone.success,
  Po0ResultType.notApplied || Po0ResultType.disabled => GlassTone.warning,
  Po0ResultType.rejected || Po0ResultType.error => GlassTone.danger,
};

String _chipLabelOf(AppLocalizations appLocalizations, Po0ResultType type) =>
    switch (type) {
      Po0ResultType.applied => appLocalizations.po0ChipApplied,
      Po0ResultType.notApplied => appLocalizations.po0ChipNotApplied,
      Po0ResultType.disabled => appLocalizations.po0ChipDisabled,
      Po0ResultType.rejected => appLocalizations.po0ChipRejected,
      Po0ResultType.error => appLocalizations.po0ChipError,
    };

String _resultSummaryOf(
  AppLocalizations appLocalizations,
  Po0TokenResult result,
) {
  final ip = result.currentIp ?? appLocalizations.unknown;
  final message = result.message ?? '';
  return switch (result.type) {
    Po0ResultType.applied => appLocalizations.po0ResultApplied(ip),
    Po0ResultType.notApplied => appLocalizations.po0ResultNotApplied(ip),
    Po0ResultType.disabled => appLocalizations.po0ResultDisabled,
    Po0ResultType.rejected => appLocalizations.po0ResultRejected(message),
    Po0ResultType.error => appLocalizations.po0ResultError(message),
  };
}

class WhitelistView extends StatelessWidget {
  const WhitelistView({super.key});

  @override
  Widget build(BuildContext context) {
    return BaseScaffold(
      title: context.appLocalizations.whitelistTitle,
      body: Builder(
        builder: (context) => ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            8,
            16,
            24 + BottomInsetScope.of(context),
          ),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: _maxContentWidth),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [_ControlCard(), _EntriesSection(), _DirectTip()],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Ticker extends StatefulWidget {
  const _Ticker({required this.builder});

  final WidgetBuilder builder;

  @override
  State<_Ticker> createState() => _TickerState();
}

class _TickerState extends State<_Ticker>
    with WidgetsBindingObserver, ActivePollingMixin<_Ticker> {
  @override
  Duration get pollInterval => const Duration(seconds: 30);

  @override
  bool get pollOnStart => false;

  @override
  Future<void> poll(PollGuard isCurrent) async {
    if (isCurrent()) setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class _ControlCard extends ConsumerWidget {
  const _ControlCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summary = ref.watch(whitelistSummaryProvider);
    return GlassSurface(
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _OverviewHeader(summary: summary),
            const Divider(height: 0.5),
            const _AutoWhitelistRow(),
            if (summary.hasPo0) ...[
              const Divider(height: 0.5, indent: 56),
              const _PollIntervalRow(),
            ],
            if (summary.hasGgy) ...[
              const Divider(height: 0.5, indent: 56),
              const _GgyIntervalRow(),
            ],
          ],
        ),
      ),
    );
  }
}

class _OverviewHeader extends ConsumerWidget {
  const _OverviewHeader({required this.summary});

  final WhitelistSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final overview = whitelistOverviewOf(appLocalizations, summary: summary);
    final color = context.toneColor(overview.tone);
    final canRun = summary.enabled && summary.total > 0 && !summary.isRunning;
    final onQuery = canRun
        ? () => unawaited(ref.read(po0FirewallProvider.notifier).query())
        : null;
    final onWhitelist = canRun
        ? () {
            if (summary.hasPo0) {
              unawaited(ref.read(po0FirewallProvider.notifier).whitelist());
            }
            if (summary.hasGgy) {
              unawaited(ref.read(ggyFirewallProvider.notifier).whitelist());
            }
          }
        : null;
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (summary.hasPo0)
          OutlinedButton.icon(
            onPressed: onQuery,
            icon: const AppIcon(Icons.travel_explore_rounded, size: 18),
            label: Text(appLocalizations.whitelistQueryPo0),
          ),
        FilledButton.icon(
          onPressed: onWhitelist,
          icon: const AppIcon(Icons.bolt_rounded, size: 18),
          label: Text(appLocalizations.po0WhitelistNow),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final summaryRow = Row(
            children: [
              _StatusIcon(
                icon: overview.icon,
                color: color,
                spinning: summary.isRunning,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FadeBox(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        overview.title,
                        key: ValueKey(overview.title),
                        style: context.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    _Ticker(builder: (_) => _OverviewMeta(summary: summary)),
                  ],
                ),
              ),
            ],
          );
          final minRowWidth = summary.hasPo0 ? 680.0 : 520.0;
          if (constraints.maxWidth < minRowWidth) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [summaryRow, const SizedBox(height: 12), actions],
            );
          }
          return Row(
            children: [
              Expanded(child: summaryRow),
              const SizedBox(width: 16),
              actions,
            ],
          );
        },
      ),
    );
  }
}

class _OverviewMeta extends StatelessWidget {
  const _OverviewMeta({required this.summary});

  final WhitelistSummary summary;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final style = context.textTheme.bodySmall?.copyWith(
      color: context.colorScheme.onSurfaceVariant,
    );
    final monoStyle = style?.copyWith(
      fontFamily: FontFamily.jetBrainsMono.value,
      color: context.colorScheme.onSurface,
    );
    final children = <Widget>[];
    final po0Exit = summary.po0Exit;
    final ggyExit = summary.ggyExit;
    if (po0Exit != null && ggyExit != null && !sameC24(po0Exit, ggyExit)) {
      // The services report different networks; never merge them into one
      // made-up shared exit.
      for (final (service, ip) in [
        (appLocalizations.whitelistPo0Token, po0Exit),
        (appLocalizations.whitelistGgyLink, ggyExit),
      ]) {
        children.add(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(service, style: style),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  ip,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: monoStyle,
                ),
              ),
            ],
          ),
        );
      }
    } else if (whitelistSharedExitOf(summary) case final exit?) {
      children.add(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(
              Icons.my_location_rounded,
              size: 14,
              color: context.colorScheme.primary,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                exit,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: monoStyle,
              ),
            ),
          ],
        ),
      );
    }
    final lastPo0At = summary.hasPo0 ? summary.lastPo0At : null;
    final lastGgyAt = summary.hasGgy ? summary.lastGgyAt : null;
    if (lastPo0At != null) {
      children.add(
        Text(
          appLocalizations.whitelistLastPo0(
            lastPo0At.getLastUpdateTimeDesc(context),
          ),
          style: style,
        ),
      );
    }
    if (lastGgyAt != null) {
      children.add(
        Text(
          appLocalizations.whitelistLastGgy(
            lastGgyAt.getLastUpdateTimeDesc(context),
          ),
          style: style,
        ),
      );
    }
    if (children.isEmpty) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: children,
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({
    required this.icon,
    required this.color,
    required this.spinning,
  });

  static const _size = 40.0;

  final IconData icon;
  final Color color;
  final bool spinning;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: color),
      duration: context.motionDuration(Durations.medium2),
      curve: Easing.standard,
      builder: (_, animatedColor, _) {
        final accent = animatedColor ?? color;
        return DecoratedBox(
          decoration: ShapeDecoration(
            color: accent.withValues(alpha: context.glass.isDark ? 0.2 : 0.12),
            shape: const CircleBorder(),
          ),
          child: SizedBox.square(
            dimension: _size,
            child: Center(
              child: spinning
                  ? SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: accent,
                      ),
                    )
                  : AppIcon(icon, color: accent, size: 22),
            ),
          ),
        );
      },
    );
  }
}

class _AutoWhitelistRow extends ConsumerWidget {
  const _AutoWhitelistRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final enabled = ref.watch(
      po0FirewallSettingProvider.select((state) => state.enable),
    );
    return ListItem.toggle(
      leading: AppIcon(
        Icons.shield_outlined,
        size: 22,
        color: context.colorScheme.onSurfaceVariant,
      ),
      title: Text(appLocalizations.po0AutoWhitelist),
      subtitle: Text(appLocalizations.whitelistAutoDesc),
      value: enabled,
      onChanged: (value) => ref
          .read(po0FirewallSettingProvider.notifier)
          .update((state) => state.copyWith(enable: value)),
    );
  }
}

class _PollIntervalRow extends ConsumerWidget {
  const _PollIntervalRow();

  Future<void> _edit(BuildContext context, WidgetRef ref, int seconds) async {
    final appLocalizations = context.appLocalizations;
    final (:min, :max) = po0PollSecondsRange;
    final value = await dialogs.showCommonDialog<String>(
      child: InputDialog(
        title: appLocalizations.whitelistPo0Interval,
        value: '$seconds',
        suffixText: appLocalizations.seconds,
        resetValue: '${defaultPo0FirewallProps.pollSeconds}',
        inputFormatters: TextInputLimits.limit(TextInputLimits.interval),
        validator: (value) {
          final label = appLocalizations.whitelistPo0Interval;
          if (value == null || value.isEmpty) {
            return appLocalizations.emptyTip(label);
          }
          final number = int.tryParse(value);
          if (number == null) {
            return appLocalizations.numberTip(label);
          }
          if (number < min || number > max) {
            return appLocalizations.po0PollIntervalRange(min, max);
          }
          return null;
        },
      ),
    );
    if (value == null) {
      return;
    }
    ref
        .read(po0FirewallSettingProvider.notifier)
        .update((state) => state.copyWith(pollSeconds: int.parse(value)));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final seconds = ref.watch(
      po0FirewallSettingProvider.select((state) => state.pollSeconds),
    );
    final muted = context.colorScheme.onSurfaceVariant;
    return ListItem(
      leading: AppIcon(Icons.timer_outlined, size: 22, color: muted),
      title: Text(appLocalizations.whitelistPo0Interval),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            appLocalizations.secondsCount(seconds),
            style: context.textTheme.bodyMedium?.copyWith(color: muted),
          ),
          const SizedBox(width: 4),
          AppIcon(Icons.chevron_right_rounded, size: 18, color: muted),
        ],
      ),
      onTap: () => _edit(context, ref, seconds),
    );
  }
}

/// ggy's fixed cadence is information, not a setting (ADR 0013).
class _GgyIntervalRow extends StatelessWidget {
  const _GgyIntervalRow();

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return ListItem(
      leading: AppIcon(
        Icons.schedule_rounded,
        size: 22,
        color: context.colorScheme.onSurfaceVariant,
      ),
      title: Text(
        appLocalizations.whitelistGgyInterval(
          GgyFirewall.pollInterval.inSeconds,
        ),
      ),
    );
  }
}

typedef _EntryRow = ({
  Po0TokenKind kind,
  int index,
  Po0TokenEntry entry,
  Po0TokenResult? result,
});

class _EntriesSection extends ConsumerWidget {
  const _EntriesSection();

  Future<void> _edit(WidgetRef ref, {_EntryRow? row}) async {
    final result = await dialogs
        .showCommonDialog<({Po0TokenKind kind, Po0TokenEntry entry})>(
          child: _TokenEntryDialog(
            initialKind: row?.kind ?? Po0TokenKind.po0,
            entry: row?.entry,
            otherTokensOf: (kind) {
              final setting = ref.read(po0FirewallSettingProvider);
              final entries = kind == Po0TokenKind.ggy
                  ? setting.ggyEntries
                  : setting.tokenEntries;
              final editedIndex = row != null && row.kind == kind
                  ? entries.indexOf(row.entry)
                  : -1;
              return {
                for (final (i, entry) in entries.indexed)
                  if (i != editedIndex) entry.token,
              };
            },
          ),
        );
    if (result == null || !ref.context.mounted) {
      return;
    }
    final appLocalizations = ref.context.appLocalizations;
    final duplicateMessage = result.kind == Po0TokenKind.ggy
        ? appLocalizations.ggyLinkDuplicate
        : appLocalizations.po0TokenDuplicate;
    try {
      ref
          .read(po0FirewallSettingProvider.notifier)
          .update(
            (state) => switch (result.kind) {
              Po0TokenKind.po0 => state.copyWith(
                tokenEntries: _applyEntry(
                  state.tokenEntries,
                  row,
                  result.entry,
                  duplicateMessage,
                ),
              ),
              Po0TokenKind.ggy => state.copyWith(
                ggyEntries: _applyEntry(
                  state.ggyEntries,
                  row,
                  result.entry,
                  duplicateMessage,
                ),
              ),
            },
          );
    } on MessageException catch (error) {
      dialogs.showNotifier(error.message, level: MessageLevel.error);
    }
  }

  List<Po0TokenEntry> _applyEntry(
    List<Po0TokenEntry> latest,
    _EntryRow? row,
    Po0TokenEntry entry,
    String duplicateMessage,
  ) {
    final index = row == null ? -1 : latest.indexOf(row.entry);
    if (row != null && index == -1) {
      return latest;
    }
    if (latest.indexed.any(
      (it) => it.$1 != index && it.$2.token == entry.token,
    )) {
      throw MessageException(duplicateMessage);
    }
    if (row == null) {
      return [...latest, entry];
    }
    return [for (final (i, it) in latest.indexed) i == index ? entry : it];
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    _EntryRow row,
  ) async {
    final appLocalizations = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      message: TextSpan(
        text: appLocalizations.deleteTip(
          row.kind == Po0TokenKind.ggy
              ? appLocalizations.whitelistGgyLink
              : appLocalizations.whitelistPo0Token,
        ),
      ),
    );
    if (confirmed != true) {
      return;
    }
    ref
        .read(po0FirewallSettingProvider.notifier)
        .update(
          (state) => switch (row.kind) {
            Po0TokenKind.po0 => state.copyWith(
              tokenEntries: [...state.tokenEntries]..remove(row.entry),
            ),
            Po0TokenKind.ggy => state.copyWith(
              ggyEntries: [...state.ggyEntries]..remove(row.entry),
            ),
          },
        );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appLocalizations = context.appLocalizations;
    final setting = ref.watch(po0FirewallSettingProvider);
    final statuses = ref.watch(
      whitelistSummaryProvider.select((summary) => summary.entries),
    );
    final resultMap = <(Po0TokenKind, String), Po0TokenResult>{
      for (final status in statuses)
        (
          status.service == WhitelistService.ggy
              ? Po0TokenKind.ggy
              : Po0TokenKind.po0,
          status.token.value,
        ): ?status.result,
    };
    final rows = <_EntryRow>[
      for (final (index, entry) in setting.tokenEntries.indexed)
        (
          kind: Po0TokenKind.po0,
          index: index,
          entry: entry,
          result: resultMap[(Po0TokenKind.po0, entry.token.trim())],
        ),
      for (final (index, entry) in setting.ggyEntries.indexed)
        (
          kind: Po0TokenKind.ggy,
          index: index,
          entry: entry,
          result: resultMap[(Po0TokenKind.ggy, entry.token.trim())],
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassSectionLabel(
          appLocalizations.po0Tokens,
          padding: const EdgeInsets.fromLTRB(6, 20, 0, 8),
          trailing: TextButton.icon(
            onPressed: () => _edit(ref),
            icon: const AppIcon(Icons.add_rounded, size: 18),
            label: Text(appLocalizations.po0AddToken),
          ),
        ),
        GlassSurface(
          child: Material(
            type: MaterialType.transparency,
            child: rows.isEmpty
                ? ListItem(
                    leading: AppIcon(
                      Icons.key_off_rounded,
                      size: 22,
                      color: context.toneColor(GlassTone.warning),
                    ),
                    title: Text(appLocalizations.whitelistNoEntries),
                    subtitle: Text(appLocalizations.whitelistEntriesEmptyDesc),
                    trailing: AppIcon(
                      Icons.add_rounded,
                      size: 20,
                      color: context.colorScheme.onSurfaceVariant,
                    ),
                    onTap: () => _edit(ref),
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final (index, row) in rows.indexed) ...[
                        if (index > 0) const Divider(height: 0.5, indent: 48),
                        _EntryRowTile(
                          row: row,
                          onEdit: () => _edit(ref, row: row),
                          onDelete: () => _delete(context, ref, row),
                        ),
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

class _EntryRowTile extends StatelessWidget {
  const _EntryRowTile({
    required this.row,
    required this.onEdit,
    required this.onDelete,
  });

  final _EntryRow row;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final textTheme = context.textTheme;
    final colorScheme = context.colorScheme;
    final entry = row.entry;
    final result = row.result;
    final isGgy = row.kind == Po0TokenKind.ggy;
    final label = Po0Token(entry.token).label;
    final title = entry.name.isNotEmpty ? entry.name : label;
    final kindLabel = isGgy
        ? appLocalizations.whitelistGgyLink
        : appLocalizations.whitelistPo0Token;
    final tone = result == null
        ? colorScheme.onSurfaceVariant
        : context.toneColor(_toneOf(result.type));
    final isFailure =
        result != null &&
        (result.type == Po0ResultType.rejected ||
            result.type == Po0ResultType.error);
    final limit = result?.limit;
    final used = result?.whitelist.length ?? 0;
    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                AppIcon(
                  isGgy ? Icons.link_rounded : Icons.key_rounded,
                  size: 20,
                  color: tone,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                ),
                if (result != null) ...[
                  const SizedBox(width: 8),
                  _StatusLabel(
                    label: _chipLabelOf(appLocalizations, result.type),
                    color: tone,
                  ),
                ],
                const SizedBox(width: 4),
                GlassIconButton(
                  tooltip: appLocalizations.edit,
                  onPressed: onEdit,
                  icon: Icons.edit_outlined,
                ),
                GlassIconButton(
                  tooltip: appLocalizations.delete,
                  onPressed: onDelete,
                  icon: Icons.delete_outline_rounded,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(left: 32, right: 8, top: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$kindLabel · $label',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      fontFamily: FontFamily.jetBrainsMono.value,
                    ),
                  ),
                  if (result != null) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          _resultSummaryOf(appLocalizations, result),
                          style: textTheme.bodySmall?.copyWith(
                            color: isFailure
                                ? tone
                                : colorScheme.onSurfaceVariant,
                          ),
                        ),
                        if (limit != null && limit > 0)
                          Text(
                            appLocalizations.po0Usage(used, limit),
                            style: textTheme.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    if (result.whitelist.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final ipEntry in result.whitelist)
                            _WhitelistIpTag(
                              entry: ipEntry,
                              isCurrent: sameC24(ipEntry.ip, result.currentIp),
                            ),
                        ],
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusLabel extends StatelessWidget {
  const _StatusLabel({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(color: color, shape: AppShape.circle),
          child: const SizedBox.square(dimension: 6),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: context.textTheme.labelMedium?.copyWith(
            color: color,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _WhitelistIpTag extends StatelessWidget {
  const _WhitelistIpTag({required this.entry, required this.isCurrent});

  final Po0WhitelistEntry entry;
  final bool isCurrent;

  IconData? _iconOf(int? slot) {
    if (isCurrent) return Icons.my_location_rounded;
    if (slot != null) return Icons.push_pin_rounded;
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final slot = entry.slot;
    final currentAlpha = context.glass.isDark ? 0.5 : 0.7;
    final bg = isCurrent
        ? colorScheme.primaryContainer.withValues(alpha: currentAlpha)
        : colorScheme.surfaceContainerHighest;
    final fg = isCurrent
        ? colorScheme.onPrimaryContainer
        : colorScheme.onSurfaceVariant;
    final icon = _iconOf(slot);
    final tag = DecoratedBox(
      decoration: ShapeDecoration(color: bg, shape: AppShape.small),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              AppIcon(icon, size: 12, color: fg),
              const SizedBox(width: 4),
            ],
            Text(
              slot == null ? entry.ip : '${entry.ip} · $slot',
              maxLines: 1,
              style: context.textTheme.labelSmall?.copyWith(
                color: fg,
                fontFamily: FontFamily.jetBrainsMono.value,
              ),
            ),
          ],
        ),
      ),
    );
    return isCurrent
        ? Tooltip(message: context.appLocalizations.po0CurrentExit, child: tag)
        : tag;
  }
}

class _TokenEntryDialog extends StatefulWidget {
  const _TokenEntryDialog({
    required this.initialKind,
    required this.entry,
    required this.otherTokensOf,
  });

  final Po0TokenKind initialKind;
  final Po0TokenEntry? entry;
  final Set<String> Function(Po0TokenKind kind) otherTokensOf;

  @override
  State<_TokenEntryDialog> createState() => _TokenEntryDialogState();
}

class _TokenEntryDialogState extends State<_TokenEntryDialog> {
  final _formKey = GlobalKey<FormState>();
  late Po0TokenKind _kind = widget.initialKind;
  late final _tokenController = TextEditingController(
    text: widget.entry?.token,
  );
  late final _nameController = TextEditingController(text: widget.entry?.name);

  bool get _isEdit => widget.entry != null;

  bool get _isGgy => _kind == Po0TokenKind.ggy;

  @override
  void dispose() {
    _tokenController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  String? _validateToken(String? value) {
    final appLocalizations = context.appLocalizations;
    final token = value?.trim() ?? '';
    if (token.isEmpty) {
      return appLocalizations.emptyTip(_kindLabel);
    }
    if (_isGgy && !isGgyLink(token)) {
      return appLocalizations.ggyLinkInvalid;
    }
    if (!_isGgy && !isPo0Token(token)) {
      return appLocalizations.po0TokensInvalid;
    }
    if (widget.otherTokensOf(_kind).contains(token)) {
      return _isGgy
          ? appLocalizations.ggyLinkDuplicate
          : appLocalizations.po0TokenDuplicate;
    }
    return null;
  }

  String get _kindLabel => _isGgy
      ? context.appLocalizations.whitelistGgyLink
      : context.appLocalizations.whitelistPo0Token;

  void _submit() {
    if (_formKey.currentState?.validate() != true) {
      return;
    }
    Navigator.of(context).pop((
      kind: _kind,
      entry: Po0TokenEntry(
        token: _tokenController.text.trim(),
        name: _nameController.text.trim(),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    return CommonDialog(
      title: _isEdit
          ? appLocalizations.po0EditToken
          : appLocalizations.po0AddToken,
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(appLocalizations.cancel),
        ),
        TextButton(onPressed: _submit, child: Text(appLocalizations.submit)),
      ],
      child: Form(
        key: _formKey,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        child: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Column(
            spacing: 24,
            children: [
              if (_isEdit)
                Row(
                  children: [
                    Text(
                      appLocalizations.whitelistEntryType,
                      style: context.textTheme.bodyMedium?.copyWith(
                        color: context.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 12),
                    GlassPill(label: _kindLabel),
                  ],
                )
              else
                GlassSegmented<Po0TokenKind>(
                  values: Po0TokenKind.values,
                  selected: _kind,
                  labelOf: (kind) => kind == Po0TokenKind.ggy
                      ? appLocalizations.whitelistGgyLink
                      : appLocalizations.whitelistPo0Token,
                  onChanged: (kind) => setState(() => _kind = kind),
                ),
              TextFormField(
                controller: _tokenController,
                autofocus: !_isEdit,
                inputFormatters: TextInputLimits.limit(
                  _isGgy ? TextInputLimits.url : TextInputLimits.password,
                ),
                decoration: InputDecoration(
                  labelText: _kindLabel,
                  hintText: _isGgy
                      ? 'https://www.guguyun.com/…?token=ctecsfw_xxx'
                      : 'pgnfw_xxx',
                ),
                validator: _validateToken,
                onFieldSubmitted: (_) => _submit(),
              ),
              TextFormField(
                controller: _nameController,
                inputFormatters: TextInputLimits.limit(TextInputLimits.name),
                decoration: InputDecoration(
                  labelText: appLocalizations.po0TokenName,
                ),
                onFieldSubmitted: (_) => _submit(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DirectTip extends StatelessWidget {
  const _DirectTip();

  @override
  Widget build(BuildContext context) {
    final color = context.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppIcon(Icons.info_outline_rounded, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.appLocalizations.po0DirectTip,
              style: context.textTheme.bodySmall?.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}
