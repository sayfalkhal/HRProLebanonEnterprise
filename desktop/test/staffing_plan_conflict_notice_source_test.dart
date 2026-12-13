import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('F08 line 409 refresh retains a localized conflict notice', () {
    final source = File('lib/presentation/staffing_plan_page.dart').readAsStringSync();
    final saveLineStart = source.indexOf('Future<void> _saveLine(');
    final saveLineEnd = source.indexOf('Future<void> _archive(', saveLineStart);
    final saveLine = source.substring(saveLineStart, saveLineEnd);
    final conflictBranch = saveLine.substring(
      saveLine.indexOf('if (error is HostError && error.reason == ApiFailure.conflict)'),
    );
    final refreshCall = conflictBranch.indexOf('await _loadDetail(plan.id)');

    expect(saveLineStart, greaterThanOrEqualTo(0));
    expect(saveLineEnd, greaterThan(saveLineStart));
    expect(conflictBranch, contains('_detailNotice = error'));
    expect(conflictBranch.indexOf('_detailNotice = error'), lessThan(refreshCall));
    expect(conflictBranch, contains('_detailError = null'));
    expect(conflictBranch, isNot(contains('_detail =')));

    final loadDetailStart = source.indexOf('Future<void> _loadDetail(');
    final selectStart = source.indexOf('Future<void> _select(', loadDetailStart);
    final loadDetail = source.substring(loadDetailStart, selectStart);
    expect(loadDetail, isNot(contains('_detailNotice = null')));

    final panelStart = source.indexOf('Widget _detailPanel()');
    final panelEnd = source.indexOf('Widget ', panelStart + 1);
    final panel = source.substring(panelStart, panelEnd);
    expect(panel, contains('MaterialBanner('));
    expect(panel, contains('_staffingError(context, _detailNotice!)'));
  });
}
