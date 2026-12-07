import 'dart:io';

import 'package:test/test.dart';

String _section(String source, String start, String end) {
  final first = source.indexOf(start);
  expect(first, isNonNegative, reason: 'missing source start: $start');
  final last = source.indexOf(end, first + start.length);
  expect(last, greaterThan(first), reason: 'missing source boundary: $end');
  return source.substring(first, last);
}

void _expectBefore(String source, String before, String after) {
  final first = source.indexOf(before);
  final last = source.indexOf(after, first + before.length);
  expect(first, isNonNegative, reason: 'missing source token: $before');
  expect(last, greaterThan(first), reason: '$after must follow $before');
}

void main() {
  final workflow =
      File('lib/src/data/recruitment_offer_workflow.dart').readAsStringSync();
  final list = _section(
    workflow,
    'Future<Map<String,dynamic>> list({',
    'Future<Map<String,dynamic>> create({',
  );
  final transition = _section(
    workflow,
    'Future<Map<String,dynamic>> _transition({',
    'Future<List<String>?> _requestBranches(',
  );

  test('approval capability is per offer, scoped, pending, and excludes creator', () {
    expect(list, contains("final canApprove = capabilityRows.single[1] == true;"));
    expect(list, contains("item.remove('created_by')"));
    expect(list, contains("item['can_approve'] = canApprove &&"));
    expect(list, contains("item['status'] == 'pending_approval' && createdBy != actor"));
  });

  test('approval mutation fails closed for creator before the update', () {
    expect(transition, contains("permission:'recruitment.offer.approve'"));
    expect(transition, contains('created_by::text FROM hr.recruitment_offer'));
    expect(transition, contains("if(to=='approved' && current.single[2]==actor)"));
    expect(transition, contains('throw const OperationDenied();'));
    _expectBefore(
      transition,
      "if(to=='approved' && current.single[2]==actor)",
      'UPDATE hr.recruitment_offer',
    );
  });
}
