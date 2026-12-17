import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/leave_balance_policy_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ContractSelectorSession extends SessionController {
  @override
  String? build() => 'contract-selector-test-session';
}

const _company = Company('company-id', 'C01', {
  'ar': 'شركة اختبار',
  'en': 'Test company',
  'fr': 'Société test',
}, canManage: true, canManageEmployees: true, canReadSensitive: true);

Future<void> _selectOption(
  WidgetTester tester,
  String key,
  String label,
) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.tap(field);
  await tester.pumpAndSettle();
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _enterValue(
  WidgetTester tester,
  String key,
  String value,
) async {
  final field = find.byKey(ValueKey(key));
  await tester.ensureVisible(field);
  await tester.enterText(field, value);
  await tester.pump();
}

String _ruleId(WidgetTester tester) {
  final card = tester.widget<Card>(
    find.byWidgetPredicate(
      (widget) =>
          widget is Card &&
          widget.key is ValueKey<String> &&
          (widget.key as ValueKey<String>).value.startsWith(
            'leave-balance-rule-',
          ),
    ),
  );
  return (card.key as ValueKey<String>).value.substring(
    'leave-balance-rule-'.length,
  );
}

Future<void> _fillRuleForSave(
  WidgetTester tester, {
  required Locale locale,
  required String ruleId,
  required String selectorId,
}) async {
  await _enterValue(tester, 'leave-balance-rule-priority-$ruleId', '10');
  await _enterValue(
    tester,
    'leave-balance-rule-selector-id-$ruleId',
    selectorId,
  );
  await _enterValue(tester, 'leave-balance-rule-amount-$ruleId', '5');
  final labels = switch (locale.languageCode) {
    'ar' => {
      'days': 'أيام',
      'annual': 'سنوي',
      'calendar_day': 'أيام تقويمية',
      'none': 'لا شيء',
      'in_service': 'في الخدمة',
      'down': 'لأسفل',
      'all': 'الكل',
      'unlimited': 'بلا حد',
      'forbidden': 'ممنوع',
    },
    'fr' => {
      'days': 'Jours',
      'annual': 'Annuel',
      'calendar_day': 'Jours calendaires',
      'none': 'Aucun',
      'in_service': 'En service',
      'down': 'Inférieur',
      'all': 'Tout',
      'unlimited': 'Sans limite',
      'forbidden': 'Interdit',
    },
    _ => {
      'days': 'Days',
      'annual': 'Annual',
      'calendar_day': 'Calendar days',
      'none': 'None',
      'in_service': 'In service',
      'down': 'Down',
      'all': 'All',
      'unlimited': 'Unlimited',
      'forbidden': 'Forbidden',
    },
  };
  for (final entry in {
    'unit': 'days',
    'cadence': 'annual',
    'basis': 'calendar_day',
    'proration': 'none',
    'rounding-mode': 'down',
    'carryover': 'all',
    'expiry': 'none',
    'balance-cap': 'unlimited',
    'negative-balance': 'forbidden',
  }.entries) {
    await _selectOption(
      tester,
      'leave-balance-rule-${entry.key}-$ruleId',
      labels[entry.value]!,
    );
  }
  final serviceState = find.byKey(
    ValueKey('leave-balance-rule-state-$ruleId-in_service'),
  );
  await tester.ensureVisible(serviceState);
  await tester.tap(serviceState);
  await tester.pumpAndSettle();
  await _enterValue(
    tester,
    'leave-balance-rule-rounding-scale-$ruleId',
    '0',
  );
}

