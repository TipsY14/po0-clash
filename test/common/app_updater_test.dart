import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:fl_clash/common/common.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('AppUpdateInfo.fromReleaseJson', () {
    test('extracts tag, abi-matched apk, sha256 asset, and fallback url', () {
      final info = AppUpdateInfo.fromReleaseJson(
        <String, dynamic>{
          'tag_name': 'v6.4.5',
          'body': 'notes',
          'assets': [
            {
              'name': 'po0-clash-6.4.5-android-armeabi-v7a.apk',
              'browser_download_url': 'https://example.com/v7a.apk',
              'size': 1024,
            },
            {
              'name': 'po0-clash-6.4.5-android-arm64-v8a.apk',
              'browser_download_url': 'https://example.com/arm64.apk',
              'size': 2048,
            },
            {
              'name': 'po0-clash-6.4.5-android-sha256.txt',
              'browser_download_url': 'https://example.com/sha256.txt',
              'size': 256,
            },
          ],
        },
        supportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
      );

      expect(info.version, '6.4.5');
      expect(info.tagName, 'v6.4.5');
      expect(info.body, 'notes');
      expect(
        info.htmlUrl,
        'https://github.com/$updateRepository/releases/latest',
      );
      expect(info.apkAsset?.name, 'po0-clash-6.4.5-android-arm64-v8a.apk');
      expect(info.sha256Asset?.name, 'po0-clash-6.4.5-android-sha256.txt');
    });
  });

  group('selectAndroidApkAsset', () {
    final assets = <ReleaseAsset>[
      const ReleaseAsset(
        name: 'po0-clash-6.4.5-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/arm64.apk',
        size: 100,
      ),
      const ReleaseAsset(
        name: 'po0-clash-6.4.5-android-armeabi-v7a.apk',
        downloadUrl: 'https://example.com/v7a.apk',
        size: 90,
      ),
      const ReleaseAsset(
        name: 'po0-clash-6.4.5-android-x86_64.apk',
        downloadUrl: 'https://example.com/x64.apk',
        size: 110,
      ),
      const ReleaseAsset(
        name: 'po0-clash-6.4.5-windows-amd64.zip',
        downloadUrl: 'https://example.com/win.zip',
        size: 200,
      ),
    ];

    test('matches preferred abi order', () {
      const preferred = ['armeabi-v7a', 'arm64-v8a'];
      expect(
        selectAndroidApkAsset(assets, preferred)?.name,
        'po0-clash-6.4.5-android-armeabi-v7a.apk',
      );
      expect(
        selectAndroidApkAsset(assets, const ['x86_64'])?.name,
        'po0-clash-6.4.5-android-x86_64.apk',
      );
    });

    test('falls back to universal apk when abi does not match', () {
      final withUniversal = [
        ...assets,
        const ReleaseAsset(
          name: 'po0-clash-6.4.5-android-universal.apk',
          downloadUrl: 'https://example.com/universal.apk',
          size: 300,
        ),
      ];
      expect(
        selectAndroidApkAsset(withUniversal, const ['mips64'])?.name,
        'po0-clash-6.4.5-android-universal.apk',
      );
    });

    test('returns null when no apk matches or asset list has no apk', () {
      expect(selectAndroidApkAsset(assets, const ['x86']), isNull);
      expect(selectAndroidApkAsset(const [], const ['arm64-v8a']), isNull);
    });
  });

  group('findSha256Asset & parseSha256ForFile', () {
    test('prefers exact match before generic sha256 txt', () {
      const assets = [
        ReleaseAsset(
          name: 'po0-clash-6.4.5-android-sha256.txt',
          downloadUrl: 'https://example.com/all.txt',
          size: 120,
        ),
        ReleaseAsset(
          name: 'po0-clash-6.4.5-android-arm64-v8a.apk.sha256',
          downloadUrl: 'https://example.com/exact.sha256',
          size: 80,
        ),
      ];
      const arm64Apk = 'po0-clash-6.4.5-android-arm64-v8a.apk';
      expect(
        findSha256Asset(assets, arm64Apk)?.name,
        'po0-clash-6.4.5-android-arm64-v8a.apk.sha256',
      );
      final genericMatch = findSha256Asset([assets.first], arm64Apk);
      expect(genericMatch?.name, 'po0-clash-6.4.5-android-sha256.txt');
      expect(findSha256Asset(const [], 'foo.apk'), isNull);
    });

    test('prefers android sha256 manifest over windows sha256 manifest', () {
      const assets = [
        ReleaseAsset(
          name: 'po0-clash-6.4.7-windows-amd64-sha256.txt',
          downloadUrl: 'https://example.com/windows-sha256.txt',
          size: 120,
        ),
        ReleaseAsset(
          name: 'po0-clash-6.4.7-android-sha256.txt',
          downloadUrl: 'https://example.com/android-sha256.txt',
          size: 120,
        ),
      ];

      expect(
        findSha256Asset(assets, 'po0-clash-6.4.7-android-arm64-v8a.apk')?.name,
        'po0-clash-6.4.7-android-sha256.txt',
      );
    });

    test('parses sha256sum and colon formats with paths', () {
      final hashA = 'a' * 64;
      final hashB = 'B' * 64;
      final text = [
        '$hashA  dist/po0-clash-6.4.5-android-arm64-v8a.apk',
        '$hashB *po0-clash-6.4.5-android-armeabi-v7a.apk',
        'po0-clash-6.4.5-android-x86_64.apk: ${'c' * 64}',
      ].join('\n');

      expect(
        parseSha256ForFile(text, 'po0-clash-6.4.5-android-arm64-v8a.apk'),
        hashA,
      );
      expect(
        parseSha256ForFile(text, 'po0-clash-6.4.5-android-armeabi-v7a.apk'),
        'b' * 64,
      );
      expect(
        parseSha256ForFile(text, 'po0-clash-6.4.5-android-x86_64.apk'),
        'c' * 64,
      );
      expect(parseSha256ForFile(text, 'missing.apk'), isNull);
    });
  });

  group('formatDownloadSize', () {
    test('formats units cleanly', () {
      expect(formatDownloadSize(0), '0 B');
      expect(formatDownloadSize(512), '512 B');
      expect(formatDownloadSize(1536), '1.5 KB');
      expect(formatDownloadSize(20 * 1024 * 1024), '20.0 MB');
      expect(formatDownloadSize(2 * 1024 * 1024 * 1024), '2.0 GB');
    });
  });

  group('segmented range helpers', () {
    test('parseContentRangeTotal parses total byte length cleanly', () {
      expect(parseContentRangeTotal('bytes 0-0/55844633'), 55844633);
      expect(parseContentRangeTotal('bytes 10-20/100'), 100);
      expect(parseContentRangeTotal('bytes */100'), isNull);
      expect(parseContentRangeTotal(null), isNull);
    });

    test('buildByteRanges partitions total bytes without gaps or overlap', () {
      final ranges = buildByteRanges(10, 4);
      expect(ranges, [
        (start: 0, end: 2),
        (start: 3, end: 5),
        (start: 6, end: 7),
        (start: 8, end: 9),
      ]);
      expect(buildByteRanges(0, 4), isEmpty);
      expect(buildByteRanges(3, 4), [
        (start: 0, end: 0),
        (start: 1, end: 1),
        (start: 2, end: 2),
      ]);
    });
  });

  group('downloadAndVerifyApk', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('app_updater_test_');
    });

    tearDown(() async {
      if (tempDir.existsSync()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('cleans stale files, verifies sha256, and renames', () async {
      final staleApk = File(p.join(tempDir.path, 'old.apk'));
      staleApk.writeAsStringSync('x');
      final stalePart = File(p.join(tempDir.path, 'stale.part'));
      stalePart.writeAsStringSync('y');
      final bytes = utf8.encode('fake-apk-binary-payload');
      final digest = sha256.convert(bytes).toString();
      const apk = ReleaseAsset(
        name: 'po0-clash-6.4.5-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/arm64.apk',
        size: 23,
      );
      const info = AppUpdateInfo(
        version: '6.4.5',
        tagName: 'v6.4.5',
        body: null,
        htmlUrl: 'https://example.com/release',
        apkAsset: apk,
        sha256Asset: ReleaseAsset(
          name: 'po0-clash-6.4.5-android-sha256.txt',
          downloadUrl: 'https://example.com/sha256.txt',
          size: 120,
        ),
      );

      Future<void> downloadMock(
        String url,
        String savePath, {
        ProgressCallback? onReceiveProgress,
        CancelToken? cancelToken,
      }) async {
        await File(savePath).writeAsBytes(bytes);
        onReceiveProgress?.call(bytes.length, bytes.length);
      }

      final path = await downloadAndVerifyApk(
        info: info,
        apkAsset: apk,
        saveDir: tempDir.path,
        onProgress: (_, _) {},
        downloadFile: downloadMock,
        fetchText: (url, {cancelToken}) async {
          return '$digest  ${apk.name}\n';
        },
      );

      expect(staleApk.existsSync(), isFalse);
      expect(stalePart.existsSync(), isFalse);
      expect(File(path).existsSync(), isTrue);
      expect(File('$path.part').existsSync(), isFalse);
    });

    test('rejects sha256 mismatch and deletes partial file', () async {
      final bytes = utf8.encode('corrupted-apk');
      const apk = ReleaseAsset(
        name: 'po0-clash-6.4.5-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/arm64.apk',
        size: 13,
      );
      const info = AppUpdateInfo(
        version: '6.4.5',
        tagName: 'v6.4.5',
        body: null,
        htmlUrl: 'https://example.com/release',
        apkAsset: apk,
        sha256Asset: ReleaseAsset(
          name: 'sha256.txt',
          downloadUrl: 'https://example.com/sha256.txt',
          size: 80,
        ),
      );

      Future<void> downloadMock(
        String url,
        String savePath, {
        ProgressCallback? onReceiveProgress,
        CancelToken? cancelToken,
      }) async {
        await File(savePath).writeAsBytes(bytes);
      }

      final wrongChecksum = '${'0' * 64}  ${apk.name}';
      await expectLater(
        () => downloadAndVerifyApk(
          info: info,
          apkAsset: apk,
          saveDir: tempDir.path,
          onProgress: (_, _) {},
          downloadFile: downloadMock,
          fetchText: (url, {cancelToken}) async => wrongChecksum,
        ),
        throwsStateError,
      );
      expect(
        File(p.join(tempDir.path, '${apk.name}.part')).existsSync(),
        isFalse,
      );
    });

    test('rejects size mismatch when sha256 is unavailable', () async {
      final bytes = utf8.encode('short');
      const apk = ReleaseAsset(
        name: 'po0-clash-6.4.5-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/arm64.apk',
        size: 1024,
      );
      const info = AppUpdateInfo(
        version: '6.4.5',
        tagName: 'v6.4.5',
        body: null,
        htmlUrl: 'https://example.com/release',
        apkAsset: apk,
        sha256Asset: null,
      );

      Future<void> downloadMock(
        String url,
        String savePath, {
        ProgressCallback? onReceiveProgress,
        CancelToken? cancelToken,
      }) async {
        await File(savePath).writeAsBytes(bytes);
      }

      await expectLater(
        () => downloadAndVerifyApk(
          info: info,
          apkAsset: apk,
          saveDir: tempDir.path,
          onProgress: (_, _) {},
          downloadFile: downloadMock,
        ),
        throwsStateError,
      );
      expect(
        File(p.join(tempDir.path, '${apk.name}.part')).existsSync(),
        isFalse,
      );
    });

    test('rethrows cancel error and deletes partial file', () async {
      const apk = ReleaseAsset(
        name: 'po0-clash-6.4.5-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/arm64.apk',
        size: 100,
      );
      const info = AppUpdateInfo(
        version: '6.4.5',
        tagName: 'v6.4.5',
        body: null,
        htmlUrl: 'https://example.com/release',
        apkAsset: apk,
        sha256Asset: null,
      );

      Future<void> downloadMock(
        String url,
        String savePath, {
        ProgressCallback? onReceiveProgress,
        CancelToken? cancelToken,
      }) async {
        await File(savePath).writeAsString('partial');
        throw DioException(
          requestOptions: RequestOptions(path: url),
          type: DioExceptionType.cancel,
        );
      }

      await expectLater(
        () => downloadAndVerifyApk(
          info: info,
          apkAsset: apk,
          saveDir: tempDir.path,
          onProgress: (_, _) {},
          downloadFile: downloadMock,
        ),
        throwsA(
          isA<DioException>().having(
            (e) => e.type,
            'type',
            DioExceptionType.cancel,
          ),
        ),
      );
      expect(
        File(p.join(tempDir.path, '${apk.name}.part')).existsSync(),
        isFalse,
      );
    });
  });

  group('desktop asset selection and cleanup', () {
    const multiPlatformAssets = [
      ReleaseAsset(
        name: 'po0-clash-6.4.8-android-arm64-v8a.apk',
        downloadUrl: 'https://example.com/android.apk',
        size: 100,
      ),
      ReleaseAsset(
        name: 'po0-clash-6.4.8-android-sha256.txt',
        downloadUrl: 'https://example.com/android-sha256.txt',
        size: 50,
      ),
      ReleaseAsset(
        name: 'po0-clash-6.4.8-windows-amd64.zip',
        downloadUrl: 'https://example.com/windows.zip',
        size: 120,
      ),
      ReleaseAsset(
        name: 'po0-clash-6.4.8-windows-amd64-setup.exe',
        downloadUrl: 'https://example.com/windows-setup.exe',
        size: 110,
      ),
      ReleaseAsset(
        name: 'po0-clash-6.4.8-windows-amd64-sha256.txt',
        downloadUrl: 'https://example.com/windows-sha256.txt',
        size: 50,
      ),
      ReleaseAsset(
        name: 'po0-clash-6.4.8-macos-arm64.dmg',
        downloadUrl: 'https://example.com/macos-arm64.dmg',
        size: 130,
      ),
      ReleaseAsset(
        name: 'po0-clash-6.4.8-macos-arm64-sha256.txt',
        downloadUrl: 'https://example.com/macos-arm64-sha256.txt',
        size: 50,
      ),
    ];

    test('selects windows setup exe and matching checksum manifest', () {
      final info = AppUpdateInfo.fromReleaseJson(
        const <String, dynamic>{
          'tag_name': 'v6.4.8',
          'assets': [
            {
              'name': 'po0-clash-6.4.8-android-sha256.txt',
              'browser_download_url': 'https://example.com/android-sha256.txt',
              'size': 50,
            },
            {
              'name': 'po0-clash-6.4.8-windows-amd64.zip',
              'browser_download_url': 'https://example.com/windows.zip',
              'size': 120,
            },
            {
              'name': 'po0-clash-6.4.8-windows-amd64-setup.exe',
              'browser_download_url': 'https://example.com/windows-setup.exe',
              'size': 110,
            },
            {
              'name': 'po0-clash-6.4.8-windows-amd64-sha256.txt',
              'browser_download_url': 'https://example.com/windows-sha256.txt',
              'size': 50,
            },
          ],
        },
        operatingSystem: 'windows',
        arch: 'amd64',
      );
      expect(info.apkAsset?.name, 'po0-clash-6.4.8-windows-amd64-setup.exe');
      expect(
        info.sha256Asset?.name,
        'po0-clash-6.4.8-windows-amd64-sha256.txt',
      );
    });

    test('selects macos arm64 dmg and matching checksum manifest', () {
      final dmg = selectUpdateAssetForPlatform(
        multiPlatformAssets,
        operatingSystem: 'macos',
        arch: 'arm64',
      );
      expect(dmg?.name, 'po0-clash-6.4.8-macos-arm64.dmg');
      expect(
        findSha256Asset(multiPlatformAssets, dmg!.name)?.name,
        'po0-clash-6.4.8-macos-arm64-sha256.txt',
      );
    });

    test(
      'clearUpdateCacheDir removes stale installer and part files',
      () async {
      final tempDir = await Directory.systemTemp.createTemp('upd_clean_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });
      final staleExe = File(p.join(tempDir.path, 'old-setup.exe'))
        ..writeAsStringSync('x');
      final staleDmg = File(p.join(tempDir.path, 'old.dmg'))
        ..writeAsStringSync('y');
      final stalePart = File(p.join(tempDir.path, 'file.part.0'))
        ..writeAsStringSync('z');
      final keepFile = File(p.join(tempDir.path, 'notes.txt'))
        ..writeAsStringSync('keep');

      await clearUpdateCacheDir(tempDir.path);

      expect(staleExe.existsSync(), isFalse);
      expect(staleDmg.existsSync(), isFalse);
      expect(stalePart.existsSync(), isFalse);
      expect(keepFile.existsSync(), isTrue);
    });
  });
}
