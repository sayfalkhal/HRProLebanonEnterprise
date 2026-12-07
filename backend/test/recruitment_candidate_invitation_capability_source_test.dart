import 'dart:io';

import 'package:test/test.dart';

void main() {
  final source = File(
    'lib/src/data/recruitment_candidate_invitations.dart',
  ).readAsStringSync();

  test('invitation list exposes server-derived manage capability', () {
    expect(source, contains("'capabilities': {'manage': canManage}"));
    expect(
      source,
      contains("'recruitment.request.manage'"),
    );
    expect(
      source,
      contains("'recruitment.candidate_invitation.manage'"),
    );
    expect(source, contains("throw const OperationDenied();"));
  });
}