void main() {
  for (final locale in const [Locale('en'), Locale('ar'), Locale('fr')]) {
    testWidgets(
      'contract target guidance is localized without loading contract records (${locale.languageCode})',
      (tester) async {
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          expect(request.method, 'GET');
          expect(
            request.url.path,
            '/v1/companies/company-id/leaves/balance-policies',
          );
          return http.Response(
            jsonEncode({'policies': []}),
            200,
            headers: {'content-type': 'application/json'},
          );
        });
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(_ContractSelectorSession.new),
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
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: LeaveBalancePolicyPage(company: _company),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('leave-balance-policy-add-rule')),
        );
        await tester.pumpAndSettle();
        final selector = find.byWidgetPredicate(
          (widget) =>
              widget is DropdownButtonFormField<String> &&
              widget.key is ValueKey<String> &&
              (widget.key as ValueKey<String>).value.startsWith(
                'leave-balance-rule-selector-',
              ),
        );
        await tester.tap(selector);
        await tester.pumpAndSettle();
        final contractChoice = switch (locale.languageCode) {
          'ar' => 'عقد',
          'fr' => 'Contrat',
          _ => 'Contract',
        };
        await tester.tap(find.text(contractChoice).last);
        await tester.pumpAndSettle();

        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'معرّف العقد UUID *',
              'fr' => 'UUID du contrat *',
              _ => 'Contract UUID *',
            },
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'أدخل UUID لعقد موجود. تُحسم الأهلية من أحداث صريحة مؤرخة؛ ولا تُستنتج من حالة العقد.',
              'fr' => 'Saisissez l’UUID d’un contrat existant. L’admissibilité repose sur des événements datés explicites ; le statut du contrat n’est pas déduit.',
              _ => 'Enter an existing contract UUID. Eligibility uses explicit dated events; contract status is not inferred.',
            },
          ),
          findsOneWidget,
        );
        expect(requests, hasLength(1));
        expect(requests.single.method, 'GET');
        expect(
          requests.single.url.path,
          '/v1/companies/company-id/leaves/balance-policies',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'contract selector saves the supplied UUID without fetching contract records (${locale.languageCode})',
      (tester) async {
        const contractId = '11111111-1111-4111-8111-111111111111';
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          expect(
            request.url.path,
            '/v1/companies/company-id/leaves/balance-policies',
          );
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({'policies': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final configuration = body['configuration'] as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'policy': {
                'id': 'saved-policy',
                'leave_type': body['leave_type'],
                'version': 1,
                'effective_from': body['effective_from'],
                'configuration': configuration,
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        });
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(_ContractSelectorSession.new),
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
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: LeaveBalancePolicyPage(company: _company),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final annual = switch (locale.languageCode) {
          'ar' => 'سنوية',
          'fr' => 'Annuel',
          _ => 'Annual',
        };
        await _selectOption(
          tester,
          'leave-balance-policy-type',
          annual,
        );
        await _selectOption(
          tester,
          'leave-balance-policy-consumes-balance-annual',
          switch (locale.languageCode) {
            'ar' => 'نعم، يستهلك الرصيد',
            'fr' => 'Oui, consommer le solde',
            _ => 'Yes, consume balance',
          },
        );
        final effectiveDate = find.byKey(
          const ValueKey('leave-balance-policy-effective-date'),
        );
        await tester.ensureVisible(effectiveDate);
        await tester.tap(effectiveDate);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(TextButton).last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('leave-balance-policy-add-rule')),
        );
        await tester.tap(
          find.byKey(const ValueKey('leave-balance-policy-add-rule')),
        );
        await tester.pumpAndSettle();
        final ruleId = _ruleId(tester);
        await _selectOption(
          tester,
          'leave-balance-rule-selector-$ruleId',
          switch (locale.languageCode) {
            'ar' => 'عقد',
            'fr' => 'Contrat',
            _ => 'Contract',
          },
        );
        final selectorIdKey = 'leave-balance-rule-selector-id-$ruleId';
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'معرّف العقد UUID *',
              'fr' => 'UUID du contrat *',
              _ => 'Contract UUID *',
            },
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'أدخل UUID لعقد موجود. تُحسم الأهلية من أحداث صريحة مؤرخة؛ ولا تُستنتج من حالة العقد.',
              'fr' => 'Saisissez l’UUID d’un contrat existant. L’admissibilité repose sur des événements datés explicites ; le statut du contrat n’est pas déduit.',
              _ => 'Enter an existing contract UUID. Eligibility uses explicit dated events; contract status is not inferred.',
            },
          ),
          findsOneWidget,
        );
        await _enterValue(
          tester,
          'leave-balance-rule-priority-$ruleId',
          '10',
        );
        await _enterValue(tester, selectorIdKey, contractId);
        await _enterValue(
          tester,
          'leave-balance-rule-amount-$ruleId',
          '5',
        );
        final optionLabels = switch (locale.languageCode) {
          'ar' => {
            'days': 'أيام',
            'annual': 'سنوي',
            'calendar_day': 'أيام تقويمية',
            'none': 'لا شيء',
            'in_service': 'في الخدمة',
            'down': 'لأسفل',
            'all': 'الكل',
            'unlimited': 'بلا حد',
            'forbidden': 'ممنوع',
          },
          'fr' => {
            'days': 'Jours',
            'annual': 'Annuel',
            'calendar_day': 'Jours calendaires',
            'none': 'Aucun',
            'in_service': 'En service',
            'down': 'Inférieur',
            'all': 'Tout',
            'unlimited': 'Sans limite',
            'forbidden': 'Interdit',
          },
          _ => {
            'days': 'Days',
            'annual': 'Annual',
            'calendar_day': 'Calendar days',
            'none': 'None',
            'in_service': 'In service',
            'down': 'Down',
            'all': 'All',
            'unlimited': 'Unlimited',
            'forbidden': 'Forbidden',
          },
        };
        await _selectOption(
          tester,
          'leave-balance-rule-unit-$ruleId',
          optionLabels['days']!,
        );
        await _selectOption(
          tester,
          'leave-balance-rule-cadence-$ruleId',
          optionLabels['annual']!,
        );
        await _selectOption(
          tester,
          'leave-balance-rule-basis-$ruleId',
          optionLabels['calendar_day']!,
        );
        await _selectOption(
          tester,
          'leave-balance-rule-proration-$ruleId',
          optionLabels['none']!,
        );
        final serviceState = find.byKey(
          ValueKey('leave-balance-rule-state-$ruleId-in_service'),
        );
        await tester.ensureVisible(serviceState);
        await tester.tap(serviceState);
        await tester.pumpAndSettle();
        await _selectOption(
          tester,
          'leave-balance-rule-rounding-mode-$ruleId',
          optionLabels['down']!,
        );
        await _enterValue(
          tester,
          'leave-balance-rule-rounding-scale-$ruleId',
          '0',
        );
        await _selectOption(
          tester,
          'leave-balance-rule-carryover-$ruleId',
          optionLabels['all']!,
        );
        await _selectOption(
          tester,
          'leave-balance-rule-expiry-$ruleId',
          optionLabels['none']!,
        );
        await _selectOption(
          tester,
          'leave-balance-rule-balance-cap-$ruleId',
          optionLabels['unlimited']!,
        );
        await _selectOption(
          tester,
          'leave-balance-rule-negative-balance-$ruleId',
          optionLabels['forbidden']!,
        );
        final save = find.byKey(
          const ValueKey('leave-balance-policy-save'),
        );
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        final posted = requests.singleWhere(
          (request) => request.method == 'POST',
        );
        final postedBody = jsonDecode(posted.body) as Map<String, dynamic>;
        final configuration = postedBody['configuration'] as Map<String, dynamic>;
        final rules = configuration['rules'] as List;
        expect(rules, hasLength(1));
        expect(configuration['consumes_balance'], isTrue);
        expect(
          (rules.single as Map<String, dynamic>)['selector'],
          {'kind': 'contract', 'id': contractId},
        );
        expect(
          requests.every(
            (request) =>
                request.url.path ==
                '/v1/companies/company-id/leaves/balance-policies',
          ),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'non-contract selector keeps generic target copy and payload (${locale.languageCode})',
      (tester) async {
        const employeeId = '22222222-2222-4222-8222-222222222222';
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          expect(
            request.url.path,
            '/v1/companies/company-id/leaves/balance-policies',
          );
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({'policies': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final configuration = body['configuration'] as Map<String, dynamic>;
          return http.Response(
            jsonEncode({
              'policy': {
                'id': 'saved-policy',
                'leave_type': body['leave_type'],
                'version': 1,
                'effective_from': body['effective_from'],
                'configuration': configuration,
              },
            }),
            201,
            headers: {'content-type': 'application/json'},
          );
        });
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(_ContractSelectorSession.new),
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
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: LeaveBalancePolicyPage(company: _company),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await _selectOption(
          tester,
          'leave-balance-policy-type',
          switch (locale.languageCode) {
            'ar' => 'سنوية',
            'fr' => 'Annuel',
            _ => 'Annual',
          },
        );
        await _selectOption(
          tester,
          'leave-balance-policy-consumes-balance-annual',
          switch (locale.languageCode) {
            'ar' => 'نعم، يستهلك الرصيد',
            'fr' => 'Oui, consommer le solde',
            _ => 'Yes, consume balance',
          },
        );
        final effectiveDate = find.byKey(
          const ValueKey('leave-balance-policy-effective-date'),
        );
        await tester.ensureVisible(effectiveDate);
        await tester.tap(effectiveDate);
        await tester.pumpAndSettle();
        await tester.tap(find.byType(TextButton).last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(const ValueKey('leave-balance-policy-add-rule')),
        );
        await tester.tap(
          find.byKey(const ValueKey('leave-balance-policy-add-rule')),
        );
        await tester.pumpAndSettle();
        final ruleId = _ruleId(tester);
        await _selectOption(
          tester,
          'leave-balance-rule-selector-$ruleId',
          switch (locale.languageCode) {
            'ar' => 'موظف',
            'fr' => 'Employé',
            _ => 'Employee',
          },
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'معرّف الهدف UUID *',
              'fr' => 'UUID de la cible *',
              _ => 'Target UUID *',
            },
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'يجب أن يكون المعرّف تابعاً للشركة نفسها.',
              'fr' => 'L’identifiant doit appartenir à cette entreprise.',
              _ => 'The ID must belong to this company.',
            },
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'أدخل UUID لعقد موجود. تُحسم الأهلية من أحداث صريحة مؤرخة؛ ولا تُستنتج من حالة العقد.',
              'fr' => 'Saisissez l’UUID d’un contrat existant. L’admissibilité repose sur des événements datés explicites ; le statut du contrat n’est pas déduit.',
              _ => 'Enter an existing contract UUID. Eligibility uses explicit dated events; contract status is not inferred.',
            },
          ),
          findsNothing,
        );
        await _fillRuleForSave(
          tester,
          locale: locale,
          ruleId: ruleId,
          selectorId: employeeId,
        );
        final save = find.byKey(
          const ValueKey('leave-balance-policy-save'),
        );
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();

        final posted = requests.singleWhere(
          (request) => request.method == 'POST',
        );
        final postedBody = jsonDecode(posted.body) as Map<String, dynamic>;
        final configuration = postedBody['configuration'] as Map<String, dynamic>;
        final rules = configuration['rules'] as List;
        final rule = rules.single as Map<String, dynamic>;
        expect(rule['selector'], {'kind': 'employee', 'id': employeeId});
        expect(configuration['consumes_balance'], isTrue);
        expect((rule['selector'] as Map<String, dynamic>).keys.toSet(), {
          'kind',
          'id',
        });
        expect(
          requests.every(
            (request) =>
                request.url.path ==
                '/v1/companies/company-id/leaves/balance-policies',
          ),
          isTrue,
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'malformed contract UUID blocks policy POST (${locale.languageCode})',
      (tester) async {
        var postCalls = 0;
        final requests = <http.Request>[];
        final client = MockClient((request) async {
          requests.add(request);
          expect(
            request.url.path,
            '/v1/companies/company-id/leaves/balance-policies',
          );
          if (request.method == 'GET') {
            return http.Response(
              jsonEncode({'policies': []}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          postCalls++;
          return http.Response(
            jsonEncode({'error': 'unexpected_post'}),
            400,
            headers: {'content-type': 'application/json'},
          );
        });
        addTearDown(client.close);

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sessionProvider.overrideWith(_ContractSelectorSession.new),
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
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: LeaveBalancePolicyPage(company: _company),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('leave-balance-policy-add-rule')),
        );
        await tester.pumpAndSettle();
        final ruleId = _ruleId(tester);
        await _selectOption(
          tester,
          'leave-balance-rule-selector-$ruleId',
          switch (locale.languageCode) {
            'ar' => 'عقد',
            'fr' => 'Contrat',
            _ => 'Contract',
          },
        );
        await _enterValue(
          tester,
          'leave-balance-rule-selector-id-$ruleId',
          'not-a-contract-uuid',
        );
        final save = find.byKey(
          const ValueKey('leave-balance-policy-save'),
        );
        await tester.ensureVisible(save);
        await tester.tap(save);
        await tester.pumpAndSettle();
        await tester.ensureVisible(
          find.byKey(ValueKey('leave-balance-rule-selector-id-$ruleId')),
        );
        await tester.pumpAndSettle();

        expect(
          find.text(
            switch (locale.languageCode) {
              'ar' => 'أدخل UUID صالحاً.',
              'fr' => 'Saisissez un UUID valide.',
              _ => 'Enter a valid UUID.',
            },
          ),
          findsOneWidget,
        );
        expect(postCalls, 0);
        expect(requests.map((request) => request.method), everyElement('GET'));
        expect(tester.takeException(), isNull);
      },
    );
  }
}
