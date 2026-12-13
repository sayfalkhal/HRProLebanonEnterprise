import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../data/expense_claims.dart';
import '../data/expense_claim_workflow.dart';
import '../data/expense_claim_limits.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class ExpenseClaimRequest {
  ExpenseClaimRequest(this.store, this.claims)
    : workflow = ExpenseClaimWorkflow(claims),
      limits = ExpenseClaimLimits(claims.pool);

  final Store store;
  final ExpenseClaims claims;
  final ExpenseClaimWorkflow workflow;
  final ExpenseClaimLimits limits;

  static final _mineRoute = RegExp(
    '^/v1/companies/($directoryUuid)/my-expense-claims'
    '(?:/($directoryUuid)(?:/(revisions|withdraw|submit|resubmit|corrections))?)?$',
    caseSensitive: false,
  );
  static final _mineChoicesRoute = RegExp(
    '^/v1/companies/($directoryUuid)/my-expense-claim-choices$',
    caseSensitive: false,
  );

  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/employees/($directoryUuid)'
    '/expense-claims(?:/($directoryUuid)(?:/(revisions|withdraw|submit|review|resubmit|corrections))?)?$',
    caseSensitive: false,
  );
  static final _queueRoute = RegExp(
    '^/v1/companies/($directoryUuid)/expense-claim-review-queue$',
    caseSensitive: false,
  );
  static final _configurationRoute = RegExp(
    '^/v1/companies/($directoryUuid)/'
    '(expense-claim-categories|expense-claim-currencies|expense-claim-review-policy|expense-claim-limits)'
    '(?:/([a-zA-Z0-9-]{1,80}))?$',
    caseSensitive: false,
  );
  static final _datePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final _uuidPattern = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false,
  );
  static final _amountPattern = RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$');
  static final _currencyPattern = RegExp(r'^[A-Z]{3}$');
  static final _currencyPathPattern = RegExp(r'^[A-Z]{3}$');

  Future<bool> handle(HttpRequest request) async {
    final mineChoicesMatch = _mineChoicesRoute.matchAsPrefix(request.uri.path);
    final mineMatch = _mineRoute.matchAsPrefix(request.uri.path);
    final match = _route.matchAsPrefix(request.uri.path);
    final configMatch = _configurationRoute.matchAsPrefix(request.uri.path);
    final queueMatch = _queueRoute.matchAsPrefix(request.uri.path);
    final mineChoicesRouteMatch = mineChoicesMatch != null &&
        mineChoicesMatch.end == request.uri.path.length
        ? mineChoicesMatch : null;
    final mineRouteMatch = mineMatch != null && mineMatch.end == request.uri.path.length
        ? mineMatch : null;
    final routeMatch = match != null && match.end == request.uri.path.length
        ? match : null;
    final configRouteMatch = configMatch != null && configMatch.end == request.uri.path.length
        ? configMatch : null;
    final queueRouteMatch = queueMatch != null && queueMatch.end == request.uri.path.length
        ? queueMatch : null;
    if (routeMatch == null && configRouteMatch == null && queueRouteMatch == null &&
        mineRouteMatch == null && mineChoicesRouteMatch == null) return false;
    final company = (routeMatch?.group(1) ?? configRouteMatch?.group(1) ??
      queueRouteMatch?.group(1) ?? mineRouteMatch?.group(1) ??
      mineChoicesRouteMatch!.group(1)!).toLowerCase();
    final employee = routeMatch?.group(2)?.toLowerCase();
    final claim = routeMatch?.group(3)?.toLowerCase();
    final action = routeMatch?.group(4);
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (mineChoicesRouteMatch != null) {
        if (request.method != 'GET') return _methodNotAllowed(request);
        if (request.uri.queryParameters.isNotEmpty) {
          throw const FormatException('Unexpected self-service expense choice query');
        }
        jsonReply(request.response, 200, await workflow.selfChoices(
          actor: actor, company: company,
        ));
        return true;
      }
      if (mineRouteMatch != null) {
        return await _handleMine(request, actor, company, mineRouteMatch);
      }
      if (configRouteMatch != null) {
        return await _handleConfiguration(request, actor, company, configRouteMatch);
      }
      if(queueRouteMatch!=null) {
        if(request.method!='GET') return _methodNotAllowed(request);
        final query=request.uri.queryParametersAll;
        if(query.keys.any((key)=>key!='branch_id') || (query['branch_id']?.length ?? 0)>1) {
          throw const FormatException('Invalid review queue query');
        }
        final branch=_nullableUuid(query['branch_id']?.first);
        jsonReply(request.response,200,await workflow.queue(actor:actor,company:company,branch:branch));
        return true;
      }
      if (employee == null) throw const FormatException('Employee scope required');
      if (request.uri.queryParameters.isNotEmpty) {
        throw const FormatException('Unexpected expense claim query');
      }
      if (claim == null) {
        if (request.method == 'GET') {
          final result=await claims.list(
            actor: actor,
            company: company,
            employee: employee,
          );
          final caps=await workflow.capabilities(actor:actor,company:company,employee:employee);
          if(caps['can_submit']!=true) {
            result['capabilities']['can_create_draft']=false;
            result['capabilities']['can_revise_draft']=false;
            result['capabilities']['can_withdraw_draft']=false;
          }
          (result['capabilities'] as Map<String,dynamic>).addAll(caps);
          jsonReply(request.response, 200, result);
          return true;
        }
        if (request.method != 'POST') return _methodNotAllowed(request);
        final input = await _revisionInput(request);
        final result = await claims.createDraft(
          actor: actor,
          company: company,
          employee: employee,
          employeeVersion: expectedVersion(request),
          operation: operationId(request),
          incurredOn: input.incurredOn,
          amount: input.amount,
          currency: input.currency,
          categoryId: input.categoryId,
          projectReference: input.projectReference,
          costCenterId: input.costCenterId,
          purpose: input.purpose,
        );
        jsonReply(request.response, 201, {'claim': result});
        return true;
      }
      if (action == null) {
        if (request.method != 'GET') return _methodNotAllowed(request);
        final result=await claims.detail(
          actor: actor,
          company: company,
          employee: employee,
          claim: claim,
        );
        result.addAll(await workflow.reviewHistory(actor:actor,company:company,employee:employee,claim:claim));
        final claimData=result['claim'] as Map<String,dynamic>;
        final detailCaps=await workflow.capabilities(actor:actor,company:company,employee:employee,
          status:claimData['status'] as String?,claim:claim,
          isCreator:claimData['submitted_by']==actor);
        detailCaps['can_read']=true;
        result['capabilities']=detailCaps;
        jsonReply(request.response, 200, result);
        return true;
      }
      if (request.method != 'POST') return _methodNotAllowed(request);
      if(action=='submit' || action=='resubmit') {
        await _emptyObject(request);
        final result=action=='submit'
          ? await workflow.submit(actor:actor,company:company,employee:employee,claim:claim,
              version:expectedVersion(request),operation:operationId(request))
          : await workflow.resubmit(actor:actor,company:company,employee:employee,claim:claim,
              version:expectedVersion(request),operation:operationId(request));
        jsonReply(request.response,200,{'claim':result}); return true;
      }
      if(action=='review') {
        final body=await _body(request);
        _exactKeys(body,{'decision','reason'});
        final decision=body['decision'];
        if(decision is! String || !{'approve','reject'}.contains(decision)) {
          throw const FormatException('Invalid review decision');
        }
        final reason=body['reason'];
        if(decision=='reject') {
          if(reason is! String || reason.trim().isEmpty || reason.runes.length>2000) {
            throw const FormatException('Reject reason required');
          }
        } else if(reason!=null) throw const FormatException('Approve reason must be null');
        final result=await workflow.review(actor:actor,company:company,employee:employee,claim:claim,
          version:expectedVersion(request),operation:operationId(request),decision:decision,
          reason:reason is String ? reason.trim() : null);
        jsonReply(request.response,200,{'claim':result}); return true;
      }
      if(action=='corrections') {
        final input=await _revisionInput(request);
        final result=await workflow.correct(actor:actor,company:company,employee:employee,claim:claim,
          version:expectedVersion(request),operation:operationId(request),incurredOn:input.incurredOn,
          amount:input.amount,currency:input.currency,categoryId:input.categoryId,
          projectReference:input.projectReference,costCenterId:input.costCenterId,purpose:input.purpose);
        jsonReply(request.response,200,{'claim':result}); return true;
      }
      if (action == 'revisions') {
        final input = await _revisionInput(request);
        final result = await claims.reviseDraft(
          actor: actor,
          company: company,
          employee: employee,
          claim: claim,
          expectedClaimVersion: expectedVersion(request),
          operation: operationId(request),
          incurredOn: input.incurredOn,
          amount: input.amount,
          currency: input.currency,
          categoryId: input.categoryId,
          projectReference: input.projectReference,
          costCenterId: input.costCenterId,
          purpose: input.purpose,
        );
        jsonReply(request.response, 200, {'claim': result});
        return true;
      }
      if (action == 'withdraw') {
        if (request.contentLength != 0) {
          throw const FormatException('Withdrawal body is not accepted');
        }
        final result = await claims.withdrawDraft(
          actor: actor,
          company: company,
          employee: employee,
          claim: claim,
          expectedClaimVersion: expectedVersion(request),
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'claim': result});
        return true;
      }
      jsonReply(request.response, 404, {'error': 'not_found'});
      return true;
    } on ExpenseClaimNotFound {
      jsonReply(request.response, 404, {'error': 'not_found'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'expense_claim_conflict'});
    } on ServerException catch (error) {
      switch (error.code) {
        case '42501':
          jsonReply(request.response, 403, {'error': 'forbidden'});
        case 'P0413':
          jsonReply(request.response, 422, {'error': 'expense_claim_limit_exceeded'});
        case 'P0414':
          jsonReply(request.response, 409, {'error': 'expense_claim_limit_setup_required'});
        case 'P0415':
          jsonReply(request.response, 409, {'error': 'expense_claim_limit_ambiguous'});
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'expense_claim_conflict'});
        case '23514' || '22P02' || '22007' || '22003':
          jsonReply(request.response, 400, {'error': 'invalid_expense_claim'});
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_expense_claim'});
    }
    return true;
  }

  Future<bool> _handleMine(
    HttpRequest request,
    String actor,
    String company,
    RegExpMatch match,
  ) async {
    if (request.uri.queryParameters.isNotEmpty) {
      throw const FormatException('Unexpected self-service expense claim query');
    }
    final employee = await claims.identitySubject(actor: actor, company: company);
    final claim = match.group(2)?.toLowerCase();
    final action = match.group(3)?.toLowerCase();
    if (claim == null && action == null && request.method == 'GET') {
      final result = await claims.list(
        actor: actor, company: company, employee: employee, selfService: true,
      );
      final capabilities = await workflow.capabilities(
        actor: actor, company: company, employee: employee,
        selfService: true,
      );
      (result['capabilities'] as Map<String, dynamic>).addAll(capabilities);
      jsonReply(request.response, 200, result);
      return true;
    }
    if (claim == null && action == null && request.method == 'POST') {
      final input = await _revisionInput(request);
      final result = await claims.createDraft(
        actor: actor, company: company, employee: employee,
        employeeVersion: expectedVersion(request), operation: operationId(request),
        incurredOn: input.incurredOn, amount: input.amount, currency: input.currency,
        categoryId: input.categoryId, projectReference: input.projectReference,
        costCenterId: input.costCenterId, purpose: input.purpose, selfService: true,
      );
      jsonReply(request.response, 201, {'claim': result});
      return true;
    }
    if (claim != null && action == null && request.method == 'GET') {
      final result = await claims.detail(
        actor: actor, company: company, employee: employee,
        claim: claim, selfService: true,
      );
      result.addAll(await workflow.reviewHistory(
        actor: actor, company: company, employee: employee, claim: claim,
        selfService: true,
      ));
      final isCreator = result.remove('_self_is_creator') == true;
      final claimData = result['claim'] as Map<String, dynamic>;
      final capabilities = await workflow.capabilities(
        actor: actor, company: company, employee: employee,
        status: claimData['status'] as String?, claim: claim,
        isCreator: isCreator,
        selfService: true,
      );
      capabilities['can_read'] = true;
      result['capabilities'] = capabilities;
      jsonReply(request.response, 200, result);
      return true;
    }
    if (claim == null || action == null) return _methodNotAllowed(request);
    if (request.method != 'POST') return _methodNotAllowed(request);
    if (action == 'submit' || action == 'resubmit') {
      await _emptyObject(request);
      final result = action == 'submit'
          ? await workflow.submit(
              actor: actor, company: company, employee: employee, claim: claim,
              version: expectedVersion(request), operation: operationId(request),
              selfService: true,
            )
          : await workflow.resubmit(
              actor: actor, company: company, employee: employee, claim: claim,
              version: expectedVersion(request), operation: operationId(request),
              selfService: true,
            );
      jsonReply(request.response, 200, {'claim': result});
      return true;
    }
    if (action == 'withdraw') {
      if (request.contentLength != 0) {
        throw const FormatException('Withdrawal body is not accepted');
      }
      final result = await claims.withdrawDraft(
        actor: actor, company: company, employee: employee, claim: claim,
        expectedClaimVersion: expectedVersion(request), operation: operationId(request),
        selfService: true,
      );
      jsonReply(request.response, 200, {'claim': result});
      return true;
    }
    if (action == 'revisions') {
      final input = await _revisionInput(request);
      final result = await claims.reviseDraft(
        actor: actor, company: company, employee: employee, claim: claim,
        expectedClaimVersion: expectedVersion(request), operation: operationId(request),
        incurredOn: input.incurredOn, amount: input.amount, currency: input.currency,
        categoryId: input.categoryId, projectReference: input.projectReference,
        costCenterId: input.costCenterId, purpose: input.purpose, selfService: true,
      );
      jsonReply(request.response, 200, {'claim': result});
      return true;
    }
    if (action == 'corrections') {
      final input = await _revisionInput(request);
      final result = await workflow.correct(
        actor: actor, company: company, employee: employee, claim: claim,
        version: expectedVersion(request), operation: operationId(request),
        incurredOn: input.incurredOn, amount: input.amount, currency: input.currency,
        categoryId: input.categoryId, projectReference: input.projectReference,
        costCenterId: input.costCenterId, purpose: input.purpose, selfService: true,
      );
      jsonReply(request.response, 200, {'claim': result});
      return true;
    }
    jsonReply(request.response, 404, {'error': 'not_found'});
    return true;
  }

  Future<bool> _handleConfiguration(
    HttpRequest request,String actor,String company,RegExpMatch match,
  ) async {
    final resource=match.group(2)!;
    final id=match.group(3);
    final query=request.uri.queryParametersAll;
    if(query.keys.any((key)=>key!='branch_id') ||
        (query['branch_id']?.length ?? 0)>1) {
      throw const FormatException('Invalid configuration query');
    }
    final branch=_nullableUuid(query['branch_id']?.first);
    if(id==null && request.method=='GET') {
      final result=switch(resource) {
        'expense-claim-categories'=>await workflow.categories(actor:actor,company:company,branch:branch),
        'expense-claim-currencies'=>await workflow.currencies(actor:actor,company:company,branch:branch),
        'expense-claim-limits'=>await limits.list(actor:actor,company:company,branch:branch),
        _=>await workflow.reviewPolicy(actor:actor,company:company,branch:branch),
      };
      jsonReply(request.response,200,result); return true;
    }
    if(request.method=='POST' && id==null) {
      final body=await _body(request);
      final operation=operationId(request);
      final result= switch(resource) {
        'expense-claim-categories'=>await _createCategory(actor,company,branch,operation,body),
        'expense-claim-currencies'=>await _createCurrency(actor,company,branch,operation,body),
        'expense-claim-limits'=>await _createLimit(actor,company,branch,operation,body),
        _=>await _createPolicy(actor,company,branch,operation,body),
      };
      jsonReply(request.response,201,result); return true;
    }
    if(request.method=='PATCH' && id!=null) {
      if(resource=='expense-claim-currencies') {
        if(!_currencyPathPattern.hasMatch(id)) throw const FormatException('Invalid currency code');
      } else if(resource=='expense-claim-limits') {
        if(!_uuidPattern.hasMatch(id)) throw const FormatException('Invalid limit ID');
      } else if(!_uuidPattern.hasMatch(id)) {
        throw const FormatException('Invalid configuration ID');
      }
      final version=expectedVersion(request);
      final operation=operationId(request);
      final body=await _body(request);
      final result=switch(resource) {
        'expense-claim-categories'=>await _updateCategory(actor,company,branch,id,version,operation,body),
        'expense-claim-currencies'=>await _updateCurrency(actor,company,branch,id,version,operation,body),
        'expense-claim-limits'=>await _updateLimit(actor,company,branch,id,version,operation,body),
        _=>await _updatePolicy(actor,company,branch,id,version,operation,body),
      };
      jsonReply(request.response,200,result); return true;
    }
    return _methodNotAllowed(request);
  }

  Future<Map<String,dynamic>> _createCategory(String actor,String company,String? branch,
    String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','code','label_ar','label_en','label_fr','active'});
    if(_nullableUuid(body['branch_id'])!=branch) throw const FormatException('Scope mismatch');
    return workflow.createCategory(actor:actor,company:company,operation:operation,branch:branch,
      code:_text(body['code'],80),ar:_text(body['label_ar'],200),en:_text(body['label_en'],200),
      fr:_text(body['label_fr'],200),active:_bool(body['active']));
  }

  Future<Map<String,dynamic>> _updateCategory(String actor,String company,String? branch,String id,
    int version,String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','code','label_ar','label_en','label_fr','active'});
    if(_nullableUuid(body['branch_id'])!=branch) throw const FormatException('Scope mismatch');
    return workflow.updateCategory(actor:actor,company:company,operation:operation,id:id,version:version,
      branch:branch,code:_text(body['code'],80),ar:_text(body['label_ar'],200),
      en:_text(body['label_en'],200),fr:_text(body['label_fr'],200),active:_bool(body['active']));
  }

  Future<Map<String,dynamic>> _createCurrency(String actor,String company,String? branch,
    String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','currency','active'});
    if(_nullableUuid(body['branch_id'])!=branch) throw const FormatException('Scope mismatch');
    return workflow.createCurrency(actor:actor,company:company,operation:operation,branch:branch,
      currency:_configuredCurrency(body['currency']),active:_bool(body['active']));
  }

  Future<Map<String,dynamic>> _updateCurrency(String actor,String company,String? branch,String code,
    int version,String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','currency','active'});
    if(_nullableUuid(body['branch_id'])!=branch || _configuredCurrency(body['currency'])!=code) {
      throw const FormatException('Scope or currency mismatch');
    }
    return workflow.updateCurrency(actor:actor,company:company,operation:operation,branch:branch,
      currency:code,version:version,active:_bool(body['active']));
  }

  Future<Map<String,dynamic>> _createPolicy(String actor,String company,String? branch,
    String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','reviewer_user_ids','active'});
    if(_nullableUuid(body['branch_id'])!=branch) throw const FormatException('Scope mismatch');
    return workflow.createReviewPolicy(actor:actor,company:company,operation:operation,branch:branch,
      reviewers:_uuidList(body['reviewer_user_ids']),active:_bool(body['active']));
  }

  Future<Map<String,dynamic>> _updatePolicy(String actor,String company,String? branch,String id,
    int version,String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','reviewer_user_ids','active'});
    if(_nullableUuid(body['branch_id'])!=branch) throw const FormatException('Scope mismatch');
    return workflow.updateReviewPolicy(actor:actor,company:company,operation:operation,id:id,
      branch:branch,version:version,reviewers:_uuidList(body['reviewer_user_ids']),active:_bool(body['active']));
  }

  Future<Map<String,dynamic>> _createLimit(String actor,String company,String? branch,
    String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','category_id','currency','job_title_id','effective_from',
      'effective_to','limit_kind','maximum_amount','active'});
    if(_nullableUuid(body['branch_id'])!=branch) throw const FormatException('Scope mismatch');
    final kind=_limitKind(body['limit_kind']);
    return limits.create(actor:actor,company:company,branch:branch,operation:operation,
      category:_requiredUuid(body['category_id']),currency:_configuredCurrency(body['currency']),
      jobTitle:_nullableUuid(body['job_title_id']),effectiveFrom:_configDate(body['effective_from']),
      effectiveTo:_nullableConfigDate(body['effective_to']),kind:kind,
      amount:_limitAmount(body['maximum_amount'],kind),active:_bool(body['active']));
  }

  Future<Map<String,dynamic>> _updateLimit(String actor,String company,String? branch,String id,
    int version,String operation,Map<String,dynamic> body) async {
    _exactKeys(body,{'branch_id','effective_from','effective_to','limit_kind','maximum_amount','active'});
    if(_nullableUuid(body['branch_id'])!=branch) throw const FormatException('Scope mismatch');
    final kind=_limitKind(body['limit_kind']);
    return limits.update(actor:actor,company:company,branch:branch,operation:operation,id:id,
      version:version,effectiveFrom:_configDate(body['effective_from']),
      effectiveTo:_nullableConfigDate(body['effective_to']),kind:kind,
      amount:_limitAmount(body['maximum_amount'],kind),active:_bool(body['active']));
  }

  Future<({
    String incurredOn,
    String amount,
    String currency,
    String? categoryId,
    String? projectReference,
    String? costCenterId,
    String purpose,
  })> _revisionInput(HttpRequest request) async {
    final body = await _body(request);
    const required = {'incurred_on', 'amount', 'currency', 'category_id', 'purpose'};
    const optional = {'project_reference', 'cost_center_id'};
    if (!body.keys.toSet().containsAll(required) ||
        body.keys.any((key) => !required.contains(key) && !optional.contains(key))) {
      throw const FormatException('Invalid expense draft fields');
    }
    return (
      incurredOn: _date(body['incurred_on']),
      amount: _amount(body['amount']),
      currency: _currency(body['currency']),
      categoryId: _nullableUuid(body['category_id']),
      projectReference: _projectReference(body['project_reference']),
      costCenterId: _nullableUuid(body['cost_center_id']),
      purpose: _purpose(body['purpose']),
    );
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 8192) {
        throw const FormatException('Body too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON object required');
    }
    return decoded;
  }

  Future<void> _emptyObject(HttpRequest request) async {
    final body=await _body(request);
    if(body.isNotEmpty) throw const FormatException('Empty object required');
  }

  String _date(Object? value) {
    if (value is! String || !_datePattern.hasMatch(value)) {
      throw const FormatException('Invalid incurred date');
    }
    if (int.parse(value.substring(0, 4)) < 1) {
      throw const FormatException('Invalid incurred date');
    }
    final date = DateTime.tryParse('${value}T00:00:00Z');
    if (date == null || _dateKey(date) != value) {
      throw const FormatException('Invalid incurred date');
    }
    return value;
  }

  String _amount(Object? value) {
    if (value is! String || value.length > 100 || !_amountPattern.hasMatch(value) ||
        value.replaceAll('.', '').split('').every((digit) => digit == '0')) {
      throw const FormatException('Invalid amount');
    }
    return value;
  }

  String _currency(Object? value) {
    if (value is! String || !_currencyPattern.hasMatch(value)) {
      throw const FormatException('Invalid currency');
    }
    return value;
  }

  String _configuredCurrency(Object? value) {
    if(value is! String || !_currencyPathPattern.hasMatch(value)) {
      throw const FormatException('Currency code must be uppercase');
    }
    return value;
  }

  String _limitKind(Object? value) {
    if(value is! String || !{'maximum','unlimited'}.contains(value)) {
      throw const FormatException('Invalid expense limit kind');
    }
    return value;
  }

  String? _limitAmount(Object? value,String kind) {
    if(kind=='unlimited') {
      if(value!=null) throw const FormatException('Unlimited policy has no amount');
      return null;
    }
    if(value is! String || value.length>100 ||
        !RegExp(r'^(?:0|[1-9][0-9]*)(?:\.[0-9]+)?$').hasMatch(value)) {
      throw const FormatException('Maximum amount must be a plain decimal string');
    }
    return value;
  }

  String _requiredUuid(Object? value) {
    final parsed=_nullableUuid(value);
    if(parsed==null) throw const FormatException('Reference ID required');
    return parsed;
  }

  String _configDate(Object? value) {
    if(value is! String || !_datePattern.hasMatch(value)) {
      throw const FormatException('Invalid effective date');
    }
    if(int.parse(value.substring(0, 4)) < 1) {
      throw const FormatException('Invalid effective date');
    }
    final date=DateTime.tryParse('${value}T00:00:00Z');
    if(date==null || _dateKey(date)!=value) throw const FormatException('Invalid effective date');
    return value;
  }

  String? _nullableConfigDate(Object? value) => value==null ? null : _configDate(value);

  String? _nullableUuid(Object? value) {
    if (value == null) return null;
    if (value is! String || !_uuidPattern.hasMatch(value)) {
      throw const FormatException('Invalid reference ID');
    }
    return value.toLowerCase();
  }

  void _exactKeys(Map<String,dynamic> body,Set<String> keys) {
    if(body.keys.toSet().difference(keys).isNotEmpty ||
        !body.keys.toSet().containsAll(keys)) {
      throw const FormatException('Unexpected request fields');
    }
  }

  String _text(Object? value,int maxRunes) {
    if(value is! String || value.trim().isEmpty || value.runes.length>maxRunes ||
        value.contains('\u0000')) throw const FormatException('Invalid text');
    return value.trim();
  }

  bool _bool(Object? value) {
    if(value is! bool) throw const FormatException('Boolean required');
    return value;
  }

  List<String> _uuidList(Object? value) {
    if(value is! List || value.isEmpty) throw const FormatException('Reviewer list required');
    final reviewers=<String>[];
    for(final item in value) {
      final reviewer=_nullableUuid(item);
      if(reviewer==null || reviewers.contains(reviewer)) {
        throw const FormatException('Reviewer list must contain unique IDs');
      }
      reviewers.add(reviewer);
    }
    return reviewers;
  }

  String? _projectReference(Object? value) {
    if (value == null) return null;
    if (value is! String || value.trim().isEmpty ||
        value.runes.length > 200 || value.contains('\u0000')) {
      throw const FormatException('Invalid project reference');
    }
    return value.trim();
  }

  String _purpose(Object? value) {
    if (value is! String || value.trim().isEmpty ||
        value.runes.length > 2000 || value.contains('\u0000')) {
      throw const FormatException('Invalid purpose');
    }
    return value.trim();
  }

  String _dateKey(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  bool _methodNotAllowed(HttpRequest request) {
    request.response.headers.set('allow', 'GET, POST, PATCH');
    jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    return true;
  }
}
