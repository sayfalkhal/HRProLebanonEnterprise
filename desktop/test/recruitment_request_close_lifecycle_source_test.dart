import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('F09 close warning distinguishes close, cancel, and blocked assignment paths', () {
    final page = File('lib/presentation/recruitment_requests_page.dart')
        .readAsStringSync();

    expect(page, contains("_closeOrCancel('close')"));
    expect(page, contains("_closeOrCancel('cancel')"));
    expect(page, contains("current.capabilities[capability] != true"));
    expect(
      page,
      contains("error.code == 'recruitment_request_close_blocked_by_open_assignment'"),
    );
    expect(page, contains("detail.capabilities['can_cancel'] == true"));
    expect(page, contains("detail.capabilities['can_close'] != true"));
    expect(page, contains("detail.capabilities['close_blocked_by_open_assignment'] == true"));
    expect(page, contains('MaterialBanner('));
    expect(page, contains('action: _mutationErrorAction'));
    expect(page, contains('only unoccupied seats and their explicit budget allocations'));
    expect(page, contains('while keeping occupied seats, their amounts, and their history'));
    expect(page, contains('Payroll is unchanged.'));
    expect(page, contains('Close is different from cancel'));
    expect(page, contains('Cancel ends the request with a cancellation status'));
    expect(page, contains('an issued invitation that has not expired'));
    expect(page, contains('a consumed invitation regardless of token expiry'));
    expect(page, contains('une invitation émise non expirée'));
    expect(
      page,
      contains('une invitation consommée quelle que soit l’expiration du jeton'),
    );
    expect(page, contains('دعوة صادرة لم تنتهِ صلاحيتها'));
    expect(page, contains('دعوة مستهلكة بصرف النظر عن انتهاء صلاحية الرمز'));
    expect(page, contains('non-terminal offer'));
    expect(page, contains('linked to an unoccupied seat'));
    expect(page, contains('تخصيصاتها المالية الصريحة فقط'));
    expect(page, contains('les postes inoccupés et leurs allocations budgétaires explicites'));

    final detailStateStart = page.indexOf(
      'class _RecruitmentRequestDetailPageState',
    );
    final loadStart = page.indexOf('Future<void> _load() async', detailStateStart);
    final buildStart = page.indexOf(
      'Widget build(BuildContext context) => Scaffold(',
      loadStart,
    );
    final loadMethod = page.substring(loadStart, buildStart);
    final successStart = loadMethod.indexOf('if (mounted) {');
    final catchStart = loadMethod.indexOf('} catch (error) {');
    final successPath = loadMethod.substring(successStart, catchStart);
    final failurePath = loadMethod.substring(catchStart);
    expect(successPath, contains('_mutationError = null'));
    expect(successPath, contains('_mutationErrorAction = null'));
    expect(failurePath, contains('_error = error'));
    expect(failurePath, isNot(contains('_mutationError = null')));
    expect(failurePath, isNot(contains('_mutationErrorAction = null')));
  });

  test('F09 client preserves only the server 409 error identifier for the UI', () {
    final client = File('lib/data/recruitment_request_client.dart')
        .readAsStringSync();

    expect(client, contains('if (response.statusCode == 409)'));
    expect(client, contains('jsonDecode(utf8.decode(response.bodyBytes))'));
    expect(client, contains("decodedError['error']"));
    expect(client, contains("'recruitment_request_close_blocked_by_open_assignment'"));
    expect(client, contains('on FormatException'));
    expect(client, contains('ApiFailure.conflict'));
  });
}
