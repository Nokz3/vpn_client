import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vpn_client/services/wg_share.dart';

/// Real shape returned by POST /v1/user/provision.
const _liveUsConfig = '''
[Interface]
PrivateKey = GJ/IXYSZL0zljp5rqWyaIthhWpI0G48T7xr5n0GTAW4=
Address = 10.0.0.57/32
DNS = 1.1.1.1, 1.0.0.1
MTU = 1280

[Peer]
PublicKey = ld3GUA74RcEj8GRwZyVQSK0Xv0dH7y5e8O0D4G8wqUQ=
Endpoint = 143.198.165.64:51820
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
''';

void main() {
  test('accepts a live provisioned config with no errors or warnings', () {
    final res = WgShare.trySanitizeAndValidate(_liveUsConfig);
    expect(res.errors, isEmpty);
    expect(res.warnings, isEmpty);
    expect(res.ini, startsWith('[Interface]'));
    expect(res.ini, contains('Endpoint = 143.198.165.64:51820'));
  });

  test('unwraps a JSON-wrapped config', () {
    final wrapped = '{"config_ini": ${_jsonString(_liveUsConfig)}}';
    final res = WgShare.trySanitizeAndValidate(wrapped);
    expect(res.errors, isEmpty);
    expect(res.ini, startsWith('[Interface]'));
    expect(res.ini, contains('[Peer]'));
  });

  test('normalizes CRLF without failing the config', () {
    final crlf = _liveUsConfig.replaceAll('\n', '\r\n');
    final res = WgShare.trySanitizeAndValidate(crlf);
    expect(res.errors, isEmpty);
    expect(res.ini.contains('\r'), isFalse);
  });

  test('desktop exports through a save dialog, not the share sheet', () {
    // The macOS/Windows/Linux share sheet only offers send targets, so the
    // config must be written with a save dialog on those platforms.
    final expected = Platform.isMacOS || Platform.isWindows || Platform.isLinux;
    expect(WgShare.isDesktop, expected);
  });

  test('flags a config that is missing the peer endpoint', () {
    final broken = _liveUsConfig
        .split('\n')
        .where((l) => !l.startsWith('Endpoint'))
        .join('\n');
    final res = WgShare.trySanitizeAndValidate(broken);
    expect(
      res.warnings.any((w) => w.contains('Endpoint')),
      isTrue,
      reason: 'a config with no endpoint must be surfaced to the user',
    );
  });
}

String _jsonString(String s) =>
    '"${s.replaceAll(r'\', r'\\').replaceAll('"', r'\"').replaceAll('\n', r'\n')}"';
