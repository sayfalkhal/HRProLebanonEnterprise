import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_settings.dart';

void main() {
  late Directory scratch;
  late File config;
  setUp(() async {
    scratch = await Directory.systemTemp.createTemp('hrpro-host-test-');
    config = File('${scratch.path}${Platform.pathSeparator}host_config.json');
  });
  tearDown(() => scratch.delete(recursive: true));

  test('defaults to the current site host on trusted HTTPS', () {
    final result = HostSettings.read(configFile: config);
    expect(result.uri.toString(), 'https://server200:8788');
    expect(result.allowLoopbackHttp, isFalse);
  });

  test('honors the selected host at a different site', () async {
    await config.writeAsString('{"host":"https://branch-host.example:9443"}');
    final result = HostSettings.read(configFile: config);
    expect(result.uri.host, 'branch-host.example');
    expect(result.uri.port, 9443);
  });

  test('rejects plaintext, credentials in the URL, and paths', () async {
    for (final url in [
      'http://branch-host.example:8788',
      'https://operator:secret@branch-host.example',
      'https://branch-host.example/api',
    ]) {
      await config.writeAsString('{"host":"$url"}');
      expect(
        () => HostSettings.read(configFile: config),
        throwsFormatException,
      );
    }
  });
}
