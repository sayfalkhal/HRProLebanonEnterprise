import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_profile_photo.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _PhotoSession extends SessionController {
  @override
  String? build() => 'photo-test-session';
}

class _PhotoPicker implements EmployeeProfilePhotoFiles {
  static const bytes = [255, 216, 255, 83, 89, 78, 84, 72, 255, 217];

  @override
  Future<PickedEmployeeProfilePhoto?> pick() async =>
      const PickedEmployeeProfilePhoto(contentType: 'image/jpeg', bytes: bytes);
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const employee = EmployeeRecord(
    id: 'employee-id',
    employeeNo: 'EMP-TEST',
    status: 'active',
    hireDate: '2024-01-01',
    version: 3,
  );

  testWidgets('loads and uploads an encrypted employee photo via Host API', (
    tester,
  ) async {
    var uploaded = false;
    final client = MockClient((request) async {
      expect(request.headers['authorization'], 'Bearer photo-test-session');
      expect(
        request.url.path,
        '/v1/companies/company-id/employees/employee-id/photo',
      );
      if (request.method == 'GET') {
        return http.Response(
          jsonEncode({'photo': null}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.method, 'PUT');
      expect(request.headers['if-match'], '3');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(body['photo_version'], 0);
      expect(body['content_type'], 'image/jpeg');
      expect(body['content_base64'], base64Encode(_PhotoPicker.bytes));
      expect(request.headers['x-operation-id'], isNotEmpty);
      uploaded = true;
      return http.Response(
        jsonEncode({
          'photo': {
            'version': 1,
            'content_type': 'image/jpeg',
            'updated_at': '2032-01-01T10:00:00Z',
          },
        }),
        201,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);
    final host = HostClient(
      Uri.parse('https://server200:8788'),
      client,
      allowLoopbackHttp: false,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PhotoSession.new),
          hostProvider.overrideWithValue(host),
          employeeProfilePhotoFilesProvider.overrideWithValue(_PhotoPicker()),
        ],
        child: const MaterialApp(
          locale: Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: EmployeeProfilePhotoDialog(
              company: company,
              employee: employee,
              canManage: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Choose photo'), findsOneWidget);
    await tester.tap(find.text('Choose photo'));
    await tester.pumpAndSettle();
    expect(uploaded, isTrue);
    expect(find.byType(Image), findsOneWidget);
  });
}
