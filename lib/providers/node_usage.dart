import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/models/node_usage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core.dart';

const Object _unset = Object();

class NodeUsageViewState {
  final UsageDimension dimension;
  final NodeUsageRange range;
  final bool includeDirect;
  final NodeUsageSort sort;
  final String query;
  final String? selectedNode;
  final NodeUsageReport report;
  final NodeUsageReport? selectedNodeReport;
  final String? selectedDomain;
  final DomainUsageReport domainReport;
  final DomainUsageReport? selectedDomainReport;
  final bool loading;
  final String? error;

  const NodeUsageViewState({
    this.dimension = UsageDimension.nodes,
    this.range = NodeUsageRange.day24h,
    this.includeDirect = false,
    this.sort = NodeUsageSort.total,
    this.query = '',
    this.selectedNode,
    this.report = const NodeUsageReport(),
    this.selectedNodeReport,
    this.selectedDomain,
    this.domainReport = const DomainUsageReport(),
    this.selectedDomainReport,
    this.loading = false,
    this.error,
  });

  List<NodeUsageEntry> get filteredNodes {
    final needle = query.trim().toLowerCase();
    final items = needle.isEmpty
        ? List<NodeUsageEntry>.of(report.nodes)
        : report.nodes
              .where((entry) => entry.name.toLowerCase().contains(needle))
              .toList();
    items.sort((a, b) => _compareNodeEntries(a, b, sort));
    return items;
  }

  List<DomainUsageEntry> get filteredDomains {
    final needle = query.trim().toLowerCase();
    final items = needle.isEmpty
        ? List<DomainUsageEntry>.of(domainReport.domains)
        : domainReport.domains
              .where(
                (entry) =>
                    entry.domain.toLowerCase().contains(needle) ||
                    entry.lastNode.toLowerCase().contains(needle) ||
                    entry.lastRule.toLowerCase().contains(needle),
              )
              .toList();
    items.sort((a, b) => _compareDomainEntries(a, b, sort));
    return items;
  }

  List<NodeUsageBucket> get activeSeries => switch (dimension) {
    UsageDimension.nodes => selectedNodeReport?.series ?? report.series,
    UsageDimension.domains =>
      selectedDomainReport?.series ?? domainReport.series,
  };

  UsageReportSummary get activeSummary => switch (dimension) {
    UsageDimension.nodes => selectedNodeReport ?? report,
    UsageDimension.domains => selectedDomainReport ?? domainReport,
  };

  List<LiveConnectionAudit> get activeLiveConnections => switch (dimension) {
    UsageDimension.nodes =>
      selectedNodeReport?.liveConnections ?? report.liveConnections,
    UsageDimension.domains =>
      selectedDomainReport?.liveConnections ?? domainReport.liveConnections,
  };

