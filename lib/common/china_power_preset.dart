import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

Future<VpnProps?> computeAndroidChinaPowerPreset({
  required bool alreadyApplied,
  required VpnProps current,
  required Future<List<String>> Function() loadChinaPackages,
}) async {
  if (alreadyApplied) {
    return null;
  }
  var next = current.copyWith(systemProxy: false);
  final accessControl = current.accessControlProps;
  final accessUntouched =
      !accessControl.enable &&
      accessControl.acceptList.isEmpty &&
      accessControl.rejectList.isEmpty;
  if (accessUntouched) {
    final chinaPackages = (await loadChinaPackages()).toSet().toList()..sort();
    if (chinaPackages.isNotEmpty) {
      next = next.copyWith(
        accessControlProps: accessControl.copyWith(
          enable: true,
          mode: AccessControlMode.rejectSelected,
          rejectList: chinaPackages,
        ),
      );
    }
  }
  return next;
}

Tun? computeAndroidTunStackMigration({
  required bool alreadyApplied,
  required Tun current,
}) {
  if (alreadyApplied || current.stack != TunStack.mixed) {
    return null;
  }
  return current.copyWith(stack: TunStack.system);
}
