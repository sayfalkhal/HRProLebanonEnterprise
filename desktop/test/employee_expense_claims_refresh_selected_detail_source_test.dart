import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

String _section(String source, String start, String end) {
  final startAt = source.indexOf(start);
  expect(startAt, isNonNegative, reason: 'missing source start: $start');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing source end: $end');
  return source.substring(startAt, endAt);
}

void main() {
  final source = File('lib/presentation/employee_expense_claims.dart')
      .readAsStringSync();
  final retry = _section(
    source,
    'Future<void> _retrySelected() async {',
    'Future<void> _selectClaim(String claimId) async {',
  );
  final detail = _section(
    source,
    'Future<void> _loadDetail(String claimId, {bool showSpinner = true}) async {',
    'Future<void> _loadActiveChoicesForClaim(',
  );
  final refresh = _section(
    retry,
    'Future<void> _refreshListAndSelection() async {',
    'Future<void> _selectClaim(String claimId) async {',
  );
  final detailError = _section(
    detail,
    '} catch (error) {',
    '\n  }\n\n  Future<void> _loadActiveChoicesForClaim(',
  );

  group('F42 selected claim refresh source contract (NOT RUN)', () {
    test('refresh reloads the collection before reloading the selected detail', () {
      final listReload = refresh.indexOf('await _loadList(showSpinner: true)');
      final selectedId = refresh.indexOf('final selectedId = _selectedClaimId');
      final detailReload = refresh.indexOf('await _loadDetail(selectedId)');
      expect(listReload, isNonNegative);
      expect(selectedId, greaterThan(listReload));
      expect(refresh, contains('if (selectedId == null) return'));
      expect(detailReload, greaterThan(selectedId));
      expect(refresh, contains('if (!mounted) return'));
    });

    test('error-banner retry uses the same refresh-and-detail path', () {
      expect(retry, contains('await _refreshListAndSelection()'));
      expect(source, contains('onPressed: _retrySelected'));
      expect(source, contains('onPressed: _loadingList ? null : _refreshListAndSelection'));
    });

    test('denied or missing refreshed detail clears stale cached detail', () {
      expect(
        RegExp(r'if \(!mounted \|\| generation != _detailGeneration\) return')
            .allMatches(detail)
            .length,
        2,
      );
      expect(detailError, contains('_detail = null'));
      expect(detailError, contains('_loadingDetail = false'));
      expect(detailError, contains('_activeExpenseCategoryIds = const {}'));
      expect(detailError, contains('_activeExpenseCurrencyCodes = const {}'));
      expect(detailError, contains('_error = _failureText(context, error, loadingList: false)'));
      expect(detailError, contains('rethrow;'));
    });
  });
}
