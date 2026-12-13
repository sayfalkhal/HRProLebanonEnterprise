import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

/// F13 referral data contract. The public operations deliberately remain closed
/// until T089 supplies approved referral-specific authorization and the owner
/// approves the F10 reference purpose and scope.
final class RecruitmentReferrals {
  RecruitmentReferrals(this.pool) : operations = IdempotentOperations(pool);

  static const _maxVersion = 2147483647;
  static const _maxReferenceBytes = 8192;

  final Pool<void> pool;
  final IdempotentOperations operations;

  /// Kept deny-only until T089 and the F10 privacy decisions are complete.
  /// No request handler, role grant, or caller-provided boolean can open it.
  void _requireActivation() {
    throw const OperationDenied();
  }

  /// Submits an F13 referral using only a server-resolved F10 reference.
  ///
  /// The identity reference is never returned or written to the F13 tables.
  /// This public entry point is intentionally unavailable until T089 and the
  /// reference has an owner-approved request/purpose/operation binding.
  Future<Map<String, dynamic>> submit({
    required String actor,
    required String company,
    required String request,
    required String referrerEmployee,
    required String identityReference,
    required String operation,
  }) async {
    _requireActivation();
    throw const OperationDenied();
  }

  /// Applies an owner-approved F13 lifecycle transition with optimistic version
  /// checking. The database trigger owns the versioned audit event.
  Future<Map<String, dynamic>> transition({
    required String actor,
    required String company,
    required String request,
    required String referral,
    required int expectedVersion,
    required String nextStatus,
    required String operation,
  }) async {
    _requireActivation();
    throw const OperationDenied();
  }

