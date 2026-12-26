import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/models/node_usage.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/core.dart';
import 'package:fl_clash/providers/node_usage.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/views/usage/node_usage_view.dart';
import 'package:fl_clash/views/usage/usage_chart.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/test_app.dart';

class _FakeUsageCoreHandler extends CoreHandlerInterface {
  NodeUsageReport nodeReport = const NodeUsageReport();
  NodeUsageReport? selectedNodeReport;
  DomainUsageReport domainReport = const DomainUsageReport();
  DomainUsageReport? selectedDomainReport;
  Error? errorToThrow;

  final List<(CoreMethod, Map<String, dynamic>)> calls = [];

  @override
  Future<CoreLifecycleResult> start() async => const CoreLifecycleResult(
    revision: 1,
    outcome: CoreLifecycleOutcome.applied,
  );

  @override
  Future<CoreLifecycleResult> restart() => start();

  @override
  Future<CoreLifecycleResult> stop() => start();

  @override
  Future<CoreLifecycleResult> close() => start();

  @override
  Future<T?> invokeMethod<T>({
    required CoreMethod method,
    Object? arguments,
    Duration? timeout,
  }) async {
    final map = arguments is Map
        ? Map<String, dynamic>.from(arguments)
        : <String, dynamic>{};
    calls.add((method, map));

    if (errorToThrow != null) {
      throw errorToThrow!;
    }

    final result = switch (method) {
      CoreMethod.getNodeUsage =>
        (map['node'] != null && selectedNodeReport != null)
            ? selectedNodeReport!.toJson()
            : nodeReport.toJson(),
      CoreMethod.getDomainUsage =>
        (map['domain'] != null && selectedDomainReport != null)
            ? selectedDomainReport!.toJson()
            : domainReport.toJson(),
      CoreMethod.clearNodeUsage => true,
      CoreMethod.clearDomainUsage => true,
      _ => null,
    };
    return result as T?;
  }
}

