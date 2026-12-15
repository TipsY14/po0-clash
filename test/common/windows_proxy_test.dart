import 'package:fl_clash/common/windows_proxy.dart';
import 'package:test/test.dart';

void main() {
  final httpsUri = Uri.parse('https://sub.example.com/api/v1/client/subscribe');
  final httpUri = Uri.parse('http://sub.example.com/config.yaml');
  final localUri = Uri.parse('http://localhost:8080/sub.yaml');

  group('parseWindowsProxySetting', () {
    test('returns DIRECT when disabled or server empty', () {
      expect(
        parseWindowsProxySetting(
          proxyEnable: 0,
          proxyServer: '127.0.0.1:7890',
          uri: httpsUri,
        ),
        'DIRECT',
      );
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: '',
          uri: httpsUri,
        ),
        'DIRECT',
      );
    });

    test('parses shared host:port proxy setting', () {
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: '127.0.0.1:7897',
          uri: httpsUri,
        ),
        'PROXY 127.0.0.1:7897',
      );
    });

    test('selects matching scheme entry in multi-protocol ProxyServer', () {
      const server = 'http=127.0.0.1:8080;https=127.0.0.1:8443';
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: server,
          uri: httpsUri,
        ),
        'PROXY 127.0.0.1:8443',
      );
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: server,
          uri: httpUri,
        ),
        'PROXY 127.0.0.1:8080',
      );
    });

    test('respects ProxyOverride bypass patterns and local addresses', () {
      const bypass = '<local>;localhost;127.*;*.internal.org';
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: '127.0.0.1:7890',
          proxyOverride: bypass,
          uri: localUri,
        ),
        'DIRECT',
      );
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: '127.0.0.1:7890',
          proxyOverride: bypass,
          uri: Uri.parse('http://intranet/sub.yaml'),
        ),
        'DIRECT',
      );
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: '127.0.0.1:7890',
          proxyOverride: bypass,
          uri: Uri.parse('https://node.internal.org/sub.yaml'),
        ),
        'DIRECT',
      );
      expect(
        parseWindowsProxySetting(
          proxyEnable: 1,
          proxyServer: '127.0.0.1:7890',
          proxyOverride: bypass,
          uri: httpsUri,
        ),
        'PROXY 127.0.0.1:7890',
      );
    });
  });
}