  /// Private seam for a future T089/T091 authorization integration. The scope
  /// is not accepted by the public API, and the public methods above cannot
  /// reach this until their deny gate is deliberately replaced.
  Future<Map<String, dynamic>> _submitAfterAuthorization({
    required String actor,
    required String company,
    required String request,
    required String referrerEmployee,
    required String identityReference,
    required String operation,
    required _ReferralPermissionScope permissionScope,
  }) async {
    if (identityReference.isEmpty ||
        utf8.encode(identityReference).length > _maxReferenceBytes) {
      throw const OperationDenied();
    }
    final referenceDigest = sha256
        .convert(utf8.encode(identityReference))
        .toString();

    try {
      return await operations.apply(
        actor: actor,
        company: company,
        operation: operation,
        permission: permissionScope.permission,
        scopePermissions: permissionScope.scopePermissions,
        canonicalInput: jsonEncode([
          'recruitment_referral.submit',
          request,
          referrerEmployee,
          referenceDigest,
        ]),
        resolveScopeBranches: (tx) => _requestBranches(tx, company, request),
        mutate: (tx) async {
          // Lock order is request, then reference, then referral insert. The
          // parent status and company scope are rechecked under the lock.
          await _lockApprovedRequest(tx, company, request);

          // T080's reference currently has no approved purpose/request/operation
          // binding. Fail closed instead of treating a company-matching digest
          // as sufficient authority. Once that schema and T089 exist, consume
          // via SELECT FOR UPDATE + conditional UPDATE in this same transaction.
          final identity = await _consumeScopedReference(
            tx,
            company: company,
            request: request,
            operation: operation,
            referenceDigest: referenceDigest,
          );

          final rows = await tx.execute(
            Sql.named('''
              INSERT INTO hr.recruitment_referral(
                company_id,request_id,candidate_identity_id,consent_id,
                referrer_employee_id,status,version,created_by,updated_by,
                last_operation)
              VALUES(CAST(@company AS uuid),CAST(@request AS uuid),
                CAST(@candidate AS uuid),CAST(@consent AS uuid),
                CAST(@referrer AS uuid),'submitted',1,CAST(@actor AS uuid),
                CAST(@actor AS uuid),CAST(@operation AS uuid))
              RETURNING referral_id::text,status,version
            '''),
            parameters: {
              'company': company,
              'request': request,
              'candidate': identity.candidateIdentity,
              'consent': identity.consent,
              'referrer': referrerEmployee,
              'actor': actor,
              'operation': operation,
            },
          );
          if (rows.isEmpty) throw const OperationDenied();
          // T088 migration 169's AFTER trigger writes recruitment_referral_event
          // in this same transaction; do not insert a second audit event here.
          return _publicResult(rows.single);
        },
      );
    } on ServerException catch (error) {
      if (error.code == '23505' || error.code == 'P0409') {
        throw const OperationConflict();
      }
      if (error.code == '42501') throw const OperationDenied();
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _transitionAfterAuthorization({
    required String actor,
    required String company,
    required String request,
    required String referral,
    required int expectedVersion,
    required String nextStatus,
    required String operation,
    required _ReferralPermissionScope permissionScope,
  }) async {
    if (expectedVersion < 1 || expectedVersion >= _maxVersion ||
        !_allowedStatus(nextStatus)) {
      throw const OperationConflict();
    }
    try {
      return await operations.apply(
        actor: actor,
        company: company,
        operation: operation,
        permission: permissionScope.permission,
        scopePermissions: permissionScope.scopePermissions,
        canonicalInput: jsonEncode([
          'recruitment_referral.transition',
          request,
          referral,
          expectedVersion,
          nextStatus,
        ]),
        resolveScopeBranches: (tx) => _requestBranches(tx, company, request),
        mutate: (tx) async {
          await _lockApprovedRequest(tx, company, request);
          final current = await tx.execute(
            Sql.named('''
              SELECT status,version
              FROM hr.recruitment_referral
              WHERE company_id=CAST(@company AS uuid)
                AND request_id=CAST(@request AS uuid)
                AND referral_id=CAST(@referral AS uuid)
              FOR UPDATE
            '''),
            parameters: {
              'company': company,
              'request': request,
              'referral': referral,
            },
          );
          if (current.isEmpty) throw const OperationDenied();
          final previousStatus = current.single[0] as String;
          final previousVersion = current.single[1] as int;
          if (previousVersion != expectedVersion ||
              !_canTransition(previousStatus, nextStatus)) {
            throw const OperationConflict();
          }
          final rows = await tx.execute(
            Sql.named('''
              UPDATE hr.recruitment_referral
              SET status=@status,version=version+1,
                updated_by=CAST(@actor AS uuid),
                last_operation=CAST(@operation AS uuid),updated_at=now()
              WHERE company_id=CAST(@company AS uuid)
                AND request_id=CAST(@request AS uuid)
                AND referral_id=CAST(@referral AS uuid)
                AND version=@expected
              RETURNING referral_id::text,status,version
            '''),
            parameters: {
              'status': nextStatus,
              'actor': actor,
              'operation': operation,
              'company': company,
              'request': request,
              'referral': referral,
              'expected': expectedVersion,
            },
          );
          if (rows.isEmpty) throw const OperationConflict();
          // Migration 166's trigger appends the audit event atomically.
          return _publicResult(rows.single);
        },
      );
    } on ServerException catch (error) {
      if (error.code == '23505' || error.code == 'P0409' ||
          error.code == '23514') {
        throw const OperationConflict();
      }
      if (error.code == '42501') throw const OperationDenied();
      rethrow;
    }
  }

  Future<_ResolvedIdentity> _consumeScopedReference(
    Session tx, {
    required String company,
    required String request,
    required String operation,
    required String referenceDigest,
  }) async {
    // Migration 165 stores only company + identity + consent + digest and has
    // no request, purpose, or operation binding. A digest match alone must
    // never consume it. T089 and an owner-approved binding decision are blockers.
    throw const OperationDenied();
  }

  Future<List<String>?> _requestBranches(
    Session tx,
    String company,
    String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.recruitment_request
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@request AS uuid)
      '''),
      parameters: {'company': company, 'request': request},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch = rows.single[0] as String?;
    return branch == null ? null : [branch];
  }

  Future<void> _lockApprovedRequest(
    Session tx,
    String company,
    String request,
  ) async {
    final rows = await tx.execute(
      Sql.named('''
        SELECT status
        FROM hr.recruitment_request
        WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@request AS uuid)
        FOR UPDATE
      '''),
      parameters: {'company': company, 'request': request},
    );
    if (rows.isEmpty) throw const OperationDenied();
    if (rows.single[0] != 'approved') throw const OperationConflict();
  }

  static bool _allowedStatus(String status) => const {
    'under_review',
    'accepted',
    'rejected',
    'withdrawn',
  }.contains(status);

  static bool _canTransition(String previous, String next) =>
      (previous == 'submitted' &&
          (next == 'under_review' || next == 'withdrawn')) ||
      (previous == 'under_review' &&
          (next == 'accepted' || next == 'rejected'));

  static Map<String, dynamic> _publicResult(ResultRow row) => {
    'referral_id': row[0] as String,
    'status': row[1] as String,
    'version': row[2] as int,
  };
}

final class _ReferralPermissionScope {
  const _ReferralPermissionScope({
    required this.permission,
    required this.scopePermissions,
  });

  final String permission;
  final List<String> scopePermissions;
}

final class _ResolvedIdentity {
  const _ResolvedIdentity({
    required this.candidateIdentity,
    required this.consent,
  });

  final String candidateIdentity;
  final String consent;
}
