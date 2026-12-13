import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/recruitment_offers.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class RecruitmentOfferRequest {
  RecruitmentOfferRequest(this.store,this.offers);

  final Store store;
  final RecruitmentOffers offers;

  static final _route=RegExp(
    '^/v1/companies/($directoryUuid)/recruitment/requests'
    '/($directoryUuid)/offers/($directoryUuid)/actual-start$',
    caseSensitive:false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match=_route.matchAsPrefix(request.uri.path);
    if (match==null || match.end!=request.uri.path.length) return false;
    final company=match.group(1)!.toLowerCase();
    final requestId=match.group(2)!.toLowerCase();
    final offer=match.group(3)!.toLowerCase();
    final token=bearerToken(request);
    final actor=token==null ? null : await store.sessionUser(token);
    if (actor==null) {
      jsonReply(request.response,401,{'error':'unauthorized'});
      return true;
    }
    try {
      _noQuery(request);
      if (request.method!='POST') {
        jsonReply(request.response,405,{'error':'method_not_allowed'});
        return true;
      }
      final fields=await _body(request);
      final result=await offers.confirmActualStart(
        actor:actor,
        company:company,
        request:requestId,
        offer:offer,
        version:fields['version'] as int,
        employee:fields['employee_id'] as String,
        actualStartDate:fields['actual_start_date'] as String,
        operation:operationId(request),
      );
      jsonReply(request.response,200,result);
    } on OperationDenied {
      jsonReply(request.response,403,{'error':'forbidden'});
    } on OperationConflict {
      jsonReply(request.response,409,{'error':'recruitment_offer_conflict'});
    } on FormatException {
      jsonReply(request.response,400,{'error':'invalid_recruitment_offer'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response,403,{'error':'forbidden'});
        case 'P0409' || '23505':
          jsonReply(request.response,409,{'error':'recruitment_offer_conflict'});
        case '23503' || '23514' || '22P02' || '22007' || '22023' || '22003':
          jsonReply(request.response,400,{'error':'invalid_recruitment_offer'});
        default:
          rethrow;
      }
    }
    return true;
  }

  Future<Map<String,dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType!='application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes=<int>[];
    await request.timeout(const Duration(seconds:5)).forEach((chunk) {
      if (bytes.length+chunk.length>4096) {
        throw const FormatException('Offer request is too large.');
      }
      bytes.addAll(chunk);
    });
    final value=jsonDecode(utf8.decode(bytes));
    if (value is! Map<String,dynamic> ||
        value.keys.toSet().difference(
          {'version','employee_id','actual_start_date'},
        ).isNotEmpty ||
        value.keys.toSet().length!=3) {
      throw const FormatException('Expected version, employee ID and start date.');
    }
    final version=value['version'];
    final employee=value['employee_id'];
    final date=value['actual_start_date'];
    if (version is! int || version<1 || version>2147483647 ||
        employee is! String ||
        !RegExp('^$directoryUuid$',caseSensitive:false).hasMatch(employee) ||
        date is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date)) {
      throw const FormatException('Invalid offer confirmation fields.');
    }
    final parsed=DateTime.tryParse(date);
    if (parsed==null || parsed.toIso8601String().substring(0,10)!=date ||
        DateTime.utc(parsed.year,parsed.month,parsed.day)
          .isAfter(DateTime.now().toUtc())) {
      throw const FormatException('Start date must be today or earlier.');
    }
    return {
      'version':version,
      'employee_id':employee.toLowerCase(),
      'actual_start_date':date,
    };
  }

  void _noQuery(HttpRequest request) {
    if (request.uri.hasQuery) throw const FormatException('Query unsupported.');
  }
}
