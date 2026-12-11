import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/employee_benefits.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _BenefitsSession extends SessionController {
  @override
  String? build() => 'benefits-test-session';
}

class _SavedBenefitDocumentFiles implements EmployeeDocumentFiles {
  String? savedName;
  List<int>? savedBytes;

  @override
  Future<PickedEmployeeDocument?> pick() async => null;

  @override
  Future<void> save(String suggestedName, List<int> bytes) async {
    savedName = suggestedName;
    savedBytes = bytes;
  }
}

class _SavedBenefitsCsv implements AccountingExportFiles {
  final names = <String>[];
  final files = <List<int>>[];

  @override
  Future<bool> saveCsv(String suggestedName, List<int> bytes) async {
    names.add(suggestedName);
    files.add(bytes);
    return true;
  }
}

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  });
  const employee = EmployeeRecord(
    id: 'employee-id',
    employeeNo: 'EMP-SYNTH-01',
    status: 'active',
    hireDate: '2024-01-01',
    version: 8,
    branchId: 'branch-id',
    canReadSensitive: true,
  );

  Map<String, Object?> catalog({
    bool canManageCatalog = false,
    bool canEnroll = false,
    bool canReview = false,
    bool canExport = false,
    bool canExportCompany = false,
    bool canExportBranch = false,
    bool dependentsRequired = false,
  }) => {
    'providers': [],
    'coverage_categories': [],
    'plans': [
      {
        'id': 'plan-id',
        'code': 'SYNTH-PLAN',
        'status': 'active',
        'version': 2,
        'name_ar': 'خطة اختبار',
        'name_en': 'Synthetic plan',
        'name_fr': 'Régime synthétique',
        'dependents_required': dependentsRequired,
      },
    ],
    'can_manage_catalog': canManageCatalog,
    'can_enroll': canEnroll,
    'can_review': canReview,
    'can_export': canExport,
    'can_export_company': canExportCompany,
    'can_export_branch': canExportBranch,
  };

  Map<String, Object?> enrollment({
    String status = 'pending',
    int version = 3,
    String? effectiveTo,
    Object? employeeContribution,
    Object? employerContribution,
    String? currency = 'USD',
  }) => {
    'id': 'enrollment-id',
    'plan_id': 'plan-id',
    'plan_version': 2,
    'code': 'SYNTH-PLAN',
    'plan_name_ar': 'خطة اختبار',
    'plan_name_en': 'Synthetic plan',
    'plan_name_fr': 'Régime synthétique',
    'status': status,
    'effective_from': '2030-01-01',
    'effective_to': effectiveTo,
    'version': version,
    'employee_contribution_minor': employeeContribution,
    'employer_contribution_minor': employerContribution,
    'currency': currency,
    'dependents': [
      {'name': 'Synthetic dependent', 'relationship': 'child'},
    ],
    'documents': [
      {
        'id': 'synthetic-document-id',
        'version': 1,
        'metadata': {'file_name': 'Synthetic private benefit file'},
      },
    ],
  };

  Future<void> pumpDialog(
    WidgetTester tester,
    http.Client client, {
    Locale locale = const Locale('en'),
    EmployeeRecord employeeRecord = employee,
    EmployeeDocumentFiles? documentFiles,
    AccountingExportFiles? exportFiles,
  }) async {
    tester.view.physicalSize = const Size(1500, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_BenefitsSession.new),
          if (documentFiles != null)
            employeeDocumentFilesProvider.overrideWithValue(documentFiles),
          if (exportFiles != null)
            accountingExportFilesProvider.overrideWithValue(exportFiles),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => EmployeeBenefitsDialog(
                      company: company,
                      employee: employeeRecord,
                    ),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> pumpCatalogDialog(
    WidgetTester tester,
    http.Client client,
  ) async {
    tester.view.physicalSize = const Size(1500, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_BenefitsSession.new),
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
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => FilledButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => const EmployeeBenefitsCatalogDialog(
                      company: company,
                    ),
                  ),
                  child: const Text('Open catalog'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open catalog'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows branch catalog and snapshot enrollment with gated details', (
    tester,
  ) async {
    var catalogQueryBranch = '';
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        catalogQueryBranch = request.url.queryParameters['branch_id'] ?? '';
        return _json(catalog(canReview: true), 200);
      }
      if (request.url.path.endsWith('/documents')) {
        return _json({'documents': []}, 200);
      }
      expect(request.url.path, endsWith('/employees/employee-id/benefits'));
      expect(request.url.queryParameters.containsKey('as_of'), isFalse);
      return _json({
        'enrollments': [enrollment()],
        'can_enroll': false,
        'can_review': true,
      }, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);

    expect(catalogQueryBranch, 'branch-id');
    expect(find.text('Synthetic plan'), findsWidgets);
    expect(find.textContaining('Pending review'), findsOneWidget);
    expect(find.textContaining('Synthetic dependent'), findsOneWidget);
    expect(find.byKey(const ValueKey('employee-benefits-request')), findsNothing);
    expect(find.byKey(const ValueKey('employee-benefits-export')), findsNothing);
    expect(find.byKey(const ValueKey('employee-benefit-activate-enrollment-id')), findsOneWidget);
    expect(find.byKey(const ValueKey('employee-benefit-end-enrollment-id')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows dates and separate contributions for reviewers', (tester) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canReview: true), 200);
      }
      if (request.url.path.endsWith('/documents')) {
        return _json({'documents': []}, 200);
      }
      return _json({
        'enrollments': [
          enrollment(
            status: 'active',
            effectiveTo: '2030-12-31',
            employeeContribution: 1250,
            employerContribution: 2750,
          ),
        ],
        'can_enroll': false,
        'can_review': true,
      }, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);

    expect(find.textContaining('From 2030-01-01'), findsOneWidget);
    expect(find.textContaining('To 2030-12-31'), findsOneWidget);
    expect(
      find.textContaining('Employee contribution: 1250 minor units (USD)'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Employer contribution: 2750 minor units (USD)'),
      findsOneWidget,
    );
    expect(find.textContaining('%'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('omits absent contribution values instead of filling them in', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canReview: true), 200);
      }
      if (request.url.path.endsWith('/documents')) {
        return _json({'documents': []}, 200);
      }
      return _json({
        'enrollments': [
          enrollment(
            status: 'active',
            employeeContribution: null,
            employerContribution: 2750,
          ),
        ],
        'can_enroll': false,
        'can_review': true,
      }, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);

    expect(find.textContaining('Employee contribution:'), findsNothing);
    expect(
      find.textContaining('Employer contribution: 2750 minor units (USD)'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('downloads linked document only through enrollment-scoped route', (
    tester,
  ) async {
    var linkedRouteCalled = false;
    final savedFiles = _SavedBenefitDocumentFiles();
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canReview: true), 200);
      }
      if (request.url.path.endsWith('/benefits/enrollment-id/documents/synthetic-document-id/download')) {
        linkedRouteCalled = true;
        return _json({
          'document': {
            'file_name': 'synthetic-benefit.pdf',
            'content_base64': base64Encode([1, 2, 3]),
          },
        }, 200);
      }
      if (request.url.path.endsWith('/employees/employee-id/documents')) {
        return _json({'documents': []}, 200);
      }
      return _json({
        'enrollments': [enrollment()],
        'can_enroll': false,
        'can_review': true,
      }, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client, documentFiles: savedFiles);
    await tester.tap(
      find.byKey(
        const ValueKey(
          'employee-benefit-document-enrollment-id-synthetic-document-id',
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(linkedRouteCalled, isTrue);
    expect(savedFiles.savedName, 'synthetic-benefit.pdf');
    expect(savedFiles.savedBytes, [1, 2, 3]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates provider through company-scoped catalog capability', (
    tester,
  ) async {
    Map<String, dynamic>? posted;
    http.Request? postRequest;
    var catalogLoads = 0;
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        postRequest = request;
        posted = jsonDecode(request.body) as Map<String, dynamic>;
        return _json({'provider': {'id': 'provider-id'}}, 201);
      }
      catalogLoads++;
      return _json(catalog(canManageCatalog: true), 200);
    });
    addTearDown(client.close);

    await pumpCatalogDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-add-provider')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-code')), 'SYNTH-PROVIDER');
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-name-ar')), 'مقدم اختبار');
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-name-en')), 'Synthetic provider');
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-name-fr')), 'Prestataire synthétique');
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-save')));
    await tester.pumpAndSettle();

    expect(postRequest?.method, 'POST');
    expect(postRequest?.url.path, '/v1/companies/company-id/benefits/providers');
    expect(postRequest?.headers['x-operation-id'], isNotEmpty);
    expect(posted, {
      'code': 'SYNTH-PROVIDER',
      'name_ar': 'مقدم اختبار',
      'name_en': 'Synthetic provider',
      'name_fr': 'Prestataire synthétique',
    });
    expect(catalogLoads, 2, reason: 'Successful catalog changes refresh the list.');
    expect(tester.takeException(), isNull);
  });

  testWidgets('edits and archives a provider with If-Match and operation IDs', (
    tester,
  ) async {
    var providerVersion = 2;
    var providerStatus = 'active';
    final requests = <http.Request>[];
    Map<String, Object?> catalogWithProvider() {
      final value = catalog(canManageCatalog: true);
      value['providers'] = [
        {
          'id': 'provider-id',
          'code': 'SYNTH-PROVIDER',
          'name_ar': 'مقدم اختبار',
          'name_en': 'Synthetic provider',
          'name_fr': 'Prestataire synthétique',
          'status': providerStatus,
          'version': providerVersion,
        },
      ];
      return value;
    }

    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/providers/provider-id/status')) {
        requests.add(request);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        providerStatus = body['status'] as String;
        providerVersion++;
        return _json({'provider': {'id': 'provider-id'}}, 200);
      }
      if (request.url.path.endsWith('/benefits/providers/provider-id')) {
        requests.add(request);
        providerVersion++;
        return _json({'provider': {'id': 'provider-id'}}, 200);
      }
      return _json(catalogWithProvider(), 200);
    });
    addTearDown(client.close);

    await pumpCatalogDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-edit-provider-provider-id')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-name-en')), 'Updated synthetic provider');
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-save')));
    await tester.pumpAndSettle();

    expect(requests[0].method, 'PATCH');
    expect(requests[0].headers['if-match'], '2');
    expect(requests[0].headers['x-operation-id'], isNotEmpty);
    expect(requests[0].url.path, '/v1/companies/company-id/benefits/providers/provider-id');
    expect(
      jsonDecode(requests[0].body),
      {
        'code': 'SYNTH-PROVIDER',
        'name_ar': 'مقدم اختبار',
        'name_en': 'Updated synthetic provider',
        'name_fr': 'Prestataire synthétique',
      },
    );

    await tester.tap(find.byKey(const ValueKey('benefit-catalog-status-provider-provider-id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive').last);
    await tester.pumpAndSettle();
    expect(requests[1].url.path, '/v1/companies/company-id/benefits/providers/provider-id/status');
    expect(requests[1].headers['if-match'], '3');
    expect(requests[1].headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(requests[1].body), {'status': 'archived'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates a plan using catalog references without calculating amounts', (
    tester,
  ) async {
    Map<String, dynamic>? planBody;
    http.Request? planRequest;
    Map<String, Object?> catalogWithReferences() {
      final value = catalog(canManageCatalog: true);
      value['providers'] = [
        {
          'id': 'provider-id',
          'code': 'SYNTH-PROVIDER',
          'name_ar': 'مقدم اختبار',
          'name_en': 'Synthetic provider',
          'name_fr': 'Prestataire synthétique',
          'status': 'active',
          'version': 1,
        },
      ];
      value['coverage_categories'] = [
        {
          'id': 'category-id',
          'code': 'SYNTH-COVERAGE',
          'name_ar': 'تغطية اختبار',
          'name_en': 'Synthetic coverage',
          'name_fr': 'Couverture synthétique',
          'status': 'active',
          'version': 1,
        },
      ];
      return value;
    }

    final client = MockClient((request) async {
      if (request.method == 'POST' &&
          request.url.path.endsWith('/benefits/plans')) {
        planRequest = request;
        planBody = jsonDecode(request.body) as Map<String, dynamic>;
        return _json({'plan': {'id': 'new-plan-id'}}, 201);
      }
      return _json(catalogWithReferences(), 200);
    });
    addTearDown(client.close);

    await pumpCatalogDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-add-plan')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-code')), 'SYNTH-NEW-PLAN');
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-name-ar')), 'خطة جديدة');
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-name-en')), 'Synthetic new plan');
    await tester.enterText(find.byKey(const ValueKey('benefit-catalog-name-fr')), 'Nouveau régime synthétique');
    final providerField = find.byKey(const ValueKey('benefit-catalog-provider'));
    await tester.ensureVisible(providerField);
    await tester.tap(providerField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic provider').last);
    await tester.pumpAndSettle();
    final categoryField = find.byKey(const ValueKey('benefit-catalog-category'));
    await tester.ensureVisible(categoryField);
    await tester.tap(categoryField);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic coverage').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-save')));
    await tester.pumpAndSettle();

    expect(planRequest?.method, 'POST');
    expect(planRequest?.url.path, '/v1/companies/company-id/benefits/plans');
    expect(planRequest?.headers['x-operation-id'], isNotEmpty);
    expect(planBody?['code'], 'SYNTH-NEW-PLAN');
    expect(planBody?['provider_id'], 'provider-id');
    expect(planBody?['coverage_category_id'], 'category-id');
    expect(planBody?['dependents_required'], isFalse);
    expect(planBody?.containsKey('employee_contribution_minor'), isFalse);
    expect(planBody?.containsKey('employer_contribution_minor'), isFalse);
    expect(planBody?.containsKey('currency'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('versions and archives a plan with optimistic versions', (
    tester,
  ) async {
    var planVersion = 4;
    var planStatus = 'active';
    http.Request? versionRequest;
    http.Request? statusRequest;
    Map<String, dynamic>? versionBody;
    Map<String, dynamic>? statusBody;
    var catalogLoads = 0;
    Map<String, Object?> catalogWithPlan() {
      final value = catalog(canManageCatalog: true);
      value['providers'] = [
        {
          'id': 'provider-id',
          'code': 'SYNTH-PROVIDER',
          'name_ar': 'مقدم اختبار',
          'name_en': 'Synthetic provider',
          'name_fr': 'Prestataire synthétique',
          'status': 'active',
          'version': 2,
        },
      ];
      value['coverage_categories'] = [
        {
          'id': 'category-id',
          'code': 'SYNTH-COVERAGE',
          'name_ar': 'تغطية اختبار',
          'name_en': 'Synthetic coverage',
          'name_fr': 'Couverture synthétique',
          'status': 'active',
          'version': 3,
        },
      ];
      value['plans'] = [
        {
          'id': 'plan-id',
          'code': 'SYNTH-PLAN',
          'status': planStatus,
          'version': planVersion,
          'provider_id': 'provider-id',
          'coverage_category_id': 'category-id',
          'name_ar': 'خطة اختبار',
          'name_en': 'Synthetic plan',
          'name_fr': 'Régime synthétique',
          'effective_from': '2030-01-01',
          'effective_to': null,
          'dependents_required': false,
          'employee_contribution_minor': '1500',
          'employer_contribution_minor': '2500',
          'currency': 'USD',
        },
      ];
      return value;
    }

    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/plans/plan-id/versions')) {
        versionRequest = request;
        versionBody = jsonDecode(request.body) as Map<String, dynamic>;
        planVersion++;
        return _json({'plan': {'id': 'plan-id', 'version': planVersion}}, 201);
      }
      if (request.url.path.endsWith('/benefits/plans/plan-id/status')) {
        statusRequest = request;
        statusBody = jsonDecode(request.body) as Map<String, dynamic>;
        planStatus = statusBody!['status'] as String;
        planVersion++;
        return _json({'plan': {'id': 'plan-id', 'version': planVersion}}, 200);
      }
      catalogLoads++;
      return _json(catalogWithPlan(), 200);
    });
    addTearDown(client.close);

    await pumpCatalogDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-edit-plan-plan-id')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('benefit-catalog-effective-from')),
      '2031-01-01',
    );
    final currencyField = find.byKey(const ValueKey('benefit-catalog-currency'));
    await tester.ensureVisible(currencyField);
    await tester.enterText(currencyField, 'usd');
    await tester.tap(find.byKey(const ValueKey('benefit-catalog-save')));
    await tester.pumpAndSettle();

    expect(versionRequest?.method, 'POST');
    expect(versionRequest?.headers['if-match'], '4');
    expect(versionRequest?.headers['x-operation-id'], isNotEmpty);
    expect(versionBody?.containsKey('code'), isFalse);
    expect(versionBody?['effective_from'], '2031-01-01');
    expect(versionBody?['employee_contribution_minor'], 1500);
    expect(versionBody?['employer_contribution_minor'], 2500);
    expect(versionBody?['currency'], 'USD');

    await tester.tap(find.byKey(const ValueKey('benefit-catalog-status-plan-plan-id')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archive').last);
    await tester.pumpAndSettle();

    expect(statusRequest?.method, 'PATCH');
    expect(statusRequest?.headers['if-match'], '5');
    expect(statusRequest?.headers['x-operation-id'], isNotEmpty);
    expect(statusBody, {'status': 'archived'});
    expect(catalogLoads, 3);
    expect(tester.takeException(), isNull);
  });

  testWidgets('submits minimal dependent fields with employee version and refreshes', (
    tester,
  ) async {
    Map<String, dynamic>? posted;
    http.Request? postRequest;
    var listLoads = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canEnroll: true, dependentsRequired: true), 200);
      }
      if (request.method == 'POST') {
        postRequest = request;
        posted = jsonDecode(request.body) as Map<String, dynamic>;
        return _json({'enrollment': enrollment()}, 201);
      }
      listLoads++;
      return _json({
        'enrollments': posted == null ? [] : [enrollment()],
        'can_enroll': true,
        'can_review': false,
      }, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('employee-benefits-request')));
    await tester.pumpAndSettle();
    expect(find.text('Link existing employee documents'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('employee-benefits-plan-selection')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic plan').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('employee-benefits-dependent-name')),
      'Synthetic dependent',
    );
    await tester.enterText(
      find.byKey(const ValueKey('employee-benefits-dependent-relationship')),
      'child',
    );
    await tester.tap(find.byKey(const ValueKey('employee-benefits-submit')));
    await tester.pumpAndSettle();

    expect(postRequest?.url.path, '/v1/companies/company-id/employees/employee-id/benefits');
    expect(postRequest?.headers['if-match'], '8');
    expect(postRequest?.headers['x-operation-id'], isNotEmpty);
    expect(posted?['plan_id'], 'plan-id');
    expect(
      posted?['effective_from'],
      matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
    );
    expect(posted?['dependents'], [
      {'name': 'Synthetic dependent', 'relationship': 'child'},
    ]);
    expect(listLoads, 2, reason: 'A successful request should refresh the list.');
    expect(find.textContaining('Pending review'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('caps dependent selection at 20 and permits removal', (
    tester,
  ) async {
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canEnroll: true, dependentsRequired: true), 200);
      }
      return _json({'enrollments': [], 'can_enroll': true, 'can_review': false}, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('employee-benefits-request')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-benefits-plan-selection')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic plan').last);
    await tester.pumpAndSettle();
    final add = find.byKey(const ValueKey('employee-benefits-dependent-add'));
    for (var index = 0; index < 19; index++) {
      await tester.tap(add);
      await tester.pump();
    }
    expect(tester.widget<IconButton>(add).onPressed, isNull);

    final remove = find.byIcon(Icons.remove_circle_outline).last;
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pump();
    expect(tester.widget<IconButton>(add).onPressed, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('caps linked document selection at 20 and permits deselection', (
    tester,
  ) async {
    final documents = [
      for (var index = 1; index <= 21; index++)
        {
          'id': 'synthetic-document-$index',
          'metadata': {'file_name': 'Synthetic document $index'},
        },
    ];
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canEnroll: true, canReview: true), 200);
      }
      if (request.url.path.endsWith('/employees/employee-id/documents')) {
        return _json({'documents': documents}, 200);
      }
      return _json({'enrollments': [], 'can_enroll': true, 'can_review': true}, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('employee-benefits-request')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-benefits-plan-selection')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic plan').last);
    await tester.pumpAndSettle();
    for (var index = 1; index <= 20; index++) {
      final document = find.byKey(
        ValueKey('employee-benefits-document-synthetic-document-$index'),
      );
      await tester.ensureVisible(document);
      await tester.tap(document);
      await tester.pump();
    }
    final firstDocument = find.byKey(
      const ValueKey('employee-benefits-document-synthetic-document-1'),
    );
    final twentyFirstDocument = find.byKey(
      const ValueKey('employee-benefits-document-synthetic-document-21'),
    );
    expect(
      tester.widget<CheckboxListTile>(twentyFirstDocument).onChanged,
      isNull,
    );
    await tester.ensureVisible(firstDocument);
    await tester.tap(firstDocument);
    await tester.pump();
    expect(
      tester.widget<CheckboxListTile>(twentyFirstDocument).onChanged,
      isNotNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('reviews pending enrollment and refreshes without exposing end action early', (
    tester,
  ) async {
    var currentStatus = 'pending';
    var listLoads = 0;
    http.Request? patchRequest;
    Map<String, dynamic>? patchBody;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canReview: true), 200);
      }
      if (request.url.path.endsWith('/benefits/enrollment-id/status')) {
        patchRequest = request;
        patchBody = jsonDecode(request.body) as Map<String, dynamic>;
        currentStatus = 'active';
        return _json({'enrollment': enrollment(status: currentStatus, version: 4)}, 200);
      }
      if (request.url.path.endsWith('/employees/employee-id/documents')) {
        return _json({'documents': []}, 200);
      }
      if (request.method == 'GET') {
        listLoads++;
        return _json({
          'enrollments': [enrollment(status: currentStatus, version: currentStatus == 'pending' ? 3 : 4)],
          'can_enroll': false,
          'can_review': true,
        }, 200);
      }
      return _json({'history': []}, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);
    expect(find.byKey(const ValueKey('employee-benefit-end-enrollment-id')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('employee-benefit-activate-enrollment-id')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('employee-benefits-status-reason')),
      'Synthetic approval reason',
    );
    await tester.tap(find.byKey(const ValueKey('employee-benefits-status-submit')));
    await tester.pumpAndSettle();

    expect(patchRequest?.method, 'PATCH');
    expect(patchRequest?.headers['if-match'], '3');
    expect(patchRequest?.headers['x-operation-id'], isNotEmpty);
    expect(patchBody?['status'], 'active');
    expect(patchBody?['reason'], 'Synthetic approval reason');
    expect(listLoads, 2);
    expect(find.textContaining('Active'), findsOneWidget);
    expect(find.byKey(const ValueKey('employee-benefit-end-enrollment-id')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates an active enrollment revision with sensitive linked data', (
    tester,
  ) async {
    Map<String, dynamic>? revisionBody;
    http.Request? revisionRequest;
    var current = enrollment(status: 'active', version: 3);
    var listLoads = 0;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canReview: true), 200);
      }
      if (request.url.path.endsWith('/benefits/enrollment-id/revisions')) {
        revisionRequest = request;
        revisionBody = jsonDecode(request.body) as Map<String, dynamic>;
        current = enrollment(status: 'active', version: 4);
        return _json({'enrollment': current}, 201);
      }
      if (request.url.path.endsWith('/employees/employee-id/documents')) {
        return _json({
          'documents': [
            {
              'id': 'synthetic-document-id',
              'metadata': {'file_name': 'Synthetic private benefit file'},
            },
          ],
        }, 200);
      }
      if (request.method == 'GET') {
        listLoads++;
        return _json({
          'enrollments': [current],
          'can_enroll': false,
          'can_review': true,
        }, 200);
      }
      return _json({'history': []}, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);
    await tester.tap(find.byKey(const ValueKey('employee-benefit-revise-enrollment-id')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-benefits-plan-selection')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic plan').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('employee-benefits-submit')));
    await tester.pumpAndSettle();

    expect(revisionRequest?.method, 'POST');
    expect(revisionRequest?.headers['if-match'], '3');
    expect(revisionRequest?.headers['x-operation-id'], isNotEmpty);
    expect(revisionBody?['plan_id'], 'plan-id');
    expect(revisionBody?['effective_from'], '2030-01-02');
    expect(revisionBody?['dependents'], [
      {'name': 'Synthetic dependent', 'relationship': 'child'},
    ]);
    expect(revisionBody?['document_ids'], ['synthetic-document-id']);
    expect(listLoads, 2);
    expect(find.textContaining('Active'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('loads newest history and hides dependent data without review permission', (
    tester,
  ) async {
    var historyRead = false;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canReview: false), 200);
      }
      if (request.url.path.endsWith('/enrollment-id/history')) {
        historyRead = true;
        return _json({
          'history': [
            {
              'action': 'created',
              'version': 1,
              'effective_on': '2030-01-01',
              'created_at': '2030-01-01T10:00:00Z',
              'actor_id': 'synthetic-actor',
            },
          ],
        }, 200);
      }
      return _json({
        'enrollments': [
          enrollment(employeeContribution: 1250, employerContribution: 2750),
        ],
        'can_enroll': false,
        'can_review': false,
      }, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client);
    expect(find.textContaining('Synthetic dependent'), findsNothing);
    expect(find.textContaining('Synthetic private benefit file'), findsNothing);
    expect(find.textContaining('Employee contribution:'), findsNothing);
    expect(find.textContaining('Employer contribution:'), findsNothing);
    expect(find.byKey(const ValueKey('employee-benefit-activate-enrollment-id')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('employee-benefit-history-enrollment-id')));
    await tester.pumpAndSettle();

    expect(historyRead, isTrue);
    expect(find.textContaining('created · v1'), findsOneWidget);
    expect(find.textContaining('2030-01-01T10:00:00Z'), findsOneWidget);
    expect(find.textContaining('synthetic-actor'), findsNothing);
    expect(find.textContaining('Synthetic dependent'), findsNothing);
    expect(find.textContaining('Synthetic private benefit file'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('exports company and branch scopes with their separate capabilities', (
    tester,
  ) async {
    final exportUris = <Uri>[];
    final savedCsv = _SavedBenefitsCsv();
    final exportRow = {
      'employee_id': 'synthetic-employee-id',
      'employee_no': 'EMP-SYNTH-02',
      'id': 'synthetic-enrollment-id',
      'plan_id': 'synthetic-plan-id',
      'plan_version': 2,
      'plan_code': 'SYNTH-PLAN',
      'plan_name_ar': 'خطة "أساسية"',
      'plan_name_en': 'Synthetic "Basic", Plan',
      'plan_name_fr': 'Régime synthétique',
      'provider_id': 'synthetic-provider-id',
      'provider_name_ar': 'مقدم اختبار',
      'provider_name_en': '=SYNTHETIC-PROVIDER',
      'provider_name_fr': '\n=NEWLINE-PROVIDER',
      'coverage_category_id': 'synthetic-category-id',
      'coverage_category_name_ar': 'تغطية اختبار',
      'coverage_category_name_en': 'Synthetic coverage',
      'coverage_category_name_fr': 'Couverture synthétique',
      'status': 'active',
      'effective_from': '2030-01-01',
      'effective_to': null,
      'employee_contribution_minor': '1500',
      'employer_contribution_minor': '2500',
      'currency': 'USD',
      'dependents': [
        {'name': 'synthetic-dependent-private'},
      ],
      'documents': [
        {'id': 'synthetic-file-private-id'},
      ],
    };
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(
          catalog(
            canExport: true,
            canExportCompany: true,
            canExportBranch: true,
          ),
          200,
        );
      }
      if (request.url.path.endsWith('/benefits/enrollments/export')) {
        exportUris.add(request.url);
        return _json({
          'as_of': request.url.queryParameters['as_of'],
          'branch_id': request.url.queryParameters['branch_id'],
          'enrollments': [exportRow],
        }, 200);
      }
      return _json({'enrollments': [], 'can_enroll': false, 'can_review': false}, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client, exportFiles: savedCsv);
    expect(find.byKey(const ValueKey('employee-benefits-export-branch')), findsOneWidget);
    expect(find.byKey(const ValueKey('employee-benefits-export-company')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('employee-benefits-export-branch')));
    await tester.pumpAndSettle();

    expect(exportUris.first.queryParameters['branch_id'], 'branch-id');
    expect(exportUris.first.queryParameters['as_of'], matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
    expect(find.textContaining('Benefits CSV saved (1 records).'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('employee-benefits-export-company')));
    await tester.pumpAndSettle();
    expect(exportUris.last.queryParameters.containsKey('branch_id'), isFalse);
    expect(savedCsv.names, hasLength(2));
    expect(savedCsv.names.first, contains('branch_branch-id'));
    expect(savedCsv.names.last, contains('company_'));
    expect(find.textContaining('Benefits CSV saved (1 records).'), findsOneWidget);
    final csv = utf8.decode(savedCsv.files.first);
    expect(csv, startsWith('\uFEFFemployee_no,plan_version,plan_code'));
    expect(csv, contains('"Synthetic ""Basic"", Plan"'));
    expect(csv, contains('خطة ""أساسية""'));
    expect(csv, contains("'=SYNTHETIC-PROVIDER"));
    expect(csv, contains("\"'\n=NEWLINE-PROVIDER\""));
    expect(csv, isNot(contains('synthetic-dependent-private')));
    expect(csv, isNot(contains('synthetic-file-private-id')));
    expect(csv, isNot(contains('synthetic-employee-id')));
    expect(csv, isNot(contains('synthetic-plan-id')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('rejects malformed or mismatched export responses without saving', (
    tester,
  ) async {
    final savedCsv = _SavedBenefitsCsv();
    var malformed = false;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(canExportCompany: true), 200);
      }
      if (request.url.path.endsWith('/benefits/enrollments/export')) {
        return malformed
            ? _json({'as_of': request.url.queryParameters['as_of'], 'branch_id': null}, 200)
            : _json({'as_of': '1900-01-01', 'branch_id': 'unexpected-branch'}, 200);
      }
      return _json({'enrollments': [], 'can_enroll': false, 'can_review': false}, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client, exportFiles: savedCsv);
    final export = find.byKey(const ValueKey('employee-benefits-export-company'));
    await tester.tap(export);
    await tester.pumpAndSettle();
    expect(savedCsv.names, isEmpty);

    malformed = true;
    await tester.tap(export);
    await tester.pumpAndSettle();
    expect(savedCsv.names, isEmpty);
    expect(find.textContaining('Could not complete the action.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows safe Arabic denial and empty state with RTL direction', (
    tester,
  ) async {
    var deny = true;
    final client = MockClient((request) async {
      if (request.url.path.endsWith('/benefits/catalog')) {
        return _json(catalog(), 200);
      }
      if (deny) return _json({'error': 'synthetic_private_denial_detail'}, 403);
      return _json({'enrollments': [], 'can_enroll': false, 'can_review': false}, 200);
    });
    addTearDown(client.close);

    await pumpDialog(tester, client, locale: const Locale('ar'));
    final denied = find.text('لا تتوفر صلاحية عرض المزايا لهذا الموظف.');
    expect(denied, findsOneWidget);
    expect(Directionality.of(tester.element(denied)), TextDirection.rtl);
    expect(find.textContaining('synthetic_private_denial_detail'), findsNothing);

    deny = false;
    await tester.tap(find.byKey(const ValueKey('employee-benefits-refresh')));
    await tester.pumpAndSettle();
    expect(find.text('لا توجد تسجيلات حالية.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('does not issue employee benefit requests without sensitive-read scope', (
    tester,
  ) async {
    var calls = 0;
    final client = MockClient((request) async {
      calls++;
      return _json({}, 200);
    });
    addTearDown(client.close);
    const restrictedEmployee = EmployeeRecord(
      id: 'employee-id',
      employeeNo: 'EMP-SYNTH-01',
      status: 'active',
      hireDate: '2024-01-01',
      version: 8,
      branchId: 'branch-id',
      canReadSensitive: false,
    );

    await pumpDialog(tester, client, employeeRecord: restrictedEmployee);

    expect(calls, 0);
    expect(find.text('You do not have permission to view benefits for this employee.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
