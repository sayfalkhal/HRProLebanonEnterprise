import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final a = source.indexOf(start);
  if (a < 0) throw StateError('Missing marker: $start');
  final b = source.indexOf(end, a + start.length);
  if (b < 0) throw StateError('Missing marker: $end');
  return source.substring(a, b);
}

String compact(String source) =>
    source.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

void main() {
  final request = File(
    'lib/src/infrastructure/recruitment_referral_request.dart',
  ).readAsStringSync();
  final contract = File(
    'lib/src/application/recruitment_referral_api_contract.dart',
  ).readAsStringSync();
  final data = File('lib/src/data/recruitment_referrals.dart').readAsStringSync();
  final api = File('lib/src/infrastructure/api.dart').readAsStringSync();
  final operationHelper =
      File('lib/src/infrastructure/directory_input.dart').readAsStringSync();

  group('F13 dormant referral API contract (source only, NOT RUN)', () {
    test('request actor comes from the authenticated server session', () {
      final handler = section(request, 'Future<bool> handle(', '\n  }');
      expect(handler, contains('bearerToken(request)'));
      expect(handler, contains('store.sessionUser(token)'));
      expect(handler, contains('actor == null'));
      expect(handler, contains('401'));

      // Request payloads cannot establish user, company, employee, or candidate
      // authority. The route's company/request IDs are only locators.
      for (final authority in [
        "body['actor']",
        "body['company']",
        "body['referrer_employee_id']",
        "body['candidate_identity_id']",
        "body['consent_id']",
      ]) {
        expect(handler, isNot(contains(authority)));
      }
    });

    test('create accepts no client fields and cannot submit candidate data', () {
      final create = section(
        contract,
        'static ReferralCreateCommand parseCreate(',
        'static ReferralTransitionCommand parseTransition(',
      );
      expect(create, contains('body.isNotEmpty'));
      expect(create, contains('FormatException'));
      expect(create, contains('ReferralCreateCommand()'));
    });

    test('transition contract allows only bounded version and target state', () {
      final transition = section(
        contract,
        'static const _transitionTargets = {',
        '/// Reports only the state graph.',
      );
      for (final marker in [
        "body.containsKey('expected_version')",
        "body.containsKey('to_status')",
        'body.length != 2',
        'version is! int',
        'version < 1',
        'maxExpectedVersion',
        'status is! String',
        "'under_review'",
        "'accepted'",
        "'rejected'",
        "'withdrawn'",
      ]) {
        expect(transition, contains(marker));
      }
      expect(transition, contains('expectedVersion: version'));
      expect(transition, contains('toStatus: status'));
      expect(contract, contains('maxExpectedVersion = 2147483646'));
    });

    test('state graph follows current owner decisions and has no reopening', () {
      final transitions = section(
        contract,
        'static bool canTransition(',
        '\n}',
      );
      expect(transitions, contains("from == 'submitted'"));
      expect(transitions, contains("to == 'under_review'"));
      expect(transitions, contains("to == 'withdrawn'"));
      expect(transitions, contains("from == 'under_review'"));
      expect(transitions, contains("to == 'accepted'"));
      expect(transitions, contains("to == 'rejected'"));
      expect(transitions, isNot(contains("from == 'accepted'")));
      expect(transitions, isNot(contains("from == 'rejected'")));
      expect(transitions, isNot(contains("from == 'withdrawn'")));

      // This pure graph cannot establish the actor/referrer relationship or
      // prevent self-review. Those checks require the closed authorization/data
      // context and must not be claimed by this deny-only API task.
      expect(contract, contains('caller must separately enforce'));
    });

    test('operation identity uses the existing header helper, not request JSON', () {
      expect(request, contains('operationId(request)'));
      expect(operationHelper, contains("headers.value('x-operation-id')"));
      expect(operationHelper, contains('_uuid.hasMatch(value)'));
      expect(request, isNot(contains("body['operation_id']")));

      // No handler or contract can demonstrate persisted replay while all
      // mutations are intentionally denied before RecruitmentReferrals.
      expect(contract, contains('does not access the database'));
      expect(request, isNot(contains('IdempotentOperations(')));
    });

    test('valid requests remain denied before referral data access', () {
      final handler = section(request, 'Future<bool> handle(', '\n  }');
      expect(handler, contains('RecruitmentReferralApiContract.parseCreate'));
      expect(
        handler,
        contains('RecruitmentReferralApiContract.parseTransition'),
      );
      expect(handler, contains('operationId(request)'));
      expect(handler, contains('403'));
      expect(request, isNot(contains('RecruitmentReferrals(')));
      expect(request, isNot(contains('.submit(')));
      expect(request, isNot(contains('.transition(')));

      final submit = section(
        data,
        'Future<Map<String, dynamic>> submit(',
        'Future<Map<String, dynamic>> transition(',
      );
      final transition = section(
        data,
        'Future<Map<String, dynamic>> transition(',
        'Future<Map<String, dynamic>> _submitAfterAuthorization(',
      );
      for (final method in [submit, transition]) {
        expect(method, contains('_requireActivation();'));
        expect(method, contains('throw const OperationDenied();'));
        expect(method, isNot(contains('operations.apply(')));
        expect(method, isNot(contains('tx.execute(')));
      }
    });

    test('responses do not expose candidate identity, consent, or PII', () {
      final responseLiterals = compact(request);
      expect(
        responseLiterals,
        isNot(matches(RegExp(
          r"""['"](?:candidate_identity(?:_id)?|consent_id|identity_reference|candidate_(?:name|email|phone)|email|phone|cv)['"]\s*:""",
          caseSensitive: false,
        ))),
      );
      expect(responseLiterals, isNot(contains('candidate_identity_id:')));
    });

    test('API remains unregistered and privacy/permission gates stay closed', () {
      final apiSource = compact(api);
      expect(apiSource, isNot(contains('recruitmentreferralrequest')));
      expect(apiSource, isNot(contains('recruitment_referral_request')));

      final activation = section(
        data,
        'void _requireActivation()',
        'Future<Map<String, dynamic>> submit(',
      );
      expect(compact(activation), contains('throw const operationdenied()'));
      final consume = section(
        data,
        'Future<_ResolvedIdentity> _consumeScopedReference(',
        'Future<List<String>?> _requestBranches(',
      );
      expect(compact(consume), contains('throw const operationdenied()'));

      final requestSecurity = compact(request);
      expect(requestSecurity, isNot(contains('grant ')));
      expect(requestSecurity, isNot(contains('set_config(')));
    });
  });
}
