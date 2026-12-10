import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/recruitment_offer_workflow.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class RecruitmentOfferWorkflowRequest {
  RecruitmentOfferWorkflowRequest(this.store,this.workflow);

  final Store store;
  final RecruitmentOfferWorkflow workflow;

  static final _route=RegExp(
    '^/v1/companies/($directoryUuid)/recruitment/requests'
    '/($directoryUuid)/offers(?:/($directoryUuid)(?:/'
    '(submit|approve|send|accept|reject|expire))?)?$',
    caseSensitive:false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match=_route.matchAsPrefix(request.uri.path);
    if(match==null || match.end!=request.uri.path.length) return false;
    final company=match.group(1)!.toLowerCase();
    final requestId=match.group(2)!.toLowerCase();
    final offer=match.group(3)?.toLowerCase();
    final action=match.group(4)?.toLowerCase();
    final token=bearerToken(request);
    final actor=token==null ? null : await store.sessionUser(token);
    if(actor==null) {
      jsonReply(request.response,401,{'error':'unauthorized'});
      return true;
    }
    try {
      _noQuery(request);
      if(offer==null && action==null && request.method=='GET') {
        jsonReply(request.response,200,await workflow.list(
          actor:actor,company:company,request:requestId,
        ));
        return true;
      }
      if(offer==null && action==null && request.method=='POST') {
        final fields=_createFields(await _body(request));
        jsonReply(request.response,201,await workflow.create(
          actor:actor,company:company,request:requestId,
          invitation:fields['invitation_id'] as String,
          salaryAmount:fields['salary_amount'] as String,
          salaryCurrency:fields['salary_currency'] as String,
          payPeriod:fields['pay_period'] as String,
          expectedStartDate:fields['expected_start_date'] as String,
          expiresAt:fields['expires_at'] as String,
          operation:operationId(request),
        ));
        return true;
      }
      if(offer!=null && action==null && request.method=='PATCH') {
        final fields=_editFields(await _body(request));
        jsonReply(request.response,200,await workflow.updateDraft(
          actor:actor,company:company,request:requestId,offer:offer,
          version:expectedVersion(request),
          salaryAmount:fields['salary_amount'] as String,
          salaryCurrency:fields['salary_currency'] as String,
          payPeriod:fields['pay_period'] as String,
          expectedStartDate:fields['expected_start_date'] as String,
          expiresAt:fields['expires_at'] as String,
          operation:operationId(request),
        ));
        return true;
      }
      if(offer!=null && action!=null && request.method=='POST') {
        await _emptyBody(request);
        final version=expectedVersion(request);
        final operation=operationId(request);
        if({'send','accept','reject','expire'}.contains(action) &&
            !await workflow.lifecycleEnabled()) {
          jsonReply(request.response,409,{
            'error':'offer_lifecycle_disabled',
          });
          return true;
        }
        switch(action) {
          case 'submit':
            jsonReply(request.response,200,await workflow.submit(
              actor:actor,company:company,request:requestId,offer:offer,
              version:version,operation:operation,
            ));
            break;
          case 'approve':
            jsonReply(request.response,200,await workflow.approve(
              actor:actor,company:company,request:requestId,offer:offer,
              version:version,operation:operation,
            ));
            break;
          case 'send':
            jsonReply(request.response,200,await workflow.sendOffer(
              actor:actor,company:company,request:requestId,offer:offer,
              version:version,operation:operation,
            ));
            break;
          case 'expire':
            jsonReply(request.response,200,await workflow.expireOffer(
              actor:actor,company:company,request:requestId,offer:offer,
              version:version,operation:operation,
            ));
            break;
          case 'accept' || 'reject':
            // A staff session is not proof that the candidate is the offer
            // recipient. Keep candidate responses disabled until that
            // identity contract and the legal gate are approved.
            jsonReply(request.response,409,{
              'error':'offer_lifecycle_disabled',
            });
            break;
          default:
            jsonReply(request.response,405,{'error':'method_not_allowed'});
            break;
        }
        return true;
      }
      jsonReply(request.response,405,{'error':'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response,403,{'error':'forbidden'});
    } on OperationConflict {
      jsonReply(request.response,409,{'error':'recruitment_offer_conflict'});
    } on FormatException {
      jsonReply(request.response,400,{'error':'invalid_recruitment_offer'});
    } on ServerException catch(error) {
      if(error.code=='P0409' &&
          error.message.contains('offer_lifecycle_disabled')) {
        jsonReply(request.response,409,{'error':'offer_lifecycle_disabled'});
      } else {
        switch(error.code) {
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
    }
    return true;
  }

  Map<String,dynamic> _createFields(Map<String,dynamic> body) {
    const allowed={'invitation_id','salary_amount','salary_currency',
      'pay_period','expected_start_date','expires_at'};
    if(body.keys.toSet().difference(allowed).isNotEmpty ||
        body.keys.toSet().length!=allowed.length) {
      throw const FormatException('Invalid offer creation fields.');
    }
    final invitation=_uuid(body['invitation_id']);
    final amount=_amount(body['salary_amount']);
    final currency=_currency(body['salary_currency']);
    final period=_period(body['pay_period']);
    final start=_date(body['expected_start_date']);
    final expiry=_expiry(body['expires_at']);
    return {'invitation_id':invitation,'salary_amount':amount,
      'salary_currency':currency,'pay_period':period,
      'expected_start_date':start,'expires_at':expiry};
  }

  Map<String,dynamic> _editFields(Map<String,dynamic> body) {
    const allowed={'salary_amount','salary_currency','pay_period',
      'expected_start_date','expires_at'};
    if(body.keys.toSet().difference(allowed).isNotEmpty ||
        body.keys.toSet().length!=allowed.length) {
      throw const FormatException('Invalid offer update fields.');
    }
    return {
      'salary_amount':_amount(body['salary_amount']),
      'salary_currency':_currency(body['salary_currency']),
      'pay_period':_period(body['pay_period']),
      'expected_start_date':_date(body['expected_start_date']),
      'expires_at':_expiry(body['expires_at']),
    };
  }

  String _uuid(Object? value) {
    if(value is! String ||
        !RegExp('^$directoryUuid$',caseSensitive:false).hasMatch(value)) {
      throw const FormatException('Invalid invitation ID.');
    }
    return value.toLowerCase();
  }

  String _amount(Object? value) {
    if(value is! String ||
        !RegExp(r'^(0|[1-9][0-9]{0,15})(\.[0-9]{1,4})?$').hasMatch(value)) {
      throw const FormatException('Salary must be a decimal string.');
    }
    return value;
  }

  String _currency(Object? value) {
    if(value is! String || !{'USD','LBP'}.contains(value)) {
      throw const FormatException('Unsupported salary currency.');
    }
    return value;
  }

  String _period(Object? value) {
    if(value is! String || !{'monthly','daily','hourly'}.contains(value)) {
      throw const FormatException('Unsupported pay period.');
    }
    return value;
  }

  String _date(Object? value) {
    if(value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw const FormatException('Expected ISO calendar date.');
    }
    final parsed=DateTime.tryParse(value);
    if(parsed==null || parsed.toIso8601String().substring(0,10)!=value) {
      throw const FormatException('Invalid calendar date.');
    }
    return value;
  }

  String _expiry(Object? value) {
    if(value is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$')
          .hasMatch(value)) {
      throw const FormatException('Expiry must be an ISO timestamp with timezone.');
    }
    final parsed=DateTime.tryParse(value)?.toUtc();
    if(parsed==null || !parsed.isAfter(DateTime.now().toUtc())) {
      throw const FormatException('Expiry must be in the future.');
    }
    return parsed.toIso8601String();
  }

  Future<Map<String,dynamic>> _body(HttpRequest request) async {
    if(request.headers.contentType?.mimeType!='application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes=<int>[];
    await request.timeout(const Duration(seconds:5)).forEach((chunk) {
      if(bytes.length+chunk.length>8192) {
        throw const FormatException('Offer request is too large.');
      }
      bytes.addAll(chunk);
    });
    final value=jsonDecode(utf8.decode(bytes));
    if(value is! Map<String,dynamic>) {
      throw const FormatException('Offer object is required.');
    }
    return value;
  }

  Future<void> _emptyBody(HttpRequest request) async {
    var hasBytes=false;
    await request.timeout(const Duration(seconds:5)).forEach((chunk) {
      if(chunk.isNotEmpty) hasBytes=true;
    });
    if(hasBytes) throw const FormatException('Body must be empty.');
  }

  void _noQuery(HttpRequest request) {
    if(request.uri.hasQuery) throw const FormatException('Query unsupported.');
  }
}
