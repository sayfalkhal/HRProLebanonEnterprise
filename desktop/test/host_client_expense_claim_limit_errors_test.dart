import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<HostError> _errorFor(int status, Object body) async {
  final client = MockClient((_) async => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  ));
  addTearDown(client.close);
  final host = HostClient(
    Uri.parse('https://host.example'),
    client,
    allowLoopbackHttp: false,
  );
  try {
    await host.signIn('synthetic-user', 'synthetic-password');
  } on HostError catch (error) {
    return error;
  }
  fail('Expected HostError for HTTP $status');
}

void main() {
  group('HostClient F42 expense limit error-code contract (NOT RUN)', () {
    test('422 preserves only the allowlisted exceeded code as unavailable', () async {
      final error = await _errorFor(
        422,
        {'error': 'expense_claim_limit_exceeded'},
      );
      expect(error.reason, ApiFailure.unavailable);
      expect(error.code, 'expense_claim_limit_exceeded');
    });

    test('409 preserves setup-required as a conflict code', () async {
      final error = await _errorFor(
        409,
        {'error': 'expense_claim_limit_setup_required'},
      );
      expect(error.reason, ApiFailure.conflict);
      expect(error.code, 'expense_claim_limit_setup_required');
    });

    test('409 preserves ambiguous policy as a conflict code', () async {
      final error = await _errorFor(
        409,
        {'error': 'expense_claim_limit_ambiguous'},
      );
      expect(error.reason, ApiFailure.conflict);
      expect(error.code, 'expense_claim_limit_ambiguous');
    });

    test('unrecognized 422 codes retain generic unavailable failure', () async {
      final error = await _errorFor(
        422,
        {'error': 'unrecognized_server_error'},
      );
      expect(error.reason, ApiFailure.unavailable);
      expect(error.code, isNull);
    });

    test('unrecognized 409 codes retain generic conflict failure', () async {
      final error = await _errorFor(
        409,
        {'error': 'unrecognized_server_error'},
      );
      expect(error.reason, ApiFailure.conflict);
      expect(error.code, isNull);
    });
  });
}
