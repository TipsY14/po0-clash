import 'dart:async';
import 'dart:io';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/permission.dart';
import 'package:fl_clash/common/system_dns.dart';
import 'package:fl_clash/common/idle_memory.dart';
import 'package:fl_clash/common/native_memory.dart';
import 'package:fl_clash/common/ui_memory.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/plugins/app.dart';
import 'package:fl_clash/plugins/po0_screen.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const _idleRetainedEntries = 200;

class AppStateManager extends ConsumerStatefulWidget {
  final Widget child;

  const AppStateManager({super.key, required this.child});

  @override
  ConsumerState<AppStateManager> createState() => _AppStateManagerState();
}

class _AppStateManagerState extends ConsumerState<AppStateManager>
    with WidgetsBindingObserver {
  late final _memory = IdleMemoryTrimmer(
    setCacheLimit: setGpuCacheLimit,
    clearCaches: _clearIdleCaches,
    releaseCore: () async {
      if (system.isDesktop &&
          ref.read(coreStatusProvider) == CoreStatus.connected) {
        await ref.read(coreHandlerProvider).requestGc();
      }
    },
    releaseAllocator: () {
      if (system.isDesktop) trimNativeAllocator();
    },
    onError: (error, stack) => commonPrint.log(
      'Unable to reclaim idle memory: $error',
      logLevel: LogLevel.warning,
    ),
  );

  void _clearIdleCaches() {
    clearUiMemoryCaches();
    if (!mounted || !system.isDesktop) {
      return;
    }
    final logs = ref.read(logsProvider);
    if (logs.length > _idleRetainedEntries) {
      final tail = logs.list.sublist(logs.length - _idleRetainedEntries);
      ref.read(logsProvider.notifier).value = FixedList(
        maxLogsLength,
        list: tail,
      );
    }
    final requests = ref.read(requestsProvider);
    if (requests.length > _idleRetainedEntries) {
      final tail = requests.list.sublist(
        requests.length - _idleRetainedEntries,
      );
      ref.read(requestsProvider.notifier).value = FixedList(
        maxRequestsLength,
        list: tail,
      );
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    ref.listenManual(
      uiVisibleProvider,
      (_, visible) => _memory.setVisible(visible),
      fireImmediately: true,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncUiVisibility(WidgetsBinding.instance.lifecycleState);
      }
    });
    ref.listenManual(checkIpProvider, (prev, next) {
      if (prev != next && next.isInit) {
        ref.read(networkDetectionProvider.notifier).startCheck();
      }
    });
    ref.listenManual(configProvider, (prev, next) {
      if (prev != next) {
        ref.read(storeActionProvider.notifier).savePreferencesDebounce();
      }
    });
    ref.listenManual(needUpdateGroupsProvider, (prev, next) {
      if (prev != next) {
        ref.read(proxiesActionProvider.notifier).updateGroupsDebounce();
      }
    });
    ref.listenManual(suspendProvider, (prev, next) {
      final isStart = ref.read(isStartProvider);
      if (prev != next && isStart) {
        debouncer.call(FunctionTag.suspend, () async {
          await ref
              .read(setupActionProvider.notifier)
              .syncListenerWithSuspend();
          ref.read(checkIpNumProvider.notifier).add();
        });
      }
    });
    ref.listenManual(initProvider, (prev, next) {
      if (next) {
        // The coordinator owns the master switch; it must listen before the
        // schedulers start so an early toggle cannot be missed.
        ref.read(whitelistCoordinatorProvider);
        ref.read(po0FirewallProvider.notifier).start();
        ref.read(ggyFirewallProvider.notifier).start();
        if (system.isAndroid) {
          unawaited(_applyAndroidChinaPowerPreset());
          unawaited(_migrateAndroidTunStack());
        }
        if (!appUpdateManager.isDownloading &&
            appUpdateManager.downloadedPath == null) {
          if (system.isAndroid) {
            unawaited(app?.clearUpdateCache());
          } else if (Platform.isWindows || Platform.isMacOS) {
            unawaited(_clearDesktopUpdateCache());
          }
        }
      }
    }, fireImmediately: true);
    po0Screen?.listen((screenOn) {
      ref.read(po0FirewallProvider.notifier).setScreenOn(screenOn);
      ref.read(ggyFirewallProvider.notifier).setScreenOn(screenOn);
    });
    if (system.isDesktop) {
      _keepOneDesktopRoute();
    }
    final systemDns = systemDnsCoordinator;
    if (systemDns != null) {
      ref.listenManual(shouldPatchSystemDnsProvider, (prev, next) {
        unawaited(systemDns.sync(next));
      }, fireImmediately: true);
    }
  }

  void _keepOneDesktopRoute() {
    final systemAction = ref.read(systemActionProvider.notifier);
    ref.listenManual(
      patchClashConfigProvider.select((state) => state.tun.enable),
      (prev, next) {
        if (prev != next) {
          systemAction.reconcileRoute(changed: DesktopRoute.tun);
        }
      },
    );
    ref.listenManual(
      networkSettingProvider.select((state) => state.systemProxy),
      (prev, next) {
        if (prev != next) {
          systemAction.reconcileRoute(changed: DesktopRoute.systemProxy);
        }
      },
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        systemAction.reconcileRoute();
      }
    });
  }

  @override
  void dispose() {
    _memory.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<void> didChangeAppLifecycleState(AppLifecycleState state) async {
    _syncUiVisibility(state);
    commonPrint.log('$state');
    if (state == AppLifecycleState.resumed) {
      permissions.check(ref.read);
      render?.resume();
      ref.read(po0FirewallProvider.notifier).pollIfDue();
      ref.read(ggyFirewallProvider.notifier).pollIfDue();
      if (system.isAndroid) {
        unawaited(appUpdateManager.onAppResumed());
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          return;
        }
        ref.read(setupActionProvider.notifier).tryCheckIp();
      });
    }
  }

  void _syncUiVisibility(AppLifecycleState? state) {
    final visible = switch (state) {
      AppLifecycleState.hidden ||
      AppLifecycleState.paused ||
      AppLifecycleState.detached => false,
      AppLifecycleState.resumed => true,
      _ => null,
    };
    if (visible != null) {
      ref.read(uiVisibleProvider.notifier).value = visible;
      appUpdateManager.setAppForeground(visible);
    }
  }

  Future<void> _clearDesktopUpdateCache() async {
    try {
      final tempDir = await getTemporaryDirectory();
      await clearUpdateCacheDir(p.join(tempDir.path, 'updates'));
    } catch (_) {}
  }

  Future<void> _applyAndroidChinaPowerPreset() async {
    try {
      final alreadyApplied = await preferences
          .getAndroidChinaPowerPresetApplied();
      if (alreadyApplied || !mounted) {
        return;
      }
      final currentVpn = ref.read(vpnSettingProvider);
      final nextVpn = await computeAndroidChinaPowerPreset(
        alreadyApplied: false,
        current: currentVpn,
        loadChinaPackages: () async =>
            await app?.getChinaPackageNames() ?? const <String>[],
      );
      if (!mounted) {
        return;
      }
      await preferences.saveAndroidChinaPowerPresetApplied(true);
      if (nextVpn != null && nextVpn != currentVpn) {
        ref.read(vpnSettingProvider.notifier).update((_) => nextVpn);
      }
    } catch (error) {
      commonPrint.log(
        'Failed to apply Android China power preset: $error',
        logLevel: LogLevel.warning,
      );
    }
  }

  Future<void> _migrateAndroidTunStack() async {
    try {
      final alreadyApplied = await preferences.getAndroidTunStackMigrated();
      if (alreadyApplied || !mounted) {
        return;
      }
      final currentConfig = ref.read(patchClashConfigProvider);
      final nextTun = computeAndroidTunStackMigration(
        alreadyApplied: false,
        current: currentConfig.tun,
      );
      await preferences.saveAndroidTunStackMigrated(true);
      if (mounted && nextTun != null && nextTun != currentConfig.tun) {
        ref
            .read(patchClashConfigProvider.notifier)
            .update((state) => state.copyWith(tun: nextTun));
      }
    } catch (error) {
      commonPrint.log(
        'Failed to migrate Android TUN stack: $error',
        logLevel: LogLevel.warning,
      );
    }
  }

  @override
  void didChangePlatformBrightness() {
    ref.read(themeActionProvider.notifier).updateBrightness();
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        render?.resume();
      },
      child: TickerMode(
        enabled: ref.watch(uiVisibleProvider),
        child: widget.child,
      ),
    );
  }
}

class AppEnvManager extends StatelessWidget {
  final Widget child;

  const AppEnvManager({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    if (kDebugMode) {
      if (globalState.isPre) {
        return Banner(
          message: 'DEBUG',
          location: BannerLocation.topEnd,
          child: child,
        );
      }
    }
    if (globalState.isPre) {
      return Banner(
        message: globalState.appEnv.toUpperCase(),
        location: BannerLocation.topEnd,
        child: child,
      );
    }
    return child;
  }
}
