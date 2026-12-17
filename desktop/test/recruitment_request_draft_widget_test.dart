import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final page = File('lib/presentation/recruitment_requests_page.dart')
      .readAsStringSync();
  final client = File('lib/data/recruitment_request_client.dart')
      .readAsStringSync();

  test('edit control is available only for an editable draft', () {
    expect(
      page,
      contains("request.status == 'draft' &&\n                  detail.capabilities['can_edit_draft'] == true"),
    );
    expect(
      page,
      contains("ValueKey('recruitment-request-edit-draft')"),
    );
    expect(
      page,
      contains("current.capabilities['can_edit_draft'] != true"),
    );
    expect(
      page,
      contains("latest.capabilities['can_edit_draft'] != true"),
    );

    final editStart = page.indexOf('Future<void> _editDraft() async {');
    expect(editStart, isNot(-1));
    final editEnd = page.indexOf('\n  Future<void> ', editStart + 1);
    final editMethod = page.substring(editStart, editEnd);
    expect(editMethod, contains("current.request.status != 'draft'"));
    expect(editMethod, contains("latest.request.status != 'draft'"));
    expect(editMethod, contains('capabilities: latest.capabilities'));
    expect(editMethod, contains('widget.client.updateDraft('));
  });

  test('client sends a guarded draft edit with the expected version', () {
    final updateStart =
        client.indexOf('Future<RecruitmentRequestDetail> updateDraft(');
    expect(updateStart, isNot(-1));
    final updateEnd = client.indexOf(
      '\n  Future<RecruitmentRequestDetail> ',
      updateStart + 1,
    );
    final updateMethod = client.substring(updateStart, updateEnd);

    expect(updateMethod, contains("request.status != 'draft'"));
    expect(updateMethod, contains('required Map<String, dynamic> capabilities'));
    expect(
      updateMethod,
      contains("capabilities['can_edit_draft'] != true"),
    );
    expect(updateMethod, contains("'PATCH'"));
    expect(updateMethod, contains('version: request.version'));
    expect(updateMethod, contains('operationId: newOperationId()'));
    expect(
      client,
      contains("if (version != null) 'if-match': '\$version'"),
    );
  });
}
