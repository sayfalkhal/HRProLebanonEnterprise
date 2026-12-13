import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/leave_management.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _LeaveManagementSession extends SessionController {
  @override
  String? build() => 'leave-management-test-session';
}

class _SyntheticDocumentFiles implements EmployeeDocumentFiles {
  final bytes = [0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x34];
  String? savedName;
  List<int>? savedBytes;

  @override
  Future<PickedEmployeeDocument?> pick() async => PickedEmployeeDocument(
    name: 'medical-certificate.pdf',
    contentType: 'application/pdf',
    bytes: bytes,
  );

  @override
  Future<void> save(String suggestedName, List<int> bytes) async {
    savedName = suggestedName;
    savedBytes = bytes;
  }
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });

  testWidgets('reviews and approves a company leave request', (tester) async {
    var requestStatus = 'pending';
    var decisionRecorded = false;
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer leave-management-test-session',
      );
      if (request.method == 'GET') {
        expect(request.url.path, '/v1/companies/company-id/leaves');
        expect(request.url.queryParameters['page'], '1');
        expect(request.url.queryParameters['page_size'], '50');
        final status = request.url.queryParameters['status'];
        final visible = status == 'all' || status == requestStatus;
        return http.Response(
          jsonEncode({
            'requests': visible
                ? [
                    {
                      'id': 'leave-request-id',
                      'employee_id': 'employee-id',
                      'employee_no': 'EMP-QUEUE-01',
                      'employee_version': 2,
                      'leave_type': 'annual',
                      'starts_on': '2026-12-10',
                      'ends_on': '2026-12-11',
                      'status': requestStatus,
                      'version': decisionRecorded ? 2 : 1,
                      'details': {'note': 'Synthetic leave request'},
                    },
                  ]
                : [],
            'page': 1,
            'page_size': 50,
            'total': visible ? 1 : 0,
            'total_pages': 1,
            'can_decide': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }

      expect(request.method, 'PATCH');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/leaves/leave-request-id/status',
      );
      expect(request.headers['if-match'], '1');
      expect(jsonDecode(request.body), {'status': 'approved'});
      requestStatus = 'approved';
      decisionRecorded = true;
      return http.Response('{}', 200);
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LeaveManagementSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const LeaveManagementPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('EMP-QUEUE-01 · Annual'), findsOneWidget);
    expect(find.text('Synthetic leave request'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('leave-request-approve-leave-request-id')),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('leave-queue-confirm-decision')),
    );
    await tester.pumpAndSettle();
    expect(decisionRecorded, isTrue);
    expect(find.text('There are no requests in this status.'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('leave-queue-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('All').last);
    await tester.pumpAndSettle();
    expect(find.text('Approved'), findsOneWidget);
    expect(find.text('EMP-QUEUE-01 · Annual'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('uploads and downloads a medical leave attachment', (
    tester,
  ) async {
    var uploaded = false;
    final files = _SyntheticDocumentFiles();
    final content = base64Encode(files.bytes);
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer leave-management-test-session',
      );
      if (request.url.path == '/v1/companies/company-id/leaves') {
        return http.Response(
          jsonEncode({
            'requests': [
              {
                'id': 'leave-request-id',
                'employee_id': 'employee-id',
                'employee_no': 'EMP-QUEUE-01',
                'employee_version': uploaded ? 3 : 2,
                'leave_type': 'sick',
                'starts_on': '2026-12-10',
                'ends_on': '2026-12-10',
                'status': 'pending',
                'version': 1,
                'details': {'note': ''},
              },
            ],
            'page': 1,
            'page_size': 50,
            'total': 1,
            'total_pages': 1,
            'can_decide': true,
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/leaves/leave-request-id/attachments') &&
          request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'attachments': uploaded
                ? [
                    {
                      'id': 'attachment-id',
                      'created_at': '2026-12-01T10:00:00Z',
                      'metadata': {
                        'file_name': 'medical-certificate.pdf',
                        'document_type': 'medical',
                        'file_size': files.bytes.length,
                      },
                    },
                  ]
                : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.method == 'POST') {
        expect(
          request.url.path,
          '/v1/companies/company-id/employees/employee-id/leaves/leave-request-id/attachments',
        );
        expect(request.headers['if-match'], '2');
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['document_type'], 'medical');
        expect(body['content_base64'], content);
        uploaded = true;
        return http.Response(
          jsonEncode({
            'attachment': {'id': 'attachment-id', 'employee_version': 3},
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/leaves/leave-request-id/attachments/attachment-id',
      );
      return http.Response(
        jsonEncode({
          'attachment': {
            'file_name': 'medical-certificate.pdf',
            'content_base64': content,
          },
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_LeaveManagementSession.new),
          employeeDocumentFilesProvider.overrideWithValue(files),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const LeaveManagementPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('leave-request-attachments-leave-request-id')),
    );
    await tester.pumpAndSettle();
    expect(find.text('No attachments yet.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('leave-attachment-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('leave-attachment-save')));
    await tester.pumpAndSettle();
    expect(uploaded, isTrue);
    expect(find.text('medical-certificate.pdf'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('leave-attachment-download-attachment-id')),
    );
    await tester.pumpAndSettle();
    expect(files.savedName, 'medical-certificate.pdf');
    expect(files.savedBytes, files.bytes);
    await tester.tap(find.byKey(const ValueKey('leave-attachment-close')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
