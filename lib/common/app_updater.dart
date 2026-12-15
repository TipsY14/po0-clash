import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:path/path.dart' as p;

class ReleaseAsset {
  final String name;
  final String downloadUrl;
  final int size;

  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    required this.size,
  });

  factory ReleaseAsset.fromJson(Map<String, dynamic> json) {
    return ReleaseAsset(
      name: json['name'] as String? ?? '',
      downloadUrl: json['browser_download_url'] as String? ?? '',
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}

class AppUpdateInfo {
  final String version;
  final String tagName;
  final String? body;
  final String htmlUrl;
  final ReleaseAsset? apkAsset;
  final ReleaseAsset? sha256Asset;

  const AppUpdateInfo({
    required this.version,
    required this.tagName,
    required this.body,
    required this.htmlUrl,
    required this.apkAsset,
    required this.sha256Asset,
  });

  factory AppUpdateInfo.fromReleaseJson(
    Map<String, dynamic> json, {
    List<String> supportedAbis = const [],
    String? operatingSystem,
    String? arch,
  }) {
    final tagName = json['tag_name'] as String? ?? '';
    final rawAssets = json['assets'];
    final assets = <ReleaseAsset>[
      if (rawAssets is List)
        for (final item in rawAssets)
          if (item is Map)
            ReleaseAsset.fromJson(Map<String, dynamic>.from(item)),
    ];
    final apkAsset = selectUpdateAssetForPlatform(
      assets,
      operatingSystem: operatingSystem ?? 'android',
      supportedAbis: supportedAbis,
      arch: arch,
    );
    final sha256Asset = apkAsset != null
        ? findSha256Asset(assets, apkAsset.name)
        : null;
    final version = tagName.startsWith('v') ? tagName.substring(1) : tagName;
    final htmlUrl =
        json['html_url'] as String? ??
        'https://github.com/$updateRepository/releases/latest';
    return AppUpdateInfo(
      version: version,
      tagName: tagName,
      body: json['body'] as String?,
      htmlUrl: htmlUrl,
      apkAsset: apkAsset,
      sha256Asset: sha256Asset,
    );
  }
}

const _abiTokens = <String, List<String>>{
  'arm64-v8a': ['arm64-v8a', 'arm64'],
  'armeabi-v7a': ['armeabi-v7a', 'armeabi', 'arm-v7a', 'v7a'],
  'x86_64': ['x86_64', 'x64', 'amd64'],
  'x86': ['x86'],
};

const _allArchTokens = [
  'arm64-v8a',
  'arm64',
  'armeabi-v7a',
  'armeabi',
  'arm-v7a',
  'x86_64',
  'x64',
  'amd64',
  'x86',
];

bool _matchesAbiToken(String lowerName, String token) {
  final pattern = RegExp(
    '(?:^|[^a-z0-9_])${RegExp.escape(token)}(?![a-z0-9_]|-64)',
  );
  return pattern.hasMatch(lowerName);
}

ReleaseAsset? selectAndroidApkAsset(
  List<ReleaseAsset> assets,
  List<String> supportedAbis,
) {
  final apks = assets
      .where(
        (asset) =>
            asset.name.toLowerCase().endsWith('.apk') &&
            asset.downloadUrl.isNotEmpty,
      )
      .toList();
  if (apks.isEmpty) return null;

  for (final abi in supportedAbis) {
    final tokens = _abiTokens[abi.toLowerCase()] ?? [abi.toLowerCase()];
    for (final apk in apks) {
      final lower = apk.name.toLowerCase();
      if (tokens.any((token) => _matchesAbiToken(lower, token))) {
        return apk;
      }
    }
  }

  for (final apk in apks) {
    final lower = apk.name.toLowerCase();
    final hasKnownArch = _allArchTokens.any(
      (token) => _matchesAbiToken(lower, token),
    );
    if (lower.contains('universal') || !hasKnownArch) {
      return apk;
    }
  }
  return null;
}

ReleaseAsset? selectWindowsInstallerAsset(
  List<ReleaseAsset> assets, {
  String arch = 'amd64',
}) {
  final exes = assets
      .where(
        (asset) =>
            asset.name.toLowerCase().endsWith('.exe') &&
            asset.downloadUrl.isNotEmpty,
      )
      .toList();
  if (exes.isEmpty) return null;
  final targetArch = arch.toLowerCase();
  for (final exe in exes) {
    final lower = exe.name.toLowerCase();
    if (_matchesAbiToken(lower, targetArch) && lower.contains('setup')) {
      return exe;
    }
  }
  for (final exe in exes) {
    if (_matchesAbiToken(exe.name.toLowerCase(), targetArch)) {
      return exe;
    }
  }
  for (final exe in exes) {
    if (exe.name.toLowerCase().contains('setup')) {
      return exe;
    }
  }
  return exes.first;
}

ReleaseAsset? selectMacosDmgAsset(
  List<ReleaseAsset> assets, {
  String arch = 'arm64',
}) {
  final dmgs = assets
      .where(
        (asset) =>
            asset.name.toLowerCase().endsWith('.dmg') &&
            asset.downloadUrl.isNotEmpty,
      )
      .toList();
  if (dmgs.isEmpty) return null;
  final targetArch = arch.toLowerCase();
  for (final dmg in dmgs) {
    if (_matchesAbiToken(dmg.name.toLowerCase(), targetArch)) {
      return dmg;
    }
  }
  for (final dmg in dmgs) {
    if (dmg.name.toLowerCase().contains('universal')) {
      return dmg;
    }
  }
  return dmgs.first;
}

ReleaseAsset? selectUpdateAssetForPlatform(
  List<ReleaseAsset> assets, {
  required String operatingSystem,
  List<String> supportedAbis = const [],
  String? arch,
}) {
  return switch (operatingSystem.toLowerCase()) {
    'android' => selectAndroidApkAsset(assets, supportedAbis),
    'windows' => selectWindowsInstallerAsset(assets, arch: arch ?? 'amd64'),
    'macos' => selectMacosDmgAsset(assets, arch: arch ?? 'arm64'),
    _ => null,
  };
}

String detectDesktopArch() {
  if (Platform.isWindows) {
    final pa = Platform.environment['PROCESSOR_ARCHITECTURE'] ?? '';
    return pa.toUpperCase() == 'ARM64' ? 'arm64' : 'amd64';
  }
  final version = Platform.version.toLowerCase();
  if (version.contains('arm64') || version.contains('aarch64')) {
    return 'arm64';
  }
  try {
    final machine = Process.runSync('uname', ['-m']).stdout.toString().trim();
    if (machine == 'arm64' || machine == 'aarch64') {
      return 'arm64';
    }
  } catch (_) {}
  return 'amd64';
}

ReleaseAsset? findSha256Asset(List<ReleaseAsset> assets, String assetName) {
  final lowerAsset = assetName.toLowerCase();
  for (final asset in assets) {
    final lower = asset.name.toLowerCase();
    if (lower == '$lowerAsset.sha256' || lower == '$lowerAsset-sha256.txt') {
      return asset;
    }
  }
  final platformTokens = _checksumTokensForAsset(lowerAsset);
  if (platformTokens.isNotEmpty) {
    for (final asset in assets) {
      final lower = asset.name.toLowerCase();
      if (lower.contains('sha256') &&
          lower.endsWith('.txt') &&
          platformTokens.every(lower.contains)) {
        return asset;
      }
    }
  }
  for (final asset in assets) {
    final lower = asset.name.toLowerCase();
    if (lower.contains('sha256') && lower.endsWith('.txt')) {
      return asset;
    }
  }
  return null;
}

List<String> _checksumTokensForAsset(String lowerAsset) {
  if (lowerAsset.endsWith('.apk')) {
    return const ['android'];
  }
  if (lowerAsset.endsWith('.exe') || lowerAsset.endsWith('.zip')) {
    return const ['windows'];
  }
  if (lowerAsset.endsWith('.dmg')) {
    if (lowerAsset.contains('arm64')) {
      return const ['macos', 'arm64'];
    }
    if (lowerAsset.contains('amd64')) {
      return const ['macos', 'amd64'];
    }
    return const ['macos'];
  }
  return const [];
}

final _sha256LinePattern = RegExp(
  r'([0-9a-fA-F]{64})\s+\*?([^\s]+)|([^\s:]+)\s*:\s*([0-9a-fA-F]{64})',
);

String? parseSha256ForFile(String checksumText, String fileName) {
  final targetBase = p.basename(fileName).toLowerCase();
  for (final rawLine in LineSplitter.split(checksumText)) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = _sha256LinePattern.firstMatch(line);
    if (match == null) continue;
    final hash = (match.group(1) ?? match.group(4))?.toLowerCase();
    final candidate = p.basename(match.group(2) ?? match.group(3) ?? '');
    if (hash != null && candidate.toLowerCase() == targetBase) {
      return hash;
    }
  }
  return null;
}

