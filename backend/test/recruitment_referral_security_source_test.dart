import 'dart:io';

import 'package:test/test.dart';

// T088's audit-order correction is tracked in commit
// dd9c452f6eb99c66da46c7cacec86b670045eaa0. This T089 source contract checks
// that scoped policies preserve the audit table's append-only and closed-access
// boundaries. It reads migrations 165/166/167 and this task's migration 172;
// it does not read or require T088's migration 169 on this branch.
String migration(String name) =>
    File('../db/migrations/$name').readAsStringSync();

String compact(String source) =>
    source.toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

String section(String source, String start, String end) {
  final a = source.indexOf(start);
  if (a < 0) throw StateError('Missing marker: $start');
  final b = source.indexOf(end, a + start.length);
  if (b < 0) throw StateError('Missing marker: $end');
  return source.substring(a, b);
}

void main() {
  final security = migration('167_recruitment_referral_security.sql');
  final schema = migration('166_recruitment_referrals.sql');
  final identity = migration('165_candidate_identity_consent.sql');
  final auditWriter = migration('172_recruitment_referral_audit_writer.sql');
  final securitySql = compact(security);
  final schemaSql = compact(schema);
  final auditWriterSql = compact(auditWriter);

  group('F13 closed referral authorization (source only, NOT RUN)', () {
    test('uses stored request branch and explicit permission per operation', () {
      final insert = section(security, 'CREATE POLICY recruitment_referral_insert_scoped',
          'CREATE POLICY recruitment_referral_review_scoped');
      final review = section(security, 'CREATE POLICY recruitment_referral_review_scoped',
          'CREATE POLICY recruitment_referral_decide_scoped');
      final decide = section(security, 'CREATE POLICY recruitment_referral_decide_scoped',
          'CREATE POLICY recruitment_referral_withdraw_scoped');
      final withdraw = section(security, 'CREATE POLICY recruitment_referral_withdraw_scoped',
          '-- T088 restrictive activation gates');

      expect(insert, contains('FOR INSERT'));
      expect(review, contains('FOR UPDATE'));
      expect(decide, contains('FOR UPDATE'));
      expect(withdraw, contains('FOR UPDATE'));

      for (final (policy, permission) in [
        (insert, 'create'),
        (review, 'review'),
        (decide, 'decide'),
        (withdraw, 'withdraw'),
      ]) {
        expect(policy, contains('hr.recruitment_request_has_access('));
        expect(
          policy,
          contains("company_id,request_id,'recruitment.referral.$permission'"),
        );
      }

      // Scope is resolved from the persisted request, never a client branch.
      expect(insert, isNot(contains('branch_id')));
      expect(review, isNot(contains('branch_id')));
      expect(decide, isNot(contains('branch_id')));
      expect(withdraw, isNot(contains('branch_id')));
      expect(security, contains('hr.can_access_branch(p_company,p_branch,p_permission)'));
      expect(security, contains('hr.can_access(p_company,p_permission)'));
      expect(security, contains('m.company_id=p_company'));
      expect(security, contains('u.disabled_at IS NULL'));
      expect(security, contains('c.archived_at IS NULL'));

      expect(insert, contains("status='submitted' AND version=1"));
      expect(review, contains("status='submitted'"));
      expect(review, contains("status='under_review'"));
      expect(review, contains('created_by<>hr.actor_id()'));
      expect(decide, contains("status='under_review'"));
      expect(decide, contains("status IN ('accepted','rejected')"));
      expect(decide, contains('created_by<>hr.actor_id()'));
      expect(withdraw, contains("status='submitted'"));
      expect(withdraw, contains("status='withdrawn'"));
      expect(withdraw, contains('created_by=hr.actor_id()'));
    });

    test('restrictive RLS gates and table revocations stay closed', () {
      for (final (table, policy) in [
        ('recruitment_referral', 'recruitment_referral_activation_gate'),
        ('recruitment_referral_event', 'recruitment_referral_event_activation_gate'),
      ]) {
        expect(
          schemaSql,
          contains('alter table hr.$table enable row level security'),
        );
        expect(
          schemaSql,
          contains('alter table hr.$table force row level security'),
        );
        expect(
          schemaSql,
          contains(
            'create policy $policy on hr.$table as restrictive for all using (false) with check (false)',
          ),
        );
        expect(
          securitySql,
          contains(
            'revoke all privileges on table hr.$table from public,hr_app',
          ),
        );
      }

      for (final table in [
        'recruitment_candidate_identity',
        'recruitment_candidate_consent',
        'recruitment_candidate_identity_reference',
      ]) {
        final tableSql = compact(identity);
        expect(
          tableSql,
          contains('alter table hr.$table force row level security'),
        );
        expect(
          tableSql,
          contains('on hr.$table as restrictive for all using (false) with check (false)'),
        );
      }

      expect(
        securitySql,
        isNot(matches(RegExp(r'^\s*grant\s', multiLine: true))),
      );
      expect(securitySql, isNot(matches(RegExp(r'for\s+select'))));
      expect(securitySql, isNot(matches(RegExp(r'\bdrop\s+policy\b'))));
      expect(
        securitySql,
        isNot(matches(RegExp(
          r'(enable|disable|force|no force) row level security',
        ))),
      );
      expect(
        securitySql,
        isNot(matches(RegExp(
          r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral_event\b',
        ))),
      );
    });

    test('audit events remain append-only, versioned, and inaccessible directly', () {
      expect(
        schemaSql,
        contains('unique(company_id,referral_id,version)'),
      );
      expect(
        schemaSql,
        contains('unique(company_id,referral_id,operation_id)'),
      );
      expect(
        schemaSql,
        contains(
          'foreign key(company_id,referral_id) references hr.recruitment_referral(company_id,referral_id)',
        ),
      );
      expect(
        schemaSql,
        contains(
          'create trigger recruitment_referral_event_append_only before update or delete or truncate on hr.recruitment_referral_event for each statement execute function hr.guard_recruitment_referral_event_append_only()',
        ),
      );
      expect(
        schemaSql,
        contains('recruitment referral events are append only'),
      );

      expect(
        securitySql,
        isNot(matches(RegExp(
          r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral_event\b',
        ))),
      );
      expect(
        securitySql,
        isNot(matches(RegExp(
          r'grant\s+[^;]+\s+on\s+(table\s+)?hr\.recruitment_referral_event\b',
        ))),
      );
      expect(
        securitySql,
        contains('revoke all privileges on table hr.recruitment_referral_event from public,hr_app'),
      );
    });

    test('audit writer is a non-login role owning only the T088 audit function', () {
      final roleStatements = RegExp(
        r'(?:create|alter)\s+role\s+[^;]+;',
      ).allMatches(auditWriterSql).map((match) => match.group(0)!).toList();
      final writerRoleStatement = roleStatements.firstWhere(
        (statement) =>
            statement.contains('nologin') && statement.contains('nobypassrls'),
        orElse: () => '',
      );
      expect(writerRoleStatement, isNotEmpty);

      final roleName = RegExp(
        r'(?:create|alter)\s+role\s+([a-z_][a-z0-9_]*)',
      ).firstMatch(writerRoleStatement)?.group(1);
      expect(roleName, isNotNull);
      for (final attribute in [
        'nosuperuser',
        'nocreatedb',
        'nocreaterole',
        'noinherit',
        'nologin',
        'nobypassrls',
      ]) {
        expect(writerRoleStatement, contains(attribute));
      }
      expect(
        auditWriterSql,
        contains(
          'alter function hr.audit_recruitment_referral_after_write() owner to $roleName',
        ),
      );
      final createRevoke = RegExp(
        r'revoke\s+create\s+on\s+schema\s+hr\s+from\s+([^;]+);',
      ).firstMatch(auditWriterSql);
      expect(createRevoke, isNotNull);
      expect(
        createRevoke!.group(1)!.split(',').map((name) => name.trim()),
        contains(roleName),
      );

      final actorExecuteGrants = RegExp(
        r'grant\s+execute\s+on\s+function\s+hr\.actor_id\(\)\s+to\s+([^;]+);',
      ).allMatches(auditWriterSql).toList();
      expect(actorExecuteGrants, hasLength(1));
      expect(
        actorExecuteGrants.single.group(1)!.trim(),
        equals(roleName),
      );
    });

    test('audit writer receives only six event INSERT columns and a matching INSERT policy', () {
      final roleStatements = RegExp(
        r'(?:create|alter)\s+role\s+[^;]+;',
      ).allMatches(auditWriterSql).map((match) => match.group(0)!).toList();
      final writerRoleStatement = roleStatements.firstWhere(
        (statement) =>
            statement.contains('nologin') && statement.contains('nobypassrls'),
        orElse: () => '',
      );
      expect(writerRoleStatement, isNotEmpty);
      final roleName = RegExp(
        r'(?:create|alter)\s+role\s+([a-z_][a-z0-9_]*)',
      ).firstMatch(writerRoleStatement)?.group(1) ?? '';
      expect(roleName, isNotEmpty);

      final insertGrant = RegExp(
        r'grant\s+insert\s*\(([^)]*)\)\s+on\s+(?:table\s+)?hr\.recruitment_referral_event\s+to\s+([a-z_][a-z0-9_]*)',
      ).firstMatch(auditWriterSql);
      expect(insertGrant, isNotNull);
      expect(insertGrant!.group(1)!.replaceAll(RegExp(r'\s+'), ''), equals(
        'company_id,referral_id,version,event_type,actor_id,operation_id',
      ));
      expect(insertGrant.group(2), roleName);
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'grant\s+insert\s+on\s+(?:table\s+)?hr\.recruitment_referral_event\b',
        ))),
      );

      final policy = RegExp(
        r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral_event[^;]*;',
      ).firstMatch(auditWriterSql)?.group(0);
      expect(policy, isNotNull);
      expect(policy, contains('for insert to $roleName'));
      expect(policy, contains('with check'));
      expect(policy, contains('actor_id=hr.actor_id()'));
      expect(
        policy,
        contains("operation_id=nullif(current_setting('hr.operation_id',true),'')::uuid"),
      );
      expect(policy, isNot(contains('for select')));
      expect(
        auditWriterSql,
        isNot(matches(RegExp(r'grant\s+select\b'))),
      );
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'grant\s+all(?:\s+privileges)?\s+on\s+(?:table\s+)?hr\.recruitment_referral_event\b',
        ))),
      );
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral_event\s+for\s+select\b',
        ))),
      );
    });

    test('audit writer is not exposed through membership or PUBLIC/hr_app grants', () {
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'grant\s+[^;]+\s+to\s+(?:public|hr_app)\b',
        ))),
      );
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'grant\s+\w+\s+to\s+(?:public|hr_app)\b',
        ))),
      );
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'grant\s+[^;]+\s+on\s+(?:table\s+)?hr\.recruitment_referral(?:_event)?\s+to\s+(?:public|hr_app)\b',
        ))),
      );
      final roleStatements = RegExp(
        r'(?:create|alter)\s+role\s+[^;]+;',
      ).allMatches(auditWriterSql).map((match) => match.group(0)!).toList();
      final writerRoleStatement = roleStatements.firstWhere(
        (statement) =>
            statement.contains('nologin') && statement.contains('nobypassrls'),
        orElse: () => '',
      );
      final writerRoleName = RegExp(
        r'(?:create|alter)\s+role\s+([a-z_][a-z0-9_]*)',
      ).firstMatch(writerRoleStatement)?.group(1) ?? '';
      expect(writerRoleName, isNotEmpty);
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'grant\s+' + RegExp.escape(writerRoleName) + r'\s+to\s+[^;]+;',
        ))),
      );
    });

    test('migration 172 leaves the schema 166 restrictive false gates untouched', () {
      for (final (table, policy) in [
        ('recruitment_referral', 'recruitment_referral_activation_gate'),
        ('recruitment_referral_event', 'recruitment_referral_event_activation_gate'),
      ]) {
        expect(
          schemaSql,
          contains(
            'create policy $policy on hr.$table as restrictive for all using (false) with check (false)',
          ),
        );
        expect(
          auditWriterSql,
          isNot(matches(RegExp(
            r'(drop|alter)\s+policy\s+' + RegExp.escape(policy) + r'\b',
          ))),
        );
        expect(
          auditWriterSql,
          isNot(matches(RegExp(
            r'alter\s+table\s+hr\.' + RegExp.escape(table) + r'\s+(?:enable|disable|force|no force) row level security',
          ))),
        );
      }
      expect(
        auditWriterSql,
        isNot(matches(RegExp(
          r'create\s+policy\s+\w+\s+on\s+hr\.recruitment_referral\b',
        ))),
      );
    });

    test('same-company identity, unique referral, and state guard remain required', () {
      expect(
        schemaSql,
        contains('unique(company_id,request_id,candidate_identity_id)'),
      );
      expect(schemaSql, contains('foreign key(company_id,request_id)'));
      expect(
        schemaSql,
        contains('foreign key(company_id,candidate_identity_id,consent_id)'),
      );
      expect(
        schemaSql,
        contains('foreign key(company_id,referrer_employee_id)'),
      );
      expect(
        schemaSql,
        contains('b.user_id=actor and b.status=\'active\''),
      );
      expect(schemaSql, contains("request_status is distinct from 'approved'"));
      expect(schemaSql, contains('new.version<>old.version+1'));
    });
  });
}
