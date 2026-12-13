import 'dart:io';

import 'package:hrpro_backend/src/application/device_network.dart';
import 'package:test/test.dart';

void main() {
  test('accepts RFC1918 IPv4 and unique-local IPv6 device addresses', () {
    for (final address in [
      '10.20.30.40',
      '172.16.1.1',
      '172.31.255.254',
      '192.168.1.100',
      'fd12:3456::10',
    ]) {
      expect(
        isPrivateAttendanceDeviceAddress(address),
        isTrue,
        reason: address,
      );
    }
  });

  test('rejects public, reserved, malformed, and loopback addresses', () {
    for (final address in [
      '8.8.8.8',
      '192.0.2.40',
      '169.254.1.2',
      '0.0.0.0',
      '::1',
      '127.0.0.1',
      'not-an-ip',
    ]) {
      expect(
        isPrivateAttendanceDeviceAddress(address),
        isFalse,
        reason: address,
      );
    }
  });

  test('loopback is permitted only by explicit helper configuration', () {
    expect(isPrivateAttendanceDeviceAddress('127.0.0.1'), isFalse);
    expect(
      isPrivateAttendanceDeviceAddress('127.0.0.1', allowLoopback: true),
      isTrue,
    );
    expect(
      isPrivateAttendanceDeviceAddress('::1', allowLoopback: true),
      isTrue,
    );

    // Production endpoint validation never enables the helper's test option.
    expect(
      AttendanceDeviceEndpoint.tryParse(
        host: '127.0.0.1',
        port: 8080,
        timeoutMilliseconds: 1000,
      ),
      isNull,
    );
  });

  test('parses a private address with valid endpoint values', () {
    final endpoint = AttendanceDeviceEndpoint.tryParse(
      host: '192.168.1.100',
      port: 8080,
      timeoutMilliseconds: 5000,
    );

    expect(endpoint, isNotNull);
    expect(endpoint!.host, '192.168.1.100');
    expect(endpoint.port, 8080);
    expect(endpoint.timeoutMilliseconds, 5000);
  });

  test('accepts inclusive port and timeout limits', () {
    for (final port in [1, 65535]) {
      for (final timeoutMilliseconds in [500, 15000]) {
        expect(
          AttendanceDeviceEndpoint.tryParse(
            host: '10.1.2.3',
            port: port,
            timeoutMilliseconds: timeoutMilliseconds,
          ),
          isNotNull,
        );
      }
    }
  });

  test('rejects public or malformed hosts and out-of-range values', () {
    for (final host in ['8.8.8.8', 'not-an-ip', '10.1.2.3.example']) {
      expect(
        AttendanceDeviceEndpoint.tryParse(
          host: host,
          port: 8080,
          timeoutMilliseconds: 5000,
        ),
        isNull,
        reason: host,
      );
    }

    for (final port in [0, -1, 65536]) {
      expect(
        AttendanceDeviceEndpoint.tryParse(
          host: '10.1.2.3',
          port: port,
          timeoutMilliseconds: 5000,
        ),
        isNull,
        reason: 'port $port',
      );
    }

    for (final timeoutMilliseconds in [499, 15001]) {
      expect(
        AttendanceDeviceEndpoint.tryParse(
          host: '10.1.2.3',
          port: 8080,
          timeoutMilliseconds: timeoutMilliseconds,
        ),
        isNull,
        reason: 'timeout $timeoutMilliseconds',
      );
    }
  });

  test('application network layer contains no connection implementation', () {
    final source = File('lib/src/application/device_network.dart').readAsStringSync();

    expect(
      source,
      isNot(contains(RegExp(
        r'\b(Socket|HttpClient|Process|MethodChannel)\b|\b(connect|openUrl)\s*\(',
      ))),
    );
  });
}
