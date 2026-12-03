import 'dart:math';

class BranchRecord {
  const BranchRecord({
    required this.id,
    required this.code,
    required this.names,
    required this.version,
    required this.archived,
    this.canReadAttendance = false,
    this.canManageAttendance = false,
  });
  final String id;
  final String code;
  final Map<String, String> names;
  final int version;
  final bool archived;
  final bool canReadAttendance;
  final bool canManageAttendance;

  factory BranchRecord.fromJson(Map<String, dynamic> json) => BranchRecord(
    id: json['id'] as String,
    code: json['code'] as String,
    version: json['version'] as int,
    archived: json['archived'] as bool,
    canReadAttendance: json['can_read_attendance'] == true,
    canManageAttendance: json['can_manage_attendance'] == true,
    names: {
      for (final lang in ['ar', 'en', 'fr']) lang: json['name_$lang'] as String,
    },
  );
}

typedef BranchDirectoryResult = ({List<BranchRecord> items, bool canManage});

String newOperationId() {
  final random = Random.secure();
  final bytes = List.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
