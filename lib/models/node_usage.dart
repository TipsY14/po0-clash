import 'package:flutter/foundation.dart';

enum NodeUsageRange {
  day24h('24h'),
  days7d('7d'),
  days30d('30d'),
  all('all');

  final String wireValue;

  const NodeUsageRange(this.wireValue);

  static NodeUsageRange fromWire(String? value) {
    return switch (value) {
      '24h' => NodeUsageRange.day24h,
      '7d' => NodeUsageRange.days7d,
      '30d' => NodeUsageRange.days30d,
      'all' => NodeUsageRange.all,
      _ => NodeUsageRange.day24h,
    };
  }
}

enum NodeUsageSort { total, down, up, connections, name }

enum UsageDimension { nodes, domains }

abstract interface class UsageReportSummary {
  NodeUsageRange get range;
  String get bucket;
  int get from;
  int get to;
  int get totalUp;
  int get totalDown;
  int get total;
  int get totalConnections;
  int get storageBytes;
  List<NodeUsageBucket> get series;
  List<LiveConnectionAudit> get liveConnections;
}

int _asInt(Object? value) {
  if (value is int) {
    return value;
  }
  if (value is num) {
    return value.toInt();
  }
  if (value is String) {
    return int.tryParse(value) ?? 0;
  }
  return 0;
}

bool _asBool(Object? value) {
  if (value is bool) {
    return value;
  }
  return false;
}

String _asString(Object? value) {
  if (value is String) {
    return value;
  }
  return '';
}

List<String> _asStringList(Object? value) {
  if (value is! List) {
    return const [];
  }
  return value.whereType<String>().toList(growable: false);
}

List<LiveConnectionAudit> _asLiveConnectionList(Object? value) {
  if (value is! List) {
    return const [];
  }
  return value
      .whereType<Map>()
      .map(
        (item) => LiveConnectionAudit.fromJson(Map<String, dynamic>.from(item)),
      )
      .toList(growable: false);
}

class LiveConnectionAudit {
  final String id;
  final String host;
  final String dstPort;
  final String network;
  final String process;
  final String node;
  final List<String> chains;
  final String rule;
  final String rulePayload;
  final int up;
  final int down;
  final int start;

  const LiveConnectionAudit({
    required this.id,
    required this.host,
    this.dstPort = '',
    this.network = '',
    this.process = '',
    required this.node,
    this.chains = const [],
    this.rule = '',
    this.rulePayload = '',
    this.up = 0,
    this.down = 0,
    this.start = 0,
  });

  int get total => up + down;

  String get formattedRule => rulePayload.isEmpty ? rule : '$rule,$rulePayload';

