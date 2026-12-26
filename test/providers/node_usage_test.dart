import 'dart:async';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/models/node_usage.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/node_usage.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockCoreHandlerInterface extends Mock implements CoreHandlerInterface {}

void main() {
  late _MockCoreHandlerInterface mockCore;
  late ProviderContainer container;

  setUpAll(() {
    registerFallbackValue(NodeUsageRange.day24h);
  });

  setUp(() {
    mockCore = _MockCoreHandlerInterface();
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(mockCore)),
      ],
    );
    addTearDown(container.dispose);
  });

  const sampleNodes = [
    NodeUsageEntry(
      name: 'US-02',
      up: 500,
      down: 1000,
      connections: 5,
      lastSeen: 1000,
    ),
    NodeUsageEntry(
      name: 'HK-01',
      up: 200,
      down: 2000,
      connections: 20,
      lastSeen: 2000,
    ),
    NodeUsageEntry(
      name: 'jp-01',
      up: 900,
      down: 100,
      connections: 10,
      lastSeen: 1500,
    ),
  ];

  const sampleReport = NodeUsageReport(
    range: NodeUsageRange.day24h,
    bucket: 'hour',
    from: 100,
    to: 200,
    totalUp: 1600,
    totalDown: 3100,
    totalConnections: 35,
    storageBytes: 2048,
    nodes: sampleNodes,
    series: [
      NodeUsageBucket(ts: 100, up: 600, down: 1100, connections: 15),
      NodeUsageBucket(ts: 200, up: 1000, down: 2000, connections: 20),
    ],
  );

  const hkNodeReport = NodeUsageReport(
    range: NodeUsageRange.day24h,
    bucket: 'hour',
    from: 100,
    to: 200,
    totalUp: 200,
    totalDown: 2000,
    totalConnections: 20,
    storageBytes: 2048,
    nodes: [
      NodeUsageEntry(
        name: 'HK-01',
        up: 200,
        down: 2000,
        connections: 20,
        lastSeen: 2000,
      ),
    ],
    series: [
      NodeUsageBucket(ts: 100, up: 50, down: 500, connections: 5),
      NodeUsageBucket(ts: 200, up: 150, down: 1500, connections: 15),
    ],
  );

  test('starts with expected default view state', () {
    final state = container.read(nodeUsageProvider);
    expect(state.range, NodeUsageRange.day24h);
    expect(state.includeDirect, isFalse);
    expect(state.sort, NodeUsageSort.total);
    expect(state.query, '');
    expect(state.selectedNode, isNull);
    expect(state.selectedNodeReport, isNull);
    expect(state.loading, isFalse);
    expect(state.error, isNull);
    expect(state.filteredNodes, isEmpty);
    expect(state.activeSeries, isEmpty);
    expect(state.activeSummary, const NodeUsageReport());
  });

  test('refresh loads report and exposes active series and summary', () async {
    when(
      () => mockCore.getNodeUsage(
        range: NodeUsageRange.day24h,
        includeDirect: false,
      ),
    ).thenAnswer((_) async => sampleReport);

    await container.read(nodeUsageProvider.notifier).refresh();

    final state = container.read(nodeUsageProvider);
    expect(state.loading, isFalse);
    expect(state.error, isNull);
    expect(state.report, sampleReport);
    expect(state.activeSummary, sampleReport);
    expect(state.activeSeries, sampleReport.series);
  });

  test('refresh records error when core call throws', () async {
    when(
      () => mockCore.getNodeUsage(
        range: any(named: 'range'),
        includeDirect: any(named: 'includeDirect'),
      ),
    ).thenThrow(StateError('core offline'));

    await container.read(nodeUsageProvider.notifier).refresh();

    final state = container.read(nodeUsageProvider);
    expect(state.loading, isFalse);
    expect(state.error, contains('core offline'));
  });

  test('filteredNodes applies case-insensitive query and all sorts', () async {
    when(
      () => mockCore.getNodeUsage(
        range: NodeUsageRange.day24h,
        includeDirect: false,
      ),
    ).thenAnswer((_) async => sampleReport);

    final notifier = container.read(nodeUsageProvider.notifier);
    await notifier.refresh();

    expect(container.read(nodeUsageProvider).filteredNodes.map((e) => e.name), [
      'HK-01',
      'US-02',
      'jp-01',
    ]);

    notifier.setSort(NodeUsageSort.up);
    expect(container.read(nodeUsageProvider).filteredNodes.map((e) => e.name), [
      'jp-01',
      'US-02',
      'HK-01',
    ]);

    notifier.setSort(NodeUsageSort.down);
    expect(container.read(nodeUsageProvider).filteredNodes.map((e) => e.name), [
      'HK-01',
      'US-02',
      'jp-01',
    ]);

    notifier.setSort(NodeUsageSort.connections);
    expect(container.read(nodeUsageProvider).filteredNodes.map((e) => e.name), [
      'HK-01',
      'jp-01',
      'US-02',
    ]);

    notifier.setSort(NodeUsageSort.name);
    expect(container.read(nodeUsageProvider).filteredNodes.map((e) => e.name), [
      'HK-01',
      'jp-01',
      'US-02',
    ]);

    notifier.setQuery('  01 ');
    expect(container.read(nodeUsageProvider).filteredNodes.map((e) => e.name), [
      'HK-01',
      'jp-01',
    ]);
  });

  test(
    'selectNode switches activeSeries and activeSummary and clears cleanly',
    () async {
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.day24h,
          includeDirect: false,
        ),
      ).thenAnswer((_) async => sampleReport);
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.day24h,
          includeDirect: false,
          node: 'HK-01',
        ),
      ).thenAnswer((_) async => hkNodeReport);

      final notifier = container.read(nodeUsageProvider.notifier);
      await notifier.refresh();
      await notifier.selectNode('HK-01');

      var state = container.read(nodeUsageProvider);
      expect(state.selectedNode, 'HK-01');
      expect(state.selectedNodeReport, hkNodeReport);
      expect(state.activeSummary, hkNodeReport);
      expect(state.activeSeries, hkNodeReport.series);

      await notifier.selectNode(null);

      state = container.read(nodeUsageProvider);
      expect(state.selectedNode, isNull);
      expect(state.selectedNodeReport, isNull);
      expect(state.activeSummary, sampleReport);
      expect(state.activeSeries, sampleReport.series);
    },
  );

  test(
    'setRange and setIncludeDirect refresh both all and selected reports',
    () async {
      final weekReport = NodeUsageReport.empty(range: NodeUsageRange.days7d);
      const weekHkReport = NodeUsageReport(
        range: NodeUsageRange.days7d,
        bucket: 'day',
        totalDown: 999,
      );
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.day24h,
          includeDirect: false,
          node: 'HK-01',
        ),
      ).thenAnswer((_) async => hkNodeReport);
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.days7d,
          includeDirect: false,
        ),
      ).thenAnswer((_) async => weekReport);
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.days7d,
          includeDirect: false,
          node: 'HK-01',
        ),
      ).thenAnswer((_) async => weekHkReport);
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.days7d,
          includeDirect: true,
        ),
      ).thenAnswer((_) async => weekReport);
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.days7d,
          includeDirect: true,
          node: 'HK-01',
        ),
      ).thenAnswer((_) async => weekHkReport);

      final notifier = container.read(nodeUsageProvider.notifier);
      await notifier.selectNode('HK-01');
      await notifier.setRange(NodeUsageRange.days7d);

      expect(container.read(nodeUsageProvider).range, NodeUsageRange.days7d);
      expect(
        container.read(nodeUsageProvider).selectedNodeReport,
        weekHkReport,
      );

      await notifier.setIncludeDirect(true);
      expect(container.read(nodeUsageProvider).includeDirect, isTrue);

      verify(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.days7d,
          includeDirect: true,
          node: 'HK-01',
        ),
      ).called(1);
    },
  );

  test('ignores stale async replies when a newer request completes', () async {
    final firstCompleter = Completer<NodeUsageReport>();
    final secondCompleter = Completer<NodeUsageReport>();

    when(
      () => mockCore.getNodeUsage(
        range: NodeUsageRange.days7d,
        includeDirect: false,
      ),
    ).thenAnswer((_) => firstCompleter.future);
    when(
      () => mockCore.getNodeUsage(
        range: NodeUsageRange.days30d,
        includeDirect: false,
      ),
    ).thenAnswer((_) => secondCompleter.future);

    final notifier = container.read(nodeUsageProvider.notifier);
    final firstFuture = notifier.setRange(NodeUsageRange.days7d);
    final secondFuture = notifier.setRange(NodeUsageRange.days30d);

    const newerReport = NodeUsageReport(
      range: NodeUsageRange.days30d,
      bucket: 'day',
      totalDown: 4200,
    );
    const staleReport = NodeUsageReport(
      range: NodeUsageRange.days7d,
      bucket: 'day',
      totalDown: 100,
    );

    secondCompleter.complete(newerReport);
    await secondFuture;

    firstCompleter.complete(staleReport);
    await firstFuture;

    final state = container.read(nodeUsageProvider);
    expect(state.range, NodeUsageRange.days30d);
    expect(state.report, newerReport);
    expect(state.loading, isFalse);
  });

  test(
    'clear calls clearNodeUsage, resets matching selection, and refreshes',
    () async {
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.day24h,
          includeDirect: false,
          node: 'HK-01',
        ),
      ).thenAnswer((_) async => hkNodeReport);
      when(
        () => mockCore.clearNodeUsage(node: 'HK-01'),
      ).thenAnswer((_) async => true);
      when(
        () => mockCore.clearNodeUsage(node: null),
      ).thenAnswer((_) async => true);
      when(
        () => mockCore.getNodeUsage(
          range: NodeUsageRange.day24h,
          includeDirect: false,
        ),
      ).thenAnswer((_) async => NodeUsageReport.empty());

      final notifier = container.read(nodeUsageProvider.notifier);
      await notifier.selectNode('HK-01');
      await notifier.clear(node: 'HK-01');

      final state = container.read(nodeUsageProvider);
      expect(state.selectedNode, isNull);
      expect(state.selectedNodeReport, isNull);
      expect(state.report, NodeUsageReport.empty());
      verify(() => mockCore.clearNodeUsage(node: 'HK-01')).called(1);

      await notifier.clear();
      verify(() => mockCore.clearNodeUsage(node: null)).called(1);
    },
  );

  group('domain dimension', () {
    const sampleDomains = [
      DomainUsageEntry(
        domain: 'github.com',
        up: 1000,
        down: 9000,
        connections: 18,
        lastSeen: 2000,
        lastNode: 'HK-01',
      ),
      DomainUsageEntry(
        domain: 'api.openai.com',
        up: 3000,
        down: 2000,
        connections: 40,
        lastSeen: 1800,
        lastNode: 'US-02',
      ),
      DomainUsageEntry(
        domain: 'example.org',
        up: 500,
        down: 500,
        connections: 5,
        lastSeen: 1500,
        lastNode: 'DIRECT',
        direct: true,
      ),
    ];

    const sampleDomainReport = DomainUsageReport(
      range: NodeUsageRange.day24h,
      bucket: 'hour',
      from: 100,
      to: 200,
      totalUp: 4500,
      totalDown: 11500,
      totalConnections: 63,
      storageBytes: 4096,
      domains: sampleDomains,
      series: [
        NodeUsageBucket(ts: 100, up: 1500, down: 4500, connections: 20),
        NodeUsageBucket(ts: 200, up: 3000, down: 7000, connections: 43),
      ],
    );

    const githubReport = DomainUsageReport(
      range: NodeUsageRange.day24h,
      bucket: 'hour',
      from: 100,
      to: 200,
      totalUp: 1000,
      totalDown: 9000,
      totalConnections: 18,
      storageBytes: 4096,
      domains: [
        DomainUsageEntry(
          domain: 'github.com',
          up: 1000,
          down: 9000,
          connections: 18,
          lastSeen: 2000,
          lastNode: 'HK-01',
        ),
      ],
      series: [
        NodeUsageBucket(ts: 100, up: 400, down: 3600, connections: 8),
        NodeUsageBucket(ts: 200, up: 600, down: 5400, connections: 10),
      ],
    );

    test(
      'setDimension switches activeSeries and activeSummary and filters domains',
      () async {
        when(
          () => mockCore.getDomainUsage(
            range: NodeUsageRange.day24h,
            includeDirect: false,
          ),
        ).thenAnswer((_) async => sampleDomainReport);

        final notifier = container.read(nodeUsageProvider.notifier);
        await notifier.setDimension(UsageDimension.domains);

        final state = container.read(nodeUsageProvider);
        expect(state.dimension, UsageDimension.domains);
        expect(state.activeSummary, sampleDomainReport);
        expect(state.activeSeries, sampleDomainReport.series);
        expect(state.filteredDomains.map((e) => e.domain), [
          'github.com',
          'api.openai.com',
          'example.org',
        ]);

        notifier.setSort(NodeUsageSort.up);
        expect(
          container
              .read(nodeUsageProvider)
              .filteredDomains
              .map((e) => e.domain),
          ['api.openai.com', 'github.com', 'example.org'],
        );

        notifier.setSort(NodeUsageSort.name);
        expect(
          container
              .read(nodeUsageProvider)
              .filteredDomains
              .map((e) => e.domain),
          ['api.openai.com', 'example.org', 'github.com'],
        );

        notifier.setQuery('us-02');
        expect(
          container
              .read(nodeUsageProvider)
              .filteredDomains
              .map((e) => e.domain),
          ['api.openai.com'],
        );

        notifier.setQuery('GITHUB');
        expect(
          container
              .read(nodeUsageProvider)
              .filteredDomains
              .map((e) => e.domain),
          ['github.com'],
        );
      },
    );

    test('selectDomain and clearDomains update domain state cleanly', () async {
      when(
        () => mockCore.getDomainUsage(
          range: NodeUsageRange.day24h,
          includeDirect: false,
        ),
      ).thenAnswer((_) async => sampleDomainReport);
      when(
        () => mockCore.getDomainUsage(
          range: NodeUsageRange.day24h,
          includeDirect: false,
          domain: 'github.com',
        ),
      ).thenAnswer((_) async => githubReport);
      when(
        () => mockCore.clearDomainUsage(domain: 'github.com'),
      ).thenAnswer((_) async => true);

      final notifier = container.read(nodeUsageProvider.notifier);
      await notifier.setDimension(UsageDimension.domains);
      await notifier.selectDomain('github.com');

      var state = container.read(nodeUsageProvider);
      expect(state.selectedDomain, 'github.com');
      expect(state.activeSummary, githubReport);
      expect(state.activeSeries, githubReport.series);

      await notifier.clearDomains(domain: 'github.com');

      state = container.read(nodeUsageProvider);
      expect(state.selectedDomain, isNull);
      expect(state.selectedDomainReport, isNull);
      verify(() => mockCore.clearDomainUsage(domain: 'github.com')).called(1);
    });

    test(
      'activeLiveConnections follows dimension and selected report',
      () async {
        const nodeLive = LiveConnectionAudit(
          id: 'n1',
          host: 'github.com',
          node: 'HK-01',
          rule: 'DOMAIN-SUFFIX',
          rulePayload: 'github.com',
          up: 10,
          down: 20,
        );
        const domainLive = LiveConnectionAudit(
          id: 'd1',
          host: 'api.openai.com',
          node: 'US-02',
          rule: 'GEOIP',
          rulePayload: 'US',
          up: 30,
          down: 40,
        );
        const selectedNodeWithLive = NodeUsageReport(
          range: NodeUsageRange.day24h,
          bucket: 'hour',
          liveConnections: [nodeLive],
        );
        const selectedDomainWithLive = DomainUsageReport(
          range: NodeUsageRange.day24h,
          bucket: 'hour',
          liveConnections: [domainLive],
        );

        when(
          () => mockCore.getNodeUsage(
            range: NodeUsageRange.day24h,
            includeDirect: false,
            node: 'HK-01',
          ),
        ).thenAnswer((_) async => selectedNodeWithLive);
        when(
          () => mockCore.getDomainUsage(
            range: NodeUsageRange.day24h,
            includeDirect: false,
          ),
        ).thenAnswer((_) async => sampleDomainReport);
        when(
          () => mockCore.getDomainUsage(
            range: NodeUsageRange.day24h,
            includeDirect: false,
            domain: 'api.openai.com',
          ),
        ).thenAnswer((_) async => selectedDomainWithLive);

        final notifier = container.read(nodeUsageProvider.notifier);
        expect(
          container.read(nodeUsageProvider).activeLiveConnections,
          isEmpty,
        );

        await notifier.selectNode('HK-01');
        expect(container.read(nodeUsageProvider).activeLiveConnections, [
          nodeLive,
        ]);

        await notifier.setDimension(UsageDimension.domains);
        expect(
          container.read(nodeUsageProvider).activeLiveConnections,
          isEmpty,
        );

        await notifier.selectDomain('api.openai.com');
        expect(container.read(nodeUsageProvider).activeLiveConnections, [
          domainLive,
        ]);
      },
    );
  });
}