String formatDownloadSize(int bytes) {
  if (bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB'];
  var value = bytes.toDouble();
  var unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  if (unitIndex == 0) {
    return '${value.toInt()} ${units[unitIndex]}';
  }
  return '${value.toStringAsFixed(1)} ${units[unitIndex]}';
}

final _contentRangeTotalPattern = RegExp(r'bytes\s+\d+-\d+/(\d+)');

int? parseContentRangeTotal(String? header) {
  if (header == null || header.isEmpty) return null;
  final match = _contentRangeTotalPattern.firstMatch(header.trim());
  if (match == null) return null;
  return int.tryParse(match.group(1)!);
}

List<({int start, int end})> buildByteRanges(int totalSize, int concurrency) {
  if (totalSize <= 0 || concurrency <= 0) return const [];
  final chunks = totalSize < concurrency ? totalSize : concurrency;
  final baseSize = totalSize ~/ chunks;
  final remainder = totalSize % chunks;
  final ranges = <({int start, int end})>[];
  var offset = 0;
  for (var i = 0; i < chunks; i++) {
    final size = baseSize + (i < remainder ? 1 : 0);
    final start = offset;
    final end = offset + size - 1;
    ranges.add((start: start, end: end));
    offset = end + 1;
  }
  return ranges;
}

const _minSegmentedBytes = 2 * 1024 * 1024;
const _segmentConcurrency = 4;
const _progressThrottleMs = 150;

Future<void> downloadSegmentedFile(
  String url,
  String partPath, {
  required void Function(int received, int total) onReceiveProgress,
  CancelToken? cancelToken,
}) async {
  final probe = await request.probeRangeSupport(url, cancelToken: cancelToken);
  if (probe == null ||
      !probe.supportsRange ||
      probe.totalSize < _minSegmentedBytes) {
    await request.downloadFileWithFallback(
      url,
      partPath,
      onReceiveProgress: onReceiveProgress,
      cancelToken: cancelToken,
    );
    return;
  }

  final totalSize = probe.totalSize;
  final ranges = buildByteRanges(totalSize, _segmentConcurrency);
  final chunkPaths = [for (var i = 0; i < ranges.length; i++) '$partPath.$i'];
  final segmentBytes = List<int>.filled(ranges.length, 0);
  final resolvedUrl = probe.finalUri.toString();
  var lastEmitMs = 0;

  int sumReceived() {
    var total = 0;
    for (final count in segmentBytes) {
      total += count;
    }
    return total > totalSize ? totalSize : total;
  }

  void emitProgress({bool force = false}) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (force || nowMs - lastEmitMs >= _progressThrottleMs) {
      lastEmitMs = nowMs;
      onReceiveProgress(sumReceived(), totalSize);
    }
  }

  try {
    await Future.wait([
      for (var i = 0; i < ranges.length; i++)
        request.downloadRangeSegment(
          resolvedUrl,
          chunkPaths[i],
          start: ranges[i].start,
          end: ranges[i].end,
          cancelToken: cancelToken,
          onSegmentProgress: (bytes) {
            segmentBytes[i] = bytes;
            emitProgress();
          },
        ),
    ]);

    final sink = File(partPath).openWrite();
    try {
      for (final chunkPath in chunkPaths) {
        await sink.addStream(File(chunkPath).openRead());
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    emitProgress(force: true);
  } finally {
    for (final chunkPath in chunkPaths) {
      await _deleteQuietly(chunkPath);
    }
  }
}

typedef ApkDownloadFn =
    Future<void> Function(
      String url,
      String savePath, {
      ProgressCallback? onReceiveProgress,
      CancelToken? cancelToken,
    });

typedef UpdateTextFetchFn =
    Future<String?> Function(String url, {CancelToken? cancelToken});

bool _isUpdateCacheFile(String lowerName) =>
    lowerName.endsWith('.apk') ||
    lowerName.endsWith('.exe') ||
    lowerName.endsWith('.dmg') ||
    lowerName.contains('.part');

Future<void> clearUpdateCacheDir(String saveDir) async {
  final dir = Directory(saveDir);
  if (!dir.existsSync()) return;
  await for (final entity in dir.list(followLinks: false)) {
    if (entity is File &&
        _isUpdateCacheFile(p.basename(entity.path).toLowerCase())) {
      try {
        await entity.delete();
      } catch (_) {}
    }
  }
}

Future<String> downloadAndVerifyApk({
  required AppUpdateInfo info,
  required ReleaseAsset apkAsset,
  required String saveDir,
  required void Function(int received, int total) onProgress,
  CancelToken? cancelToken,
  ApkDownloadFn? downloadFile,
  UpdateTextFetchFn? fetchText,
}) async {
  final dir = Directory(saveDir);
  if (!dir.existsSync()) {
    await dir.create(recursive: true);
  }
  final targetPath = p.join(dir.path, p.basename(apkAsset.name));
  final partPath = '$targetPath.part';

  await for (final entity in dir.list(followLinks: false)) {
    if (entity is File && entity.path != targetPath) {
      final lower = p.basename(entity.path).toLowerCase();
      if (_isUpdateCacheFile(lower)) {
        try {
          await entity.delete();
        } catch (_) {}
      }
    }
  }

  var lastProgressMs = 0;
  void throttledProgress(int received, int total) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isComplete = total > 0 && received >= total;
    if (isComplete || nowMs - lastProgressMs >= _progressThrottleMs) {
      lastProgressMs = nowMs;
      onProgress(received, total);
    }
  }

  final downloader = downloadFile ?? downloadSegmentedFile;
  final candidateUrls = <String>[
    apkAsset.downloadUrl,
    if (updateMirrorPrefix.isNotEmpty)
      '$updateMirrorPrefix${apkAsset.downloadUrl}',
  ];

  Object? downloadError;
  var downloaded = false;
  for (final url in candidateUrls) {
    try {
      await downloader(
        url,
        partPath,
        onReceiveProgress: throttledProgress,
        cancelToken: cancelToken,
      );
      downloaded = true;
      break;
    } catch (error) {
      if (error is DioException && error.type == DioExceptionType.cancel) {
        await _deleteQuietly(partPath);
        rethrow;
      }
      downloadError = error;
      await _deleteQuietly(partPath);
    }
  }
  if (!downloaded) {
    if (downloadError is Exception) throw downloadError;
    if (downloadError is Error) throw downloadError;
    throw StateError(downloadError?.toString() ?? 'APK download failed');
  }

  final partFile = File(partPath);
  final actualSize = partFile.existsSync() ? partFile.lengthSync() : 0;
  if (actualSize <= 0) {
    await _deleteQuietly(partPath);
    throw StateError('Downloaded APK file is empty');
  }

  final textFetcher =
      fetchText ??
      (String url, {CancelToken? cancelToken}) async {
        final response = await request.getTextWithFallback(
          url,
          cancelToken: cancelToken,
        );
        return response.data;
      };
  String? expectedHash;
  final shaAsset = info.sha256Asset;
  if (shaAsset != null && shaAsset.downloadUrl.isNotEmpty) {
    expectedHash = await _fetchExpectedSha256(
      shaAsset.downloadUrl,
      apkAsset.name,
      textFetcher,
      cancelToken: cancelToken,
    );
    if (expectedHash != null) {
      final actualHash = await _computeFileSha256(partPath);
      if (actualHash != expectedHash) {
        await _deleteQuietly(partPath);
        throw StateError('SHA-256 verification failed');
      }
    }
  }
  if (expectedHash == null &&
      apkAsset.size > 0 &&
      actualSize != apkAsset.size) {
    await _deleteQuietly(partPath);
    throw StateError('Downloaded APK size mismatch');
  }

  final targetFile = File(targetPath);
  if (targetFile.existsSync()) {
    await targetFile.delete();
  }
  await partFile.rename(targetPath);
  return targetPath;
}

Future<String?> _fetchExpectedSha256(
  String url,
  String fileName,
  UpdateTextFetchFn fetchText, {
  CancelToken? cancelToken,
}) async {
  final urls = <String>[
    url,
    if (updateMirrorPrefix.isNotEmpty) '$updateMirrorPrefix$url',
  ];
  for (final candidate in urls) {
    try {
      final body = await fetchText(candidate, cancelToken: cancelToken);
      if (body != null && body.isNotEmpty) {
        final hash = parseSha256ForFile(body, fileName);
        if (hash != null) return hash;
      }
    } catch (error) {
      if (error is DioException && error.type == DioExceptionType.cancel) {
        rethrow;
      }
    }
  }
  return null;
}

Future<String> _computeFileSha256(String filePath) async {
  final digest = await sha256.bind(File(filePath).openRead()).first;
  return digest.toString().toLowerCase();
}

Future<void> _deleteQuietly(String path) async {
  try {
    final file = File(path);
    if (file.existsSync()) {
      await file.delete();
    }
  } catch (_) {}
}
