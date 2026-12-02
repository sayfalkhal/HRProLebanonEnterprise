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

  test('rejects public, reserved, malformed, and loopback destinations', () {
    for (final address in [
      '8.8.8.8',
      '192.0.2.40',
      '169.254.1.2',
      '0.0.0.0',
      '::1',
      'not-an-ip',
    ]) {
      expect(
        isPrivateAttendanceDeviceAddress(address),
        isFalse,
        reason: address,
      );
    }
  });

  test('loopback is permitted only by explicit test configuration', () {
    expect(isPrivateAttendanceDeviceAddress('127.0.0.1'), isFalse);
    expect(
      isPrivateAttendanceDeviceAddress('127.0.0.1', allowLoopback: true),
      isTrue,
    );
  });
}
