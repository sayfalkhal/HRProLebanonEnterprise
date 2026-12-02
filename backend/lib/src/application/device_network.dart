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
