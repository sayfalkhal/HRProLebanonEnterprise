import 'dart:convert';
import 'dart:math';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';

final class Fleet {
  Fleet(this.pool) : operations = IdempotentOperations(pool);

  final Pool<void> pool;
  final IdempotentOperations operations;

  Future<Map<String, dynamic>> capabilities({
    required String actor,
    required String company,
    String? branch,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    final rows = await tx.execute(
      Sql.named('''
        SELECT EXISTS (
            SELECT 1 FROM hr.app_user u
            WHERE u.id=CAST(@actor AS uuid) AND u.disabled_at IS NULL
          ),
          hr.fleet_scope_access(
            CAST(@company AS uuid),CAST(@branch AS uuid),'fleet.manage'
          )
      '''),
      parameters: {'actor': actor, 'company': company, 'branch': branch},
    );
    final row = rows.single;
    return {
      'capabilities': {
        'can_manage': row[0] == true && row[1] == true,
      },
    };
  });

  Future<List<Map<String, dynamic>>> vehicles({
    required String actor,
    required String company,
    String? branch,
    String? status,
  }) => pool.runTx((tx) async {
    await _actor(tx, actor);
    if(branch==null){
      final access=await tx.execute(Sql.named('SELECT hr.fleet_has_read_scope(CAST(@company AS uuid))'),parameters:{'company':company});
      if(access.single[0]!=true) throw const OperationDenied();
    } else {
      await _scope(tx, company, branch, 'fleet.read');
    }
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,company_id::text,branch_id::text,vehicle_type,make,model,
          year,vin,plate,status,odometer_km,acquired_on::text,license_expires_on::text,
          insurance_expires_on::text,version,created_at::text,updated_at::text
        FROM hr.fleet_vehicle
        WHERE company_id=CAST(@company AS uuid)
          AND (@branch IS NULL OR branch_id=CAST(@branch AS uuid))
          AND (@status IS NULL OR status=@status)
        ORDER BY make,model,plate,id LIMIT 500
      '''),
      parameters: {'company': company, 'branch': branch, 'status': status},
    );
    return [for (final row in rows) _vehicle(row)];
  });

  Future<Map<String, dynamic>> vehicle({
    required String actor,
    required String company,
    required String id,
  }) async {
    final branch=await _vehicleScope(actor,company,id);
    return pool.runTx((tx) async {
    await _actor(tx, actor);
    await _scope(tx,company,branch,'fleet.read');
    final rows = await tx.execute(
      Sql.named('''
        SELECT id::text,company_id::text,branch_id::text,vehicle_type,make,model,
          year,vin,plate,status,odometer_km,acquired_on::text,license_expires_on::text,
          insurance_expires_on::text,version,created_at::text,updated_at::text
        FROM hr.fleet_vehicle WHERE company_id=CAST(@company AS uuid)
          AND id=CAST(@id AS uuid)
      '''),
      parameters: {'company': company, 'id': id},
    );
    if (rows.isEmpty) throw const FleetMissing();
    return _vehicle(rows.single);
  });
  }

  Future<Map<String, dynamic>> createVehicle({
    required String actor,
    required String company,
    required String operation,
    required Map<String, dynamic> input,
  }) => operations.apply(
    actor: actor,
    company: company,
    operation: operation,
    permission: 'fleet.manage',
    scopeBranches: input['branch_id'] == null ? null : [input['branch_id'] as String],
    scopePermissions: const ['fleet.manage'],
    canonicalInput: jsonEncode(['fleet.vehicle.create', input]),
    mutate: (tx) async {
      final id = _uuid();
      final rows = await tx.execute(
        Sql.named('''
          INSERT INTO hr.fleet_vehicle(id,company_id,branch_id,vehicle_type,make,model,
            year,vin,plate,status,odometer_km,acquired_on,license_expires_on,
            insurance_expires_on,created_by,last_changed_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@branch AS uuid),
            @type,@make,@model,CAST(@year AS integer),@vin,@plate,@status,
            CAST(@odometer AS bigint),CAST(@acquired AS date),CAST(@license AS date),
            CAST(@insurance AS date),CAST(@actor AS uuid),CAST(@actor AS uuid))
          RETURNING id::text,company_id::text,branch_id::text,vehicle_type,make,model,
            year,vin,plate,status,odometer_km,acquired_on::text,license_expires_on::text,
            insurance_expires_on::text,version,created_at::text,updated_at::text
        '''),
        parameters: {
          'id': id, 'company': company, 'branch': input['branch_id'],
          'type': input['vehicle_type'], 'make': input['make'], 'model': input['model'],
          'year': input['year'], 'vin': input['vin'], 'plate': input['plate'],
          'status': input['status'], 'odometer': input['odometer_km'],
          'acquired': input['acquired_on'], 'license': input['license_expires_on'],
          'insurance': input['insurance_expires_on'], 'actor': actor,
        },
      );
      await _event(tx, actor, company, input['branch_id'] as String?, 'vehicle', id,
          'created', 1, {'vehicle_type': input['vehicle_type']});
      return {'vehicle': _vehicle(rows.single)};
    },
  );

  Future<Map<String, dynamic>> updateVehicle({
    required String actor,
    required String company,
    required String id,
    required int version,
    required String operation,
    required Map<String, dynamic> input,
  }) async {
    final scope = await _vehicleScope(actor, company, id);
    return operations.apply(
      actor: actor, company: company, operation: operation, permission: 'fleet.manage',
      scopeBranches: scope == null ? null : [scope],
      scopePermissions: const ['fleet.manage'],
      canonicalInput: jsonEncode(['fleet.vehicle.update', id, version, input]),
      mutate: (tx) async {
        final assignments = <String>[];
        final params = <String, Object?>{'company': company, 'id': id, 'version': version};
        for (final entry in input.entries) {
          final column = switch (entry.key) {
            'vehicle_type' => 'vehicle_type', 'make' => 'make', 'model' => 'model',
            'year' => 'year', 'vin' => 'vin', 'plate' => 'plate', 'status' => 'status',
            'odometer_km' => 'odometer_km', 'acquired_on' => 'acquired_on',
            'license_expires_on' => 'license_expires_on',
            'insurance_expires_on' => 'insurance_expires_on', _ => throw const FormatException(),
          };
          final key = 'v_${entry.key}';
          final cast = column.endsWith('_on') ? '::date' :
              column == 'year' ? '::integer' : column == 'odometer_km' ? '::bigint' : '';
          assignments.add('$column=CAST(@$key AS ${cast.isEmpty ? 'text' : cast.substring(2)})');
          params[key] = entry.value;
        }
        assignments.add('version=version+1');
        assignments.add('updated_at=now()');
        assignments.add('last_changed_by=CAST(@actor AS uuid)');
        params['actor'] = actor;
        final rows = await tx.execute(
          Sql.named('''
            UPDATE hr.fleet_vehicle SET ${assignments.join(',')}
            WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
              AND version=@version
            RETURNING id::text,company_id::text,branch_id::text,vehicle_type,make,model,
              year,vin,plate,status,odometer_km,acquired_on::text,license_expires_on::text,
              insurance_expires_on::text,version,created_at::text,updated_at::text
          '''), parameters: params,
        );
        if (rows.isEmpty) throw const FleetConflict();
        await _event(tx, actor, company, scope, 'vehicle', id, 'updated', version + 1, {},
            auditDetails: {'changed_fields': input.keys.toList()});
        return {'vehicle': _vehicle(rows.single)};
      },
    );
  }

  Future<List<Map<String, dynamic>>> assignments({
    required String actor, required String company, required String vehicle,
  }) => _listForVehicle(actor, company, vehicle, 'assignment');

  Future<Map<String, dynamic>> assign({
    required String actor, required String company, required String vehicle,
    required String employee, required String operation, required int vehicleVersion,
    required Map<String,dynamic> input,
  }) async {
    final scope = await _vehicleScope(actor, company, vehicle);
    return operations.apply(
      actor: actor, company: company, operation: operation, permission: 'fleet.manage',
      scopeEmployee: employee,
      scopePermissions: const ['fleet.manage'],
      canonicalInput: jsonEncode(['fleet.assignment.create', vehicle, vehicleVersion, input]),
      mutate: (tx) async {
        await _scope(tx, company, scope, 'fleet.manage');
        await _lockVehicle(tx, company, vehicle, scope, vehicleVersion, requireActive: true);
        final emp = await tx.execute(Sql.named('''
          SELECT branch_id::text FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),ARRAY['fleet.manage']::text[])
        '''),parameters: {'company':company,'employee':employee});
        if (emp.isEmpty || (scope != null && emp.single[0] != scope)) throw const FleetConflict();
        final id = _uuid();
        final rows = await tx.execute(Sql.named('''
          INSERT INTO hr.fleet_assignment(id,company_id,branch_id,vehicle_id,employee_id,
            assigned_on,expected_return_on,odometer_start_km,created_by,last_changed_by)
          VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@branch AS uuid),
            CAST(@vehicle AS uuid),CAST(@employee AS uuid),CAST(@assigned AS date),
            CAST(@expected AS date),CAST(@odometer AS bigint),CAST(@actor AS uuid),CAST(@actor AS uuid))
          RETURNING id::text,vehicle_id::text,employee_id::text,assigned_on::text,
            expected_return_on::text,returned_on::text,odometer_start_km,odometer_end_km,
            condition_on_return,note,status,version,created_at::text
        '''),parameters:{'id':id,'company':company,'branch':scope,'vehicle':vehicle,
          'employee':employee,'assigned':input['assigned_on'],'expected':input['expected_return_on'],
          'odometer':input['odometer_start_km'],'actor':actor});
        await _event(tx,actor,company,scope,'assignment',id,'assigned',1,{
          'assigned_on':input['assigned_on'],'expected_return_on':input['expected_return_on']});
        return {'assignment': _assignment(rows.single, employeeLabel: null)};
      },
    );
  }

  Future<Map<String, dynamic>> returnAssignment({
    required String actor, required String company, required String assignment,
    required int version, required String operation, required Map<String,dynamic> input,
  }) async {
    final scope = await _assignmentScope(actor, company, assignment);
    return operations.apply(
      actor:actor,company:company,operation:operation,permission:'fleet.manage',
      scopeBranches:scope==null?null:[scope],scopePermissions:const ['fleet.manage'],
      canonicalInput:jsonEncode(['fleet.assignment.return',assignment,version,input]),
      mutate:(tx) async {
        final rows=await tx.execute(Sql.named('''
          UPDATE hr.fleet_assignment SET status='returned',returned_on=CAST(@returned AS date),
            odometer_end_km=CAST(@odometer AS bigint),condition_on_return=@condition,note=@note,
            version=version+1,last_changed_by=CAST(@actor AS uuid)
          WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)
            AND version=@version AND status='active'
          RETURNING id::text,vehicle_id::text,employee_id::text,assigned_on::text,
            expected_return_on::text,returned_on::text,odometer_start_km,odometer_end_km,
            condition_on_return,note,status,version,created_at::text
        '''),parameters:{'returned':input['returned_on'],'odometer':input['odometer_end_km'],
          'condition':input['condition_on_return'],'note':input['note'],'company':company,
          'id':assignment,'version':version,'actor':actor});
        if(rows.isEmpty) throw const FleetConflict();
        await _event(tx,actor,company,scope,'assignment',assignment,'returned',version+1,{
          'returned_on':input['returned_on'],'odometer_end_km':input['odometer_end_km'],
          'condition_on_return':input['condition_on_return']});
        return {'assignment':_assignment(rows.single,employeeLabel:null)};
      },
    );
  }

  Future<List<Map<String, dynamic>>> serviceRecords({required String actor,required String company,required String vehicle}) => _listForVehicle(actor,company,vehicle,'service');
  Future<List<Map<String, dynamic>>> expenseRecords({required String actor,required String company,required String vehicle}) => _listForVehicle(actor,company,vehicle,'expense');

  Future<Map<String,dynamic>> createService({required String actor,required String company,required String vehicle,required String operation,required int vehicleVersion,required Map<String,dynamic> input}) => _createRecord(actor,company,vehicle,operation,vehicleVersion,input,'service');
  Future<Map<String,dynamic>> createExpense({required String actor,required String company,required String vehicle,required String operation,required int vehicleVersion,required Map<String,dynamic> input}) => _createRecord(actor,company,vehicle,operation,vehicleVersion,input,'expense');

  Future<Map<String,dynamic>> _createRecord(String actor,String company,String vehicle,String operation,int vehicleVersion,Map<String,dynamic> input,String kind) async {
    final scope=await _vehicleScope(actor,company,vehicle);
    return operations.apply(actor:actor,company:company,operation:operation,permission:'fleet.manage',
      scopeBranches:scope==null?null:[scope],scopePermissions:const ['fleet.manage'],
      canonicalInput:jsonEncode(['fleet.$kind.create',vehicle,vehicleVersion,input]),mutate:(tx) async {
        await _lockVehicle(tx,company,vehicle,scope,vehicleVersion,requireActive:false);
        await _validateAttachments(tx,company,scope,List<String>.from(input['attachment_refs'] as List));
        final id=_uuid();
        late final Map<String,dynamic> record;
        if(kind=='service') {
          final row=(await tx.execute(Sql.named('''
            INSERT INTO hr.fleet_service_record(id,company_id,branch_id,vehicle_id,service_type,status,
              scheduled_on,completed_on,due_on,vendor,reference,odometer_km,cost,currency,note,attachment_refs,corrects_record_id,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@vehicle AS uuid),
              @type,@status,CAST(@scheduled AS date),CAST(@completed AS date),CAST(@due AS date),@vendor,
              @reference,CAST(@odometer AS bigint),CAST(@cost AS numeric),@currency,@note,CAST(@attachments AS uuid[]),CAST(@corrects AS uuid),CAST(@actor AS uuid))
            RETURNING id::text,vehicle_id::text,service_type,status,scheduled_on::text,completed_on::text,
              due_on::text,vendor,reference,odometer_km,cost::text,currency,note,attachment_refs,corrects_record_id::text,
              version,created_at::text
          '''),parameters:{'id':id,'company':company,'branch':scope,'vehicle':vehicle,'type':input['service_type'],
            'status':input['status'],'scheduled':input['scheduled_on'],'completed':input['completed_on'],
            'due':input['due_on'],'vendor':input['vendor'],'reference':input['reference'],
            'odometer':input['odometer_km'],'cost':input['cost'],'currency':input['currency'],
            'note':input['note'],'attachments':input['attachment_refs'],'corrects':input['corrects_record_id'],'actor':actor})).single;
          record=_service(row);
          record['cost']=input['cost'];
        } else {
          final row=(await tx.execute(Sql.named('''
            INSERT INTO hr.fleet_expense_record(id,company_id,branch_id,vehicle_id,expense_type,occurred_on,
              vendor,reference,odometer_km,amount,currency,note,attachment_refs,corrects_record_id,created_by)
            VALUES(CAST(@id AS uuid),CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@vehicle AS uuid),
              @type,CAST(@occurred AS date),@vendor,@reference,CAST(@odometer AS bigint),CAST(@amount AS numeric),
              @currency,@note,CAST(@attachments AS uuid[]),CAST(@corrects AS uuid),CAST(@actor AS uuid))
            RETURNING id::text,vehicle_id::text,expense_type,occurred_on::text,vendor,reference,
              odometer_km,amount::text,currency,note,attachment_refs,corrects_record_id::text,version,created_at::text
          '''),parameters:{'id':id,'company':company,'branch':scope,'vehicle':vehicle,'type':input['expense_type'],
            'occurred':input['occurred_on'],'vendor':input['vendor'],'reference':input['reference'],
            'odometer':input['odometer_km'],'amount':input['amount'],'currency':input['currency'],
            'note':input['note'],'attachments':input['attachment_refs'],'corrects':input['corrects_record_id'],'actor':actor})).single;
          record=_expense(row);
          record['amount']=input['amount'];
        }
        await _event(tx,actor,company,scope,'${kind}_record',id,'created',1,{});
        return {kind=='service'?'service_record':'expense_record':record};
      });
  }

  Future<List<Map<String,dynamic>>> history({required String actor,required String company,required String vehicle}) async {
    final branch=await _vehicleScope(actor,company,vehicle);
    return pool.runTx((tx) async {
      await _actor(tx,actor);
      if(branch==null) await _scope(tx,company,null,'fleet.read');
      else {
        try {
          await _scope(tx,company,branch,'fleet.read');
        } on OperationDenied {
          await _scope(tx,company,null,'fleet.review');
        }
      }
      final rows=await tx.execute(Sql.named('''
        SELECT id,resource_type,resource_id::text,action,version,details::text,user_id::text,occurred_at::text
        FROM hr.fleet_vehicle_history(CAST(@company AS uuid),CAST(@vehicle AS uuid))
        ORDER BY occurred_at,id
      '''),parameters:{'company':company,'vehicle':vehicle});
      return [for(final row in rows){'id':row[0],'resource_type':row[1],'resource_id':row[2],
        'action':row[3],'version':row[4],'details':jsonDecode(row[5] as String),'user_id':row[6],'occurred_at':row[7]}];
    });
  }

  Future<Map<String,dynamic>> report({required String actor,required String company,String? branch,String? from,String? to}) => pool.runTx((tx) async {
    await _actor(tx,actor);
    if(branch==null) await _scope(tx,company,null,'fleet.read');
    else await _scopeAny(tx,company,branch,const ['fleet.read','fleet.review']);
    final rows=await tx.execute(Sql.named('''
      SELECT vehicle_id::text,status,odometer_km,alerts
      FROM hr.fleet_vehicle_report(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@from AS date),CAST(@to AS date))
    '''),parameters:{'company':company,'branch':branch,'from':from,'to':to});
    final totals=await tx.execute(Sql.named('''
      SELECT currency,service_cost,expense_cost,vehicle_count
      FROM hr.fleet_currency_summary(CAST(@company AS uuid),CAST(@branch AS uuid),CAST(@from AS date),CAST(@to AS date))
    '''),parameters:{'company':company,'branch':branch,'from':from,'to':to});
    return {'vehicles':[for(final row in rows){'vehicle_id':row[0],'status':row[1],'odometer_km':row[2],'alerts':row[3]}],
      'currencies':[for(final row in totals){'currency':row[0],'service_cost':row[1],'expense_cost':row[2],'vehicle_count':row[3]}]};
  });

  Future<List<Map<String,dynamic>>> _listForVehicle(String actor,String company,String vehicle,String kind) async {
    final branch=await _vehicleScope(actor,company,vehicle);
    return pool.runTx((tx) async {
      await _actor(tx,actor);
      await _scope(tx,company,branch,'fleet.read');
      if(kind=='assignment') {
        final rows=await tx.execute(Sql.named('''
          SELECT a.id::text,a.vehicle_id::text,a.employee_id::text,a.assigned_on::text,a.expected_return_on::text,
            a.returned_on::text,a.odometer_start_km,a.odometer_end_km,a.condition_on_return,a.note,a.status,a.version,a.created_at::text,
            CASE WHEN hr.fleet_scope_access(CAST(@company AS uuid),a.branch_id,'employee.read_sensitive') THEN
              (SELECT e.employee_no FROM hr.employee e WHERE e.company_id=a.company_id AND e.id=a.employee_id) ELSE NULL END
          FROM hr.fleet_assignment a WHERE a.company_id=CAST(@company AS uuid) AND a.vehicle_id=CAST(@vehicle AS uuid)
          ORDER BY a.assigned_on DESC,a.created_at DESC LIMIT 300
        '''),parameters:{'company':company,'vehicle':vehicle});
        return [for(final row in rows)_assignment(row,employeeLabel:row[13] as String?)];
      }
      if(kind=='service') {
        final rows=await tx.execute(Sql.named('''SELECT id::text,vehicle_id::text,service_type,status,scheduled_on::text,completed_on::text,due_on::text,vendor,reference,odometer_km,cost::text,currency,note,attachment_refs,corrects_record_id::text,version,created_at::text FROM hr.fleet_service_record WHERE company_id=CAST(@company AS uuid) AND vehicle_id=CAST(@vehicle AS uuid) ORDER BY scheduled_on DESC,id LIMIT 300'''),parameters:{'company':company,'vehicle':vehicle});
        return [for(final row in rows)_service(row)];
      }
      final rows=await tx.execute(Sql.named('''SELECT id::text,vehicle_id::text,expense_type,occurred_on::text,vendor,reference,odometer_km,amount::text,currency,note,attachment_refs,corrects_record_id::text,version,created_at::text FROM hr.fleet_expense_record WHERE company_id=CAST(@company AS uuid) AND vehicle_id=CAST(@vehicle AS uuid) ORDER BY occurred_on DESC,id LIMIT 300'''),parameters:{'company':company,'vehicle':vehicle});
      return [for(final row in rows)_expense(row)];
    });
  }

  Future<String?> _vehicleScope(String actor,String company,String vehicle) async => pool.runTx((tx) async {
    await _actor(tx,actor);
    final rows=await tx.execute(Sql.named('SELECT branch_id::text,accessible FROM hr.fleet_vehicle_scope(CAST(@company AS uuid),CAST(@id AS uuid))'),parameters:{'company':company,'id':vehicle});
    if(rows.isEmpty) throw const FleetMissing();
    if(rows.single[1]!=true) throw const OperationDenied();
    return rows.single[0] as String?;
  });
  Future<String?> _assignmentScope(String actor,String company,String assignment) async => pool.runTx((tx) async {
    await _actor(tx,actor); final rows=await tx.execute(Sql.named('SELECT branch_id::text FROM hr.fleet_assignment WHERE company_id=CAST(@company AS uuid) AND id=CAST(@id AS uuid)'),parameters:{'company':company,'id':assignment});
    if(rows.isEmpty) throw const FleetMissing(); return rows.single[0] as String?;
  });
  Future<void> _scope(Session tx,String company,String? branch,String permission) async {
    final rows=await tx.execute(Sql.named('SELECT hr.fleet_scope_access(CAST(@company AS uuid),CAST(@branch AS uuid),@permission)'),parameters:{'company':company,'branch':branch,'permission':permission});
    if(rows.single[0]!=true) throw const OperationDenied();
  }
  Future<void> _scopeAny(Session tx,String company,String? branch,List<String> permissions) async {
    for(final permission in permissions){
      final rows=await tx.execute(Sql.named('SELECT hr.fleet_scope_access(CAST(@company AS uuid),CAST(@branch AS uuid),@permission)'),parameters:{'company':company,'branch':branch,'permission':permission});
      if(rows.single[0]==true) return;
    }
    throw const OperationDenied();
  }
  Future<void> _validateAttachments(Session tx,String company,String? branch,List<String> refs) async {
    if(refs.isEmpty) return;
    await _scope(tx,company,branch,'employee.read_sensitive');
    final rows=await tx.execute(Sql.named('''
      SELECT d.id::text,d.employee_id::text FROM hr.employee_document d
      WHERE d.company_id=CAST(@company AS uuid) AND d.id=ANY(CAST(@ids AS uuid[]))
        AND d.archived_at IS NULL
    '''),parameters:{'company':company,'ids':refs});
    if(rows.length!=refs.toSet().length) throw const OperationConflict();
    if(branch!=null){
      for(final row in rows){
        final employeeBranch=await tx.execute(Sql.named('''
          SELECT branch_id::text FROM hr.lock_authorized_employee(
            CAST(@company AS uuid),CAST(@employee AS uuid),ARRAY['employee.read_sensitive']::text[])
        '''),parameters:{'company':company,'employee':row[1]});
        if(employeeBranch.isEmpty||employeeBranch.single[0]!=branch) throw const OperationConflict();
      }
    }
  }
  Future<void> _lockVehicle(Session tx,String company,String vehicle,String? branch,int version,{required bool requireActive}) async {
    final rows=await tx.execute(Sql.named('''
      SELECT status,version FROM hr.fleet_vehicle WHERE company_id=CAST(@company AS uuid)
        AND id=CAST(@vehicle AS uuid) AND branch_id IS NOT DISTINCT FROM CAST(@branch AS uuid) FOR UPDATE
    '''),parameters:{'company':company,'vehicle':vehicle,'branch':branch});
    if(rows.isEmpty || rows.single[1]!=version || (requireActive && rows.single[0]!='active')) throw const FleetConflict();
  }
  Future<void> _actor(Session tx,String actor) async {
    await tx.execute(Sql.named("SELECT set_config('hr.actor_id',@actor,true)"),parameters:{'actor':actor});
  }
  Future<void> _event(Session tx,String actor,String company,String? branch,String type,String id,String action,int version,Map<String,dynamic> details,{Map<String,dynamic>? auditDetails}) async {
    await tx.execute(Sql.named('INSERT INTO hr.fleet_event(company_id,branch_id,resource_type,resource_id,action,version,details,user_id) VALUES(CAST(@company AS uuid),CAST(@branch AS uuid),@type,CAST(@id AS uuid),@action,@version,CAST(@details AS jsonb),CAST(@actor AS uuid))'),parameters:{'company':company,'branch':branch,'type':type,'id':id,'action':action,'version':version,'details':jsonEncode(details),'actor':actor});
    await tx.execute(Sql.named('INSERT INTO hr.audit_event(company_id,user_id,action,resource_id,details) VALUES(CAST(@company AS uuid),CAST(@actor AS uuid),@action,CAST(@id AS uuid),CAST(@details AS jsonb))'),parameters:{'company':company,'actor':actor,'action':'fleet.$type.$action','id':id,'details':jsonEncode({'version':version,...(auditDetails ?? details)})});
  }
  String _uuid(){final random=Random.secure();final bytes=List<int>.generate(16,(_)=>random.nextInt(256));bytes[6]=(bytes[6]&0x0f)|0x40;bytes[8]=(bytes[8]&0x3f)|0x80;final hex=bytes.map((b)=>b.toRadixString(16).padLeft(2,'0')).join();return '${hex.substring(0,8)}-${hex.substring(8,12)}-${hex.substring(12,16)}-${hex.substring(16,20)}-${hex.substring(20)}';}
  Map<String,dynamic> _vehicle(List<dynamic> r)=>{'id':r[0],'company_id':r[1],'branch_id':r[2],'vehicle_type':r[3],'make':r[4],'model':r[5],'year':r[6],'vin':r[7],'plate':r[8],'status':r[9],'odometer_km':r[10],'acquired_on':r[11],'license_expires_on':r[12],'insurance_expires_on':r[13],'version':r[14],'created_at':r[15],'updated_at':r[16]};
  Map<String,dynamic> _assignment(List<dynamic> r,{required String? employeeLabel})=>{'id':r[0],'vehicle_id':r[1],'employee_id':r[2],'employee_label':employeeLabel,'assigned_on':r[3],'expected_return_on':r[4],'returned_on':r[5],'odometer_start_km':r[6],'odometer_end_km':r[7],'condition_on_return':r[8],'note':r[9],'status':r[10],'version':r[11],'created_at':r[12]};
  Map<String,dynamic> _service(List<dynamic> r)=>{'id':r[0],'vehicle_id':r[1],'service_type':r[2],'status':r[3],'scheduled_on':r[4],'completed_on':r[5],'due_on':r[6],'vendor':r[7],'reference':r[8],'odometer_km':r[9],'cost':r[10],'currency':r[11],'note':r[12],'attachment_refs':List<String>.from(r[13] as List),'corrects_record_id':r[14],'version':r[15],'created_at':r[16]};
  Map<String,dynamic> _expense(List<dynamic> r)=>{'id':r[0],'vehicle_id':r[1],'expense_type':r[2],'occurred_on':r[3],'vendor':r[4],'reference':r[5],'odometer_km':r[6],'amount':r[7],'currency':r[8],'note':r[9],'attachment_refs':List<String>.from(r[10] as List),'corrects_record_id':r[11],'version':r[12],'created_at':r[13]};
}

final class FleetMissing implements Exception { const FleetMissing(); }
final class FleetConflict implements Exception { const FleetConflict(); }
