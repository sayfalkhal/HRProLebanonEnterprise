import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/windows_file_dialog.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/payroll_periods_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _PayrollPeriodsSession extends SessionController {
  @override
  String? build() => 'payroll-periods-test-session';
}

class _RecordingAccountingExportFiles implements AccountingExportFiles {
  String? savedName;
  List<int>? savedBytes;

  @override
  Future<bool> saveCsv(String suggestedName, List<int> bytes) async {
    savedName = suggestedName;
    savedBytes = [...bytes];
    return true;
  }
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  }, canManage: true);

  Finder periodField(String field) =>
      find.byKey(ValueKey('payroll-period-$field'));

  Future<void> tapPeriodField(WidgetTester tester, String field) async {
    final target = periodField(field);
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> chooseFrequency(WidgetTester tester, String label) async {
    await tapPeriodField(tester, 'frequency');
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  Future<void> pickPeriodDate(
    WidgetTester tester,
    String field,
    DateTime date,
  ) async {
    await tapPeriodField(tester, field);
    final dialog = find.byType(DatePickerDialog);
    final strings = MaterialLocalizations.of(tester.element(dialog));
    await tester.tap(find.byTooltip(strings.inputDateModeButtonLabel));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.descendant(of: dialog, matching: find.byType(TextField)),
      strings.formatCompactDate(date),
    );
    await tester.tap(find.descendant(of: dialog, matching: find.text('OK')));
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
  }

  String fieldValue(WidgetTester tester, String field) =>
      tester.widget<TextFormField>(periodField(field)).controller!.text;

  Future<void> pumpPeriodForm(
    WidgetTester tester,
    List<Map<String, dynamic>> submissions, {
    String? Function()? conflictCode,
  }) async {
    await tester.binding.setSurfaceSize(const Size(900, 2100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final savedPeriods = <Map<String, dynamic>>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      http.Response reply(Map<String, dynamic> body, int status) =>
          http.Response(jsonEncode(body), status, headers: {
            'content-type': 'application/json',
          });
      if (path == '/v1/companies/company-id/payroll/periods') {
        if (request.method == 'GET') {
          return reply({'periods': savedPeriods}, 200);
        }
        expect(request.method, 'POST');
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        submissions.add(body);
        final code = conflictCode?.call();
        if (code != null) return reply({'error': code}, 409);
        final period = {'id': 'synthetic-${savedPeriods.length}', ...body};
        savedPeriods.add(period);
        return reply({'period': period}, 201);
      }
      if (request.method == 'GET' && path.endsWith('-policies')) {
        return reply({'policies': []}, 200);
      }
      if (request.method == 'GET' && path.endsWith('/income-tax-fx-rates')) {
        return reply({'rates': []}, 200);
      }
      fail('Unexpected payroll request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PayrollPeriodsSession.new),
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
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const PayrollPeriodsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('creates a payroll period and its numbered Draft run', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 2800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var periodCreated = false;
    var nightPolicyConfigured = false;
    Map<String, dynamic>? nightPolicyBody;
    var absencePolicyConfigured = false;
    Map<String, dynamic>? absencePolicyBody;
    var latenessPolicyConfigured = false;
    Map<String, dynamic>? latenessPolicyBody;
    var earlyDeparturePolicyConfigured = false;
    Map<String, dynamic>? earlyDeparturePolicyBody;
    var runCreated = false;
    var attendanceImported = false;
    var commissionImported = false;
    var bonusImported = false;
    var incentiveImported = false;
    var customEarningsImported = false;
    var customDeductionsImported = false;
    var approvedLegalDeductionImported = false;
    var calculationDone = false;
    var recalculationDone = false;
    final corrections = <Map<String, dynamic>>[];
    var failFirstCorrectionDecision = true;
    var correctiveRunCreated = false;
    var runStatus = 'draft';
    final transitions = <Map<String, dynamic>>[];
    final period = {
      'id': 'synthetic-period-id',
      'name': 'Synthetic payroll period',
      'frequency': 'monthly',
      'starts_on': '2026-12-01',
      'ends_on': '2026-12-31',
      'salary_proration_basis': 'calendar_day',
    };
    final client = MockClient((request) async {
      expect(
        request.headers['authorization'],
        'Bearer payroll-periods-test-session',
      );
      if (request.url.path ==
          '/v1/companies/company-id/payroll/absence-deduction-policies') {
        if (request.method == 'POST') {
          absencePolicyBody = jsonDecode(request.body) as Map<String, dynamic>;
          expect(request.headers['x-operation-id'], isNotEmpty);
          absencePolicyConfigured = true;
          return http.Response(
            jsonEncode({
              'policy': {'id': 'absence-policy-id', ...absencePolicyBody!},
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'policies': absencePolicyConfigured
                ? [
                    {'id': 'absence-policy-id', ...absencePolicyBody!},
                  ]
                : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/lateness-deduction-policies') {
        if (request.method == 'POST') {
          latenessPolicyBody = jsonDecode(request.body) as Map<String, dynamic>;
          expect(request.headers['x-operation-id'], isNotEmpty);
          latenessPolicyConfigured = true;
          return http.Response(
            jsonEncode({
              'policy': {'id': 'lateness-policy-id', ...latenessPolicyBody!},
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'policies': latenessPolicyConfigured
                ? [
                    {'id': 'lateness-policy-id', ...latenessPolicyBody!},
                  ]
                : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/early-departure-deduction-policies') {
        if (request.method == 'POST') {
          earlyDeparturePolicyBody =
              jsonDecode(request.body) as Map<String, dynamic>;
          expect(request.headers['x-operation-id'], isNotEmpty);
          earlyDeparturePolicyConfigured = true;
          return http.Response(
            jsonEncode({
              'policy': {
                'id': 'early-departure-policy-id',
                ...earlyDeparturePolicyBody!,
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'policies': earlyDeparturePolicyConfigured
                ? [
                    {
                      'id': 'early-departure-policy-id',
                      ...earlyDeparturePolicyBody!,
                    },
                  ]
                : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/nssf-deduction-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/income-tax-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/income-tax-fx-rates') {
        return http.Response(
          jsonEncode({'rates': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/night-shift-allowance-policies') {
        if (request.method == 'POST') {
          nightPolicyBody = jsonDecode(request.body) as Map<String, dynamic>;
          expect(request.headers['x-operation-id'], isNotEmpty);
          nightPolicyConfigured = true;
          return http.Response(
            jsonEncode({
              'policy': {
                'id': 'night-policy-id',
                'effective_from': nightPolicyBody!['effective_from'],
                'lbp_minor_per_hour': '500',
                'usd_minor_per_hour': '300',
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode({
            'policies': nightPolicyConfigured
                ? [
                    {
                      'id': 'night-policy-id',
                      'effective_from': nightPolicyBody!['effective_from'],
                      'lbp_minor_per_hour': '500',
                      'usd_minor_per_hour': '300',
                    },
                  ]
                : [],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/payroll/periods') {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'periods': periodCreated ? [period] : [],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['frequency'], 'monthly');
        expect(body['starts_on'], '2026-12-01');
        expect(body['ends_on'], '2026-12-31');
        expect(body['salary_proration_basis'], 'calendar_day');
        expect(request.headers['x-operation-id'], isNotEmpty);
        periodCreated = true;
        return http.Response(
          jsonEncode({'period': period}),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(
        request.url.path,
        startsWith(
          '/v1/companies/company-id/payroll/periods/synthetic-period-id/runs',
        ),
      );
      if (request.url.path ==
          '/v1/companies/company-id/payroll/periods/synthetic-period-id/runs') {
        if (request.method == 'GET') {
          return http.Response(
            jsonEncode({
              'runs': runCreated
                  ? [
                      {
                        'id': 'synthetic-run-id',
                        'period_id': 'synthetic-period-id',
                        'run_number': 1,
                        'status': runStatus,
                      },
                      if (correctiveRunCreated)
                        {
                          'id': 'synthetic-corrective-run-id',
                          'period_id': 'synthetic-period-id',
                          'run_number': 2,
                          'status': 'draft',
                          'corrects_run_id': 'synthetic-run-id',
                        },
                    ]
                  : [],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.headers['x-operation-id'], isNotEmpty);
        runCreated = true;
        return http.Response(
          jsonEncode({
            'run': {
              'id': 'synthetic-run-id',
              'period_id': 'synthetic-period-id',
              'run_number': 1,
              'status': 'draft',
            },
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/synthetic-run-id') &&
          request.method == 'GET') {
        return http.Response(
          jsonEncode({
            'details': {
              'run': {
                'id': 'synthetic-run-id',
                'status': runStatus,
                'starts_on': '2029-03-01',
                'ends_on': '2029-03-31',
              },
              'employees': calculationDone
                  ? [
                      {
                        'id': 'synthetic-employee-id',
                        'employee_no': 'SYN-01',
                        'name_ar': 'موظف اصطناعي',
                        'name_en': 'Synthetic Employee',
                        'name_fr': 'Employé synthétique',
                      },
                    ]
                  : [],
              'lines': calculationDone
                  ? [
                      {
                        'employee_id': 'synthetic-employee-id',
                        'employee_no': 'SYN-01',
                        'line_no': 1,
                        'code': 'base_salary',
                        'kind': 'earning',
                        'currency': 'USD',
                        'amount_minor': '250000',
                        'source_kind': 'contract',
                        'source_id': 'synthetic-contract-id',
                        'calculation_method': 'contract_salary_periodized_v1',
                      },
                      if (commissionImported)
                        {
                          'employee_no': 'SYN-01',
                          'code': 'commission',
                          'currency': 'USD',
                          'amount_minor': '2550',
                          'source_kind': 'commission',
                        },
                      if (bonusImported)
                        {
                          'employee_no': 'SYN-01',
                          'code': 'bonus',
                          'currency': 'USD',
                          'amount_minor': '10000',
                          'source_kind': 'bonus',
                        },
                      if (incentiveImported)
                        {
                          'employee_no': 'SYN-01',
                          'code': 'incentive',
                          'currency': 'USD',
                          'amount_minor': '3200',
                          'source_kind': 'incentive',
                        },
                      if (customEarningsImported)
                        {
                          'employee_no': 'SYN-01',
                          'code': 'custom_earning',
                          'currency': 'USD',
                          'amount_minor': '5600',
                          'source_kind': 'custom_earning',
                        },
                      if (approvedLegalDeductionImported)
                        {
                          'employee_no': 'SYN-01',
                          'code': 'approved_legal_deduction',
                          'currency': 'USD',
                          'amount_minor': '2500',
                          'source_kind': 'approved_legal_deduction',
                        },
                      if (customDeductionsImported)
                        {
                          'employee_no': 'SYN-01',
                          'code': 'custom_deduction',
                          'currency': 'USD',
                          'amount_minor': '1250',
                          'source_kind': 'custom_deduction',
                        },
                    ]
                  : [],
              'issues': [],
              'transitions': transitions,
              'corrections': corrections,
              'attendance': attendanceImported
                  ? [
                      {
                        'employee_id': 'synthetic-employee-id',
                        'employee_no': 'SYN-01',
                        'totals': {
                          'worked_minutes': 480,
                          'overtime_reviewable_minutes': 0,
                          'unjustified_absence_days': 0,
                        },
                      },
                    ]
                  : [],
              'commissions': commissionImported
                  ? [
                      {
                        'employee_no': 'SYN-01',
                        'currency': 'USD',
                        'amount_minor': '2550',
                        'external_reference': 'SYN-COM-01',
                      },
                    ]
                  : [],
              'bonuses': bonusImported
                  ? [
                      {
                        'employee_no': 'SYN-01',
                        'currency': 'USD',
                        'amount_minor': '10000',
                        'reason': 'Year-end performance',
                      },
                    ]
                  : [],
              'incentives': incentiveImported
                  ? [
                      {
                        'employee_no': 'SYN-01',
                        'currency': 'USD',
                        'amount_minor': '3200',
                        'reason': 'Quarter target achieved',
                      },
                    ]
                  : [],
              'earnings': customEarningsImported
                  ? [
                      {
                        'employee_no': 'SYN-01',
                        'earning_name': 'Transport Top-up',
                        'currency': 'USD',
                        'amount_minor': '5600',
                        'reason': 'Approved transport top-up',
                      },
                    ]
                  : [],
              'approved_legal_deductions': approvedLegalDeductionImported
                  ? [
                      {
                        'employee_no': 'SYN-01',
                        'deduction_name': 'Court order',
                        'currency': 'USD',
                        'amount_minor': '2500',
                        'reason': 'Synthetic approved support amount',
                        'legal_basis': 'Synthetic legal basis',
                        'approval_reference': 'SYN-ORDER-01',
                        'legal_source_url': 'https://example.org/law',
                        'legal_reviewed_on': '2026-12-01',
                      },
                    ]
                  : [],
              'custom_deductions': customDeductionsImported
                  ? [
                      {
                        'employee_no': 'SYN-01',
                        'deduction_name': 'Uniform replacement',
                        'currency': 'USD',
                        'amount_minor': '1250',
                        'reason': 'Synthetic replacement item',
                        'approval_reference': 'SYN-CONSENT-01',
                      },
                    ]
                  : [],
              'totals': calculationDone
                  ? {
                      'USD': {
                        'earnings_minor': '250000',
                        'deductions_minor': '0',
                        'net_minor': '250000',
                      },
                    }
                  : {},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/attendance') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        attendanceImported = true;
        runStatus = 'attendance_import';
        return http.Response(
          jsonEncode({
            'import': {'status': 'attendance_import', 'employee_count': 1},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/commissions') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['commissions'], [
          {
            'employee_id': 'synthetic-employee-id',
            'currency': 'USD',
            'amount_minor': '2550',
            'external_reference': 'SYN-COM-01',
          },
        ]);
        commissionImported = true;
        return http.Response(
          jsonEncode({
            'import': {'count': 1, 'status': 'attendance_import'},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/bonuses') && request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['bonuses'], [
          {
            'employee_id': 'synthetic-employee-id',
            'currency': 'USD',
            'amount_minor': '10000',
            'reason': 'Year-end performance',
          },
        ]);
        bonusImported = true;
        return http.Response(
          jsonEncode({
            'import': {'count': 1, 'status': 'attendance_import'},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/incentives') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['incentives'], [
          {
            'employee_id': 'synthetic-employee-id',
            'currency': 'USD',
            'amount_minor': '3200',
            'reason': 'Quarter target achieved',
          },
        ]);
        incentiveImported = true;
        return http.Response(
          jsonEncode({
            'import': {'count': 1, 'status': 'attendance_import'},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/custom-earnings') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['earnings'], [
          {
            'employee_id': 'synthetic-employee-id',
            'earning_name': 'Transport Top-up',
            'currency': 'USD',
            'amount_minor': '5600',
            'reason': 'Approved transport top-up',
          },
        ]);
        customEarningsImported = true;
        return http.Response(
          jsonEncode({
            'import': {'count': 1, 'status': 'attendance_import'},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/approved-legal-deductions') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final entry = (body['deductions'] as List).single as Map;
        expect(entry['employee_id'], 'synthetic-employee-id');
        expect(entry['deduction_name'], 'Court order');
        expect(entry['currency'], 'USD');
        expect(entry['amount_minor'], '2500');
        expect(entry['reason'], 'Synthetic approved support amount');
        expect(entry['legal_basis'], 'Synthetic legal basis');
        expect(entry['approval_reference'], 'SYN-ORDER-01');
        expect(entry['legal_source_url'], 'https://example.org/law');
        expect(
          entry['legal_reviewed_on'],
          matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
        );
        approvedLegalDeductionImported = true;
        return http.Response(
          jsonEncode({
            'import': {'count': 1, 'status': 'attendance_import'},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/custom-deductions') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final entry = (body['deductions'] as List).single as Map;
        expect(entry['employee_id'], 'synthetic-employee-id');
        expect(entry['deduction_name'], 'Uniform replacement');
        expect(entry['currency'], 'USD');
        expect(entry['amount_minor'], '1250');
        expect(entry['reason'], 'Synthetic replacement item');
        expect(entry['approval_reference'], 'SYN-CONSENT-01');
        customDeductionsImported = true;
        return http.Response(
          jsonEncode({
            'import': {'count': 1, 'status': 'attendance_import'},
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/corrections') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['reason'], 'Synthetic reason to correct locked payroll');
        final correction = <String, dynamic>{
          'id': 'synthetic-correction-${corrections.length + 1}',
          'run_id': 'synthetic-run-id',
          'requested_by': 'synthetic-user-id',
          'status': 'pending',
          'decided_by': null,
          'decided_at': null,
          'corrective_run_id': null,
          'reason': body['reason'],
        };
        corrections.add(correction);
        return http.Response(
          jsonEncode({'correction': correction}),
          201,
        );
      }
      if (request.url.path.endsWith('/decision') && request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final correctionId = request.url.path.split('/').lastWhere(
          (segment) => segment.startsWith('synthetic-correction-'),
        );
        expect(
          ['approved', 'rejected'],
          contains(body['decision']),
        );
        if (body['decision'] == 'rejected' &&
            failFirstCorrectionDecision) {
          failFirstCorrectionDecision = false;
          return http.Response(
            jsonEncode({'error': 'synthetic-private-decision-detail'}),
            409,
            headers: {'content-type': 'application/json'},
          );
        }
        final correction = corrections.singleWhere(
          (item) => item['id'] == correctionId,
        );
        correction['status'] = body['decision'];
        correction['decided_by'] = 'synthetic-approver-id';
        correction['decided_at'] = '2026-12-01T12:05:00Z';
        if (body['decision'] == 'approved') {
          correction['corrective_run_id'] = 'synthetic-corrective-run-id';
          correctiveRunCreated = true;
        }
        return http.Response(
          jsonEncode({'correction': correction}),
          200,
        );
      }
      if (request.url.path.endsWith('/transition') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final fromStatus = runStatus;
        runStatus = body['status'] as String;
        final transition = {
          'transition_no': transitions.length + 2,
          'from_status': fromStatus,
          'to_status': runStatus,
          'actor_id': 'synthetic-user-id',
          'occurred_at': '2026-12-01T12:00:00Z',
        };
        transitions.add(transition);
        return http.Response(
          jsonEncode({'transition': transition}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/recalculate') &&
          request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['employee_ids'], ['synthetic-employee-id']);
        recalculationDone = true;
        return http.Response(
          jsonEncode({
            'calculation': {
              'status': 'calculation',
              'line_count': 1,
              'recalculated_employee_count': 1,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      expect(request.url.path, endsWith('/synthetic-run-id/calculate'));
      expect(request.headers['x-operation-id'], isNotEmpty);
      calculationDone = true;
      runStatus = 'calculation';
      return http.Response(
        jsonEncode({
          'calculation': {'status': 'calculation', 'line_count': 1},
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PayrollPeriodsSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const PayrollPeriodsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nssf-policy-save')), findsOneWidget);
    expect(find.byKey(const ValueKey('tax-policy-brackets')), findsOneWidget);
    expect(find.byKey(const ValueKey('tax-fx-ratio')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('nssf-policy-employer-rate')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('tax-policy-save')), findsOneWidget);
    expect(find.byKey(const ValueKey('tax-fx-save')), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.byKey(const ValueKey('nssf-policy-rate')))
          .controller!
          .text,
      isEmpty,
    );
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('nssf-policy-eligible-codes')),
          )
          .controller!
          .text,
      isEmpty,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('nssf-policy-save')),
    );
    await tester.tap(find.byKey(const ValueKey('nssf-policy-save')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Enter currency, rate, dates, an HTTPS legal source, and eligible earning codes.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('absence-policy-effective-date')),
    );
    await tester.tap(
      find.byKey(const ValueKey('absence-policy-effective-date')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('absence-policy-save')),
    );
    await tester.tap(find.byKey(const ValueKey('absence-policy-save')));
    await tester.pumpAndSettle();
    expect(absencePolicyConfigured, isTrue);
    expect(absencePolicyBody?['basis'], 'scheduled_workday');
    expect(find.textContaining('Scheduled workdays'), findsNWidgets(2));
    await tester.drag(find.byType(ListView).first, const Offset(0, 900));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('lateness-policy-effective-date')),
    );
    await tester.tap(
      find.byKey(const ValueKey('lateness-policy-effective-date')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('lateness-policy-save')),
    );
    await tester.tap(find.byKey(const ValueKey('lateness-policy-save')));
    await tester.pumpAndSettle();
    expect(latenessPolicyConfigured, isTrue);
    expect(latenessPolicyBody?['effective_from'], isA<String>());
    expect(
      find.textContaining('Prorated by scheduled minutes'),
      findsOneWidget,
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, 900));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('early-departure-policy-effective-date')),
    );
    await tester.tap(
      find.byKey(const ValueKey('early-departure-policy-effective-date')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('early-departure-policy-save')),
    );
    await tester.tap(find.byKey(const ValueKey('early-departure-policy-save')));
    await tester.pumpAndSettle();
    expect(earlyDeparturePolicyConfigured, isTrue);
    expect(earlyDeparturePolicyBody?['effective_from'], isA<String>());
    expect(find.textContaining('Early-departure deduction'), findsOneWidget);
    await tester.drag(find.byType(ListView).first, const Offset(0, 900));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('night-policy-effective-date')),
    );
    await tester.tap(find.byKey(const ValueKey('night-policy-effective-date')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('night-policy-lbp-rate')),
      '5.00',
    );
    await tester.enterText(
      find.byKey(const ValueKey('night-policy-usd-rate')),
      '3.00',
    );
    await tester.tap(find.byKey(const ValueKey('night-policy-save')));
    await tester.pumpAndSettle();
    expect(nightPolicyConfigured, isTrue);
    expect(nightPolicyBody?['lbp_per_hour'], '5.00');
    expect(nightPolicyBody?['usd_per_hour'], '3.00');
    await tester.enterText(
      find.byKey(const ValueKey('payroll-period-name')),
      'Synthetic payroll period',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-period-frequency')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Monthly').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('payroll-period-salary-proration')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calendar days').last);
    await tester.pumpAndSettle();
    await pickPeriodDate(tester, 'start', DateTime(2026, 12, 1));
    await tester.tap(find.byKey(const ValueKey('payroll-period-save')));
    await tester.pumpAndSettle();
    expect(periodCreated, isTrue);
    expect(find.text('Synthetic payroll period'), findsOneWidget);

    await tester.tap(find.text('Synthetic payroll period').last);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('payroll-create-draft-synthetic-period-id')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-create-draft-synthetic-period-id')),
    );
    await tester.pumpAndSettle();
    expect(runCreated, isTrue);
    expect(find.text('Run 1'), findsOneWidget);
    expect(find.text('Draft'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-run-synthetic-run-id')),
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-run-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('payroll-import-attendance-synthetic-run-id')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-import-attendance-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    expect(attendanceImported, isTrue);
    expect(find.text('Imported attendance summary'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('payroll-commissions-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-commission-amount-synthetic-employee-id'),
      ),
      '25.50',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-commission-reference-synthetic-employee-id'),
      ),
      'SYN-COM-01',
    );
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(commissionImported, isTrue);
    expect(find.text('SYN-01 · USD 25.50'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('payroll-bonuses-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-bonus-amount-synthetic-employee-id')),
      '100',
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-bonus-reason-synthetic-employee-id')),
      'Year-end performance',
    );
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(bonusImported, isTrue);
    expect(find.text('SYN-01 · USD 100.00'), findsOneWidget);
    expect(find.text('Year-end performance'), findsOneWidget);
    await tester.tap(
      find.byKey(const ValueKey('payroll-incentives-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-incentive-amount-synthetic-employee-id'),
      ),
      '32',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-incentive-reason-synthetic-employee-id'),
      ),
      'Quarter target achieved',
    );
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(incentiveImported, isTrue);
    expect(find.text('SYN-01 · USD 32.00'), findsOneWidget);
    expect(find.text('Quarter target achieved'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-incentives-synthetic-run-id')),
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-earnings-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-earning-name-synthetic-employee-id')),
      'Transport Top-up',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-earning-amount-synthetic-employee-id'),
      ),
      '56',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-earning-reason-synthetic-employee-id'),
      ),
      'Approved transport top-up',
    );
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(customEarningsImported, isTrue);
    expect(find.text('SYN-01 · Transport Top-up · USD 56.00'), findsOneWidget);
    expect(find.text('Approved transport top-up'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(
        const ValueKey('payroll-approved-legal-deductions-synthetic-run-id'),
      ),
    );
    await tester.tap(
      find.byKey(
        const ValueKey('payroll-approved-legal-deductions-synthetic-run-id'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-legal-source-url')),
      'https://example.org/law',
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-legal-name-synthetic-employee-id')),
      'Court order',
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-legal-amount-synthetic-employee-id')),
      '25',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-legal-currency-synthetic-employee-id'),
      ),
      'USD',
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-legal-reason-synthetic-employee-id')),
      'Synthetic approved support amount',
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-legal-basis-synthetic-employee-id')),
      'Synthetic legal basis',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-legal-approval-synthetic-employee-id'),
      ),
      'SYN-ORDER-01',
    );
    await tester.tap(find.text('Add').last);
    await tester.pumpAndSettle();
    expect(approvedLegalDeductionImported, isTrue);
    expect(find.text('SYN-01 · Court order · USD 25.00'), findsOneWidget);
    expect(find.textContaining('SYN-ORDER-01'), findsOneWidget);
    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-custom-deductions-synthetic-run-id')),
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-custom-deductions-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-deduction-name-synthetic-employee-id'),
      ),
      'Uniform replacement',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-deduction-amount-synthetic-employee-id'),
      ),
      '12.50',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-deduction-reason-synthetic-employee-id'),
      ),
      'Synthetic replacement item',
    );
    await tester.enterText(
      find.byKey(
        const ValueKey('payroll-deduction-approval-synthetic-employee-id'),
      ),
      'SYN-CONSENT-01',
    );
    await tester.tap(find.text('Import').last);
    await tester.pumpAndSettle();
    expect(customDeductionsImported, isTrue);
    expect(
      find.text('SYN-01 · Uniform replacement · USD 12.50'),
      findsOneWidget,
    );
    expect(find.textContaining('SYN-CONSENT-01'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('payroll-calculate-synthetic-run-id')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-calculate-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    expect(calculationDone, isTrue);
    expect(
      find.byKey(
        const ValueKey('payroll-import-attendance-synthetic-run-id'),
      ),
      findsNothing,
    );
    for (final key in [
      'payroll-commissions-synthetic-run-id',
      'payroll-bonuses-synthetic-run-id',
      'payroll-incentives-synthetic-run-id',
      'payroll-earnings-synthetic-run-id',
      'payroll-custom-deductions-synthetic-run-id',
    ]) {
      expect(find.byKey(ValueKey(key)), findsNothing);
    }
    expect(find.text('SYN-01 · base_salary'), findsOneWidget);
    expect(
      find.textContaining('Contract salary normalized to the payroll period'),
      findsOneWidget,
    );
    expect(find.text('SYN-01 · commission'), findsOneWidget);
    expect(find.text('SYN-01 · bonus'), findsOneWidget);
    expect(find.text('SYN-01 · incentive'), findsOneWidget);
    expect(find.text('SYN-01 · custom_earning'), findsOneWidget);
    expect(find.text('SYN-01 · custom_deduction'), findsOneWidget);
    expect(find.text('Calculated'), findsOneWidget);
    expect(find.textContaining('Gross pay / total earnings'), findsOneWidget);
    expect(find.textContaining('Employer contributions'), findsOneWidget);
    expect(find.textContaining('Employer cost'), findsOneWidget);
    expect(find.textContaining('Total deductions'), findsOneWidget);
    expect(find.textContaining('Net salary'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(
              const ValueKey(
                'payroll-payslip-synthetic-run-id-synthetic-employee-id',
              ),
            ),
          )
          .onPressed,
      isNull,
    );
    expect(
      find.text('Payroll register by employee and currency'),
      findsOneWidget,
    );
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(
              const ValueKey('payroll-register-export-synthetic-run-id'),
            ),
          )
          .onPressed,
      isNull,
    );
    await tester.drag(find.byType(ListView).first, const Offset(0, 120));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('payroll-recalculate-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(
        const ValueKey('payroll-recalculate-employee-synthetic-employee-id'),
      ),
    );
    await tester.tap(
      find.byKey(
        const ValueKey('payroll-recalculate-employee-synthetic-employee-id'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('payroll-recalculate-submit-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    expect(recalculationDone, isTrue);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('payroll-transition-review-synthetic-run-id')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('payroll-transition-review-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    expect(runStatus, 'review');
    await tester.scrollUntilVisible(
      find.byKey(
        const ValueKey('payroll-transition-approval-synthetic-run-id'),
      ),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(
        const ValueKey('payroll-transition-approval-synthetic-run-id'),
      ),
    );
    await tester.pumpAndSettle();
    expect(runStatus, 'approval');
    await tester.tap(
      find.byKey(const ValueKey('payroll-transition-locked-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    expect(runStatus, 'locked');
    expect(find.text('Payroll lifecycle'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.byKey(
              const ValueKey('payroll-register-export-synthetic-run-id'),
            ),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(
              const ValueKey(
                'payroll-payslip-synthetic-run-id-synthetic-employee-id',
              ),
            ),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      find.byKey(const ValueKey('payroll-payment-record-synthetic-run-id')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-payment-record-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Record payroll payment'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('payroll-payment-method')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('payroll-payment-date')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('payroll-payment-reference')),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel').last);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey('payroll-correction-request-synthetic-run-id')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-correction-reason')),
      'Synthetic reason to correct locked payroll',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-correction-submit')));
    await tester.pumpAndSettle();
    expect(corrections, hasLength(1));
    expect(
      find.byKey(const ValueKey('payroll-payment-record-synthetic-run-id')),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey('payroll-correction-request-synthetic-run-id'),
      ),
      findsNothing,
    );
    expect(
      find.byKey(
        const ValueKey('payroll-correction-reject-synthetic-correction-1'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        const ValueKey('payroll-correction-reject-synthetic-correction-1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Could not decide the correction. A separate approver from the requester is required.',
      ),
      findsOneWidget,
    );
    expect(find.text('Correction request: Pending'), findsOneWidget);
    expect(find.text('Run 2'), findsNothing);
    expect(find.text('synthetic-private-decision-detail'), findsNothing);

    await tester.tap(
      find.byKey(
        const ValueKey('payroll-correction-reject-synthetic-correction-1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(corrections.single['status'], 'rejected');
    expect(
      find.text('Correction request: Rejected'),
      findsOneWidget,
    );
    expect(find.text('Run 2'), findsNothing);
    expect(
      find.byKey(const ValueKey('payroll-payment-record-synthetic-run-id')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(
        const ValueKey('payroll-correction-request-synthetic-run-id'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-correction-reason')),
      'Synthetic reason to correct locked payroll',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-correction-submit')));
    await tester.pumpAndSettle();
    expect(corrections, hasLength(2));
    expect(
      find.byKey(
        const ValueKey('payroll-correction-approve-synthetic-correction-2'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(
        const ValueKey('payroll-correction-approve-synthetic-correction-2'),
      ),
    );
    await tester.pumpAndSettle();
    expect(correctiveRunCreated, isTrue);
    expect(find.text('Run 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sets and saves a 28-to-27 monthly payroll cycle', (
    tester,
  ) async {
    final submissions = <Map<String, dynamic>>[];
    await pumpPeriodForm(tester, submissions);
    await tester.enterText(periodField('name'), 'Synthetic 28 to 27');
    await chooseFrequency(tester, '28th to 27th');
    final starts = DateTime.parse(fieldValue(tester, 'start'));
    expect(starts.day, 28);
    expect(
      DateTime.parse(fieldValue(tester, 'end')),
      DateTime(starts.year, starts.month + 1, 27),
    );

    await pickPeriodDate(tester, 'start', DateTime(2027, 1, 27));
    expect(fieldValue(tester, 'start'), '2026-12-28');
    expect(fieldValue(tester, 'end'), '2027-01-27');
    await pickPeriodDate(tester, 'end', DateTime(2027, 1, 28));
    expect(fieldValue(tester, 'start'), '2027-01-28');
    expect(fieldValue(tester, 'end'), '2027-02-27');
    await tapPeriodField(tester, 'save');
    expect(submissions.single, {
      'name': 'Synthetic 28 to 27',
      'frequency': '28_to_27',
      'starts_on': '2027-01-28',
      'ends_on': '2027-02-27',
      'salary_proration_basis': null,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('selects full calendar months including leap February', (
    tester,
  ) async {
    final submissions = <Map<String, dynamic>>[];
    await pumpPeriodForm(tester, submissions);
    await tester.enterText(periodField('name'), 'Synthetic monthly');
    await chooseFrequency(tester, 'Monthly');
    await pickPeriodDate(tester, 'start', DateTime(2100, 12, 31));
    expect(fieldValue(tester, 'start'), '2100-12-01');
    expect(fieldValue(tester, 'end'), '2100-12-31');
    await pickPeriodDate(tester, 'start', DateTime(2027, 2, 15));
    expect(fieldValue(tester, 'start'), '2027-02-01');
    expect(fieldValue(tester, 'end'), '2027-02-28');
    await pickPeriodDate(tester, 'end', DateTime(2028, 2, 29));
    expect(fieldValue(tester, 'start'), '2028-02-01');
    expect(fieldValue(tester, 'end'), '2028-02-29');
    await tapPeriodField(tester, 'save');
    expect(submissions.single, {
      'name': 'Synthetic monthly',
      'frequency': 'monthly',
      'starts_on': '2028-02-01',
      'ends_on': '2028-02-29',
      'salary_proration_basis': null,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('requires valid inputs and accepts manual custom ranges', (
    tester,
  ) async {
    final submissions = <Map<String, dynamic>>[];
    await pumpPeriodForm(tester, submissions);
    await tapPeriodField(tester, 'save');
    expect(find.text('Enter a name'), findsOneWidget);
    expect(find.text('Select a frequency'), findsOneWidget);
    expect(find.text('Choose a start date'), findsOneWidget);
    expect(find.text('Choose an end date'), findsOneWidget);
    expect(submissions, isEmpty);

    await tester.enterText(periodField('name'), 'Synthetic custom');
    await chooseFrequency(tester, 'Custom');
    await pickPeriodDate(tester, 'start', DateTime(2027, 3, 8));
    expect(fieldValue(tester, 'end'), isEmpty);
    await pickPeriodDate(tester, 'end', DateTime(2027, 3, 7));
    await tapPeriodField(tester, 'save');
    expect(find.text('End date must be on or after the start date.'), findsOneWidget);
    expect(submissions, isEmpty);

    await pickPeriodDate(tester, 'end', DateTime(2027, 4, 12));
    expect(fieldValue(tester, 'start'), '2027-03-08');
    await tester.enterText(periodField('name'), 'Synthetic\u0000custom');
    await tapPeriodField(tester, 'save');
    expect(find.text('Remove the invalid character from the period name.'), findsOneWidget);
    expect(submissions, isEmpty);
    await tester.enterText(periodField('name'), 'Synthetic custom');
    await tapPeriodField(tester, 'save');
    expect(submissions.single, {
      'name': 'Synthetic custom',
      'frequency': 'custom',
      'starts_on': '2027-03-08',
      'ends_on': '2027-04-12',
      'salary_proration_basis': null,
    });
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps entered values on server overlap and duplicate conflicts', (
    tester,
  ) async {
    final submissions = <Map<String, dynamic>>[];
    String? conflictCode = 'payroll_conflict';
    await pumpPeriodForm(tester, submissions, conflictCode: () => conflictCode);
    await tester.enterText(periodField('name'), 'Synthetic period');
    await chooseFrequency(tester, 'Custom');
    await pickPeriodDate(tester, 'start', DateTime(2027, 4, 12));
    await pickPeriodDate(tester, 'end', DateTime(2027, 4, 18));
    await tapPeriodField(tester, 'save');
    expect(submissions, hasLength(1));
    expect(find.textContaining('Check the dates for an overlap'), findsOneWidget);
    expect(fieldValue(tester, 'name'), 'Synthetic period');
    expect(fieldValue(tester, 'start'), '2027-04-12');
    expect(fieldValue(tester, 'end'), '2027-04-18');

    conflictCode = 'payroll_duplicate';
    await tapPeriodField(tester, 'save');
    expect(submissions, hasLength(2));
    expect(find.text('This payroll period already exists.'), findsOneWidget);
    expect(find.textContaining('Check the dates for an overlap'), findsNothing);
    conflictCode = null;
    await pickPeriodDate(tester, 'start', DateTime(2027, 4, 19));
    await pickPeriodDate(tester, 'end', DateTime(2027, 4, 19));
    await tapPeriodField(tester, 'save');
    expect(submissions, hasLength(3));
    expect(submissions.last, {
      'name': 'Synthetic period',
      'frequency': 'custom',
      'starts_on': '2027-04-19',
      'ends_on': '2027-04-19',
      'salary_proration_basis': null,
    });
    expect(fieldValue(tester, 'name'), isEmpty);
    expect(find.text('Synthetic period'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('creates one linked retry draft for a validation run', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var retryCreated = false;
    var retryRequestCount = 0;
    final period = {
      'id': 'retry-period-id',
      'name': 'Retry payroll period',
      'frequency': 'monthly',
      'starts_on': '2026-12-01',
      'ends_on': '2026-12-31',
    };
    final client = MockClient((request) async {
      if (request.url.path ==
          '/v1/companies/company-id/payroll/absence-deduction-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/lateness-deduction-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/early-departure-deduction-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/nssf-deduction-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/income-tax-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/income-tax-fx-rates') {
        return http.Response(
          jsonEncode({'rates': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/night-shift-allowance-policies') {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path == '/v1/companies/company-id/payroll/periods') {
        return http.Response(
          jsonEncode({
            'periods': [period],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path ==
          '/v1/companies/company-id/payroll/periods/retry-period-id/runs') {
        return http.Response(
          jsonEncode({
            'runs': [
              {
                'id': 'validation-run-id',
                'period_id': 'retry-period-id',
                'run_number': 1,
                'status': 'validation',
                'retried_by_run_number': retryCreated ? 2 : null,
              },
              if (retryCreated)
                {
                  'id': 'retry-run-id',
                  'period_id': 'retry-period-id',
                  'run_number': 2,
                  'status': 'draft',
                  'retry_of_run_id': 'validation-run-id',
                  'retry_of_run_number': 1,
                },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/validation-run-id/revalidate')) {
        expect(request.headers['x-operation-id'], isNotEmpty);
        retryRequestCount++;
        retryCreated = true;
        return http.Response(
          jsonEncode({
            'run': {
              'id': 'retry-run-id',
              'period_id': 'retry-period-id',
              'run_number': 2,
              'status': 'draft',
              'retry_of_run_id': 'validation-run-id',
            },
          }),
          201,
          headers: {'content-type': 'application/json'},
        );
      }
      if (request.url.path.endsWith('/validation-run-id')) {
        return http.Response(
          jsonEncode({
            'details': {
              'run': {'id': 'validation-run-id', 'status': 'validation'},
              'lines': [],
              'issues': [
                {
                  'code': 'compensation_change_during_period',
                  'employee_no': 'SYN-01',
                },
              ],
              'transitions': [],
              'attendance': [],
              'totals': {},
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      fail('Unexpected payroll request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PayrollPeriodsSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          locale: const Locale('fr'),
          home: const PayrollPeriodsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retry payroll period'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-run-validation-run-id')),
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-run-validation-run-id')),
    );
    await tester.pumpAndSettle();
    expect(
      find.text(
        'SYN-01 · La rémunération change pendant la période. Scindez la période à la date d’effet.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-revalidate-validation-run-id')),
    );
    expect(
      find.byKey(const ValueKey('payroll-revalidate-validation-run-id')),
      findsOneWidget,
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-revalidate-validation-run-id')),
    );
    await tester.pumpAndSettle();
    expect(retryCreated, isTrue);
    expect(retryRequestCount, 1);
    expect(
      find.byKey(const ValueKey('payroll-run-validation-run-id')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('payroll-run-retry-run-id')),
      findsOneWidget,
    );
    expect(find.textContaining('Nouvelle tentative 2'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('payroll-revalidate-validation-run-id')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('records payroll installments and saves an accounting export', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 2400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const period = {
      'id': 'f35-period-id',
      'name': 'Synthetic F35 settlement',
      'frequency': 'monthly',
      'starts_on': '2026-12-01',
      'ends_on': '2026-12-31',
    };
    const employee = {
      'id': 'f35-employee-id',
      'employee_no': 'SYN-F35',
      'name_en': 'Synthetic F35 employee',
    };
    var runStatus = 'locked';
    var paidMinor = 0;
    var voucherNo = 0;
    var paymentStatus = 'unpaid';
    var paymentRequests = 0;
    var detailsFetches = 0;
    var exportPosts = 0;
    var exportGets = 0;
    final recordedPayments = <Map<String, dynamic>>[];
    final accountingBytes = utf8.encode(
      '\uFEFFrun_number,period_start,period_end,employee_number,line_number,code,line_kind,currency,amount_minor,source_kind,source_id\n'
      '1,2026-12-01,2026-12-31,SYN-F35,1,base_salary,earning,USD,10000,contract,synthetic-source-id\n',
    );
    final accountingDigest = sha256.convert(accountingBytes).toString();
    final savedExport = _RecordingAccountingExportFiles();

    Map<String, dynamic> runDetails() => {
      'run': {
        'id': 'f35-run-id',
        'status': runStatus,
        'frequency': 'monthly',
        'starts_on': '2026-12-01',
        'ends_on': '2026-12-31',
        'corrects_run_id': null,
        'salary_proration_basis': null,
        'payment_status': paymentStatus,
      },
      'lines': [
        {
          'employee_id': employee['id'],
          'employee_no': employee['employee_no'],
          'line_no': 1,
          'code': 'base_salary',
          'kind': 'earning',
          'currency': 'USD',
          'amount_minor': '10000',
          'source_kind': 'contract',
          'source_id': 'synthetic-source-id',
          'calculation_method': 'synthetic_fixed_amount',
        },
      ],
      'employees': [employee],
      'issues': <Map<String, dynamic>>[],
      'transitions': <Map<String, dynamic>>[],
      'attendance': <Map<String, dynamic>>[],
      'totals': {
        'USD': {
          'earnings_minor': '10000',
          'employer_contributions_minor': '0',
          'employer_cost_minor': '10000',
          'deductions_minor': '0',
          'net_minor': '10000',
          'paid_minor': '$paidMinor',
          'outstanding_minor': '${10000 - paidMinor}',
        },
      },
      'payments': recordedPayments,
      'corrections': <Map<String, dynamic>>[],
      'income_tax': <Map<String, dynamic>>[],
      'commissions': <Map<String, dynamic>>[],
      'bonuses': <Map<String, dynamic>>[],
      'incentives': <Map<String, dynamic>>[],
      'earnings': <Map<String, dynamic>>[],
      'custom_deductions': <Map<String, dynamic>>[],
      'approved_legal_deductions': <Map<String, dynamic>>[],
    };

    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/payroll/absence-deduction-policies') ||
          path.endsWith('/payroll/lateness-deduction-policies') ||
          path.endsWith('/payroll/early-departure-deduction-policies') ||
          path.endsWith('/payroll/nssf-deduction-policies') ||
          path.endsWith('/payroll/income-tax-policies') ||
          path.endsWith('/payroll/night-shift-allowance-policies')) {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/payroll/income-tax-fx-rates')) {
        return http.Response(
          jsonEncode({'rates': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path == '/v1/companies/company-id/payroll/periods') {
        return http.Response(
          jsonEncode({
            'periods': [period],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/f35-period-id/runs')) {
        return http.Response(
          jsonEncode({
            'runs': [
              {
                'id': 'f35-run-id',
                'period_id': 'f35-period-id',
                'run_number': 1,
                'status': runStatus,
                'payment_status': paymentStatus,
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/f35-run-id/payment') && request.method == 'POST') {
        expect(request.headers['x-operation-id'], isNotEmpty);
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final payments = (body['payments'] as List)
            .cast<Map<String, dynamic>>();
        expect(payments, hasLength(1));
        final payment = payments.single;
        expect(payment['currency'], 'USD');
        expect(payment['method'], 'cash');
        expect(
          payment['amount_minor'],
          voucherNo == 0 ? '4000' : '6000',
        );
        expect(
          payment['paid_on'],
          matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')),
        );
        expect(
          payment['reference'],
          voucherNo == 0
              ? 'Synthetic first installment'
              : 'Synthetic final installment',
        );
        paymentRequests++;
        paidMinor += int.parse(payment['amount_minor'] as String);
        voucherNo++;
        paymentStatus = paidMinor == 10000 ? 'paid' : 'partially_paid';
        if (paymentStatus == 'paid') runStatus = 'paid';
        recordedPayments.add({
          'id': 'f35-payment-$voucherNo',
          'voucher_no': voucherNo,
          'currency': payment['currency'],
          'amount_minor': payment['amount_minor'],
          'method': payment['method'],
          'paid_on': payment['paid_on'],
          'reference': payment['reference'],
        });
        return http.Response(
          jsonEncode({
            'payment': {
              'run_id': 'f35-run-id',
              'status': paymentStatus,
              'voucher_no': voucherNo,
              'payments': [
                {
                  'id': 'f35-payment-$voucherNo',
                  'voucher_no': voucherNo,
                  'currency': payment['currency'],
                  'amount_minor': payment['amount_minor'],
                  'method': payment['method'],
                  'paid_on': payment['paid_on'],
                },
              ],
              'paid_minor': {'USD': '$paidMinor'},
              'outstanding_minor': {'USD': '${10000 - paidMinor}'},
              'transition_no': paymentStatus == 'paid' ? 3 : null,
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/f35-run-id/accounting-export')) {
        if (request.method == 'POST') {
          expect(request.headers['x-operation-id'], isNotEmpty);
          exportPosts++;
          runStatus = 'accounting_exported';
          return http.Response(
            jsonEncode({
              'export': {
                'id': 'f35-export-id',
                'file_name': 'payroll_2026-12-01_run_1_accounting.csv',
                'sha256': accountingDigest,
                'row_count': 1,
                'status': 'accounting_exported',
                'transition_no': 4,
              },
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        exportGets++;
        return http.Response(
          jsonEncode({
            'export': {
              'id': 'f35-export-id',
              'file_name': 'payroll_2026-12-01_run_1_accounting.csv',
              'sha256': accountingDigest,
              'row_count': 1,
              'status': 'accounting_exported',
              'content_base64': base64Encode(accountingBytes),
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/f35-run-id')) {
        detailsFetches++;
        return http.Response(
          jsonEncode({'details': runDetails()}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      fail('Unexpected payroll request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PayrollPeriodsSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
          accountingExportFilesProvider.overrideWithValue(savedExport),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const PayrollPeriodsPage(company: company),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Synthetic F35 settlement'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('payroll-run-f35-run-id')));
    await tester.pumpAndSettle();
    expect(find.text('Payment status: Unpaid'), findsOneWidget);
    expect(
      find.textContaining('Paid: 0.00 · Outstanding: 100.00'),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-payment-record-f35-run-id')),
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-payment-record-f35-run-id')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('payroll-payment-date')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('payroll-payment-reference')),
      findsOneWidget,
    );
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payment-amount-USD')),
      '10001',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-payment-submit')));
    await tester.pumpAndSettle();
    expect(
      find.text('Amount exceeds the outstanding balance.'),
      findsOneWidget,
    );
    expect(paymentRequests, 0);
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payment-amount-USD')),
      '0',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-payment-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Enter a positive amount.'), findsOneWidget);
    expect(paymentRequests, 0);
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payment-amount-USD')),
      '4000',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-payment-method')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payment-reference')),
      'Synthetic first installment',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-payment-submit')));
    await tester.pumpAndSettle();
    expect(paymentRequests, 1);
    expect(find.text('Payment status: Partially paid'), findsOneWidget);
    expect(
      find.textContaining('Paid: 40.00 · Outstanding: 60.00'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Voucher #1 · USD 40.00 · Cash'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Reference: Synthetic first installment'),
      findsOneWidget,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-payment-record-f35-run-id')),
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-payment-record-f35-run-id')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('payroll-payment-date')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payment-amount-USD')),
      '6000',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-payment-method')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cash').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('payroll-payment-reference')),
      'Synthetic final installment',
    );
    await tester.tap(find.byKey(const ValueKey('payroll-payment-submit')));
    await tester.pumpAndSettle();
    expect(paymentRequests, 2);
    expect(find.text('Payment status: Paid'), findsOneWidget);
    expect(
      find.textContaining('Paid: 100.00 · Outstanding: 0.00'),
      findsOneWidget,
    );
    expect(
      find.textContaining('Voucher #2 · USD 60.00 · Cash'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('payroll-payment-record-f35-run-id')),
      findsNothing,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('payroll-accounting-export-f35-run-id')),
    );
    await tester.tap(
      find.byKey(const ValueKey('payroll-accounting-export-f35-run-id')),
    );
    await tester.pumpAndSettle();
    expect(exportPosts, 1);
    expect(exportGets, 1);
    expect(detailsFetches, 4);
    expect(savedExport.savedName, 'payroll_2026-12-01_run_1_accounting.csv');
    expect(savedExport.savedBytes, accountingBytes);
    expect(find.text('Accounting CSV saved.'), findsOneWidget);
    expect(find.text('Exported to accounting'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps payroll policy history read-only for non-managers', (
    tester,
  ) async {
    const readOnlyCompany = Company('company-id', 'LB01', {
      'ar': 'شركة اختبار',
      'en': 'Test company',
      'fr': 'Société test',
    });
    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/payroll/nssf-deduction-policies')) {
        return http.Response(
          jsonEncode({
            'policies': [
              {
                'effective_from': '2026-01-01',
                'currency': 'LBP',
                'employee_rate_basis_points': 100,
                'employer_rate_basis_points': null,
                'wage_base_cap_minor': null,
                'legal_reference': 'SYNTHETIC_NSSF_HISTORY_REF',
                'legal_reviewed_on': '2026-01-02',
                'eligible_earning_codes': ['base_salary'],
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/payroll/income-tax-policies')) {
        return http.Response(
          jsonEncode({
            'policies': [
              {
                'effective_from': '2026-01-01',
                'legal_reference': 'SYNTHETIC_TAX_HISTORY_REF',
                'eligible_earning_codes': ['base_salary'],
                'exempt_earning_codes': ['synthetic_exempt_code'],
                'piecework_rate_basis_points': null,
                'legal_reviewed_on': '2026-01-02',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/payroll/income-tax-fx-rates')) {
        return http.Response(
          jsonEncode({
            'rates': [
              {
                'tax_month': '2026-01-01',
                'currency': 'USD',
                'lbp_per_currency_unit_numerator': 89500,
                'lbp_per_currency_unit_denominator': 1,
                'rate_source_reference': 'SYNTHETIC_FX_HISTORY_REF',
                'reviewed_on': '2026-01-02',
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/payroll/periods')) {
        return http.Response(
          jsonEncode({'periods': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      if (path.endsWith('/payroll/income-tax-policies') ||
          path.endsWith('/payroll/nssf-deduction-policies') ||
          path.endsWith('/payroll/night-shift-allowance-policies') ||
          path.endsWith('/payroll/absence-deduction-policies') ||
          path.endsWith('/payroll/lateness-deduction-policies') ||
          path.endsWith('/payroll/early-departure-deduction-policies')) {
        return http.Response(
          jsonEncode({'policies': []}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      fail('Unexpected payroll request: ${request.method} ${request.url}');
    });
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sessionProvider.overrideWith(_PayrollPeriodsSession.new),
          hostProvider.overrideWithValue(
            HostClient(
              Uri.parse('https://server200:8788'),
              client,
              allowLoopbackHttp: false,
            ),
          ),
        ],
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const PayrollPeriodsPage(company: readOnlyCompany),
        ),
      ),
    );
    await tester.pumpAndSettle();

    for (final key in [
      'nssf-policy-effective-date',
      'nssf-policy-rate',
      'nssf-policy-save',
      'tax-policy-effective-date',
      'tax-policy-brackets',
      'tax-policy-save',
      'tax-fx-month',
      'tax-fx-ratio',
      'tax-fx-save',
    ]) {
      expect(find.byKey(ValueKey(key)), findsNothing);
    }
    expect(find.textContaining('SYNTHETIC_NSSF_HISTORY_REF'), findsOneWidget);
    expect(find.textContaining('SYNTHETIC_TAX_HISTORY_REF'), findsOneWidget);
    expect(find.textContaining('SYNTHETIC_FX_HISTORY_REF'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
