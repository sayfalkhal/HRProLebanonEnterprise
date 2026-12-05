import 'dart:io';

import 'package:test/test.dart';

String section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  if (startAt < 0) throw StateError('Missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  if (endAt < 0) throw StateError('Missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final request = File('lib/src/infrastructure/fleet_request.dart')
      .readAsStringSync();

  group('F47 fleet scalar query source coverage (NOT RUN)', () {
    test('shared scalar parser rejects unknown and repeated query keys', () {
      final parser = section(
        request,
        'Map<String,String> _scalarQuery(',
        'void _keys(',
      );
      expect(parser, contains('request.uri.queryParametersAll'));
      expect(parser, contains('query.keys.any((key)=>!allowed.contains(key))'));
      expect(parser, contains('query.values.any((values)=>values.length!=1)'));
      expect(parser, contains('throw const FormatException()'));
      expect(parser, contains('entry.value.single'));
    });

    test('vehicle list rejects repeated branch_id/status and unknown filters', () {
      final vehicles = section(
        request,
        "if (request.method=='GET' && isVehicles && vehicleId==null) {",
        "if (request.method=='POST' && isVehicles && vehicleId==null) {",
      );
      expect(vehicles, contains("_scalarQuery(request,const {'branch_id','status'})"));
      expect(vehicles, contains("query['branch_id']"));
      expect(vehicles, contains("query['status']"));
      expect(vehicles, contains('branch:branch,status:status'));
      expect(vehicles, isNot(contains('request.uri.queryParameters')));
    });

    test('report summary rejects repeated from/to/branch_id and unknown filters', () {
      final report = section(
        request,
        "if (request.method=='GET' && isReport) {",
        "if (request.method=='GET' && isVehicles && vehicleId==null) {",
      );
      expect(report, contains("_scalarQuery(request,const {'from','to','branch_id'})"));
      expect(report, contains("query['from']"));
      expect(report, contains("query['to']"));
      expect(report, contains("query['branch_id']"));
      expect(report, contains('branch:branch,from:from,to:to'));
      expect(report, isNot(contains('request.uri.queryParameters')));
    });

    test('capabilities permits an omitted or single branch_id only', () {
      final capabilities = section(
        request,
        "if (request.method=='GET' && isCapabilities) {",
        "if (request.method=='GET' && isReport) {",
      );
      expect(capabilities, contains("_scalarQuery(request,const {'branch_id'})"));
      expect(capabilities, contains("final rawBranch=query['branch_id']"));
      expect(capabilities, contains("rawBranch==null?null:_uuid(rawBranch,'branch_id')"));
      expect(capabilities, contains('branch:branch'));
      expect(capabilities, isNot(contains('branch_id:request.uri.queryParameters')));
    });

    test('all fleet list/report GET paths use scalar parsing before dispatch', () {
      expect(request, contains('if (match == null || match.end != request.uri.path.length) return false;'));
      expect(request, contains("_scalarQuery(request,const {'branch_id'})"));
      expect(request, contains("_scalarQuery(request,const {'from','to','branch_id'})"));
      expect(request, contains("_scalarQuery(request,const {'branch_id','status'})"));
      expect(request, contains('request.uri.queryParametersAll'));
      expect(request, isNot(contains("queryParameters['status']")));
    });
  });
}
