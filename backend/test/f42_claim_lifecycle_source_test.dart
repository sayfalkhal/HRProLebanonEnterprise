import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing source marker: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source marker: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/expense_claim_request.dart')
      .readAsStringSync();
  final workflow = File('lib/src/data/expense_claim_workflow.dart')
      .readAsStringSync();
  final migration = File('../db/migrations/120_expense_claim_workflow.sql')
      .readAsStringSync();

  group('F42 submission and review lifecycle source guards', () {
    test('review request validates exact decision and reason before mutation', () {
      final reviewRoute = _section(request, "if(action=='review') {",
          "if(action=='corrections') {");
      expect(reviewRoute, contains("_exactKeys(body,{'decision','reason'})"));
      expect(reviewRoute, contains("!{'approve','reject'}.contains(decision)"));
      expect(reviewRoute, contains("if(decision=='reject')"));
      expect(reviewRoute, contains('reason.trim().isEmpty'));
      expect(reviewRoute, contains('reason.runes.length>2000'));
      expect(reviewRoute, contains("else if(reason!=null) throw const FormatException('Approve reason must be null')"));
      expect(reviewRoute.indexOf('throw const FormatException'),
          lessThan(reviewRoute.indexOf('workflow.review(')));
      expect(reviewRoute, contains('reason:reason is String ? reason.trim() : null'));
    });

    test('submit and resubmit reject invalid state/version before opening a cycle', () {
      final submit = _section(workflow, 'Future<Map<String,dynamic>> submit(',
          'Future<Map<String,dynamic>> resubmit(');
      final resubmit = _section(workflow, 'Future<Map<String,dynamic>> resubmit(',
          'Future<Map<String,dynamic>> review(');
      expect(submit, contains("if(row['status']!='draft' || row['version']!=version) throw const OperationConflict()"));
      expect(resubmit, contains("if(row['status']!='rejected' || row['version']!=version) throw const OperationConflict()"));
      for (final operation in [submit, resubmit]) {
        expect(operation.indexOf('throw const OperationConflict()'),
            lessThan(operation.indexOf('await _openCycle(')));
        expect(operation.indexOf('await _openCycle('),
            lessThan(operation.indexOf('UPDATE hr.expense_claim SET status=\'submitted\'')));
        expect(operation, contains('await _event('));
        expect(operation, contains('await _audit('));
      }
      expect(submit, contains("event:'submitted'"));
      expect(resubmit, contains("event:'resubmitted'"));
    });

    test('review rejects stale or wrong-stage reviewers before decision insert', () {
      final review = _section(workflow, 'Future<Map<String,dynamic>> review(',
          'Future<Map<String,dynamic>> correct(');
      expect(review, contains("if(row['status']!='submitted' || row['version']!=version) throw const OperationConflict()"));
      expect(review, contains('ORDER BY s.step_number LIMIT 1'));
      expect(review, contains('if(nextRows.isEmpty || nextRows.single[1]!=actor) throw const OperationDenied()'));
      expect(review.indexOf('throw const OperationConflict()'),
          lessThan(review.indexOf('INSERT INTO hr.expense_claim_review_decision')));
      expect(review.indexOf('throw const OperationDenied()'),
          lessThan(review.indexOf('INSERT INTO hr.expense_claim_review_decision')));
      expect(review, contains("canonical:['expense.claim.review',employee,claim,version,decision,reason]"));
      expect(workflow, contains('canonicalInput:jsonEncode(canonical)'));
    });

    test('cycle creation blocks submitter self-review and snapshots configured steps', () {
      final openCycle = _section(migration,
          'CREATE OR REPLACE FUNCTION hr.open_expense_claim_review_cycle(',
          'CREATE FUNCTION hr.guard_expense_claim_review_decision()');
      expect(openCycle, contains("claim_row.status NOT IN ('draft','rejected')"));
      expect(openCycle, contains('IF hr.actor_id()=ANY(reviewer_ids) THEN'));
      expect(openCycle, contains("RAISE EXCEPTION 'submitter cannot review expense claim'"));
      expect(openCycle, contains('INSERT INTO hr.expense_claim_review_cycle'));
      expect(openCycle, contains('reviewer_ids[step_no]'));
      expect(openCycle, contains('FOR step_no IN 1..cardinality(reviewer_ids) LOOP'));
    });

    test('decision guard allows only the current assigned reviewer and append-only insert', () {
      final decisionGuard = _section(migration,
          'CREATE FUNCTION hr.guard_expense_claim_review_decision()',
          'REVOKE ALL ON FUNCTION hr.guard_expense_claim_review_decision()');
      expect(decisionGuard, contains("IF TG_OP<>'INSERT' THEN"));
      expect(decisionGuard, contains("c.status='pending'"));
      expect(decisionGuard, contains('SELECT min(n.step_number)'));
      expect(decisionGuard, contains('NEW.step_number<>current_step'));
      expect(decisionGuard, contains('next_reviewer IS DISTINCT FROM NEW.actor_id'));
      expect(decisionGuard, contains('c.submitted_by=NEW.actor_id'));
      expect(decisionGuard, contains("RAISE EXCEPTION 'expense review step unauthorized'"));
    });

    test('review state transition requires all approvals or a matching rejection', () {
      final cycleGuard = _section(migration,
          'CREATE FUNCTION hr.guard_expense_claim_review_cycle_update()',
          'REVOKE ALL ON FUNCTION hr.guard_expense_claim_review_cycle_update()');
      expect(cycleGuard, contains("OLD.status<>'pending'"));
      expect(cycleGuard, contains("NEW.status NOT IN ('approved','rejected')"));
      expect(cycleGuard, contains("NEW.status='rejected' AND NOT EXISTS"));
      expect(cycleGuard, contains("d.decision='reject' AND d.actor_id=hr.actor_id()"));
      expect(cycleGuard, contains("NEW.status='approved' AND EXISTS"));
      expect(cycleGuard, contains('all review steps must approve the cycle'));
      expect(cycleGuard, contains('final approval must match the last reviewer'));
      expect(migration, contains('CREATE TRIGGER expense_claim_review_cycle_update_guard BEFORE UPDATE OR DELETE'));
    });

    test('correction is limited to approved or rejected state and appends a new revision', () {
      final correction = _section(workflow, 'Future<Map<String,dynamic>> correct(',
          'Future<void> _openCycle(');
      expect(correction, contains("!{'approved','rejected'}.contains(row['status'])"));
      expect(correction, contains('row[\'version\']!=version'));
      expect(correction, contains('await cipher.encrypt'));
      expect(correction, contains('final revision=(row[\'current_revision\'] as int)+1'));
      expect(correction, contains('INSERT INTO hr.expense_claim_revision'));
      expect(correction, contains("SET status='draft',current_revision=@revision,version=@version"));
      expect(correction, contains("event:'corrected'"));
      expect(correction, contains("canonical:['expense.claim.correct',employee,claim,version,incurredOn,amount,currency,"));
      expect(correction, isNot(contains('_openCycle(')));
      expect(correction.indexOf("throw const OperationConflict()"),
          lessThan(correction.indexOf('await cipher.encrypt')));
    });

    test('stale versions and exact operation replays use the shared transactional mutation path', () {
      final mutation = _section(workflow,
          'Future<Map<String,dynamic>> _claimMutation(',
          'Future<Map<String,dynamic>> queue(');
      expect(mutation, contains('operations.apply(actor:actor,company:company,operation:operation'));
      expect(mutation, contains('canonicalInput:jsonEncode(canonical)'));
      expect(mutation, contains('scopePermissions:[permission,\'employee.read_sensitive\']'));
      expect(mutation, contains('requireActiveBranches:true'));
      expect(mutation, contains('FOR UPDATE'));
      expect(mutation, contains("if(row['version']!=version) throw const OperationConflict()"));
      expect(mutation, contains('return mutate(tx,row)'));
      expect(workflow, contains('permission:permission,scopeEmployee:employee'));
    });
  });
}
