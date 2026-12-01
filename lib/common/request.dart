import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/state.dart';

typedef RangeProbeResult = ({Uri finalUri, int totalSize, bool supportsRange});

class Request {
  late final Dio dio;
  late final Dio _clashDio;
  String? userAgent;

  ProviderReader? _read;

  void attach(ProviderReader read) {
    _read = read;
  }

  Request() {
    dio = Dio(BaseOptions(headers: {'User-Agent': browserUa}));
    _clashDio = Dio();
    _clashDio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.findProxy = (Uri uri) {
          client.userAgent = globalState.ua;
          final read = _read;
          if (read == null) {
            return 'DIRECT';
          }
          return FlClashHttpOverrides.findProxyForReader(read, uri);
        };
        return client;
      },
    );
  }

  Future<Response<Uint8List>> getFileResponseForUrl(String url) async {
    try {
      return await _clashDio.get<Uint8List>(
        url,
        options: Options(responseType: ResponseType.bytes),
      );
    } catch (e) {
      commonPrint.log(
        'getFileResponseForUrl error ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
      rethrow;
    }
  }

  Future<Response<String>> getTextResponseForUrl(String url) async {
    try {
      return await _clashDio.get<String>(
        url,
        options: Options(responseType: ResponseType.plain),
      );
    } catch (e) {
      commonPrint.log(
        'getTextResponseForUrl error ${compactError(e)}',
        logLevel: LogLevel.warning,
      );
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> checkForUpdate() async {
    const url =
        'https://api.github.com/repos/$updateRepository/releases/latest';
    final clients = _read != null ? [_clashDio, dio] : [dio];
    for (final client in clients) {
      try {
        final response = await client
            .get(
              url,
              options: Options(
                responseType: ResponseType.json,
                headers: const {
                  'Accept': 'application/vnd.github+json',
                  'User-Agent': browserUa,
                },
              ),
            )
            .timeout(const Duration(seconds: 12));
        if (response.statusCode != 200 || response.data is! Map) {
          continue;
        }
        final data = Map<String, dynamic>.from(response.data as Map);
        final remoteVersion = data['tag_name'] as String?;
        if (remoteVersion == null || remoteVersion.isEmpty) {
          continue;
        }
        final hasUpdate =
            compareVersions(remoteVersion, globalState.packageInfo.version) > 0;
        if (!hasUpdate) return null;
        return data;
      } catch (e) {
        commonPrint.log('checkForUpdate failed', logLevel: LogLevel.warning);
      }
    }
    return null;
  }

  Future<Response<String>> getTextWithFallback(
    String url, {
    CancelToken? cancelToken,
  }) async {
    final clients = _read != null ? [_clashDio, dio] : [dio];
    Object? lastError;
    for (final client in clients) {
      try {
        return await client
            .get<String>(
              url,
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.plain,
                sendTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 15),
              ),
            )
            .timeout(const Duration(seconds: 20));
      } catch (e) {
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
        lastError = e;
      }
    }
    if (lastError is Exception) throw lastError;
    if (lastError is Error) throw lastError;
    throw StateError(lastError?.toString() ?? 'Text request failed');
  }

  Future<Response<dynamic>> downloadFileWithFallback(
    String url,
    String savePath, {
    ProgressCallback? onReceiveProgress,
    CancelToken? cancelToken,
  }) async {
    final clients = _read != null ? [_clashDio, dio] : [dio];
    Object? lastError;
    for (final client in clients) {
      try {
        return await client.download(
          url,
          savePath,
          onReceiveProgress: onReceiveProgress,
          cancelToken: cancelToken,
          options: Options(
            sendTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(seconds: 30),
          ),
        );
      } catch (e) {
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
        try {
          final partial = File(savePath);
          if (partial.existsSync()) {
            await partial.delete();
          }
        } catch (_) {}
        lastError = e;
      }
    }
    if (lastError is Exception) throw lastError;
    if (lastError is Error) throw lastError;
    throw StateError(lastError?.toString() ?? 'Download failed');
  }

  Future<RangeProbeResult?> probeRangeSupport(
    String url, {
    CancelToken? cancelToken,
  }) async {
    final clients = _read != null ? [_clashDio, dio] : [dio];
    for (final client in clients) {
      try {
        final response = await client
            .get<List<int>>(
              url,
              cancelToken: cancelToken,
              options: Options(
                responseType: ResponseType.bytes,
                headers: const {'Range': 'bytes=0-0', 'User-Agent': browserUa},
                sendTimeout: const Duration(seconds: 15),
                receiveTimeout: const Duration(seconds: 15),
                validateStatus: (code) => code != null && code < 400,
              ),
            )
            .timeout(const Duration(seconds: 20));
        if (response.statusCode == HttpStatus.partialContent) {
          final total = parseContentRangeTotal(
            response.headers.value('content-range'),
          );
          if (total != null && total > 0) {
            return (
              finalUri: response.realUri,
              totalSize: total,
              supportsRange: true,
            );
          }
        }
        final contentLength = int.tryParse(
          response.headers.value(HttpHeaders.contentLengthHeader) ?? '',
        );
        return (
          finalUri: response.realUri,
          totalSize: contentLength ?? 0,
          supportsRange: false,
        );
      } catch (e) {
        if (e is DioException && e.type == DioExceptionType.cancel) {
          rethrow;
        }
      }
    }
    return null;
  }

  Future<void> downloadRangeSegment(
    String url,
    String chunkPath, {
    required int start,
    required int end,
    void Function(int segmentBytes)? onSegmentProgress,
    CancelToken? cancelToken,
  }) async {
    final clients = _read != null ? [_clashDio, dio] : [dio];
    final expectedBytes = end - start + 1;
    Object? lastError;
    for (final client in clients) {
      var written = 0;
      onSegmentProgress?.call(0);
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          final rangeStart = start + written;
          final response = await client.get<ResponseBody>(
            url,
            cancelToken: cancelToken,
            options: Options(
              responseType: ResponseType.stream,
              headers: {
                'Range': 'bytes=$rangeStart-$end',
                'User-Agent': browserUa,
              },
              sendTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );
          if (response.statusCode != HttpStatus.partialContent &&
              !(rangeStart == 0 && response.statusCode == HttpStatus.ok)) {
            throw StateError('Unexpected HTTP status ${response.statusCode}');
          }
          final body = response.data;
          if (body == null) {
            throw StateError('Empty response stream');
          }
          final mode = written == 0 ? FileMode.write : FileMode.writeOnlyAppend;
          final sink = File(chunkPath).openWrite(mode: mode);
          try {
            await for (final chunk in body.stream) {
              if (cancelToken?.isCancelled ?? false) {
                throw DioException(
                  requestOptions: response.requestOptions,
                  type: DioExceptionType.cancel,
                );
              }
              sink.add(chunk);
              written += chunk.length;
              onSegmentProgress?.call(written);
            }
            await sink.flush();
          } finally {
            await sink.close();
          }
          if (written >= expectedBytes) {
            return;
          }
          lastError = StateError('Short segment ($written/$expectedBytes)');
        } catch (e) {
          if (e is DioException && e.type == DioExceptionType.cancel) {
            rethrow;
          }
          lastError = e;
        }
      }
      try {
        final partial = File(chunkPath);
        if (partial.existsSync()) {
          await partial.delete();
        }
      } catch (_) {}
    }
    if (lastError is Exception) throw lastError;
    if (lastError is Error) throw lastError;
    throw StateError(lastError?.toString() ?? 'Segment download failed');
  }

  final Map<String, IpInfo Function(Map<String, dynamic>)> _primaryIpSources = {
    'https://api.ip.sb/geoip': IpInfo.fromIpSbJson,
    'https://ipwho.is': IpInfo.fromIpWhoIsJson,
  };

  final Map<String, IpInfo Function(Map<String, dynamic>)> _fallbackIpSources =
      {
        'https://api.myip.com': IpInfo.fromMyIpJson,
        'https://ipapi.co/json': IpInfo.fromIpApiCoJson,
        'https://ident.me/json': IpInfo.fromIdentMeJson,
        'http://ip-api.com/json': IpInfo.fromIpAPIJson,
        'https://ipinfo.io/json': IpInfo.fromIpInfoIoJson,
      };

  Future<Result<IpInfo?>> checkIp({CancelToken? cancelToken}) async {
    final token = cancelToken ?? CancelToken();
    final primary = await _raceIpSources(
      _primaryIpSources,
      token,
      const Duration(seconds: 5),
    );
    if (token.isCancelled || primary.data != null || primary.isError) {
      return primary;
    }
    return _raceIpSources(
      _fallbackIpSources,
      token,
      const Duration(seconds: 10),
    );
  }

  Future<Result<IpInfo?>> _raceIpSources(
    Map<String, IpInfo Function(Map<String, dynamic>)> sources,
    CancelToken parentToken,
    Duration timeout,
  ) async {
    var failureCount = 0;
    final stageToken = CancelToken();
    unawaited(
      parentToken.whenCancel.then((_) {
        if (!stageToken.isCancelled) {
          stageToken.cancel();
        }
      }),
    );
    final futures = sources.entries.map((source) async {
      final Completer<Result<IpInfo?>> completer = Completer();
      void handleFailRes() {
        if (!completer.isCompleted && failureCount == sources.length) {
          completer.complete(Result.success(null));
        }
      }

      final future = dio
          .get<Map<String, dynamic>>(
            source.key,
            cancelToken: stageToken,
            options: Options(responseType: ResponseType.json),
          )
          .timeout(timeout);
      unawaited(
        future
            .then((res) {
              if (res.statusCode == HttpStatus.ok && res.data != null) {
                completer.complete(Result.success(source.value(res.data!)));
                return;
              }
              commonPrint.log('checkIp data empty', logLevel: LogLevel.info);
              failureCount++;
              handleFailRes();
            })
            .catchError((e) {
              failureCount++;
              if (e is DioException && e.type == DioExceptionType.cancel) {
                completer.complete(Result.error('cancelled'));
                return;
              }
              commonPrint.log('checkIp error $e', logLevel: LogLevel.warning);
              handleFailRes();
            }),
      );
      return completer.future;
    });
    final res = await Future.any(futures);
    if (!stageToken.isCancelled) {
      stageToken.cancel();
    }
    return res;
  }
}

final request = Request();

String? getFileNameForDisposition(String? disposition) {
  if (disposition == null) return null;
  final parseValue = HeaderValue.parse(disposition);
  final parameters = parseValue.parameters;
  final fileNamePointKey = parameters.keys.firstWhere(
    (key) => key == 'filename*',
    orElse: () => '',
  );
  if (fileNamePointKey.isNotEmpty) {
    final res = parameters[fileNamePointKey]?.split("''") ?? [];
    if (res.length >= 2) {
      return Uri.decodeComponent(res[1]);
    }
  }
  final fileNameKey = parameters.keys.firstWhere(
    (key) => key == 'filename',
    orElse: () => '',
  );
  if (fileNameKey.isEmpty) return null;
  return parameters[fileNameKey];
}