  NodeUsageViewState copyWith({
    UsageDimension? dimension,
    NodeUsageRange? range,
    bool? includeDirect,
    NodeUsageSort? sort,
    String? query,
    Object? selectedNode = _unset,
    NodeUsageReport? report,
    Object? selectedNodeReport = _unset,
    Object? selectedDomain = _unset,
    DomainUsageReport? domainReport,
    Object? selectedDomainReport = _unset,
    bool? loading,
    Object? error = _unset,
  }) {
    return NodeUsageViewState(
      dimension: dimension ?? this.dimension,
      range: range ?? this.range,
      includeDirect: includeDirect ?? this.includeDirect,
      sort: sort ?? this.sort,
      query: query ?? this.query,
      selectedNode: identical(selectedNode, _unset)
          ? this.selectedNode
          : selectedNode as String?,
      report: report ?? this.report,
      selectedNodeReport: identical(selectedNodeReport, _unset)
          ? this.selectedNodeReport
          : selectedNodeReport as NodeUsageReport?,
      selectedDomain: identical(selectedDomain, _unset)
          ? this.selectedDomain
          : selectedDomain as String?,
      domainReport: domainReport ?? this.domainReport,
      selectedDomainReport: identical(selectedDomainReport, _unset)
          ? this.selectedDomainReport
          : selectedDomainReport as DomainUsageReport?,
      loading: loading ?? this.loading,
      error: identical(error, _unset) ? this.error : error as String?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is NodeUsageViewState &&
        other.dimension == dimension &&
        other.range == range &&
        other.includeDirect == includeDirect &&
        other.sort == sort &&
        other.query == query &&
        other.selectedNode == selectedNode &&
        other.report == report &&
        other.selectedNodeReport == selectedNodeReport &&
        other.selectedDomain == selectedDomain &&
        other.domainReport == domainReport &&
        other.selectedDomainReport == selectedDomainReport &&
        other.loading == loading &&
        other.error == error;
  }

  @override
  int get hashCode => Object.hash(
    dimension,
    range,
    includeDirect,
    sort,
    query,
    selectedNode,
    report,
    selectedNodeReport,
    selectedDomain,
    domainReport,
    selectedDomainReport,
    loading,
    error,
  );
}

int _compareLabels(String a, String b) {
  final lower = a.toLowerCase().compareTo(b.toLowerCase());
  if (lower != 0) {
    return lower;
  }
  return a.compareTo(b);
}

int _compareMetrics({
  required NodeUsageSort sort,
  required String aName,
  required String bName,
  required int aTotal,
  required int bTotal,
  required int aDown,
  required int bDown,
  required int aUp,
  required int bUp,
  required int aConnections,
  required int bConnections,
}) {
  final primary = switch (sort) {
    NodeUsageSort.total => bTotal.compareTo(aTotal),
    NodeUsageSort.down => bDown.compareTo(aDown),
    NodeUsageSort.up => bUp.compareTo(aUp),
    NodeUsageSort.connections => bConnections.compareTo(aConnections),
    NodeUsageSort.name => _compareLabels(aName, bName),
  };
  if (primary != 0) {
    return primary;
  }
  if (sort != NodeUsageSort.total && sort != NodeUsageSort.name) {
    final totalDiff = bTotal.compareTo(aTotal);
    if (totalDiff != 0) {
      return totalDiff;
    }
  }
  return _compareLabels(aName, bName);
}

int _compareNodeEntries(
  NodeUsageEntry a,
  NodeUsageEntry b,
  NodeUsageSort sort,
) {
  return _compareMetrics(
    sort: sort,
    aName: a.name,
    bName: b.name,
    aTotal: a.total,
    bTotal: b.total,
    aDown: a.down,
    bDown: b.down,
    aUp: a.up,
    bUp: b.up,
    aConnections: a.connections,
    bConnections: b.connections,
  );
}

int _compareDomainEntries(
  DomainUsageEntry a,
  DomainUsageEntry b,
  NodeUsageSort sort,
) {
  return _compareMetrics(
    sort: sort,
    aName: a.domain,
    bName: b.domain,
    aTotal: a.total,
    bTotal: b.total,
    aDown: a.down,
    bDown: b.down,
    aUp: a.up,
    bUp: b.up,
    aConnections: a.connections,
    bConnections: b.connections,
  );
}

class NodeUsageNotifier extends Notifier<NodeUsageViewState> {
  int _requestSeq = 0;

  CoreController get _core => ref.read(coreHandlerProvider);

  @override
  NodeUsageViewState build() => const NodeUsageViewState();

  Future<void> refresh() async {
    final seq = ++_requestSeq;
    final dimension = state.dimension;
    final range = state.range;
    final includeDirect = state.includeDirect;
    state = state.copyWith(loading: true, error: null);
    try {
      if (dimension == UsageDimension.nodes) {
        final selected = state.selectedNode;
        final reportFuture = _core.getNodeUsage(
          range: range,
          includeDirect: includeDirect,
        );
        final selectedFuture = selected != null
            ? _core.getNodeUsage(
                range: range,
                includeDirect: includeDirect,
                node: selected,
              )
            : null;
        final report = await reportFuture;
        final nodeReport = selectedFuture != null ? await selectedFuture : null;
        if (!ref.mounted || seq != _requestSeq) {
          return;
        }
        state = state.copyWith(
          report: report,
          selectedNodeReport: nodeReport,
          loading: false,
          error: null,
        );
        return;
      }
      final selected = state.selectedDomain;
      final reportFuture = _core.getDomainUsage(
        range: range,
        includeDirect: includeDirect,
      );
      final selectedFuture = selected != null
          ? _core.getDomainUsage(
              range: range,
              includeDirect: includeDirect,
              domain: selected,
            )
          : null;
      final domainReport = await reportFuture;
      final selectedReport = selectedFuture != null
          ? await selectedFuture
          : null;
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(
        domainReport: domainReport,
        selectedDomainReport: selectedReport,
        loading: false,
        error: null,
      );
    } catch (error) {
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(loading: false, error: error.toString());
    }
  }

