import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class RecruitmentOffers {
  RecruitmentOffers(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> confirmActualStart({
    required String actor,
    required String company,
    required String request,
    required String offer,
    required int version,
    required String employee,
    required String actualStartDate,
    required String operation,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'recruitment.offer.manage',
    scopePermissions: const [
      'recruitment.request.manage',
      'recruitment.offer.manage',
    ],
    canonicalInput: jsonEncode([
      'recruitment_offer.confirm_actual_start',
      request,offer,version,employee,actualStartDate,
    ]),
    resolveScopeBranches: (tx) => _requestBranches(tx,company,request),
    mutate: (tx) async {
      // Serialize against F09 cancellation before locking the offer/reservation.
      // Both paths lock this request row first, so cancel cannot release a seat
      // while an actual-start transaction is concurrently marking it occupied.
      final requestLock = await tx.execute(
        Sql.named('''
          SELECT status
          FROM hr.recruitment_request
          WHERE company_id=CAST(@company AS uuid)
            AND id=CAST(@request AS uuid)
          FOR UPDATE
        '''),
        parameters: {'company':company,'request':request},
      );
      if (requestLock.isEmpty || requestLock.single[0]!='approved') {
        throw const OperationDenied();
      }

      final rows = await tx.execute(
        Sql.named('''
          SELECT o.reservation_id::text,o.seat_ordinal,o.status,
            r.status,h.occupied_quantity,h.approved_quantity,h.released_quantity,
            o.version
          FROM hr.recruitment_offer o
          JOIN hr.recruitment_request r
            ON r.company_id=o.company_id AND r.id=o.request_id
          JOIN hr.recruitment_headcount_reservation h
            ON h.company_id=o.company_id AND h.reservation_id=o.reservation_id
          WHERE o.company_id=CAST(@company AS uuid)
            AND o.request_id=CAST(@request AS uuid)
            AND o.offer_id=CAST(@offer AS uuid)
          FOR UPDATE OF o,h
        '''),
        parameters: {'company':company,'request':request,'offer':offer},
      );
      if (rows.isEmpty) throw const OperationDenied();
      final row=rows.single;
      if (row[7]!=version || version>=2147483647) {
        throw const OperationConflict();
      }
      if (row[2]!='accepted' || row[3]!='approved') {
        throw const OperationDenied();
      }
      final occupied=row[4] as int;
      final approved=row[5] as int;
      final released=row[6] as int;
      if (occupied>=approved-released) {
        throw const OperationDenied();
      }
      final updated=await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_offer
          SET status='actual_start_confirmed',
            actual_start_date=CAST(@start AS date),
            employee_id=CAST(@employee AS uuid),
            actual_start_confirmed_by=CAST(@actor AS uuid),
            actual_start_confirmed_at=now(),
            version=version+1,last_change_kind='actual_start_confirmed',
            last_changed_by=CAST(@actor AS uuid),
            last_operation=CAST(@operation AS uuid),updated_at=now()
          WHERE company_id=CAST(@company AS uuid)
            AND request_id=CAST(@request AS uuid)
            AND offer_id=CAST(@offer AS uuid)
            AND status='accepted' AND version=@version
            AND version<2147483647
            AND CAST(@start AS date)<=CURRENT_DATE
          RETURNING offer_id::text,request_id::text,reservation_id::text,
            seat_ordinal,status,actual_start_date::text,employee_id::text,
            version
        '''),
        parameters:{
          'start':actualStartDate,'employee':employee,'actor':actor,
          'operation':operation,'company':company,'request':request,
          'offer':offer,'version':version,
        },
      );
      if (updated.isEmpty) throw const OperationDenied();
      final result=updated.single.toColumnMap();
      final newVersion=result['version'] as int;
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_offer_event(
            company_id,offer_id,version,event_type,actor_id,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@offer AS uuid),@version,
            'actual_start_confirmed',CAST(@actor AS uuid),
            CAST(@operation AS uuid))
        '''),
        parameters:{
          'company':company,'offer':offer,'version':newVersion,
          'actor':actor,'operation':operation,
        },
      );
      await tx.execute(
        Sql.named('''
          INSERT INTO hr.recruitment_headcount_reservation_seat(
            company_id,reservation_id,seat_ordinal,offer_id,employee_id,
            actual_start_date,confirmed_by,operation_id)
          VALUES(CAST(@company AS uuid),CAST(@reservation AS uuid),@seat,
            CAST(@offer AS uuid),CAST(@employee AS uuid),CAST(@start AS date),
            CAST(@actor AS uuid),CAST(@operation AS uuid))
        '''),
        parameters:{
          'company':company,'reservation':result['reservation_id'],
          'seat':result['seat_ordinal'],'offer':offer,'employee':employee,
          'start':actualStartDate,'actor':actor,'operation':operation,
        },
      );
      final reservation=await tx.execute(
        Sql.named('''
          UPDATE hr.recruitment_headcount_reservation
          SET occupied_quantity=occupied_quantity+1,
            occupied_seat_ordinals=array_append(occupied_seat_ordinals,@seat)
          WHERE company_id=CAST(@company AS uuid)
            AND reservation_id=CAST(@reservation AS uuid)
            AND occupied_quantity=@occupied
            AND approved_quantity-released_quantity>@occupied
            AND NOT @seat=ANY(occupied_seat_ordinals)
          RETURNING occupied_quantity
        '''),
        parameters:{
          'company':company,'reservation':result['reservation_id'],
          'seat':result['seat_ordinal'],'occupied':occupied,
        },
      );
      if (reservation.isEmpty) throw const OperationDenied();
      result['occupied_quantity']=reservation.single[0];
      return result;
    },
  );

  Future<List<String>?> _requestBranches(
    Session tx,String company,String request,
  ) async {
    final rows=await tx.execute(
      Sql.named('''
        SELECT branch_id::text
        FROM hr.recruitment_request_branch_scope(
          CAST(@company AS uuid),CAST(@request AS uuid),
          'recruitment.request.manage')
      '''),
      parameters:{'company':company,'request':request},
    );
    if (rows.isEmpty) throw const OperationDenied();
    final branch=rows.single[0] as String?;
    return branch==null ? null : [branch];
  }
}
