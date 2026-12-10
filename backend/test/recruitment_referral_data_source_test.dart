import 'dart:io';
import 'package:test/test.dart';

String section(String source, String start, String end) {
  final a = source.indexOf(start);
  if (a < 0) throw StateError('Missing marker: $start');
  final b = source.indexOf(end, a + start.length);
  if (b < 0) throw StateError('Missing marker: $end');
  return source.substring(a, b);
}

void main() {
  final source = File('lib/src/data/recruitment_referrals.dart').readAsStringSync();
  group('F13 referral data contract (source only, NOT RUN)', () {
    test('public operations deny before database access', () {
      final activation = section(source, 'void _requireActivation()', 'Future<Map<String, dynamic>> submit(');
      expect(activation, contains('throw const OperationDenied()'));
      final submit = section(source, 'Future<Map<String, dynamic>> submit(', 'Future<Map<String, dynamic>> transition(');
      final transition = section(source, 'Future<Map<String, dynamic>> transition(', 'Future<Map<String, dynamic>> _submitAfterAuthorization(');
      for (final method in [submit, transition]) {
        expect(method, contains('_requireActivation();'));
        expect(method, contains('throw const OperationDenied();'));
        expect(method, isNot(contains('operations.apply(')));
        expect(method, isNot(contains('tx.execute(')));
      }
      expect(submit, isNot(contains('required String candidateIdentity')));
      final consume = section(source, 'Future<_ResolvedIdentity> _consumeScopedReference(', 'Future<List<String>?> _requestBranches(');
      expect(consume, contains('throw const OperationDenied();'));
      expect(consume, isNot(contains('tx.execute(')));
    });

    test('future submit seam locks approved parent and resolves reference inside operation', () {
      final submit = section(source, 'Future<Map<String, dynamic>> _submitAfterAuthorization(', 'Future<Map<String, dynamic>> _transitionAfterAuthorization(');
      expect(submit, contains('operations.apply('));
      expect(submit, contains('operation: operation'));
      expect(submit, contains('resolveScopeBranches:'));
      expect(submit, contains('referenceDigest'));
      expect(submit, contains('utf8.encode(identityReference).length > _maxReferenceBytes'));
      final mutation = submit.indexOf('mutate: (tx) async');
      final lock = submit.indexOf('await _lockApprovedRequest(', mutation);
      final consume = submit.indexOf('await _consumeScopedReference(', lock);
      final insert = submit.indexOf('INSERT INTO hr.recruitment_referral(', consume);
      expect(mutation, isNonNegative);
      expect(lock, greaterThan(mutation));
      expect(consume, greaterThan(lock));
      expect(insert, greaterThan(consume));
      expect(submit, contains('RETURNING referral_id::text,status,version'));
      expect(submit, isNot(contains('INSERT INTO hr.recruitment_referral_event')));
      expect(submit, contains("error.code == '23505'"));
      expect(submit, contains("error.code == '42501'"));
    });

    test('transition scopes company/request/referral and guards version and state', () {
      final transition = section(source, 'Future<Map<String, dynamic>> _transitionAfterAuthorization(', 'Future<_ResolvedIdentity> _consumeScopedReference(');
      for (final marker in [
        'expectedVersion < 1 || expectedVersion >= _maxVersion',
        'previousVersion != expectedVersion',
        '!_canTransition(previousStatus, nextStatus)',
        'await _lockApprovedRequest(tx, company, request)',
        'company_id=CAST(@company AS uuid)',
        'request_id=CAST(@request AS uuid)',
        'referral_id=CAST(@referral AS uuid)',
        'FOR UPDATE', 'version=version+1', 'AND version=@expected',
        "'23514'", "'42501'",
      ]) {
        expect(transition, contains(marker));
      }
      expect(transition, isNot(contains('INSERT INTO hr.recruitment_referral_event')));
      final states = section(source, 'static bool _canTransition(', 'static Map<String, dynamic> _publicResult(');
      expect(states, contains("previous == 'submitted'"));
      expect(states, contains("next == 'under_review' || next == 'withdrawn'"));
      expect(states, contains("previous == 'under_review'"));
      expect(states, contains("next == 'accepted' || next == 'rejected'"));
      expect(states, isNot(contains("previous == 'accepted'")));
    });

    test('request scope derives from stored row; response excludes identity and reference', () {
      final scope = section(source, 'Future<List<String>?> _requestBranches(', 'Future<void> _lockApprovedRequest(');
      expect(scope, contains('SELECT branch_id::text'));
      expect(scope, contains('WHERE company_id=CAST(@company AS uuid)'));
      expect(scope, contains('AND id=CAST(@request AS uuid)'));
      final lock = section(source, 'Future<void> _lockApprovedRequest(', 'static bool _allowedStatus(');
      expect(lock, contains('FOR UPDATE'));
      expect(lock, contains("rows.single[0] != 'approved'"));
      final result = section(source, 'static Map<String, dynamic> _publicResult(', 'final class _ReferralPermissionScope');
      expect(result, contains("'referral_id': row[0] as String"));
      expect(result, contains("'status': row[1] as String"));
      expect(result, contains("'version': row[2] as int"));
      expect(result, isNot(contains('candidateIdentity')));
      expect(result, isNot(contains('consent')));
      expect(result, isNot(contains('reference')));
    });
  });
}
