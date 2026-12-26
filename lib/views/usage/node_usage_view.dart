import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/node_usage.dart';
import 'package:fl_clash/providers/node_usage.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'usage_chart.dart';

class NodeUsageView extends ConsumerStatefulWidget {
  const NodeUsageView({super.key});

  @override
  ConsumerState<NodeUsageView> createState() => _NodeUsageViewState();
}

class _NodeUsageViewState extends ConsumerState<NodeUsageView> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(nodeUsageProvider).query,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(ref.read(nodeUsageProvider.notifier).refresh());
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _rangeLabel(NodeUsageRange range) {
    final appLocalizations = context.appLocalizations;
    return switch (range) {
      NodeUsageRange.day24h => appLocalizations.usageRange24h,
      NodeUsageRange.days7d => appLocalizations.usageRange7d,
      NodeUsageRange.days30d => appLocalizations.usageRange30d,
      NodeUsageRange.all => appLocalizations.usageRangeAll,
    };
  }

  String _sortLabel(NodeUsageSort sort) {
    final appLocalizations = context.appLocalizations;
    return switch (sort) {
      NodeUsageSort.total => appLocalizations.total,
      NodeUsageSort.down => appLocalizations.download,
      NodeUsageSort.up => appLocalizations.upload,
      NodeUsageSort.connections => appLocalizations.connections,
      NodeUsageSort.name => appLocalizations.name,
    };
  }

  Future<void> _confirmClear(NodeUsageViewState state) async {
    final appLocalizations = context.appLocalizations;
    final scheme = context.colorScheme;
    final isNodes = state.dimension == UsageDimension.nodes;
    final selectedTarget = isNodes ? state.selectedNode : state.selectedDomain;
    final message = selectedTarget != null
        ? appLocalizations.usageClearTargetConfirm(selectedTarget)
        : isNodes
        ? appLocalizations.usageClearNodesConfirm
        : appLocalizations.usageClearDomainsConfirm;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => CommonDialog(
        title: appLocalizations.usageClearDataTitle,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(appLocalizations.cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(appLocalizations.usageClear),
          ),
        ],
        child: Text(message, style: context.textTheme.bodyMedium),
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }
    final notifier = ref.read(nodeUsageProvider.notifier);
    if (isNodes) {
      await notifier.clear(node: selectedTarget);
    } else {
      await notifier.clearDomains(domain: selectedTarget);
    }
  }

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final state = ref.watch(nodeUsageProvider);
    final notifier = ref.read(nodeUsageProvider.notifier);
    final isNodes = state.dimension == UsageDimension.nodes;
    final summary = state.activeSummary;
    final selectedTarget = isNodes ? state.selectedNode : state.selectedDomain;
    final filteredNodes = isNodes
        ? state.filteredNodes
        : const <NodeUsageEntry>[];
    final filteredDomains = isNodes
        ? const <DomainUsageEntry>[]
        : state.filteredDomains;
    final rawCount = isNodes
        ? state.report.nodes.length
        : state.domainReport.domains.length;
    final filteredCount = isNodes
        ? filteredNodes.length
        : filteredDomains.length;
    final reportTotal = isNodes ? state.report.total : state.domainReport.total;
    final maxEntryTotal = isNodes
        ? filteredNodes.fold<int>(0, (best, e) => math.max(best, e.total))
        : filteredDomains.fold<int>(0, (best, e) => math.max(best, e.total));

    if (_searchController.text != state.query) {
      _searchController.value = TextEditingValue(
        text: state.query,
        selection: TextSelection.collapsed(offset: state.query.length),
      );
    }

    return CommonScaffold(
      title: appLocalizations.usage,
      body: RefreshIndicator(
        onRefresh: notifier.refresh,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final horizontalPadding = constraints.maxWidth > 1080
                ? (constraints.maxWidth - 1048) / 2
                : 16.0;
            return CustomScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.fromLTRB(
                    horizontalPadding,
                    12,
                    horizontalPadding,
                    12,
                  ),
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _TopControls(
                          dimension: state.dimension,
                          range: state.range,
                          rangeLabelOf: _rangeLabel,
                          onDimensionChanged: notifier.setDimension,
                          onRangeChanged: notifier.setRange,
                        ),
                        if (state.error != null) ...[
                          const SizedBox(height: 12),
                          _ErrorBanner(
                            message:
                                '${appLocalizations.usageErrorPrefix}: '
                                '${state.error}',
                            onRetry: notifier.refresh,
                          ),
                        ],
                        const SizedBox(height: 12),
                        _SummaryCard(summary: summary, loading: state.loading),
                        if (selectedTarget != null) ...[
                          const SizedBox(height: 12),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: InputChip(
                              avatar: const Icon(
                                Icons.filter_alt_outlined,
                                size: 18,
                              ),
                              label: Text(
                                appLocalizations.usageSelectedFilter(
                                  selectedTarget,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                              deleteIcon: const Icon(Icons.close, size: 18),
                              onDeleted: () {
                                if (isNodes) {
                                  unawaited(notifier.selectNode(null));
                                } else {
                                  unawaited(notifier.selectDomain(null));
                                }
                              },
                            ),
                          ),
                        ],
                        const SizedBox(height: 12),
                        GlassSurface(
                          padding: const EdgeInsets.all(16),
                          child: UsageChart(
                            series: state.activeSeries,
                            bucket: summary.bucket,
                          ),
                        ),
                        if (selectedTarget != null) ...[
                          const SizedBox(height: 12),
                          _LiveConnectionsCard(
                            connections: state.activeLiveConnections,
                          ),
                        ],
                        const SizedBox(height: 16),
                        _FilterToolbar(
                          controller: _searchController,
                          searchHint: isNodes
                              ? appLocalizations.usageSearchNodesHint
                              : appLocalizations.usageSearchDomainsHint,
                          sort: state.sort,
                          sortLabelOf: _sortLabel,
                          includeDirect: state.includeDirect,
                          loading: state.loading,
                          onQueryChanged: notifier.setQuery,
                          onSortChanged: notifier.setSort,
                          onIncludeDirectChanged: notifier.setIncludeDirect,
                          onRefresh: notifier.refresh,
                          onClear: () => _confirmClear(state),
                        ),
                      ],
                    ),
                  ),
                ),
                if (rawCount == 0 && !state.loading)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      12,
                      horizontalPadding,
                      32,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        child: NullStatus(
                          illustration: NullStatusIllustration.data,
                          label: isNodes
                              ? appLocalizations.usageEmptyNodes
                              : appLocalizations.usageEmptyDomains,
                        ),
                      ),
                    ),
                  )
                else if (filteredCount == 0 && !state.loading)
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      0,
                      horizontalPadding,
                      32,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: GlassSurface(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 24,
                        ),
                        child: Center(
                          child: Text(
                            appLocalizations.usageNoMatches,
                            style: context.textTheme.bodyMedium?.copyWith(
                              color: context.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      horizontalPadding,
                      0,
                      horizontalPadding,
                      32,
                    ),
                    sliver: SliverToBoxAdapter(
                      child: GlassSurface(
                        child: Column(
                          children: [
                            for (var i = 0; i < filteredCount; i++) ...[
                              if (i > 0)
                                Divider(
                                  height: 1,
                                  thickness: 0.5,
                                  color: context.glass.separator.withValues(
                                    alpha: 0.5,
                                  ),
                                ),
                              if (isNodes)
                                _UsageEntryTile(
                                  rank: i + 1,
                                  title: filteredNodes[i].name,
                                  activeConnections:
                                      filteredNodes[i].activeConnections,
                                  topDomains: filteredNodes[i].topDomains,
                                  up: filteredNodes[i].up,
                                  down: filteredNodes[i].down,
                                  total: filteredNodes[i].total,
                                  connections: filteredNodes[i].connections,
                                  lastSeen: filteredNodes[i].lastSeen,
                                  direct: filteredNodes[i].direct,
                                  reportTotal: reportTotal,
                                  maxEntryTotal: maxEntryTotal,
                                  selected:
                                      selectedTarget == filteredNodes[i].name,
                                  onTap: () {
                                    final name = filteredNodes[i].name;
                                    unawaited(
                                      notifier.selectNode(
                                        selectedTarget == name ? null : name,
                                      ),
                                    );
                                  },
                                )
                              else
                                _UsageEntryTile(
                                  rank: i + 1,
                                  title: filteredDomains[i].domain,
                                  lastNode: filteredDomains[i].lastNode,
                                  lastRule: filteredDomains[i].lastRule,
                                  activeConnections:
                                      filteredDomains[i].activeConnections,
                                  up: filteredDomains[i].up,
                                  down: filteredDomains[i].down,
                                  total: filteredDomains[i].total,
                                  connections: filteredDomains[i].connections,
                                  lastSeen: filteredDomains[i].lastSeen,
                                  direct: filteredDomains[i].direct,
                                  reportTotal: reportTotal,
                                  maxEntryTotal: maxEntryTotal,
                                  selected:
                                      selectedTarget ==
                                      filteredDomains[i].domain,
                                  onTap: () {
                                    final domain = filteredDomains[i].domain;
                                    unawaited(
                                      notifier.selectDomain(
                                        selectedTarget == domain
                                            ? null
                                            : domain,
                                      ),
                                    );
                                  },
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _TopControls extends StatelessWidget {
  const _TopControls({
    required this.dimension,
    required this.range,
    required this.rangeLabelOf,
    required this.onDimensionChanged,
    required this.onRangeChanged,
  });

  final UsageDimension dimension;
  final NodeUsageRange range;
  final String Function(NodeUsageRange range) rangeLabelOf;
  final ValueChanged<UsageDimension> onDimensionChanged;
  final ValueChanged<NodeUsageRange> onRangeChanged;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final dimensionSwitch = GlassSegmented<UsageDimension>(
      height: 38,
      values: UsageDimension.values,
      selected: dimension,
      labelOf: (item) => switch (item) {
        UsageDimension.nodes => appLocalizations.nodes,
        UsageDimension.domains => appLocalizations.domains,
      },
      onChanged: onDimensionChanged,
    );
    final rangeSwitch = GlassSegmented<NodeUsageRange>(
      height: 38,
      values: NodeUsageRange.values,
      selected: range,
      labelOf: rangeLabelOf,
      onChanged: onRangeChanged,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 620) {
          return Row(
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 240),
                child: dimensionSwitch,
              ),
              const Spacer(),
              const SizedBox(width: 12),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 320),
                child: rangeSwitch,
              ),
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [dimensionSwitch, const SizedBox(height: 10), rangeSwitch],
        );
      },
    );
  }
}

class _ErrorBanner extends StatelessWidget {
  const _ErrorBanner({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return GlassSurface(
      color: scheme.errorContainer,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 18, color: scheme.onErrorContainer),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: context.textTheme.bodySmall?.copyWith(
                color: scheme.onErrorContainer,
              ),
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(
              context.appLocalizations.retry,
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary, required this.loading});

  final UsageReportSummary summary;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final scheme = context.colorScheme;
    final storageText = appLocalizations.usageStorageSize(
      formatUsageBytes(summary.storageBytes),
    );

    final tiles = [
      _KpiItem(
        label: appLocalizations.total,
        value: formatUsageBytes(summary.total),
      ),
      _KpiItem(
        label: appLocalizations.download,
        value: formatUsageBytes(summary.totalDown),
        color: scheme.primary,
      ),
      _KpiItem(
        label: appLocalizations.upload,
        value: formatUsageBytes(summary.totalUp),
        color: scheme.tertiary,
      ),
      _KpiItem(
        label: appLocalizations.connections,
        value: summary.totalConnections.toString(),
      ),
    ];

    return GlassSurface(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (loading)
            const LinearProgressIndicator(minHeight: 2)
          else
            const SizedBox(height: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: GlassPill(
                    label: storageText,
                    color: scheme.onSurfaceVariant,
                    icon: Icons.storage_outlined,
                  ),
                ),
                const SizedBox(height: 8),
                LayoutBuilder(
                  builder: (context, constraints) {
                    if (constraints.maxWidth >= 540) {
                      return Row(
                        children: [
                          for (final tile in tiles) Expanded(child: tile),
                        ],
                      );
                    }
                    return Column(
                      children: [
                        Row(
                          children: [
                            Expanded(child: tiles[0]),
                            Expanded(child: tiles[1]),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(child: tiles[2]),
                            Expanded(child: tiles[3]),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiItem extends StatelessWidget {
  const _KpiItem({required this.label, required this.value, this.color});

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.textTheme.labelSmall?.copyWith(
            color: context.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.textTheme.titleMedium?.copyWith(
            color: color ?? context.colorScheme.onSurface,
            fontWeight: FontWeight.w600,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _FilterToolbar extends StatelessWidget {
  const _FilterToolbar({
    required this.controller,
    required this.searchHint,
    required this.sort,
    required this.sortLabelOf,
    required this.includeDirect,
    required this.loading,
    required this.onQueryChanged,
    required this.onSortChanged,
    required this.onIncludeDirectChanged,
    required this.onRefresh,
    required this.onClear,
  });

  final TextEditingController controller;
  final String searchHint;
  final NodeUsageSort sort;
  final String Function(NodeUsageSort sort) sortLabelOf;
  final bool includeDirect;
  final bool loading;
  final ValueChanged<String> onQueryChanged;
  final ValueChanged<NodeUsageSort> onSortChanged;
  final ValueChanged<bool> onIncludeDirectChanged;
  final VoidCallback onRefresh;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final searchField = ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 160, maxWidth: 320),
      child: TextField(
        controller: controller,
        onChanged: onQueryChanged,
        decoration: InputDecoration(
          hintText: searchHint,
          isDense: true,
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: controller.text.isNotEmpty
              ? IconButton(
                  tooltip: appLocalizations.usageClear,
                  onPressed: () {
                    controller.clear();
                    onQueryChanged('');
                  },
                  icon: const Icon(Icons.close, size: 16),
                )
              : null,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 10,
          ),
        ),
      ),
    );

    final sortButton = PopupMenuButton<NodeUsageSort>(
      tooltip: appLocalizations.sort,
      initialValue: sort,
      onSelected: onSortChanged,
      itemBuilder: (context) => [
        for (final option in NodeUsageSort.values)
          PopupMenuItem<NodeUsageSort>(
            value: option,
            child: Row(
              children: [
                if (option == sort)
                  const Icon(Icons.check, size: 16)
                else
                  const SizedBox(width: 16),
                const SizedBox(width: 8),
                Text(sortLabelOf(option)),
              ],
            ),
          ),
      ],
      child: GlassSurface(
        borderRadius: AppRadius.small,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.sort, size: 18),
            const SizedBox(width: 6),
            Text(sortLabelOf(sort), style: context.textTheme.labelLarge),
          ],
        ),
      ),
    );

    final directChip = FilterChip(
      label: Text(appLocalizations.usageIncludeDirect),
      selected: includeDirect,
      onSelected: onIncludeDirectChanged,
    );

    final actions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: appLocalizations.usageRefresh,
          onPressed: loading ? null : onRefresh,
          icon: const Icon(Icons.refresh),
        ),
        IconButton(
          tooltip: appLocalizations.usageClear,
          onPressed: onClear,
          icon: const Icon(Icons.delete_outline),
        ),
      ],
    );

    return Wrap(
      spacing: 10,
      runSpacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [searchField, sortButton, directChip, actions],
    );
  }
}

class _UsageEntryTile extends StatelessWidget {
  const _UsageEntryTile({
    required this.rank,
    required this.title,
    this.lastNode = '',
    this.lastRule = '',
    this.activeConnections = 0,
    this.topDomains = const [],
    required this.up,
    required this.down,
    required this.total,
    required this.connections,
    required this.lastSeen,
    required this.direct,
    required this.reportTotal,
    required this.maxEntryTotal,
    required this.selected,
    required this.onTap,
  });

  final int rank;
  final String title;
  final String lastNode;
  final String lastRule;
  final int activeConnections;
  final List<String> topDomains;
  final int up;
  final int down;
  final int total;
  final int connections;
  final int lastSeen;
  final bool direct;
  final int reportTotal;
  final int maxEntryTotal;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final appLocalizations = context.appLocalizations;
    final share = reportTotal > 0 ? (total / reportTotal) * 100 : 0.0;
    final barFill = maxEntryTotal > 0 ? total / maxEntryTotal : 0.0;
    final downShare = total > 0 ? down / total : 0.0;
    final upShare = total > 0 ? up / total : 0.0;
    final lastSeenText = lastSeen > 0
        ? DateTime.fromMillisecondsSinceEpoch(
            lastSeen * 1000,
            isUtc: true,
          ).toLocal().getLastUpdateTimeDesc(context)
        : null;

    return Material(
      color: selected
          ? scheme.secondaryContainer.withValues(alpha: 0.45)
          : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 28,
                    child: Text(
                      '$rank',
                      style: context.textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  Expanded(
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: context.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (direct)
                          GlassPill(label: 'DIRECT', color: scheme.secondary),
                        if (activeConnections > 0)
                          GlassPill(
                            label: appLocalizations.usageActiveShort(
                              activeConnections,
                            ),
                            color: scheme.primary,
                            icon: Icons.bolt,
                          ),
                        if (lastNode.isNotEmpty)
                          GlassPill(
                            label: lastNode,
                            color: scheme.onSurfaceVariant,
                          ),
                        if (lastRule.isNotEmpty)
                          GlassPill(
                            label: lastRule,
                            color: scheme.secondary,
                            icon: Icons.alt_route,
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        formatUsageBytes(total),
                        style: context.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      Text(
                        '${share.toStringAsFixed(1)}%',
                        style: context.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _StackedSplitBar(
                      fillFraction: barFill,
                      downFraction: downShare,
                      upFraction: upShare,
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        Text(
                          '↓ ${formatUsageBytes(down)}',
                          style: context.textTheme.labelSmall?.copyWith(
                            color: scheme.primary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          '↑ ${formatUsageBytes(up)}',
                          style: context.textTheme.labelSmall?.copyWith(
                            color: scheme.tertiary,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          appLocalizations.usageConnectionsShort(connections),
                          style: context.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        if (lastSeenText != null)
                          Text(
                            appLocalizations.usageLastSeen(lastSeenText),
                            style: context.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                    if (topDomains.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            appLocalizations.usageTopDomainsLabel,
                            style: context.textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          for (final domain in topDomains.take(3))
                            GlassPill(
                              label: domain,
                              color: scheme.onSurfaceVariant,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveConnectionsCard extends StatelessWidget {
  const _LiveConnectionsCard({required this.connections});

  final List<LiveConnectionAudit> connections;

  @override
  Widget build(BuildContext context) {
    final appLocalizations = context.appLocalizations;
    final scheme = context.colorScheme;
    return GlassSurface(
      key: const ValueKey('usage-live-connections-card'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.radar, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  appLocalizations.usageLiveConnectionsTitle,
                  style: context.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              if (connections.isNotEmpty)
                GlassPill(
                  label: appLocalizations.usageActiveShort(connections.length),
                  color: scheme.primary,
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (connections.isEmpty)
            Text(
              appLocalizations.usageNoLiveConnections,
              style: context.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            )
          else
            for (var i = 0; i < connections.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 16,
                  thickness: 0.5,
                  color: context.glass.separator.withValues(alpha: 0.5),
                ),
              _LiveConnectionRow(conn: connections[i]),
            ],
        ],
      ),
    );
  }
}

class _LiveConnectionRow extends StatelessWidget {
  const _LiveConnectionRow({required this.conn});

  final LiveConnectionAudit conn;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final endpoint = conn.dstPort.isNotEmpty
        ? '${conn.host}:${conn.dstPort}'
        : conn.host;
    final ruleLabel = conn.formattedRule;
    final chainText = conn.chains.isNotEmpty
        ? conn.chains.reversed.join(' → ')
        : conn.node;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                endpoint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              '↓ ${formatUsageBytes(conn.down)}  '
              '↑ ${formatUsageBytes(conn.up)}',
              style: context.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (ruleLabel.isNotEmpty)
              GlassPill(
                label: ruleLabel,
                color: scheme.secondary,
                icon: Icons.alt_route,
              ),
            if (conn.process.isNotEmpty)
              GlassPill(label: conn.process, color: scheme.onSurfaceVariant),
            if (conn.network.isNotEmpty)
              GlassPill(
                label: conn.network.toUpperCase(),
                color: scheme.onSurfaceVariant,
              ),
            Text(
              chainText,
              style: context.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StackedSplitBar extends StatelessWidget {
  const _StackedSplitBar({
    required this.fillFraction,
    required this.downFraction,
    required this.upFraction,
  });

  final double fillFraction;
  final double downFraction;
  final double upFraction;

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final clampedFill = fillFraction.clamp(0.0, 1.0);
    final downFlex = math.max(0, (downFraction * 1000).round());
    final upFlex = math.max(0, (upFraction * 1000).round());

    return ClipRRect(
      borderRadius: AppRadius.full,
      child: SizedBox(
        height: 6,
        child: ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: clampedFill <= 0 || (downFlex == 0 && upFlex == 0)
              ? const SizedBox.shrink()
              : FractionallySizedBox(
                  alignment: Alignment.centerLeft,
                  widthFactor: clampedFill,
                  child: Row(
                    children: [
                      if (downFlex > 0)
                        Expanded(
                          flex: downFlex,
                          child: ColoredBox(color: scheme.primary),
                        ),
                      if (upFlex > 0)
                        Expanded(
                          flex: upFlex,
                          child: ColoredBox(color: scheme.tertiary),
                        ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}
