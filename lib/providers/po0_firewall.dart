import 'dart:async';
import 'dart:math';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import 'action.dart';
import 'app.dart';
import 'config.dart';
import 'state.dart';

part 'generated/po0_firewall.g.dart';

@Riverpod(keepAlive: true)
Po0FirewallClient po0FirewallClient(Ref ref) => Po0FirewallClient(
  route: () async {
    if (!ref.read(isStartProvider) || ref.read(suspendProvider)) {
      return 'DIRECT';
    }
    return po0ListenerRoute(await po0DirectListener.endpoint);
  },
  allowPo0Fallback: () => shouldAllowPo0DirectFallback(
    isWindows: system.isWindows,
    tunEnable: ref.read(patchClashConfigProvider).tun.enable,
  ),
);

@Riverpod(keepAlive: true)
class Po0Firewall extends _$Po0Firewall with WhitelistScheduler {
  @override
  Po0FirewallState build() => buildScheduler();

  @override
  String get _tag => 'po0 firewall';

  @override
  bool _enabledIn(Po0FirewallProps setting) => setting.enable;

  @override
  List<({Po0Token token, String name})> _entriesIn(Po0FirewallProps setting) =>
      po0TokensOf(setting.tokenEntries);

  @override
  Duration _intervalIn(Po0FirewallProps setting) => pollIntervalOf(setting);

  static Duration pollIntervalOf(Po0FirewallProps setting) => Duration(
    seconds: setting.pollSeconds.clamp(
      po0PollSecondsRange.min,
      po0PollSecondsRange.max,
    ),
  );
}

/// ggy: every request adds, so the interval is fixed rather than tunable.
@Riverpod(keepAlive: true)
class GgyFirewall extends _$GgyFirewall with WhitelistScheduler {
  static const pollInterval = Duration(seconds: 11);

  @override
  Po0FirewallState build() => buildScheduler();

  @override
  String get _tag => 'ggy firewall';

  @override
  bool get isGgyScheduler => true;

  @override
  bool _enabledIn(Po0FirewallProps setting) => setting.enable;

  @override
  List<({Po0Token token, String name})> _entriesIn(Po0FirewallProps setting) =>
      ggyLinksOf(setting.ggyEntries);

  @override
  Duration _intervalIn(Po0FirewallProps setting) => pollInterval;
}

@riverpod
WhitelistSummary whitelistSummary(Ref ref) => buildWhitelistSummary(
  setting: ref.watch(po0FirewallSettingProvider),
  po0State: ref.watch(po0FirewallProvider),
  ggyState: ref.watch(ggyFirewallProvider),
);

class WhitelistCoordinator {
  WhitelistCoordinator({
    required this.po0,
    required this.ggy,
    Future<bool> Function()? applyProfile,
    bool Function()? initialized,
  }) : _applyProfile = applyProfile,
       _initialized = initialized;

  final WhitelistScheduler po0;
  final WhitelistScheduler ggy;
  final Future<bool> Function()? _applyProfile;
  final bool Function()? _initialized;

  int _version = 0;
  bool _processing = false;
  bool _disposed = false;

  void listen(Ref ref) {
    ref.onDispose(dispose);
    ref.listen(po0FirewallSettingProvider.select((it) => it.enable), (
      prev,
      next,
    ) {
      if (prev != null && prev != next) {
        onEnableChanged();
      }
    });
  }

  void dispose() => _disposed = true;

  void onEnableChanged() {
    if (_disposed) {
      return;
    }
    final version = ++_version;
    po0.beginRoutingTransition(version);
    ggy.beginRoutingTransition(version);
    unawaited(_process(version));
  }