void main() {
  final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final bucket1 = nowSec - 7200;
  final bucket2 = nowSec - 3600;

  final sampleNodeReport = NodeUsageReport(
    range: NodeUsageRange.day24h,
    bucket: 'hour',
    from: bucket1,
    to: bucket2,
    totalUp: 1024 * 3,
    totalDown: 1024 * 12,
    totalConnections: 18,
    storageBytes: 4096,
    nodes: [
      NodeUsageEntry(
        name: 'HK-01',
        up: 1024,
        down: 1024 * 8,
        connections: 6,
        lastSeen: bucket2,
      ),
      NodeUsageEntry(
        name: 'US-02',
        up: 1024 * 2,
        down: 1024 * 2,
        connections: 10,
        lastSeen: bucket1,
      ),
      NodeUsageEntry(
        name: 'DIRECT',
        up: 0,
        down: 1024 * 2,
        connections: 2,
        lastSeen: bucket2,
        direct: true,
      ),
    ],
    series: [
      NodeUsageBucket(ts: bucket1, up: 1024, down: 1024 * 4, connections: 8),
      NodeUsageBucket(
        ts: bucket2,
        up: 1024 * 2,
        down: 1024 * 8,
        connections: 10,
      ),
    ],
  );

  final hkDrillReport = NodeUsageReport(
    range: NodeUsageRange.day24h,
    bucket: 'hour',
    from: bucket1,
    to: bucket2,
    totalUp: 1024,
    totalDown: 1024 * 8,
    totalConnections: 6,
    storageBytes: 4096,
    nodes: [
      NodeUsageEntry(
        name: 'HK-01',
        up: 1024,
        down: 1024 * 8,
        connections: 6,
        lastSeen: bucket2,
      ),
    ],
    series: [
      NodeUsageBucket(ts: bucket2, up: 1024, down: 1024 * 8, connections: 6),
    ],
  );

  final sampleDomainReport = DomainUsageReport(
    range: NodeUsageRange.day24h,
    bucket: 'hour',
    from: bucket1,
    to: bucket2,
    totalUp: 2048,
    totalDown: 1024 * 10,
    totalConnections: 14,
    storageBytes: 8192,
    domains: [
      DomainUsageEntry(
        domain: 'example.com',
        up: 1024,
        down: 1024 * 7,
        connections: 9,
        lastSeen: bucket2,
        lastNode: 'HK-01',
      ),
      DomainUsageEntry(
        domain: 'local.lan',
        up: 1024,
        down: 1024 * 3,
        connections: 5,
        lastSeen: bucket1,
        lastNode: 'DIRECT',
        direct: true,
      ),
    ],
    series: [
      NodeUsageBucket(ts: bucket1, up: 1024, down: 1024 * 3, connections: 5),
      NodeUsageBucket(ts: bucket2, up: 1024, down: 1024 * 7, connections: 9),
    ],
  );

  late _FakeUsageCoreHandler fakeCore;
  late ProviderContainer container;

  setUp(() {
    fakeCore = _FakeUsageCoreHandler();
    container = ProviderContainer(
      overrides: [
        coreHandlerProvider.overrideWithValue(CoreController.scoped(fakeCore)),
      ],
    );
    globalState.container = container;
    container
        .read(viewSizeProvider.notifier)
        .update((_) => const Size(1200, 900));
  });

  tearDown(() => container.dispose());

  Future<void> pumpUsageView(
    WidgetTester tester, {
    Size size = const Size(1200, 900),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: NodeUsageView()),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('renders empty state when no node usage exists', (tester) async {
    await pumpUsageView(tester);

    expect(find.text('No node usage recorded yet'), findsOneWidget);
    expect(find.text('No traffic in this range'), findsOneWidget);
    expect(find.byType(NullStatus), findsOneWidget);
  });

  testWidgets('renders populated nodes, KPIs, and chart on desktop', (
    tester,
  ) async {
    fakeCore.nodeReport = sampleNodeReport;
    await pumpUsageView(tester);

    expect(find.text('15 KB'), findsOneWidget);
    expect(find.text('12 KB'), findsOneWidget);
    expect(find.text('3 KB'), findsOneWidget);
    expect(find.text('18'), findsOneWidget);
    expect(find.text('Storage 4 KB'), findsOneWidget);
    expect(find.text('HK-01'), findsOneWidget);
    expect(find.text('US-02'), findsOneWidget);
    expect(find.text('DIRECT'), findsNWidgets(2));
    expect(find.byType(UsageChart), findsOneWidget);
  });

  testWidgets('renders cleanly on narrow mobile viewport without overflow', (
    tester,
  ) async {
    fakeCore.nodeReport = sampleNodeReport;
    await pumpUsageView(tester, size: const Size(390, 844));

    expect(find.text('HK-01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('switches to domains dimension and displays lastNode chip', (
    tester,
  ) async {
    fakeCore.nodeReport = sampleNodeReport;
    fakeCore.domainReport = sampleDomainReport;
    await pumpUsageView(tester);

    await tester.tap(find.text('Domains'));
    await tester.pumpAndSettle();

    expect(find.text('example.com'), findsOneWidget);
    expect(find.text('HK-01'), findsOneWidget);
    expect(find.text('local.lan'), findsOneWidget);
    expect(find.text('Storage 8 KB'), findsOneWidget);
  });

  testWidgets('switches time range from 24h to 7d', (tester) async {
    fakeCore.nodeReport = sampleNodeReport;
    await pumpUsageView(tester);

    fakeCore.calls.clear();
    await tester.tap(find.text('7d'));
    await tester.pumpAndSettle();

    expect(container.read(nodeUsageProvider).range, NodeUsageRange.days7d);
    expect(
      fakeCore.calls.any(
        (call) =>
            call.$1 == CoreMethod.getNodeUsage && call.$2['range'] == '7d',
      ),
      isTrue,
    );
  });

  testWidgets('filters rows via search field and handles no matches', (
    tester,
  ) async {
    fakeCore.nodeReport = sampleNodeReport;
    await pumpUsageView(tester);

    await tester.enterText(find.byType(TextField), 'us-0');
    await tester.pumpAndSettle();

    expect(find.text('US-02'), findsOneWidget);
    expect(find.text('HK-01'), findsNothing);

    await tester.enterText(find.byType(TextField), 'no-such-node');
    await tester.pumpAndSettle();

    expect(find.text('No matching entries'), findsOneWidget);
  });

  testWidgets('changes sort order via sort menu', (tester) async {
    fakeCore.nodeReport = sampleNodeReport;
    await pumpUsageView(tester);

    final hkBefore = tester.getTopLeft(find.text('HK-01')).dy;
    final usBefore = tester.getTopLeft(find.text('US-02')).dy;
    expect(hkBefore, lessThan(usBefore));

    await tester.tap(find.byIcon(Icons.sort));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connections').last);
    await tester.pumpAndSettle();

    final hkAfter = tester.getTopLeft(find.text('HK-01')).dy;
    final usAfter = tester.getTopLeft(find.text('US-02')).dy;
    expect(usAfter, lessThan(hkAfter));
  });

  testWidgets('taps row to drill down and clears selection chip', (
    tester,
  ) async {
    fakeCore.nodeReport = sampleNodeReport;
    fakeCore.selectedNodeReport = hkDrillReport;
    await pumpUsageView(tester);

    await tester.tap(find.text('HK-01'));
    await tester.pumpAndSettle();

    expect(container.read(nodeUsageProvider).selectedNode, 'HK-01');
    expect(find.text('Selected: HK-01'), findsOneWidget);
    expect(find.text('9 KB'), findsNWidgets(3));

    await tester.tap(
      find.descendant(
        of: find.byType(InputChip),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pumpAndSettle();

    expect(container.read(nodeUsageProvider).selectedNode, isNull);
    expect(find.text('Selected: HK-01'), findsNothing);
    expect(find.text('15 KB'), findsOneWidget);
  });

  testWidgets('tapping a chart bar displays tooltip metrics', (tester) async {
    fakeCore.nodeReport = sampleNodeReport;
    await pumpUsageView(tester);

    final canvas = find.byKey(const ValueKey('usage-chart-canvas'));
    expect(canvas, findsOneWidget);
    expect(find.byKey(const ValueKey('usage-chart-tooltip')), findsNothing);

    final rect = tester.getRect(canvas);
    await tester.tapAt(Offset(rect.left + rect.width * 0.75, rect.center.dy));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('usage-chart-tooltip')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('usage-chart-tooltip')),
        matching: find.text('10 conn'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('clear data confirmation calls clear for active dimension', (
    tester,
  ) async {
    fakeCore.nodeReport = sampleNodeReport;
    fakeCore.domainReport = sampleDomainReport;
    await pumpUsageView(tester);

    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(
      find.text('Clear all recorded node traffic statistics?'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(
      fakeCore.calls.any((call) => call.$1 == CoreMethod.clearNodeUsage),
      isTrue,
    );

    await tester.tap(find.text('Domains'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    expect(
      find.text('Clear all recorded domain traffic statistics?'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Clear'));
    await tester.pumpAndSettle();
    expect(
      fakeCore.calls.any((call) => call.$1 == CoreMethod.clearDomainUsage),
      isTrue,
    );
  });

  testWidgets('shows inline error banner when refresh fails', (tester) async {
    fakeCore.errorToThrow = StateError('core offline');
    await pumpUsageView(tester);

    expect(find.textContaining('Failed to load usage'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('displays live audit rule badges and drill-down connections', (
    tester,
  ) async {
    const liveConn = LiveConnectionAudit(
      id: 'c1',
      host: 'api.github.com',
      dstPort: '443',
      network: 'tcp',
      process: 'git.exe',
      node: 'HK-01',
      chains: ['HK-01', 'Proxy'],
      rule: 'GEOSITE',
      rulePayload: 'github',
      up: 2048,
      down: 8192,
      start: 1735186000,
    );
    fakeCore.nodeReport = NodeUsageReport(
      range: NodeUsageRange.day24h,
      bucket: 'hour',
      from: 1735100400,
      to: 1735186800,
      totalUp: 2048,
      totalDown: 8192,
      totalConnections: 4,
      storageBytes: 512,
      nodes: const [
        NodeUsageEntry(
          name: 'HK-01',
          up: 2048,
          down: 8192,
          total: 10240,
          connections: 4,
          activeConnections: 1,
          topDomains: ['api.github.com'],
          lastSeen: 1735186700,
          direct: false,
        ),
      ],
      series: sampleNodeReport.series,
      liveConnections: const [liveConn],
    );
    fakeCore.domainReport = DomainUsageReport(
      range: NodeUsageRange.day24h,
      bucket: 'hour',
      from: 1735100400,
      to: 1735186800,
      totalUp: 2048,
      totalDown: 8192,
      totalConnections: 4,
      storageBytes: 512,
      domains: const [
        DomainUsageEntry(
          domain: 'api.github.com',
          up: 2048,
          down: 8192,
          total: 10240,
          connections: 4,
          activeConnections: 1,
          lastSeen: 1735186700,
          lastNode: 'HK-01',
          lastRule: 'GEOSITE,github',
          direct: false,
        ),
      ],
      series: sampleDomainReport.series,
      liveConnections: const [liveConn],
    );

    await pumpUsageView(tester);
    expect(find.text('1 active'), findsOneWidget);
    expect(find.text('api.github.com'), findsOneWidget);

    await tester.tap(find.text('HK-01'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('usage-live-connections-card')),
      findsOneWidget,
    );
    expect(find.text('Live connections & rules'), findsOneWidget);
    expect(find.text('api.github.com:443'), findsOneWidget);
    expect(find.text('GEOSITE,github'), findsOneWidget);
    expect(find.text('git.exe'), findsOneWidget);
    expect(find.text('TCP'), findsOneWidget);
    expect(find.text('Proxy → HK-01'), findsOneWidget);

    await tester.tap(find.text('Domains'));
    await tester.pumpAndSettle();
    expect(find.text('GEOSITE,github'), findsOneWidget);
    expect(find.text('1 active'), findsOneWidget);
  });
}
