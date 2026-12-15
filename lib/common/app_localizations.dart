import 'package:dio/dio.dart';
import 'package:fl_clash/core/desktop/launch_policy.dart';
import 'package:fl_clash/core/method.dart';
import 'package:fl_clash/l10n/l10n.dart';

import 'dart:ui';

final currentAppLocalizations = AppLocalizations.current;

String? networkErrorMessage(Object error, AppLocalizations appLocalizations) {
  if (error case CoreMethodException(:final code)) {
    return switch (code) {
      'request_bad_response' => appLocalizations.networkException,
      'request_error' => appLocalizations.unknownNetworkError,
      _ => null,
    };
  }
  if (error is DioException) {
    if (error.type == DioExceptionType.badResponse) {
      return appLocalizations.networkException;
    }
    if (error.type == DioExceptionType.badCertificate) {
      return '${appLocalizations.unknownNetworkError} '
          '(${appLocalizations.checkCertificate})';
    }
    return appLocalizations.unknownNetworkError;
  }
  return null;
}

String? coreLaunchBlockedMessage(
  Object error,
  AppLocalizations appLocalizations,
) {
  final code = launchOsError(error);
  return switch (coreLaunchBlockReason(error)) {
    CoreLaunchBlockReason.antivirus =>
      appLocalizations.coreBlockedByAntivirusTip(code!),
    CoreLaunchBlockReason.signature
        when smartAppControlStateReader() == SmartAppControlState.on =>
      appLocalizations.coreBlockedBySmartAppControlTip(code!),
    CoreLaunchBlockReason.signature => appLocalizations.coreSignatureInvalidTip(
      code!,
    ),
    CoreLaunchBlockReason.policy => appLocalizations.coreBlockedByPolicyTip(
      code!,
    ),
    null => null,
  };
}

String userFacingErrorMessage(Object error, AppLocalizations appLocalizations) {
  return networkErrorMessage(error, appLocalizations) ??
      coreLaunchBlockedMessage(error, appLocalizations) ??
      switch (error) {
        CoreMethodException(:final message) => message,
        _ => error.toString(),
      };
}

Locale? getLocaleForString(String? localString) {
  if (localString == null) return null;
  final localSplit = localString.split('_');
  if (localSplit.length == 1) {
    return Locale(localSplit[0]);
  }
  if (localSplit.length == 2) {
    return Locale(localSplit[0], localSplit[1]);
  }
  if (localSplit.length == 3) {
    return Locale.fromSubtags(
      languageCode: localSplit[0],
      scriptCode: localSplit[1],
      countryCode: localSplit[2],
    );
  }
  return null;
}