  Future<void> _process(int version) async {
    if (_processing || _disposed) {
      return;
    }
    _processing = true;
    try {
      while (!_disposed) {
        final applyProfile = _applyProfile;
        if (applyProfile != null && (_initialized?.call() ?? false)) {
          try {
            final applied = await applyProfile();
            if (_disposed) {
              return;
            }
            if (!applied) {
              commonPrint.log(
                'whitelist: applying the DIRECT route failed',
                logLevel: LogLevel.warning,
              );
            }
          } catch (error) {
            if (_disposed) {
              return;
            }
            commonPrint.log(
              'whitelist: applying the DIRECT route failed: $error',
              logLevel: LogLevel.warning,
            );
          }
        }
        po0.finishRoutingTransition(version);
        ggy.finishRoutingTransition(version);
        if (version == _version) {
          return;
        }
        version = _version;
      }
    } finally {
      _processing = false;
    }
  }
}

@Riverpod(keepAlive: true)
WhitelistCoordinator whitelistCoordinator(Ref ref) {
  final coordinator = WhitelistCoordinator(
    po0: ref.read(po0FirewallProvider.notifier),
    ggy: ref.read(ggyFirewallProvider.notifier),
    applyProfile: () =>
        ref.read(setupActionProvider.notifier).applyProfile(silence: true),
    initialized: () => ref.read(initProvider),
  );
  coordinator.listen(ref);
  return coordinator;
}