  Future<void> setDimension(UsageDimension dimension) async {
    if (state.dimension == dimension) {
      return;
    }
    state = state.copyWith(dimension: dimension);
    await refresh();
  }

  Future<void> setRange(NodeUsageRange range) async {
    if (state.range == range) {
      return;
    }
    state = state.copyWith(range: range);
    await refresh();
  }

  Future<void> setIncludeDirect(bool value) async {
    if (state.includeDirect == value) {
      return;
    }
    state = state.copyWith(includeDirect: value);
    await refresh();
  }

  void setSort(NodeUsageSort sort) {
    if (state.sort == sort) {
      return;
    }
    state = state.copyWith(sort: sort);
  }

  void setQuery(String query) {
    if (state.query == query) {
      return;
    }
    state = state.copyWith(query: query);
  }

  Future<void> selectNode(String? node) async {
    final normalized = (node == null || node.isEmpty) ? null : node;
    if (normalized == null) {
      ++_requestSeq;
      state = state.copyWith(
        selectedNode: null,
        selectedNodeReport: null,
        loading: false,
        error: null,
      );
      return;
    }
    if (state.selectedNode == normalized && state.selectedNodeReport != null) {
      return;
    }
    final seq = ++_requestSeq;
    final range = state.range;
    final includeDirect = state.includeDirect;
    state = state.copyWith(
      selectedNode: normalized,
      selectedNodeReport: null,
      loading: true,
      error: null,
    );
    try {
      final nodeReport = await _core.getNodeUsage(
        range: range,
        includeDirect: includeDirect,
        node: normalized,
      );
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(
        selectedNodeReport: nodeReport,
        loading: false,
        error: null,
      );
    } catch (error) {
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(loading: false, error: error.toString());
    }
  }

  Future<void> selectDomain(String? domain) async {
    final normalized = (domain == null || domain.isEmpty) ? null : domain;
    if (normalized == null) {
      ++_requestSeq;
      state = state.copyWith(
        selectedDomain: null,
        selectedDomainReport: null,
        loading: false,
        error: null,
      );
      return;
    }
    if (state.selectedDomain == normalized &&
        state.selectedDomainReport != null) {
      return;
    }
    final seq = ++_requestSeq;
    final range = state.range;
    final includeDirect = state.includeDirect;
    state = state.copyWith(
      selectedDomain: normalized,
      selectedDomainReport: null,
      loading: true,
      error: null,
    );
    try {
      final domainReport = await _core.getDomainUsage(
        range: range,
        includeDirect: includeDirect,
        domain: normalized,
      );
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(
        selectedDomainReport: domainReport,
        loading: false,
        error: null,
      );
    } catch (error) {
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(loading: false, error: error.toString());
    }
  }

  Future<void> clear({String? node}) async {
    final seq = ++_requestSeq;
    state = state.copyWith(loading: true, error: null);
    try {
      await _core.clearNodeUsage(node: node);
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      final clearingSelection =
          node == null || node.isEmpty || state.selectedNode == node;
      if (clearingSelection) {
        state = state.copyWith(selectedNode: null, selectedNodeReport: null);
      }
      await refresh();
    } catch (error) {
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(loading: false, error: error.toString());
    }
  }

  Future<void> clearDomains({String? domain}) async {
    final seq = ++_requestSeq;
    state = state.copyWith(loading: true, error: null);
    try {
      await _core.clearDomainUsage(domain: domain);
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      final clearingSelection =
          domain == null || domain.isEmpty || state.selectedDomain == domain;
      if (clearingSelection) {
        state = state.copyWith(
          selectedDomain: null,
          selectedDomainReport: null,
        );
      }
      await refresh();
    } catch (error) {
      if (!ref.mounted || seq != _requestSeq) {
        return;
      }
      state = state.copyWith(loading: false, error: error.toString());
    }
  }
}

final nodeUsageProvider =
    NotifierProvider<NodeUsageNotifier, NodeUsageViewState>(
      NodeUsageNotifier.new,
    );