  factory LiveConnectionAudit.fromJson(Map<String, dynamic> json) {
    return LiveConnectionAudit(
      id: _asString(json['id']),
      host: _asString(json['host']),
      dstPort: _asString(json['dstPort']),
      network: _asString(json['network']),
      process: _asString(json['process']),
      node: _asString(json['node']),
      chains: _asStringList(json['chains']),
      rule: _asString(json['rule']),
      rulePayload: _asString(json['rulePayload']),
      up: _asInt(json['up']),
      down: _asInt(json['down']),
      start: _asInt(json['start']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'host': host,
      if (dstPort.isNotEmpty) 'dstPort': dstPort,
      if (network.isNotEmpty) 'network': network,
      if (process.isNotEmpty) 'process': process,
      'node': node,
      if (chains.isNotEmpty) 'chains': chains,
      'rule': rule,
      if (rulePayload.isNotEmpty) 'rulePayload': rulePayload,
      'up': up,
      'down': down,
      'start': start,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is LiveConnectionAudit &&
        other.id == id &&
        other.host == host &&
        other.dstPort == dstPort &&
        other.network == network &&
        other.process == process &&
        other.node == node &&
        listEquals(other.chains, chains) &&
        other.rule == rule &&
        other.rulePayload == rulePayload &&
        other.up == up &&
        other.down == down &&
        other.start == start;
  }

  @override
  int get hashCode => Object.hash(
    id,
    host,
    dstPort,
    network,
    process,
    node,
    Object.hashAll(chains),
    rule,
    rulePayload,
    up,
    down,
    start,
  );
}

class NodeUsageEntry {
  final String name;
  final int up;
  final int down;
  final int total;
  final int connections;
  final int lastSeen;
  final bool direct;
  final int activeConnections;
  final List<String> topDomains;

  const NodeUsageEntry({
    required this.name,
    this.up = 0,
    this.down = 0,
    int? total,
    this.connections = 0,
    this.lastSeen = 0,
    this.direct = false,
    this.activeConnections = 0,
    this.topDomains = const [],
  }) : total = total ?? up + down;

  factory NodeUsageEntry.fromJson(Map<String, dynamic> json) {
    final up = _asInt(json['up']);
    final down = _asInt(json['down']);
    final rawTotal = json['total'];
    return NodeUsageEntry(
      name: _asString(json['name']),
      up: up,
      down: down,
      total: rawTotal != null ? _asInt(rawTotal) : up + down,
      connections: _asInt(json['connections']),
      lastSeen: _asInt(json['lastSeen']),
      direct: _asBool(json['direct']),
      activeConnections: _asInt(json['activeConnections']),
      topDomains: _asStringList(json['topDomains']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'up': up,
      'down': down,
      'total': total,
      'connections': connections,
      'lastSeen': lastSeen,
      'direct': direct,
      'activeConnections': activeConnections,
      if (topDomains.isNotEmpty) 'topDomains': topDomains,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is NodeUsageEntry &&
        other.name == name &&
        other.up == up &&
        other.down == down &&
        other.total == total &&
        other.connections == connections &&
        other.lastSeen == lastSeen &&
        other.direct == direct &&
        other.activeConnections == activeConnections &&
        listEquals(other.topDomains, topDomains);
  }

  @override
  int get hashCode => Object.hash(
    name,
    up,
    down,
    total,
    connections,
    lastSeen,
    direct,
    activeConnections,
    Object.hashAll(topDomains),
  );
}

class DomainUsageEntry {
  final String domain;
  final int up;
  final int down;
  final int total;
  final int connections;
  final int lastSeen;
  final String lastNode;
  final String lastRule;
  final bool direct;
  final int activeConnections;

  const DomainUsageEntry({
    required this.domain,
    this.up = 0,
    this.down = 0,
    int? total,
    this.connections = 0,
    this.lastSeen = 0,
    this.lastNode = '',
    this.lastRule = '',
    this.direct = false,
    this.activeConnections = 0,
  }) : total = total ?? up + down;

  factory DomainUsageEntry.fromJson(Map<String, dynamic> json) {
    final up = _asInt(json['up']);
    final down = _asInt(json['down']);
    final rawTotal = json['total'];
    return DomainUsageEntry(
      domain: _asString(json['domain']),
      up: up,
      down: down,
      total: rawTotal != null ? _asInt(rawTotal) : up + down,
      connections: _asInt(json['connections']),
      lastSeen: _asInt(json['lastSeen']),
      lastNode: _asString(json['lastNode']),
      lastRule: _asString(json['lastRule']),
      direct: _asBool(json['direct']),
      activeConnections: _asInt(json['activeConnections']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'domain': domain,
      'up': up,
      'down': down,
      'total': total,
      'connections': connections,
      'lastSeen': lastSeen,
      'lastNode': lastNode,
      if (lastRule.isNotEmpty) 'lastRule': lastRule,
      'direct': direct,
      'activeConnections': activeConnections,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is DomainUsageEntry &&
        other.domain == domain &&
        other.up == up &&
        other.down == down &&
        other.total == total &&
        other.connections == connections &&
        other.lastSeen == lastSeen &&
        other.lastNode == lastNode &&
        other.lastRule == lastRule &&
        other.direct == direct &&
        other.activeConnections == activeConnections;
  }

  @override
  int get hashCode => Object.hash(
    domain,
    up,
    down,
    total,
    connections,
    lastSeen,
    lastNode,
    lastRule,
    direct,
    activeConnections,
  );
}

class NodeUsageBucket {
  final int ts;
  final int up;
  final int down;
  final int connections;

  const NodeUsageBucket({
    required this.ts,
    this.up = 0,
    this.down = 0,
    this.connections = 0,
  });

  int get total => up + down;

  factory NodeUsageBucket.fromJson(Map<String, dynamic> json) {
    return NodeUsageBucket(
      ts: _asInt(json['ts']),
      up: _asInt(json['up']),
      down: _asInt(json['down']),
      connections: _asInt(json['connections']),
    );
  }

  Map<String, dynamic> toJson() {
    return {'ts': ts, 'up': up, 'down': down, 'connections': connections};
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is NodeUsageBucket &&
        other.ts == ts &&
        other.up == up &&
        other.down == down &&
        other.connections == connections;
  }

  @override
  int get hashCode => Object.hash(ts, up, down, connections);
}

class NodeUsageReport implements UsageReportSummary {
  @override
  final NodeUsageRange range;
  @override
  final String bucket;
  @override
  final int from;
  @override
  final int to;
  @override
  final int totalUp;
  @override
  final int totalDown;
  @override
  final int totalConnections;
  @override
  final int storageBytes;
  final List<NodeUsageEntry> nodes;
  @override
  final List<NodeUsageBucket> series;
  @override
  final List<LiveConnectionAudit> liveConnections;

  const NodeUsageReport({
    this.range = NodeUsageRange.day24h,
    this.bucket = 'hour',
    this.from = 0,
    this.to = 0,
    this.totalUp = 0,
    this.totalDown = 0,
    this.totalConnections = 0,
    this.storageBytes = 0,
    this.nodes = const [],
    this.series = const [],
    this.liveConnections = const [],
  });

  @override
  int get total => totalUp + totalDown;

  factory NodeUsageReport.empty({
    NodeUsageRange range = NodeUsageRange.day24h,
  }) {
    return NodeUsageReport(
      range: range,
      bucket: range == NodeUsageRange.day24h ? 'hour' : 'day',
    );
  }

  factory NodeUsageReport.fromJson(Map<String, dynamic> json) {
    final range = NodeUsageRange.fromWire(json['range'] as String?);
    final rawBucket = _asString(json['bucket']);
    final rawNodes = json['nodes'];
    final rawSeries = json['series'];
    final nodes = rawNodes is List
        ? rawNodes
              .whereType<Map>()
              .map(
                (item) =>
                    NodeUsageEntry.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <NodeUsageEntry>[];
    final series = rawSeries is List
        ? rawSeries
              .whereType<Map>()
              .map(
                (item) =>
                    NodeUsageBucket.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <NodeUsageBucket>[];
    return NodeUsageReport(
      range: range,
      bucket: rawBucket.isNotEmpty
          ? rawBucket
          : (range == NodeUsageRange.day24h ? 'hour' : 'day'),
      from: _asInt(json['from']),
      to: _asInt(json['to']),
      totalUp: _asInt(json['totalUp']),
      totalDown: _asInt(json['totalDown']),
      totalConnections: _asInt(json['totalConnections']),
      storageBytes: _asInt(json['storageBytes']),
      nodes: nodes,
      series: series,
      liveConnections: _asLiveConnectionList(json['liveConnections']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'range': range.wireValue,
      'bucket': bucket,
      'from': from,
      'to': to,
      'totalUp': totalUp,
      'totalDown': totalDown,
      'totalConnections': totalConnections,
      'storageBytes': storageBytes,
      'nodes': [for (final node in nodes) node.toJson()],
      'series': [for (final item in series) item.toJson()],
      if (liveConnections.isNotEmpty)
        'liveConnections': [for (final item in liveConnections) item.toJson()],
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is NodeUsageReport &&
        other.range == range &&
        other.bucket == bucket &&
        other.from == from &&
        other.to == to &&
        other.totalUp == totalUp &&
        other.totalDown == totalDown &&
        other.totalConnections == totalConnections &&
        other.storageBytes == storageBytes &&
        listEquals(other.nodes, nodes) &&
        listEquals(other.series, series) &&
        listEquals(other.liveConnections, liveConnections);
  }

  @override
  int get hashCode => Object.hash(
    range,
    bucket,
    from,
    to,
    totalUp,
    totalDown,
    totalConnections,
    storageBytes,
    Object.hashAll(nodes),
    Object.hashAll(series),
    Object.hashAll(liveConnections),
  );
}

class DomainUsageReport implements UsageReportSummary {
  @override
  final NodeUsageRange range;
  @override
  final String bucket;
  @override
  final int from;
  @override
  final int to;
  @override
  final int totalUp;
  @override
  final int totalDown;
  @override
  final int totalConnections;
  @override
  final int storageBytes;
  final List<DomainUsageEntry> domains;
  @override
  final List<NodeUsageBucket> series;
  @override
  final List<LiveConnectionAudit> liveConnections;

  const DomainUsageReport({
    this.range = NodeUsageRange.day24h,
    this.bucket = 'hour',
    this.from = 0,
    this.to = 0,
    this.totalUp = 0,
    this.totalDown = 0,
    this.totalConnections = 0,
    this.storageBytes = 0,
    this.domains = const [],
    this.series = const [],
    this.liveConnections = const [],
  });

  @override
  int get total => totalUp + totalDown;

  factory DomainUsageReport.empty({
    NodeUsageRange range = NodeUsageRange.day24h,
  }) {
    return DomainUsageReport(
      range: range,
      bucket: range == NodeUsageRange.day24h ? 'hour' : 'day',
    );
  }

  factory DomainUsageReport.fromJson(Map<String, dynamic> json) {
    final range = NodeUsageRange.fromWire(json['range'] as String?);
    final rawBucket = _asString(json['bucket']);
    final rawDomains = json['domains'];
    final rawSeries = json['series'];
    final domains = rawDomains is List
        ? rawDomains
              .whereType<Map>()
              .map(
                (item) =>
                    DomainUsageEntry.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <DomainUsageEntry>[];
    final series = rawSeries is List
        ? rawSeries
              .whereType<Map>()
              .map(
                (item) =>
                    NodeUsageBucket.fromJson(Map<String, dynamic>.from(item)),
              )
              .toList(growable: false)
        : const <NodeUsageBucket>[];
    return DomainUsageReport(
      range: range,
      bucket: rawBucket.isNotEmpty
          ? rawBucket
          : (range == NodeUsageRange.day24h ? 'hour' : 'day'),
      from: _asInt(json['from']),
      to: _asInt(json['to']),
      totalUp: _asInt(json['totalUp']),
      totalDown: _asInt(json['totalDown']),
      totalConnections: _asInt(json['totalConnections']),
      storageBytes: _asInt(json['storageBytes']),
      domains: domains,
      series: series,
      liveConnections: _asLiveConnectionList(json['liveConnections']),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'range': range.wireValue,
      'bucket': bucket,
      'from': from,
      'to': to,
      'totalUp': totalUp,
      'totalDown': totalDown,
      'totalConnections': totalConnections,
      'storageBytes': storageBytes,
      'domains': [for (final item in domains) item.toJson()],
      'series': [for (final item in series) item.toJson()],
      if (liveConnections.isNotEmpty)
        'liveConnections': [for (final item in liveConnections) item.toJson()],
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is DomainUsageReport &&
        other.range == range &&
        other.bucket == bucket &&
        other.from == from &&
        other.to == to &&
        other.totalUp == totalUp &&
        other.totalDown == totalDown &&
        other.totalConnections == totalConnections &&
        other.storageBytes == storageBytes &&
        listEquals(other.domains, domains) &&
        listEquals(other.series, series) &&
        listEquals(other.liveConnections, liveConnections);
  }

  @override
  int get hashCode => Object.hash(
    range,
    bucket,
    from,
    to,
    totalUp,
    totalDown,
    totalConnections,
    storageBytes,
    Object.hashAll(domains),
    Object.hashAll(series),
    Object.hashAll(liveConnections),
  );
}
