import 'dart:io';

import 'package:win32_registry/win32_registry.dart';

String parseWindowsProxySetting({
  required int proxyEnable,
  required String? proxyServer,
  String? proxyOverride,
  required Uri uri,
}) {
  if (proxyEnable != 1) {
    return 'DIRECT';
  }
  final rawServer = proxyServer?.trim() ?? '';
  if (rawServer.isEmpty) {
    return 'DIRECT';
  }
  if (_shouldBypassProxy(uri.host, proxyOverride)) {
    return 'DIRECT';
  }
  final target = _selectWindowsProxyHost(rawServer, uri.scheme.toLowerCase());
  if (target == null || target.isEmpty) {
    return 'DIRECT';
  }
  if (target.toUpperCase().startsWith('PROXY ') ||
      target.toUpperCase().startsWith('SOCKS')) {
    return target;
  }
  return 'PROXY $target';
}

bool _shouldBypassProxy(String host, String? rawOverride) {
  if (rawOverride == null || rawOverride.trim().isEmpty) {
    return false;
  }
  final normalizedHost = host.trim().toLowerCase();
  if (normalizedHost.isEmpty) {
    return false;
  }
  final tokens = rawOverride.split(';');
  for (final token in tokens) {
    final pattern = token.trim().toLowerCase();
    if (pattern.isEmpty) continue;
    if (pattern == '<local>' && !normalizedHost.contains('.')) {
      return true;
    }
    if (pattern == normalizedHost) {
      return true;
    }
    if (pattern.contains('*')) {
      final regex = RegExp(
        '^${RegExp.escape(pattern).replaceAll(r'\*', '.*')}\$',
      );
      if (regex.hasMatch(normalizedHost)) {
        return true;
      }
    }
  }
  return false;
}

String? _selectWindowsProxyHost(String rawServer, String scheme) {
  if (!rawServer.contains('=')) {
    return rawServer;
  }
  final entries = <String, String>{};
  for (final part in rawServer.split(';')) {
    final eq = part.indexOf('=');
    if (eq <= 0) continue;
    final key = part.substring(0, eq).trim().toLowerCase();
    final value = part.substring(eq + 1).trim();
    if (value.isNotEmpty) {
      entries[key] = value;
    }
  }
  return entries[scheme] ??
      entries['https'] ??
      entries['http'] ??
      entries['socks'];
}

String readWindowsSystemProxy(Uri uri) {
  if (!Platform.isWindows) {
    return 'DIRECT';
  }
  try {
    final key = CURRENT_USER.open(
      r'Software\Microsoft\Windows\CurrentVersion\Internet Settings',
    );
    try {
      final enabled = key.getInt('ProxyEnable') ?? 0;
      final server = key.getString('ProxyServer');
      final bypass = key.getString('ProxyOverride');
      return parseWindowsProxySetting(
        proxyEnable: enabled,
        proxyServer: server,
        proxyOverride: bypass,
        uri: uri,
      );
    } finally {
      key.close();
    }
  } catch (_) {
    return 'DIRECT';
  }
}

String resolveExternalSystemProxy(Uri uri) {
  if (Platform.isWindows) {
    final winProxy = readWindowsSystemProxy(uri);
    if (winProxy != 'DIRECT') {
      return winProxy;
    }
  }
  return HttpClient.findProxyFromEnvironment(uri);
}
