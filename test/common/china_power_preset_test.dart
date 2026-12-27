import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:test/test.dart';

void main() {
  group('computeAndroidChinaPowerPreset', () {
    test('returns null once preset was already applied', () async {
      var loaded = false;
      final result = await computeAndroidChinaPowerPreset(
        alreadyApplied: true,
        current: const VpnProps(),
        loadChinaPackages: () async {
          loaded = true;
          return const ['com.tencent.mm'];
        },
      );

      expect(result, isNull);
      expect(loaded, isFalse);
    });

    test('disables systemProxy and enables China app bypass once', () async {
      final result = await computeAndroidChinaPowerPreset(
        alreadyApplied: false,
        current: const VpnProps(),
        loadChinaPackages: () async => const [
          'com.eg.android.AlipayGphone',
          'com.tencent.mm',
          'com.tencent.mm',
        ],
      );

      expect(result, isNotNull);
      expect(result!.systemProxy, isFalse);
      expect(result.accessControlProps.enable, isTrue);
      expect(result.accessControlProps.mode, AccessControlMode.rejectSelected);
      expect(result.accessControlProps.rejectList, [
        'com.eg.android.AlipayGphone',
        'com.tencent.mm',
      ]);
    });

    test('preserves existing access control props', () async {
      const existing = VpnProps(
        systemProxy: true,
        accessControlProps: AccessControlProps(
          enable: true,
          mode: AccessControlMode.acceptSelected,
          acceptList: ['org.telegram.messenger'],
        ),
      );
      var loaded = false;
      final result = await computeAndroidChinaPowerPreset(
        alreadyApplied: false,
        current: existing,
        loadChinaPackages: () async {
          loaded = true;
          return const ['com.tencent.mm'];
        },
      );

      expect(loaded, isFalse);
      expect(result, isNotNull);
      expect(result!.systemProxy, isFalse);
      expect(result.accessControlProps, existing.accessControlProps);
    });

    test('keeps access control disabled if china list is empty', () async {
      final result = await computeAndroidChinaPowerPreset(
        alreadyApplied: false,
        current: const VpnProps(),
        loadChinaPackages: () async => const <String>[],
      );

      expect(result, isNotNull);
      expect(result!.systemProxy, isFalse);
      expect(result.accessControlProps.enable, isFalse);
    });
  });

  group('computeAndroidTunStackMigration', () {
    test('migrates mixed to system when not yet applied', () {
      final result = computeAndroidTunStackMigration(
        alreadyApplied: false,
        current: const Tun(stack: TunStack.mixed),
      );

      expect(result, isNotNull);
      expect(result!.stack, TunStack.system);
    });

    test('preserves gvisor and system stacks', () {
      expect(
        computeAndroidTunStackMigration(
          alreadyApplied: false,
          current: const Tun(stack: TunStack.gvisor),
        ),
        isNull,
      );
      expect(
        computeAndroidTunStackMigration(
          alreadyApplied: false,
          current: const Tun(stack: TunStack.system),
        ),
        isNull,
      );
    });

    test('returns null once migration was already applied', () {
      expect(
        computeAndroidTunStackMigration(
          alreadyApplied: true,
          current: const Tun(stack: TunStack.mixed),
        ),
        isNull,
      );
    });
  });
}