/// Keeps the current exit whitelisted for as long as the app runs, whether or
/// not the proxy is started. Android pauses while the screen is off.
mixin WhitelistScheduler {
  static const maxBackoff = Duration(seconds: 30);

  Ref get ref;

  Po0FirewallState get state;

  set state(Po0FirewallState value);

  String get _tag;

  bool _enabledIn(Po0FirewallProps setting);

  List<({Po0Token token, String name})> _entriesIn(Po0FirewallProps setting);

  Duration _intervalIn(Po0FirewallProps setting);

  @protected
  bool get adaptivePolling => system.isAndroid;

  @protected
  bool get isGgyScheduler => false;

  Timer? _timer;
  Timer? _networkDebounceTimer;
  DateTime? _screenOffAt;
  bool _started = false;
  bool _screenOn = true;
  bool _inFlight = false;
  bool _routingPending = false;
  int _runVersion = 0;
  int _routingVersion = 0;
  Po0RunKind? _queued;
  int _failures = 0;
  int _stableStreak = 0;
  String _lastStableIpSignature = '';
  final _signatures = <String, String>{};

  Po0FirewallProps get _setting => ref.read(po0FirewallSettingProvider);

  @protected
  Po0FirewallState buildScheduler() {
    ref.onDispose(() {
      _cancelTimer();
      _networkDebounceTimer?.cancel();
      _networkDebounceTimer = null;
    });
    ref.listen(po0FirewallSettingProvider, _handleSettingChanged);
    return const Po0FirewallState();
  }

  /// Called once the app has attached: Core runs and the profile already
  /// carries the DIRECT route for the API, so the first request cannot leave
  /// through the proxy.
  void start() {
    if (_started) {
      return;
    }
    _started = true;
    pollNow();
  }

  void pollNow() => unawaited(_run(Po0RunKind.poll));

  void pollIfDue() {
    if (_inFlight || (_timer?.isActive ?? false)) return;
    pollNow();
  }

  void setScreenOn(bool value) {
    if (_screenOn == value) {
      return;
    }
    _screenOn = value;
    if (value) {
      final screenOffAt = _screenOffAt;
      _screenOffAt = null;
      final quickWake =
          adaptivePolling &&
          screenOffAt != null &&
          now().difference(screenOffAt) < const Duration(seconds: 15) &&
          _failures == 0 &&
          state.lastRunAt != null;
      if (quickWake) {
        _scheduleNext();
      } else {
        pollNow();
      }
    } else {
      _screenOffAt = now();
      _cancelTimer();
    }
  }

  void onNetworkChanged() {
    if (!_started || !_enabledIn(_setting)) {
      return;
    }
    _stableStreak = 0;
    _lastStableIpSignature = '';
    _failures = 0;
    _networkDebounceTimer?.cancel();
    if (!adaptivePolling) {
      ref.read(po0FirewallClientProvider).resetConnections();
      pollNow();
      return;
    }
    _networkDebounceTimer = Timer(const Duration(milliseconds: 400), () {
      _networkDebounceTimer = null;
      if (!ref.mounted || !_started || !_enabledIn(_setting)) {
        return;
      }
      ref.read(po0FirewallClientProvider).resetConnections();
      pollNow();
    });
  }

  Future<void> whitelist() => _run(Po0RunKind.whitelist);

  Future<void> query() => _run(Po0RunKind.query);

  @protected
  DateTime now() => DateTime.now();

  void beginRoutingTransition(int version) {
    _routingVersion = version;
    _routingPending = true;
    _cancelTimer();
    _queued = null;
    _failures = 0;
    _setBusy(_enabledIn(_setting));
  }

  void finishRoutingTransition(int version) {
    if (version != _routingVersion || !_routingPending) {
      return;
    }
    _routingPending = false;
    if (!ref.mounted) {
      return;
    }
    final setting = _setting;
    if (!_enabledIn(setting) || !_started || _entriesIn(setting).isEmpty) {
      _setBusy(false);
      return;
    }
    unawaited(_run(Po0RunKind.whitelist));
  }

  void _handleSettingChanged(Po0FirewallProps? prev, Po0FirewallProps next) {
    if (!_started || prev == null || prev == next) {
      return;
    }
    if (prev.enable != next.enable) {
      _cancelTimer();
      return;
    }
    if (!listEquals(_tokensIn(prev), _tokensIn(next))) {
      _signatures.clear();
      if (!_routingPending) {
        unawaited(whitelist());
      }
      return;
    }
    if (_intervalIn(prev) != _intervalIn(next) && !_inFlight) {
      _scheduleNext();
    }
  }

  List<Po0Token> _tokensIn(Po0FirewallProps setting) =>
      _entriesIn(setting).map((it) => it.token).toList();

  void _setBusy(bool busy) {
    if (state.isRunning != busy) {
      state = state.copyWith(isRunning: busy);
    }
  }

  Future<void> _run(Po0RunKind kind) async {
    final setting = _setting;
    final entries = _entriesIn(setting);
    final tokens = entries.map((it) => it.token).toList();
    if (!_started || !_enabledIn(setting) || tokens.isEmpty) {
      _cancelTimer();
      return;
    }
    if (kind == Po0RunKind.poll && !_screenOn) {
      return;
    }
    if (_inFlight || _routingPending) {
      final queued = _queued;
      if (queued == null || kind.index > queued.index) {
        _queued = kind;
        if (kind != Po0RunKind.poll) {
          _setBusy(true);
        }
      }
      return;
    }
    _inFlight = true;
    _runVersion = _routingVersion;
    _cancelTimer();
    if (kind != Po0RunKind.poll) {
      _setBusy(true);
    }
    final client = ref.read(po0FirewallClientProvider);
    final added = <int>{};
    var results = <Po0TokenResult>[];
    try {
      results = await Future.wait(
        tokens.indexed.map(
          (entry) => switch (kind) {
            Po0RunKind.poll => _pollToken(client, entry.$2, () {
              added.add(entry.$1);
            }),
            Po0RunKind.whitelist => client.whitelist(entry.$2),
            Po0RunKind.query => client.query(entry.$2),
          },
        ),
      );
    } catch (error) {
      results = [
        for (final token in tokens)
          Po0TokenResult(
            label: token.label,
            type: Po0ResultType.error,
            message: '$error',
          ),
      ];
    } finally {
      _inFlight = false;
    }
    if (!ref.mounted) {
      return;
    }
    if (_runVersion != _routingVersion) {
      if (!_routingPending) {
        final queued = _queued;
        _queued = null;
        if (queued != null) {
          unawaited(_run(queued));
        }
      }
      return;
    }
    results = [
      for (final (index, result) in results.indexed)
        result.copyWith(
          name: entries[index].name.isEmpty ? null : entries[index].name,
          tokenValue: tokens[index].value,
        ),
    ];
    _failures = results.any((it) => it.type == Po0ResultType.error)
        ? _failures + 1
        : 0;
    final allApplied =
        results.isNotEmpty &&
        results.every((it) => it.type == Po0ResultType.applied);
    final ipSignature = results.map((it) => it.currentIp ?? '').join('|');
    if (allApplied &&
        added.isEmpty &&
        ipSignature.isNotEmpty &&
        ipSignature == _lastStableIpSignature) {
      _stableStreak++;
    } else {
      _stableStreak = allApplied && added.isEmpty && ipSignature.isNotEmpty
          ? 1
          : 0;
      _lastStableIpSignature = ipSignature;
    }
    final queued = _queued;
    _queued = null;
    state = Po0FirewallState(
      lastRunAt: now(),
      lastRunKind: kind,
      isRunning: queued != null && queued != Po0RunKind.poll,
      results: results,
    );
    _log(kind, tokens, results, added);
    if (queued != null) {
      unawaited(_run(queued));
    } else if (!_routingPending) {
      _scheduleNext();
    }
  }

  Future<Po0TokenResult> _pollToken(
    Po0FirewallClient client,
    Po0Token token,
    void Function() onAdd,
  ) async {
    final status = await client.poll(token);
    if (status.type != Po0ResultType.notApplied) {
      return status;
    }
    onAdd();
    return client.whitelist(token);
  }

  void _scheduleNext() {
    _cancelTimer();
    final setting = _setting;
    if (!_started ||
        !_enabledIn(setting) ||
        !_screenOn ||
        _routingPending ||
        _entriesIn(setting).isEmpty) {
      return;
    }
    _timer = Timer(
      nextDelayFor(
        _failures,
        _intervalIn(setting),
        stableStreak: adaptivePolling ? _stableStreak : 0,
        isGgy: isGgyScheduler,
      ),
      pollNow,
    );
  }

  @visibleForTesting
  static Duration nextDelayFor(
    int failures,
    Duration interval, {
    int stableStreak = 0,
    bool isGgy = false,
  }) {
    if (failures > 0) {
      final backoff = interval * (1 << min(failures, 5));
      final cap = interval > maxBackoff ? interval : maxBackoff;
      return backoff < cap ? backoff : cap;
    }
    if (stableStreak < 2) {
      return interval;
    }
    if (isGgy) {
      final step = switch (stableStreak) {
        2 => const Duration(seconds: 30),
        3 => const Duration(seconds: 60),
        4 => const Duration(seconds: 120),
        _ => const Duration(seconds: 300),
      };
      return step > interval ? step : interval;
    }
    final multiplier = switch (stableStreak) {
      2 => 2,
      3 => 6,
      4 => 12,
      _ => 24,
    };
    final relaxed = interval * multiplier;
    const floor = Duration(seconds: 15);
    final cap = interval > const Duration(seconds: 180)
        ? interval
        : const Duration(seconds: 180);
    final candidate = relaxed < floor ? floor : relaxed;
    final bounded = candidate < cap ? candidate : cap;
    return bounded > interval ? bounded : interval;
  }

  void _log(
    Po0RunKind kind,
    List<Po0Token> tokens,
    List<Po0TokenResult> results,
    Set<int> added,
  ) {
    for (final (index, result) in results.indexed) {
      final signature = '${result.type.name} ${result.currentIp}';
      final changed = _signatures[tokens[index].value] != signature;
      _signatures[tokens[index].value] = signature;
      if (kind == Po0RunKind.poll &&
          !changed &&
          !_reportsEviction(result) &&
          !added.contains(index)) {
        continue;
      }
      final action = kind == Po0RunKind.poll && added.contains(index)
          ? 'whitelist'
          : kind.name;
      final detail = [?result.currentIp, ?result.message].join(' ');
      commonPrint.log(
        '$_tag $action #${index + 1} ${result.label} '
        '${result.type.name} $detail',
        logLevel: result.type == Po0ResultType.applied
            ? LogLevel.info
            : LogLevel.warning,
      );
    }
  }

  /// Only a ggy add carries a message on success: the entry its FIFO evicted.
  bool _reportsEviction(Po0TokenResult result) =>
      result.type == Po0ResultType.applied && result.message != null;

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }
}
