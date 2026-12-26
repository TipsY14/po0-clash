import 'dart:convert';

import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/desktop/model.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/models/node_usage.dart';
import 'package:flutter_test/flutter_test.dart';

class _StubCoreHandler extends CoreHandlerInterface {
  CoreMethod? lastMethod;
  Object? lastArguments;
  Object? nextResult;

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
    lastMethod = method;
    lastArguments = arguments;
    return nextResult as T?;
  }
}

void main() {
  group('NodeUsageRange', () {
    test('maps wire values bidirectionally with safe default', () {
      expect(NodeUsageRange.day24h.wireValue, '24h');
      expect(NodeUsageRange.days7d.wireValue, '7d');
      expect(NodeUsageRange.days30d.wireValue, '30d');
      expect(NodeUsageRange.all.wireValue, 'all');

      expect(NodeUsageRange.fromWire('24h'), NodeUsageRange.day24h);
      expect(NodeUsageRange.fromWire('7d'), NodeUsageRange.days7d);
      expect(NodeUsageRange.fromWire('30d'), NodeUsageRange.days30d);
      expect(NodeUsageRange.fromWire('all'), NodeUsageRange.all);
      expect(NodeUsageRange.fromWire(null), NodeUsageRange.day24h);
      expect(NodeUsageRange.fromWire('unknown'), NodeUsageRange.day24h);
    });
  });

  group('NodeUsageEntry', () {
    test('round-trips JSON and computes total when omitted', () {
      const entry = NodeUsageEntry(
        name: 'HK-01',
        up: 10000000,
        down: 80000000,
        total: 90000000,
        connections: 142,
        lastSeen: 1735186750,
        direct: false,
      );

      final decoded = NodeUsageEntry.fromJson(
        jsonDecode(jsonEncode(entry.toJson())) as Map<String, dynamic>,
      );
      expect(decoded, entry);
      expect(decoded.hashCode, entry.hashCode);

      final computedTotal = NodeUsageEntry.fromJson(const {
        'name': 'DIRECT',
        'up': 100.0,
        'down': 250,
        'connections': 3,
        'lastSeen': 1735186800,
        'direct': true,
      });
      expect(computedTotal.total, 350);
      expect(computedTotal.direct, isTrue);
    });
  });

  group('NodeUsageBucket', () {
    test('round-trips JSON and exposes total getter', () {
      const bucket = NodeUsageBucket(
        ts: 1735100400,
        up: 500000,
        down: 4200000,
        connections: 12,
      );

      expect(bucket.total, 4700000);
      final decoded = NodeUsageBucket.fromJson(
        jsonDecode(jsonEncode(bucket.toJson())) as Map<String, dynamic>,
      );
      expect(decoded, bucket);
      expect(decoded.hashCode, bucket.hashCode);
    });
  });

  group('NodeUsageReport', () {
    test('parses canonical Go Core JSON schema and round-trips', () {
      final raw =
          jsonDecode('''
{
  "range": "24h",
  "bucket": "hour",
  "from": 1735100400,
  "to": 1735186800,
  "totalUp": 12345678,
  "totalDown": 98765432,
  "totalConnections": 142,
  "storageBytes": 4096,
  "nodes": [
    {
      "name": "HK-01",
      "up": 10000000,
      "down": 80000000,
      "total": 90000000,
      "connections": 142,
      "lastSeen": 1735186750,
      "direct": false
    }
  ],
  "series": [
    {
      "ts": 1735100400,
      "up": 500000,
      "down": 4200000,
      "connections": 12
    }
  ]
}
''')
              as Map<String, dynamic>;

      final report = NodeUsageReport.fromJson(raw);
      expect(report.range, NodeUsageRange.day24h);
      expect(report.bucket, 'hour');
      expect(report.from, 1735100400);
      expect(report.to, 1735186800);
      expect(report.totalUp, 12345678);
      expect(report.totalDown, 98765432);
      expect(report.total, 111111110);
      expect(report.totalConnections, 142);
      expect(report.storageBytes, 4096);
      expect(report.nodes, hasLength(1));
      expect(report.nodes.single.name, 'HK-01');
      expect(report.series, hasLength(1));
      expect(report.series.single.total, 4700000);

      final reencoded = NodeUsageReport.fromJson(
        jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>,
      );
      expect(reencoded, report);
      expect(reencoded.hashCode, report.hashCode);
    });

    test('empty factory sets bucket granularity from range', () {
      final day = NodeUsageReport.empty();
      expect(day.range, NodeUsageRange.day24h);
      expect(day.bucket, 'hour');
      expect(day.nodes, isEmpty);
      expect(day.series, isEmpty);

      final week = NodeUsageReport.empty(range: NodeUsageRange.days7d);
      expect(week.range, NodeUsageRange.days7d);
      expect(week.bucket, 'day');
    });

    test('tolerates null or non-list nodes and series fields', () {
      final report = NodeUsageReport.fromJson(const {
        'range': '30d',
        'nodes': null,
        'series': 'invalid',
      });
      expect(report.range, NodeUsageRange.days30d);
      expect(report.bucket, 'day');
      expect(report.nodes, isEmpty);
      expect(report.series, isEmpty);
    });
  });

  group('Core RPC bridge for node usage', () {
    test('getNodeUsage sends contract payload and parses response', () async {
      final stub = _StubCoreHandler()
        ..nextResult = {
          'range': '7d',
          'bucket': 'day',
          'from': 100,
          'to': 200,
          'totalUp': 10,
          'totalDown': 20,
          'totalConnections': 2,
          'storageBytes': 512,
          'nodes': [
            {
              'name': 'JP-01',
              'up': 10,
              'down': 20,
              'total': 30,
              'connections': 2,
              'lastSeen': 190,
              'direct': false,
            },
          ],
          'series': [
            {'ts': 100, 'up': 10, 'down': 20, 'connections': 2},
          ],
        };
      final controller = CoreController.scoped(stub);

      final report = await controller.getNodeUsage(
        range: NodeUsageRange.days7d,
        includeDirect: true,
        node: 'JP-01',
        limit: 20,
      );

      expect(stub.lastMethod, CoreMethod.getNodeUsage);
      expect(stub.lastArguments, {
        'range': '7d',
        'includeDirect': true,
        'node': 'JP-01',
        'limit': 20,
      });
      expect(report.range, NodeUsageRange.days7d);
      expect(report.nodes.single.name, 'JP-01');
      expect(report.total, 30);
    });

    test('getNodeUsage omits empty node and non-positive limit', () async {
      final stub = _StubCoreHandler()..nextResult = null;
      final controller = CoreController.scoped(stub);

      final report = await controller.getNodeUsage(
        range: NodeUsageRange.days30d,
        node: '',
        limit: 0,
      );

      expect(stub.lastArguments, {'range': '30d', 'includeDirect': false});
      expect(report, NodeUsageReport.empty(range: NodeUsageRange.days30d));
    });

    test('getNodeUsage returns empty report on malformed response', () async {
      final stub = _StubCoreHandler()..nextResult = 'not-a-map';
      final controller = CoreController.scoped(stub);

      final report = await controller.getNodeUsage(range: NodeUsageRange.all);

      expect(report, NodeUsageReport.empty(range: NodeUsageRange.all));
    });

    test('clearNodeUsage sends node or empty string', () async {
      final stub = _StubCoreHandler()..nextResult = true;
      final controller = CoreController.scoped(stub);

      expect(await controller.clearNodeUsage(), isTrue);
      expect(stub.lastMethod, CoreMethod.clearNodeUsage);
      expect(stub.lastArguments, {'node': ''});

      expect(await controller.clearNodeUsage(node: 'HK-01'), isTrue);
      expect(stub.lastArguments, {'node': 'HK-01'});
    });

    test('getDomainUsage sends contract payload and parses response', () async {
      final stub = _StubCoreHandler()
        ..nextResult = {
          'range': '24h',
          'bucket': 'hour',
          'from': 100,
          'to': 200,
          'totalUp': 1000,
          'totalDown': 9000,
          'totalConnections': 18,
          'storageBytes': 1024,
          'domains': [
            {
              'domain': 'github.com',
              'up': 1000,
              'down': 9000,
              'total': 10000,
              'connections': 18,
              'lastSeen': 1735186750,
              'lastNode': 'HK-01',
              'direct': false,
            },
          ],
          'series': [
            {'ts': 100, 'up': 1000, 'down': 9000, 'connections': 18},
          ],
        };
      final controller = CoreController.scoped(stub);

      final report = await controller.getDomainUsage(
        range: NodeUsageRange.day24h,
        includeDirect: true,
        domain: 'github.com',
        limit: 50,
      );

      expect(stub.lastMethod, CoreMethod.getDomainUsage);
      expect(stub.lastArguments, {
        'range': '24h',
        'includeDirect': true,
        'domain': 'github.com',
        'limit': 50,
      });
      expect(report.total, 10000);
      expect(report.domains.single.domain, 'github.com');
      expect(report.domains.single.lastNode, 'HK-01');
    });

    test(
      'getDomainUsage returns empty report on null or malformed response',
      () async {
        final stub = _StubCoreHandler()..nextResult = null;
        final controller = CoreController.scoped(stub);

        final empty = await controller.getDomainUsage(
          range: NodeUsageRange.days7d,
          domain: '',
          limit: 0,
        );
        expect(stub.lastArguments, {'range': '7d', 'includeDirect': false});
        expect(empty, DomainUsageReport.empty(range: NodeUsageRange.days7d));

        stub.nextResult = [1, 2, 3];
        final malformed = await controller.getDomainUsage(
          range: NodeUsageRange.days30d,
        );
        expect(
          malformed,
          DomainUsageReport.empty(range: NodeUsageRange.days30d),
        );
      },
    );

    test('clearDomainUsage sends domain or empty string', () async {
      final stub = _StubCoreHandler()..nextResult = true;
      final controller = CoreController.scoped(stub);

      expect(await controller.clearDomainUsage(), isTrue);
      expect(stub.lastMethod, CoreMethod.clearDomainUsage);
      expect(stub.lastArguments, {'domain': ''});

      expect(await controller.clearDomainUsage(domain: 'github.com'), isTrue);
      expect(stub.lastArguments, {'domain': 'github.com'});
    });
  });

  group('DomainUsageEntry and DomainUsageReport', () {
    test('round-trips JSON and computes total when omitted', () {
      const entry = DomainUsageEntry(
        domain: 'github.com',
        up: 1000,
        down: 9000,
        connections: 18,
        lastSeen: 1735186750,
        lastNode: 'HK-01',
        lastRule: 'DOMAIN-SUFFIX,github.com',
        direct: false,
        activeConnections: 2,
      );
      expect(entry.total, 10000);

      const live = LiveConnectionAudit(
        id: 'conn-1',
        host: 'github.com',
        dstPort: '443',
        network: 'tcp',
        process: 'curl',
        node: 'HK-01',
        chains: ['HK-01', 'Proxy'],
        rule: 'DOMAIN-SUFFIX',
        rulePayload: 'github.com',
        up: 200,
        down: 800,
        start: 1735186700,
      );
      expect(live.total, 1000);
      expect(live.formattedRule, 'DOMAIN-SUFFIX,github.com');

      const report = DomainUsageReport(
        range: NodeUsageRange.days30d,
        bucket: 'day',
        from: 1000,
        to: 2000,
        totalUp: 1000,
        totalDown: 9000,
        totalConnections: 18,
        storageBytes: 2048,
        domains: [entry],
        series: [
          NodeUsageBucket(ts: 1000, up: 1000, down: 9000, connections: 18),
        ],
        liveConnections: [live],
      );

      final decoded = DomainUsageReport.fromJson(
        jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>,
      );
      expect(decoded, report);
      expect(decoded.hashCode, report.hashCode);
      expect(decoded.domains.single, entry);
      expect(decoded.domains.single.hashCode, entry.hashCode);
      expect(decoded.liveConnections.single, live);
      expect(decoded.liveConnections.single.hashCode, live.hashCode);
    });
  });

  group('LiveConnectionAudit and live usage fields', () {
    test('formats rule without payload and parses node topDomains/live', () {
      const matchConn = LiveConnectionAudit(
        id: 'conn-2',
        host: 'example.com',
        node: 'JP-01',
        rule: 'MATCH',
      );
      expect(matchConn.formattedRule, 'MATCH');
      expect(matchConn.total, 0);

      final report = NodeUsageReport.fromJson(const {
        'range': '24h',
        'bucket': 'hour',
        'nodes': [
          {
            'name': 'HK-01',
            'up': 100,
            'down': 400,
            'connections': 3,
            'activeConnections': 2,
            'topDomains': ['github.com', 'openai.com'],
          },
        ],
        'liveConnections': [
          {
            'id': 'c1',
            'host': 'github.com',
            'dstPort': '443',
            'network': 'tcp',
            'process': 'chrome',
            'node': 'HK-01',
            'chains': ['HK-01', 'Proxy'],
            'rule': 'DOMAIN-SUFFIX',
            'rulePayload': 'github.com',
            'up': 10,
            'down': 90,
            'start': 1735100400,
          },
        ],
      });

      expect(report.nodes.single.activeConnections, 2);
      expect(report.nodes.single.topDomains, ['github.com', 'openai.com']);
      expect(report.liveConnections, hasLength(1));
      expect(report.liveConnections.single.total, 100);
      expect(
        report.liveConnections.single.formattedRule,
        'DOMAIN-SUFFIX,github.com',
      );

      final roundTripped = NodeUsageReport.fromJson(
        jsonDecode(jsonEncode(report.toJson())) as Map<String, dynamic>,
      );
      expect(roundTripped, report);
      expect(roundTripped.hashCode, report.hashCode);
    });

    test('RPC forwards includeLive when true', () async {
      final stub = _StubCoreHandler()..nextResult = const <String, dynamic>{};
      final controller = CoreController.scoped(stub);

      await controller.getNodeUsage(includeLive: true);
      expect(stub.lastArguments, {
        'range': '24h',
        'includeDirect': false,
        'includeLive': true,
      });

      await controller.getDomainUsage(includeLive: true);
      expect(stub.lastArguments, {
        'range': '24h',
        'includeDirect': false,
        'includeLive': true,
      });
    });
  });
}
