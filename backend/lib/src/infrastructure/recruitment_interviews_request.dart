import 'dart:convert';
import 'dart:io';

import '../data/recruitment_interviews.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class RecruitmentInterviewsRequest {
  RecruitmentInterviewsRequest(this.store,this.interviews);

  final Store store;
  final RecruitmentInterviews interviews;

  static final _route=RegExp(
    '^/v1/companies/($directoryUuid)/recruitment/requests'
    '/($directoryUuid)/interviews(?:/($directoryUuid)'
    '(?:/(evaluators|evaluations)(?:/($directoryUuid)(?:/(submit))?)?)?)?$',
    caseSensitive:false,
  );

  Future<bool> handle(HttpRequest request) async {
    final match=_route.matchAsPrefix(request.uri.path);
    if(match==null || match.end!=request.uri.path.length) return false;

    // No interview route may read or write candidate-linked data until the
    // owner-approved legal purpose, consent, and controller gate is enabled.
    jsonReply(request.response,403,{
      'error':'recruitment_interview_legal_approval_required',
    });
    return true;
  }

  Map<String,dynamic> _scheduleFields(
    Map<String,dynamic> body,{bool includeInvitation=true}
  ) {
    final allowed=includeInvitation
      ? const {'invitation_id','starts_at','ends_at'}
      : const {'starts_at','ends_at'};
    if(body.keys.toSet().difference(allowed).isNotEmpty ||
        body.keys.toSet().length!=allowed.length) {
      throw const FormatException('Invalid schedule fields.');
    }
    final start=_timestamp(body['starts_at']);
    final end=_timestamp(body['ends_at']);
    if(!DateTime.parse(end).isAfter(DateTime.parse(start))) {
      throw const FormatException('Interview end must follow start.');
    }
    return {
      if(includeInvitation)'invitation_id':_uuid(body['invitation_id']),
      'starts_at':start,'ends_at':end,
    };
  }

  List<String> _evaluatorFields(Map<String,dynamic> body) {
    if(body.keys.toSet().difference({'evaluator_ids'}).isNotEmpty ||
        body.keys.toSet().length!=1 || body['evaluator_ids'] is! List) {
      throw const FormatException('Expected evaluator_ids.');
    }
    final values=body['evaluator_ids'] as List;
    if(values.isEmpty || values.length>100) {
      throw const FormatException('Invalid evaluator list.');
    }
    final ids=values.map(_uuid).toList();
    if(ids.toSet().length!=ids.length) {
      throw const FormatException('Evaluator IDs must be unique.');
    }
    return ids;
  }

  Map<String,dynamic> _evaluationFields(Map<String,dynamic> body) {
    if(body.keys.toSet().difference({'score','confidential_notes'}).isNotEmpty ||
        body.keys.toSet().length!=2) {
      throw const FormatException('Expected score and confidential_notes.');
    }
    final score=body['score'];
    final notes=body['confidential_notes'];
    if(score is! int || score<0 || score>100 ||
        notes is! String || notes.contains('\u0000') || notes.runes.length>8000) {
      throw const FormatException('Invalid evaluation fields.');
    }
    return {'score':score,'confidential_notes':notes};
  }

  String _uuid(Object? value) {
    if(value is! String ||
        !RegExp('^$directoryUuid$',caseSensitive:false).hasMatch(value)) {
      throw const FormatException('Invalid UUID.');
    }
    return value.toLowerCase();
  }

  String _timestamp(Object? value) {
    if(value is! String ||
        !RegExp(r'^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,6})?(?:Z|[+-]\d{2}:\d{2})$')
          .hasMatch(value)) {
      throw const FormatException('Timestamp must include an explicit timezone.');
    }
    final parsed=DateTime.tryParse(value);
    if(parsed==null || !parsed.isUtc && parsed.timeZoneOffset.inMinutes==0 &&
        !value.endsWith('Z')) {
      throw const FormatException('Invalid timestamp.');
    }
    return parsed.toUtc().toIso8601String();
  }

  Future<Map<String,dynamic>> _body(HttpRequest request) async {
    if(request.headers.contentType?.mimeType!='application/json') {
      throw const FormatException('JSON is required.');
    }
    final bytes=<int>[];
    await request.timeout(const Duration(seconds:5)).forEach((chunk) {
      if(bytes.length+chunk.length>16384) {
        throw const FormatException('Interview request is too large.');
      }
      bytes.addAll(chunk);
    });
    final value=jsonDecode(utf8.decode(bytes));
    if(value is! Map<String,dynamic>) {
      throw const FormatException('JSON object is required.');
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
