import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/payroll_periods_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _PayrollFxSession extends SessionController {
  @override
  String? build() => 'payroll-fx-test-session';
}

void main() {
  const company = Company('company-id', 'LB01', {
    'ar': 'شركة اختبار',
    'en': 'Test company',
    'fr': 'Société test',
  }, canManage: true);

  const period = {
    'id': 'fx-period-id',
    'name': 'Synthetic FX period',
    'frequency': 'monthly',
    'starts_on': '2026-12-01',
    'ends_on': '2026-12-31',
  };
  const run = {
    'id': 'fx-run-id',
    'period_id': 'fx-period-id',
    'run_number': 1,
    'status': 'calculated',
  };

  final scenarios = <({String name, Object? snapshot, bool valid})>[
    (
      name: 'valid rational rate',
      snapshot: {
        'USD': {'numerator': '89500', 'denominator': '1'},
      },
      valid: true,
    ),
    (name: 'missing snapshot', snapshot: null, valid: false),
    (name: 'scalar snapshot', snapshot: 'not-a-map', valid: false),
    (name: 'list snapshot', snapshot: ['not', 'a', 'map'], valid: false),
    (name: 'empty snapshot map', snapshot: <String, dynamic>{}, valid: false),
    (
      name: 'missing denominator',
      snapshot: {
        'USD': {'numerator': '89500'},
      },
      valid: false,
    ),
    (
      name: 'missing numerator',
      snapshot: {
        'USD': {'denominator': '1'},
      },
      valid: false,
    ),
    (
      name: 'malformed numerator',
      snapshot: {
        'USD': {'numerator': '89.5', 'denominator': '1'},
      },
      valid: false,
    ),
    (
      name: 'malformed denominator',
      snapshot: {
        'USD': {'numerator': '89500', 'denominator': 'one'},
      },
      valid: false,
    ),
    (
      name: 'zero numerator',
      snapshot: {
        'USD': {'numerator': '0', 'denominator': '1'},
      },
      valid: false,
    ),
    (
      name: 'negative numerator',
      snapshot: {
        'USD': {'numerator': '-89500', 'denominator': '1'},
      },
      valid: false,
    ),
    (
      name: 'zero denominator',
      snapshot: {
        'USD': {'numerator': '89500', 'denominator': '0'},
      },
      valid: false,
    ),
    (
      name: 'negative denominator',
      snapshot: {
        'USD': {'numerator': '89500', 'denominator': '-1'},
      },
      valid: false,
    ),
  ];
  const locales = <({String code, String label})>[
    (code: 'ar', label: 'غير متاح/غير صالح'),
    (code: 'en', label: 'Unavailable/invalid'),
    (code: 'fr', label: 'Indisponible/invalide'),
  ];

  for (final scenario in scenarios) {
    for (final locale in locales) {
      testWidgets(
        'shows ${scenario.name} FX snapshot in ${locale.code}',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(900, 1800));
          addTearDown(() => tester.binding.setSurfaceSize(null));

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
            if (path.endsWith('/fx-period-id/runs')) {
              return http.Response(
                jsonEncode({
                  'runs': [run],
                }),
                200,
                headers: {'content-type': 'application/json'},
              );
            }
            if (path.endsWith('/fx-run-id')) {
              return http.Response(
                jsonEncode({
                  'details': {
                    'run': run,
                    'lines': <Map<String, dynamic>>[],
                    'employees': <Map<String, dynamic>>[],
                    'issues': <Map<String, dynamic>>[],
                    'transitions': <Map<String, dynamic>>[],
                    'attendance': <Map<String, dynamic>>[],
                    'totals': <String, dynamic>{},
                    'income_tax': [
                      {
                        'employee_no': 'SYN-FX',
                        'method': 'synthetic_test',
                        'tax_year': 2026,
                        'taxable_base_to_date_lbp_minor': '10000',
                        'tax_due_to_date_lbp_minor': '1000',
                        'withholding_lbp_minor': '250',
                        'fx_rate_snapshot': scenario.snapshot,
                      },
                    ],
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
                sessionProvider.overrideWith(_PayrollFxSession.new),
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
                locale: Locale(locale.code),
                home: const PayrollPeriodsPage(company: company),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Synthetic FX period'));
          await tester.pumpAndSettle();
          await tester.tap(find.byKey(const ValueKey('payroll-run-fx-run-id')));
          await tester.pumpAndSettle();
          await tester.ensureVisible(find.textContaining('SYN-FX'));

          if (scenario.valid) {
            expect(find.textContaining('USD: 89500/1'), findsOneWidget);
          } else {
            expect(find.textContaining(locale.label), findsOneWidget);
            expect(find.textContaining('1/1'), findsNothing);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
