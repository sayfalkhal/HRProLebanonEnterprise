import 'dart:io';

bool isPrivateAttendanceDeviceAddress(
  String value, {
  bool allowLoopback = false,
}) {
  final address = InternetAddress.tryParse(value);
  if (address == null) return false;
  if (address.isLoopback) return allowLoopback;

  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) {
    return bytes[0] == 10 ||
        (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
        (bytes[0] == 192 && bytes[1] == 168);
  }
  return address.type == InternetAddressType.IPv6 && (bytes[0] & 0xfe) == 0xfc;
}

/// An immutable, validated address and timeout for an attendance device.
///
/// This value only validates configuration. It does not open a connection.
final class AttendanceDeviceEndpoint {
  final String host;
  final int port;
  final int timeoutMilliseconds;

  const AttendanceDeviceEndpoint._({
    required this.host,
    required this.port,
    required this.timeoutMilliseconds,
  });

  static AttendanceDeviceEndpoint? tryParse({
    required String host,
    required int port,
    required int timeoutMilliseconds,
  }) {
    if (!isPrivateAttendanceDeviceAddress(host) ||
        port < 1 ||
        port > 65535 ||
        timeoutMilliseconds < 500 ||
        timeoutMilliseconds > 15000) {
      return null;
    }

    return AttendanceDeviceEndpoint._(
      host: host,
      port: port,
      timeoutMilliseconds: timeoutMilliseconds,
    );
  }
}
