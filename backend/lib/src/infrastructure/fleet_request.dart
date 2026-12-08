import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/fleet.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class FleetRequest {
  FleetRequest(this.store, this.fleet);

  final Store store;
  final Fleet fleet;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/fleet(?:/capabilities|/vehicles(?:/($directoryUuid)(?:/(assignments|service-records|expense-records|history))?)?|/assignments/($directoryUuid)/return|/reports/summary)$',
    caseSensitive: false,
  );
  static const _vehicleStatuses = {'active','inactive','disposed','maintenance'};
  static const _serviceTypes = {'maintenance','repair','inspection','fuel'};
  static const _serviceStatuses = {'scheduled','completed','cancelled'};
  static const _expenseTypes = {'fuel','expense'};

  Future<bool> handle(HttpRequest request) async {
    final match = _route.matchAsPrefix(request.uri.path);
    if (match == null || match.end != request.uri.path.length) return false;
    final company = match.group(1)!.toLowerCase();
    final vehicleId = match.group(2)?.toLowerCase();
    final vehicleChild = match.group(3);
    final assignmentId = match.group(4)?.toLowerCase();
    final isVehicles = request.uri.path.contains('/vehicles');
    final isCapabilities = request.uri.path.endsWith('/fleet/capabilities');
    final isReport = request.uri.path.endsWith('/reports/summary');
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response,401,{'error':'unauthorized'});
      return true;
    }
    try {
      if (request.method=='GET' && isCapabilities) {
        final query=_scalarQuery(request,const {'branch_id'});
        final rawBranch=query['branch_id'];
        final branch=rawBranch==null?null:_uuid(rawBranch,'branch_id');
        jsonReply(request.response,200,await fleet.capabilities(
          actor:actor,company:company,branch:branch,
        ));
        return true;
      }
      if (request.method=='GET' && isReport) {
        final query=_scalarQuery(request,const {'from','to','branch_id'});
        final branch=query['branch_id']==null?null:_uuid(query['branch_id'],'branch_id');
        final from=query['from']==null?null:_date(query['from'],'from');
        final to=query['to']==null?null:_date(query['to'],'to');
        if(from!=null&&to!=null&&from.compareTo(to)>0) throw const FormatException();
        jsonReply(request.response,200,await fleet.report(actor:actor,company:company,branch:branch,from:from,to:to));
        return true;
      }
      if (request.method=='GET' && isVehicles && vehicleId==null) {
        final query=_scalarQuery(request,const {'branch_id','status'});
        final branch=query['branch_id']==null?null:_uuid(query['branch_id'],'branch_id');
        final status=query['status'];
        if(status!=null&&!_vehicleStatuses.contains(status)) throw const FormatException();
        jsonReply(request.response,200,{'vehicles':await fleet.vehicles(actor:actor,company:company,branch:branch,status:status)});
        return true;
      }
      if (request.method=='POST' && isVehicles && vehicleId==null) {
        _noQuery(request);
        final body=await _body(request);
        const allowed={'branch_id','vehicle_type','make','model','year','vin','plate','status','odometer_km','acquired_on','license_expires_on','insurance_expires_on'};
        _keys(body,allowed,required:{'vehicle_type','make','model','status','odometer_km'});
        final input=<String,dynamic>{
          'branch_id':body['branch_id']==null?null:_uuid(body['branch_id'],'branch_id'),
          'vehicle_type':_text(body['vehicle_type'],'vehicle_type',40,required:true).toLowerCase(),
          'make':_text(body['make'],'make',100,required:true),
          'model':_text(body['model'],'model',100,required:true),
          'year':_integer(body['year'],'year',minimum:1886,maximum:2200),
          'vin':_identifier(body['vin'],'vin',80), 'plate':_identifier(body['plate'],'plate',40),
          'status':_enum(body['status'],_vehicleStatuses,'status'),
          'odometer_km':_integer(body['odometer_km'],'odometer_km',minimum:0,required:true),
          'acquired_on':body['acquired_on']==null?null:_date(body['acquired_on'],'acquired_on'),
          'license_expires_on':body['license_expires_on']==null?null:_date(body['license_expires_on'],'license_expires_on'),
          'insurance_expires_on':body['insurance_expires_on']==null?null:_date(body['insurance_expires_on'],'insurance_expires_on'),
        };
        final result=await fleet.createVehicle(actor:actor,company:company,operation:operationId(request),input:input);
        jsonReply(request.response,201,result); return true;
      }
      if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild==null) {
        _noQuery(request); jsonReply(request.response,200,{'vehicle':await fleet.vehicle(actor:actor,company:company,id:vehicleId)}); return true;
      }
      if (request.method=='PATCH' && isVehicles && vehicleId!=null && vehicleChild==null) {
        _noQuery(request); final body=await _body(request);
        const allowed={'vehicle_type','make','model','year','vin','plate','status','odometer_km','acquired_on','license_expires_on','insurance_expires_on'};
        if(body.isEmpty) throw const FormatException(); _keys(body,allowed);
        final input=<String,dynamic>{};
        for(final entry in body.entries){
          input[entry.key]=switch(entry.key){
            'vehicle_type'=>_text(entry.value,entry.key,40,required:true).toLowerCase(),
            'make'=>_text(entry.value,entry.key,100,required:true),'model'=>_text(entry.value,entry.key,100,required:true),
            'year'=>_integer(entry.value,entry.key,minimum:1886,maximum:2200),
            'vin'=>_identifier(entry.value,'vin',80),'plate'=>_identifier(entry.value,'plate',40),
            'status'=>_enum(entry.value,_vehicleStatuses,'status'),
            'odometer_km'=>_integer(entry.value,entry.key,minimum:0,required:true),
            'acquired_on'=>entry.value==null?null:_date(entry.value,entry.key),
            'license_expires_on'=>entry.value==null?null:_date(entry.value,entry.key),
            'insurance_expires_on'=>entry.value==null?null:_date(entry.value,entry.key),
            _=>throw const FormatException(),
          };
        }
        jsonReply(request.response,200,await fleet.updateVehicle(actor:actor,company:company,id:vehicleId,
          version:expectedVersion(request),operation:operationId(request),input:input)); return true;
      }
      if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild=='assignments') {
        _noQuery(request); jsonReply(request.response,200,{'assignments':await fleet.assignments(actor:actor,company:company,vehicle:vehicleId)}); return true;
      }
      if (request.method=='POST' && isVehicles && vehicleId!=null && vehicleChild=='assignments') {
        _noQuery(request); final body=await _body(request);
        _keys(body,{'employee_id','assigned_on','expected_return_on','odometer_start_km'},required:{'employee_id','assigned_on','odometer_start_km'});
        final input=<String,dynamic>{'assigned_on':_date(body['assigned_on'],'assigned_on'),
          'expected_return_on':body['expected_return_on']==null?null:_date(body['expected_return_on'],'expected_return_on'),
          'odometer_start_km':_integer(body['odometer_start_km'],'odometer_start_km',minimum:0,required:true)};
        final expected=input['expected_return_on']; if(expected!=null&&(expected as String).compareTo(input['assigned_on'] as String)<0) throw const FormatException();
        jsonReply(request.response,201,await fleet.assign(actor:actor,company:company,vehicle:vehicleId,
          employee:_uuid(body['employee_id'],'employee_id'),operation:operationId(request),
          vehicleVersion:expectedVersion(request),input:input)); return true;
      }
      if (request.method=='PATCH' && assignmentId!=null) {
        _noQuery(request); final body=await _body(request);
        _keys(body,{'returned_on','odometer_end_km','condition_on_return','note'},required:{'returned_on','odometer_end_km','condition_on_return','note'});
        final input=<String,dynamic>{'returned_on':_date(body['returned_on'],'returned_on'),
          'odometer_end_km':_integer(body['odometer_end_km'],'odometer_end_km',minimum:0,required:true),
          'condition_on_return':_enum(body['condition_on_return'],{'good','damaged','needs_service'},'condition_on_return'),
          'note':_text(body['note'],'note',1000)};
        jsonReply(request.response,200,await fleet.returnAssignment(actor:actor,company:company,assignment:assignmentId,
          version:expectedVersion(request),operation:operationId(request),input:input)); return true;
      }
      if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild=='service-records') {
        _noQuery(request); jsonReply(request.response,200,{'service_records':await fleet.serviceRecords(actor:actor,company:company,vehicle:vehicleId)}); return true;
      }
      if (request.method=='POST' && isVehicles && vehicleId!=null && vehicleChild=='service-records') {
        _noQuery(request); final body=await _body(request);
        _keys(body,{'service_type','status','scheduled_on','completed_on','due_on','vendor','reference','odometer_km','cost','currency','note','attachment_refs','corrects_record_id'},required:{'service_type','status','scheduled_on','odometer_km'});
        final input=<String,dynamic>{'service_type':_enum(body['service_type'],_serviceTypes,'service_type'),
          'status':_enum(body['status'],_serviceStatuses,'status'),'scheduled_on':_date(body['scheduled_on'],'scheduled_on'),
          'completed_on':body['completed_on']==null?null:_date(body['completed_on'],'completed_on'),
          'due_on':body['due_on']==null?null:_date(body['due_on'],'due_on'),
          'vendor':_optionalText(body['vendor'],'vendor',160),'reference':_optionalText(body['reference'],'reference',160),
          'odometer_km':_integer(body['odometer_km'],'odometer_km',minimum:0,required:true),
          'cost':_decimal(body['cost'],'cost'),'currency':_currency(body['currency']),
          'note':_text(body['note'],'note',2000),'attachment_refs':_uuidList(body['attachment_refs']),
          'corrects_record_id':body['corrects_record_id']==null?null:_uuid(body['corrects_record_id'],'corrects_record_id')};
        if((input['cost']==null)!=(input['currency']==null)) throw const FormatException();
        jsonReply(request.response,201,await fleet.createService(actor:actor,company:company,vehicle:vehicleId,
          operation:operationId(request),vehicleVersion:expectedVersion(request),input:input)); return true;
      }
      if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild=='expense-records') {
        _noQuery(request); jsonReply(request.response,200,{'expense_records':await fleet.expenseRecords(actor:actor,company:company,vehicle:vehicleId)}); return true;
      }
      if (request.method=='POST' && isVehicles && vehicleId!=null && vehicleChild=='expense-records') {
        _noQuery(request); final body=await _body(request);
        _keys(body,{'expense_type','occurred_on','vendor','reference','odometer_km','amount','currency','note','attachment_refs','corrects_record_id'},required:{'expense_type','occurred_on','amount','currency'});
        final input=<String,dynamic>{'expense_type':_enum(body['expense_type'],_expenseTypes,'expense_type'),
          'occurred_on':_date(body['occurred_on'],'occurred_on'),'vendor':_optionalText(body['vendor'],'vendor',160),
          'reference':_optionalText(body['reference'],'reference',160),'odometer_km':_integer(body['odometer_km'],'odometer_km',minimum:0),
          'amount':_decimal(body['amount'],'amount',required:true),'currency':_currency(body['currency'],required:true),
          'note':_text(body['note'],'note',2000),'attachment_refs':_uuidList(body['attachment_refs']),
          'corrects_record_id':body['corrects_record_id']==null?null:_uuid(body['corrects_record_id'],'corrects_record_id')};
        jsonReply(request.response,201,await fleet.createExpense(actor:actor,company:company,vehicle:vehicleId,
          operation:operationId(request),vehicleVersion:expectedVersion(request),input:input)); return true;
      }
      if (request.method=='GET' && isVehicles && vehicleId!=null && vehicleChild=='history') {
        _noQuery(request); jsonReply(request.response,200,{'history':await fleet.history(actor:actor,company:company,vehicle:vehicleId)}); return true;
      }
      jsonReply(request.response,405,{'error':'method_not_allowed'});
    } on FormatException {
      jsonReply(request.response,400,{'error':'invalid_fleet_request'});
    } on OperationDenied {
      jsonReply(request.response,403,{'error':'forbidden'});
    } on OperationConflict {
      jsonReply(request.response,409,{'error':'fleet_conflict'});
    } on FleetMissing {
      jsonReply(request.response,404,{'error':'not_found'});
    } on FleetConflict {
      jsonReply(request.response,409,{'error':'fleet_conflict'});
    } on ServerException catch(error) {
      switch(error.code){
        case '42501': jsonReply(request.response,403,{'error':'forbidden'});
        case '23505' || '23503' || 'P0409' || '55P03' || '55000': jsonReply(request.response,409,{'error':'fleet_conflict'});
        case '23514' || '22P02' || '22007' || '22008' || '22003': jsonReply(request.response,400,{'error':'invalid_fleet_request'});
        default: rethrow;
      }
    }
    return true;
  }

  void _noQuery(HttpRequest request){if(request.uri.hasQuery) throw const FormatException();}
  Map<String,String> _scalarQuery(HttpRequest request,Set<String> allowed){
    final query=request.uri.queryParametersAll;
    if(query.keys.any((key)=>!allowed.contains(key))||query.values.any((values)=>values.length!=1)){
      throw const FormatException();
    }
    return {for(final entry in query.entries) entry.key:entry.value.single};
  }
  void _keys(Map<String,dynamic> body,Set<String> allowed,{Set<String> required=const {}}){
    if(body.keys.any((key)=>!allowed.contains(key))||required.any((key)=>!body.containsKey(key))) throw const FormatException();
  }
  Future<Map<String,dynamic>> _body(HttpRequest request) async {
    if(request.headers.contentType?.mimeType!='application/json') throw const FormatException();
    final bytes=<int>[];
    await request.timeout(const Duration(seconds:5)).forEach((chunk){if(bytes.length+chunk.length>16384) throw const FormatException();bytes.addAll(chunk);});
    final value=jsonDecode(utf8.decode(bytes));if(value is! Map<String,dynamic>) throw const FormatException();return value;
  }
  String _uuid(Object? value,String key){if(value is! String||!RegExp('^$directoryUuid$',caseSensitive:false).hasMatch(value)) throw FormatException('Invalid $key');return value.toLowerCase();}
  String _date(Object? value,String key){if(value is! String||!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) throw FormatException('Invalid $key');final parsed=DateTime.tryParse(value);if(parsed==null||parsed.toIso8601String().substring(0,10)!=value) throw FormatException('Invalid $key');return value;}
  String _text(Object? value,String key,int max,{bool required=false}){if(value==null&&!required)return '';if(value is! String||value.trim().runes.length>max||(required&&value.trim().isEmpty)||value.contains('\u0000')) throw FormatException('Invalid $key');return value.trim();}
  String? _identifier(Object? value,String key,int max){if(value==null)return null;final result=_text(value,key,max,required:true);return result.replaceAll(RegExp(r'\s+'),'').toUpperCase();}
  String? _optionalText(Object? value,String key,int max)=>value==null?null:_text(value,key,max,required:true);
  int? _integer(Object? value,String key,{int? minimum,int? maximum,bool required=false}){if(value==null&&!required)return null;if(value is! int||(minimum!=null&&value<minimum)||(maximum!=null&&value>maximum)) throw FormatException('Invalid $key');return value;}
  String? _decimal(Object? value,String key,{bool required=false}){if(value==null&&!required)return null;if(value is! String||!RegExp(r'^\d+(?:\.\d+)?$').hasMatch(value)) throw FormatException('Invalid $key');return value;}
  String? _currency(Object? value,{bool required=false}){if(value==null&&!required)return null;if(value is! String||!RegExp(r'^[A-Za-z]{3}$').hasMatch(value)) throw const FormatException('Invalid currency');return value.toUpperCase();}
  String _enum(Object? value,Set<String> values,String key){if(value is! String||!values.contains(value)) throw FormatException('Invalid $key');return value;}
  List<String> _uuidList(Object? value){if(value==null)return const [];if(value is! List||value.length>10)throw const FormatException();final refs=[for(final item in value)_uuid(item,'attachment_ref')];if(refs.toSet().length!=refs.length)throw const FormatException();return refs;}
}
