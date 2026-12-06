import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/l10n/generated/app_localizations.dart';
import 'package:hrpro_desktop/presentation/training_sessions_page.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// Source-only widget cases. NOT RUN under the current execution gate.

class _TrainingSessionsSession extends SessionController {
  @override
  String? build() => 'training-sessions-test-session';
}

const _companyId = '97000000-0000-4000-a000-000000000001';
const _sessionId = '97000000-0000-4000-a000-000000000002';
const _courseId = '97000000-0000-4000-a000-000000000003';
const _branchId = '97000000-0000-4000-a000-000000000004';
const _unconfiguredCourseId = '97000000-0000-4000-a000-000000000005';
const _otherUnconfiguredCourseId = '97000000-0000-4000-a000-000000000006';
const _codeFallbackBranchId = '97000000-0000-4000-a000-000000000009';
const _idFallbackBranchId = '97000000-0000-4000-a000-000000000010';
const _sessionsPath = '/v1/companies/$_companyId/training/sessions';
const _coursesPath = '/v1/companies/$_companyId/training/courses';
const _branchesPath = '/v1/companies/$_companyId/branches';

http.Response _json(Object value, int status) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const _company = Company(
  _companyId,
  'SESSION-TEST',
  {'ar': 'شركة تدريب', 'en': 'Training company', 'fr': 'Société formation'},
);

Map<String, dynamic> _capabilities({
  bool read = false,
  bool manage = false,
  bool enroll = false,
  bool recordAttendance = false,
  bool review = false,
  bool export = false,
bool manageCompany = false,
}) => {
  'can_read': read,
  'can_manage': manage,
  'can_manage_company': manageCompany,
  'can_enroll': enroll,
  'can_record_attendance': recordAttendance,
  'can_review': review,
  'can_export': export,
};

Map<String, dynamic> _session({
  String id = _sessionId,
  String courseId = _courseId,
  int version = 3,
  String status = 'scheduled',
  String deliveryMode = 'in_person',
  String? location,
  String? branchId,
  TrainingCourseType? trainingType,
}) => {
  'id': id,
  'course_id': courseId,
  'branch_id': branchId,
  'delivery_mode': deliveryMode,
  'location': location,
  'starts_at': '2026-12-05T09:00:00Z',
  'ends_at': '2026-12-05T11:00:00Z',
  'capacity': null,
  'training_type': trainingType?.name,
  'status': status,
  'version': version,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Map<String, dynamic> _course({
  String id = _courseId,
  String nameEn = 'Test course',
  TrainingCourseType? trainingType = TrainingCourseType.internal,
}) => {
  'id': id,
  'provider_id': null,
  'code': null,
  'name_ar': 'دورة الاختبار',
  'name_en': nameEn,
  'name_fr': 'Cours test',
  'description_ar': null,
  'description_en': null,
  'description_fr': null,
  'training_type': trainingType?.name,
  'status': 'active',
  'version': 1,
  'created_at': '2026-12-01T00:00:00Z',
  'updated_at': '2026-12-01T00:00:00Z',
};

Map<String, dynamic> _branch({
  String id = _branchId,
  String code = 'NORTH',
  String nameAr = 'الشمال',
  String nameEn = 'North branch',
  String nameFr = 'Succursale nord',
}) => {
  'id': id,
  'code': code,
  'name_ar': nameAr,
  'name_en': nameEn,
  'name_fr': nameFr,
  'version': 1,
  'archived': false,
};

Widget _app(MockClient client, {Locale locale = const Locale('en')}) =>
    ProviderScope(
      overrides: [
        sessionProvider.overrideWith(_TrainingSessionsSession.new),
        hostProvider.overrideWithValue(
          HostClient(
            Uri.parse('https://training-sessions-test.invalid'),
            client,
            allowLoopbackHttp: false,
          ),
        ),
      ],
      child: MaterialApp(
        locale: locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const TrainingSessionsPage(company: _company),
      ),
    );

Future<void> _mount(
  WidgetTester tester,
  MockClient client, {
  Locale locale = const Locale('en'),
}) async {
  addTearDown(client.close);
  await tester.pumpWidget(_app(client, locale: locale));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('new session requires a configured course type', (tester) async {
    var createRequests = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({'sessions': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({
          'courses': [_course(trainingType: null)],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'POST' && request.url.path == _sessionsPath) {
        createRequests++;
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-add')));
    await tester.pumpAndSettle();

    expect(createRequests, 0);
    expect(find.byKey(const ValueKey('training-session-course')), findsNothing);
    expect(
      find.text('No course has a configured training type. Set a course type in the training catalog first.'),
      findsOneWidget,
    );
  });

  testWidgets('configured course type labels follow the selected locale', (tester) async {
    for (final (locale, branchName, courseType) in [
      (const Locale('ar'), 'الشمال', 'داخلي'),
      (const Locale('en'), 'North branch', 'Internal'),
      (const Locale('fr'), 'Succursale nord', 'Interne'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _branchesPath) {
          return _json({'branches': [_branch()], 'can_manage': false}, 200);
        }
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({'sessions': [], 'capabilities': _capabilities(manage: true)}, 200);
        }
        if (request.method == 'GET' && request.url.path == _coursesPath) {
          return _json({
            'courses': [
              _course(),
              _course(id: _unconfiguredCourseId, trainingType: null),
            ],
            'capabilities': _capabilities(manage: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text(branchName).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-session-add')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-session-course')));
      await tester.pumpAndSettle();
      expect(find.textContaining(courseType), findsWidgets);
      expect(
        find.textContaining(switch (locale.languageCode) {
          'ar' => 'غير محدد',
          'fr' => 'Non configuré',
          _ => 'Not configured',
        }),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('session edit retains only its existing unconfigured course', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [
            _session(
              courseId: _unconfiguredCourseId,
              status: 'draft',
              branchId: _branchId,
              trainingType: null,
            ),
          ],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({
          'courses': [
            _course(
              id: _unconfiguredCourseId,
              nameEn: 'Existing untyped course',
              trainingType: null,
            ),
            _course(
              id: _otherUnconfiguredCourseId,
              nameEn: 'Other untyped course',
              trainingType: null,
            ),
            _course(),
          ],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-edit-$_sessionId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-course')));
    await tester.pumpAndSettle();

    expect(find.textContaining('Existing untyped course · Not configured'), findsWidgets);
    expect(find.textContaining('Other untyped course'), findsNothing);
    expect(find.textContaining('Test course · Internal'), findsWidgets);
  });

  testWidgets('read-only session access shows schedule but no mutation controls', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [_session(branchId: _branchId)],
          'capabilities': _capabilities(read: true),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, locale: const Locale('fr'));
    expect(find.text('Sessions de formation'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsOneWidget);
    expect(find.text('Planifiée'), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-add')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-edit-$_sessionId')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('session branch labels use localized names and safe fallbacks', (tester) async {
    for (final (locale, branchLabel, localizedName) in [
      (const Locale('ar'), 'الفرع', 'الشمال'),
      (const Locale('en'), 'Branch', 'North branch'),
      (const Locale('fr'), 'Succursale', 'Succursale nord'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
            'sessions': [
              _session(id: _sessionId, branchId: _branchId),
              _session(
                id: '97000000-0000-4000-a000-000000000011',
                branchId: _codeFallbackBranchId,
              ),
              _session(
                id: '97000000-0000-4000-a000-000000000012',
                branchId: _idFallbackBranchId,
              ),
            ],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        if (request.method == 'GET' && request.url.path == _branchesPath) {
          return _json({
            'branches': [
              _branch(),
              _branch(
                id: _codeFallbackBranchId,
                code: 'EAST',
                nameAr: '   ',
                nameEn: '',
                nameFr: '  ',
              ),
            ],
            'can_manage': false,
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      expect(
        find.textContaining('$branchLabel: $localizedName'),
        findsOneWidget,
      );
      expect(find.textContaining('$branchLabel: EAST'), findsOneWidget);
      expect(
        find.textContaining('$branchLabel: $_idFallbackBranchId'),
        findsOneWidget,
      );
      await tester.tap(
        find.byKey(const ValueKey('training-sessions-branch-picker')),
      );
      await tester.pumpAndSettle();
      expect(find.text('EAST'), findsOneWidget);
      await tester.tap(find.text('EAST'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('empty session locations are omitted while configured locations remain visible', (tester) async {
    for (final (locale, locationLabel) in [
      (const Locale('en'), 'Location'),
      (const Locale('ar'), 'الموقع'),
      (const Locale('fr'), 'Lieu'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
            'sessions': [
              _session(id: _sessionId, location: ''),
              _session(
                id: '97000000-0000-4000-a000-000000000007',
                location: '   ',
              ),
              _session(
                id: '97000000-0000-4000-a000-000000000008',
                location: 'Training room 4',
              ),
            ],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      expect(find.textContaining('Training room 4'), findsOneWidget);
      expect(find.textContaining(locationLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('unknown session delivery mode uses a localized fallback', (tester) async {
    for (final (locale, label) in [
      (const Locale('ar'), 'نمط غير متاح'),
      (const Locale('en'), 'Mode unavailable'),
      (const Locale('fr'), 'Mode indisponible'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
            'sessions': [_session(deliveryMode: 'future_mode')],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      expect(find.textContaining(label), findsOneWidget);
      expect(find.textContaining('future_mode'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('unknown session status uses a localized fallback', (tester) async {
    for (final (locale, label) in [
      (const Locale('ar'), 'حالة غير معروفة'),
      (const Locale('en'), 'Unknown status'),
      (const Locale('fr'), 'Statut inconnu'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
            'sessions': [_session(status: 'future_state')],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      expect(find.textContaining(label), findsOneWidget);
      expect(find.textContaining('future_state'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('session list shows only the returned type snapshot and preserves null as unconfigured', (tester) async {
    for (final (locale, typed, unconfigured) in [
      (const Locale('ar'), 'لقطة نوع التدريب: خارجي', 'لقطة نوع التدريب: غير محدد'),
      (const Locale('en'), 'Training type snapshot: External', 'Training type snapshot: Not configured'),
      (const Locale('fr'), 'Instantané du type de formation: Externe', 'Instantané du type de formation: Non configuré'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
            'sessions': [
              _session(trainingType: TrainingCourseType.external),
              _session(
                id: '97000000-0000-4000-a000-000000000005',
                trainingType: null,
              ),
            ],
            'capabilities': _capabilities(read: true),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });

      await _mount(tester, client, locale: locale);
      expect(find.textContaining(typed), findsOneWidget);
      expect(find.textContaining(unconfigured), findsOneWidget);
      expect(
        find.byType(DropdownButtonFormField<TrainingCourseType>),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('training-session-add')), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('branch filter sends only the explicit branch query', (tester) async {
    final requests = <http.Request>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        requests.add(request);
        return _json({'sessions': [], 'capabilities': _capabilities(read: true)}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.enterText(
      find.byKey(const ValueKey('training-sessions-branch-filter')),
      _branchId,
    );
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-apply')));
    await tester.pumpAndSettle();

    expect(requests, hasLength(2));
    expect(requests.first.url.queryParameters, isEmpty);
    expect(requests.last.url.queryParameters, {'branch_id': _branchId});
  });

  testWidgets('branch-only actors choose a listed branch and use scoped capabilities', (tester) async {
    final scopes = <Uri>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        scopes.add(request.url);
        return _json({
          'sessions': [_session(branchId: _branchId)],
          'capabilities': _capabilities(read: true, manage: true),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    expect(find.text('Company-wide scope'), findsNothing);
    await tester.tap(find.text('North branch').last);
    await tester.pumpAndSettle();

    expect(scopes, hasLength(2));
    expect(scopes.first.queryParameters, isEmpty);
    expect(scopes.last.queryParameters, {'branch_id': _branchId});
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-add')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-edit-$_sessionId')), findsOneWidget);
  });

  testWidgets('company managers get company-wide controls only in explicit scope', (tester) async {
    final scopes = <Uri>[];
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        scopes.add(request.url);
        return _json({
          'sessions': [
            _session(id: _sessionId, status: 'scheduled'),
            _session(
              id: '97000000-0000-4000-a000-000000000005',
              branchId: _branchId,
            ),
          ],
          'capabilities': _capabilities(
            read: true,
            manage: true,
            manageCompany: true,
          ),
        }, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    expect(find.byKey(const ValueKey('training-session-add')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-edit-$_sessionId')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Company-wide scope').last);
    await tester.pumpAndSettle();

    expect(scopes, hasLength(2));
    expect(scopes.last.queryParameters, isEmpty);
    expect(find.byKey(const ValueKey('training-session-add')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-$_sessionId')), findsOneWidget);
    expect(find.byKey(const ValueKey('training-session-97000000-0000-4000-a000-000000000005')), findsNothing);
    expect(find.byKey(const ValueKey('training-session-edit-$_sessionId')), findsOneWidget);
  });

  testWidgets('company scope label is localized for Arabic and French', (tester) async {
    for (final (locale, label) in [
      (const Locale('ar'), 'نطاق الشركة'),
      (const Locale('fr'), 'Périmètre entreprise'),
    ]) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _branchesPath) {
          return _json({'branches': [_branch()], 'can_manage': false}, 200);
        }
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
            'sessions': [_session()],
            'capabilities': _capabilities(
              read: true,
              manageCompany: true,
            ),
          }, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });
      addTearDown(client.close);
      await tester.pumpWidget(_app(client, locale: locale));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
      await tester.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('branch-scoped capability envelope controls list and write visibility', (tester) async {
    final roles = <Map<String, dynamic>>[
      _capabilities(read: true),
      _capabilities(manage: true),
      _capabilities(enroll: true),
      _capabilities(recordAttendance: true),
      _capabilities(review: true),
    ];
    for (final capabilities in roles) {
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _branchesPath) {
          return _json({'branches': [_branch()], 'can_manage': false}, 200);
        }
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          requests.add(request);
          return _json({'sessions': [], 'capabilities': capabilities}, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });
      addTearDown(client.close);
      await tester.pumpWidget(_app(client));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('training-session-add')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('North branch').last);
      await tester.pumpAndSettle();

      expect(requests.last.url.queryParameters, {'branch_id': _branchId});
      expect(
        find.byKey(const ValueKey('training-session-add')),
        capabilities['can_manage'] == true ? findsOneWidget : findsNothing,
      );
      expect(requests.first.url.queryParameters, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('denied or empty branch picker falls back to explicit UUID input', (tester) async {
    for (final branchResponse in <http.Response>[
      _json({'error': 'forbidden'}, 403),
      _json({'branches': [], 'can_manage': false}, 200),
    ]) {
      final filtered = <Uri>[];
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _branchesPath) {
          return branchResponse;
        }
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          filtered.add(request.url);
          return _json({'sessions': [], 'capabilities': _capabilities(read: true)}, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });
      addTearDown(client.close);
      await tester.pumpWidget(_app(client));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('training-sessions-branch-filter')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('training-sessions-branch-filter')),
        _branchId,
      );
      await tester.tap(find.byKey(const ValueKey('training-sessions-branch-apply')));
      await tester.pumpAndSettle();
      expect(filtered.last.queryParameters, {'branch_id': _branchId});
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('create sends explicit nullable fields and requires status', (tester) async {
    http.Request? post;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({'sessions': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _sessionsPath) {
        post = request;
        return _json({'session': {'id': _sessionId}}, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client, locale: const Locale('ar'));
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الشمال').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-course')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('دورة الاختبار · داخلي').last);
    await tester.tap(find.byKey(const ValueKey('training-session-branch-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الفرع المحدد أعلاه').last);
    await tester.tap(find.byKey(const ValueKey('training-session-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('الشمال').last);
    await tester.tap(find.byKey(const ValueKey('training-session-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('عن بُعد').last);
    await tester.enterText(find.byKey(const ValueKey('training-session-starts-at')), '2026-12-05T09:00:00Z');
    await tester.enterText(find.byKey(const ValueKey('training-session-ends-at')), '2026-12-05T11:00:00Z');
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();
    expect(post, isNull);
    expect(find.text('هذا الحقل مطلوب.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('training-session-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('مسودة').last);
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();

    expect(post, isNotNull);
    expect(jsonDecode(post!.body), {
      'course_id': _courseId,
      'branch_id': _branchId,
      'delivery_mode': 'remote',
      'location': null,
      'starts_at': '2026-12-05T09:00:00Z',
      'ends_at': '2026-12-05T11:00:00Z',
      'capacity': null,
      'status': 'draft',
    });
    expect(post!.headers['x-operation-id'], isNotEmpty);
    expect(post!.headers.containsKey('if-match'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('stale update pins version, then refreshes session list on conflict', (tester) async {
    http.Request? patch;
    var sessionReads = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        sessionReads++;
        return _json({
          'sessions': [_session(branchId: _branchId, version: sessionReads == 1 ? 3 : 4)],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'PATCH' && request.url.path == '$_sessionsPath/$_sessionId') {
        patch = request;
        return _json({'error': 'training_conflict'}, 409);
      }
      return _json({'error': 'not_found'}, 404);
    });

    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-edit-$_sessionId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-status')));
    await tester.pumpAndSettle();
    expect(find.text('Draft'), findsNothing);
    expect(find.text('Completed'), findsWidgets);
    expect(find.text('Cancelled'), findsWidgets);
    await tester.tap(find.text('Scheduled').last);
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();

    expect(patch, isNotNull);
    expect(patch!.headers['if-match'], '3');
    expect(patch!.headers['x-operation-id'], isNotEmpty);
    expect(jsonDecode(patch!.body), {
      'course_id': _courseId,
      'branch_id': null,
      'delivery_mode': 'in_person',
      'location': null,
      'starts_at': '2026-12-05T09:00:00Z',
      'ends_at': '2026-12-05T11:00:00Z',
      'capacity': null,
      'status': 'scheduled',
    });
    expect(sessionReads, 2);
    expect(find.textContaining('Version 4'), findsOneWidget);
    expect(
      find.text('The session changed. The schedule was refreshed; review it before retrying.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('timestamp form rejects noncanonical precision and invalid offsets', (tester) async {
    var posts = 0;
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({'sessions': [], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      if (request.method == 'POST' && request.url.path == _sessionsPath) {
        posts++;
        return _json({'session': {'id': _sessionId}}, 201);
      }
      return _json({'error': 'not_found'}, 404);
    });
    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-add')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-course')));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Test course · Internal').last);
    await tester.tap(find.byKey(const ValueKey('training-session-branch-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Company-wide (null)').last);
    await tester.tap(find.byKey(const ValueKey('training-session-mode')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('In person').last);
    await tester.enterText(find.byKey(const ValueKey('training-session-starts-at')), '2026-02-30T09:00:00Z');
    await tester.enterText(find.byKey(const ValueKey('training-session-ends-at')), '2026-12-05T11:00:00.1234567+14:01');
    await tester.tap(find.byKey(const ValueKey('training-session-status')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Draft').last);
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();
    expect(posts, 0);
    expect(find.textContaining('time zone'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('training-session-starts-at')),
      '2026-12-05T09:00:00.123456+14:00',
    );
    await tester.enterText(
      find.byKey(const ValueKey('training-session-ends-at')),
      '2026-12-05T11:00:00.123456+14:00',
    );
    await tester.tap(find.byKey(const ValueKey('training-session-save')));
    await tester.pumpAndSettle();
    expect(posts, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('terminal session status can only remain unchanged', (tester) async {
    for (final status in ['cancelled', 'completed']) {
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path == _branchesPath) {
          return _json({'branches': [_branch()], 'can_manage': false}, 200);
        }
        if (request.method == 'GET' && request.url.path == _sessionsPath) {
          return _json({
          'sessions': [_session(branchId: _branchId, status: status)],
            'capabilities': _capabilities(manage: true),
          }, 200);
        }
        if (request.method == 'GET' && request.url.path == _coursesPath) {
          return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
        }
        return _json({'error': 'not_found'}, 404);
      });
      addTearDown(client.close);
      await tester.pumpWidget(_app(client));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('North branch').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-session-edit-$_sessionId')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('training-session-status')));
      await tester.pumpAndSettle();
      expect(find.text('Draft'), findsNothing);
      expect(find.text('Scheduled'), findsNothing);
      expect(find.text('Cancelled'), status == 'cancelled' ? findsWidgets : findsNothing);
      expect(find.text('Completed'), status == 'completed' ? findsWidgets : findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('draft status exposes only same-state, schedule, and cancel transitions', (tester) async {
    final client = MockClient((request) async {
      if (request.method == 'GET' && request.url.path == _branchesPath) {
        return _json({'branches': [_branch()], 'can_manage': false}, 200);
      }
      if (request.method == 'GET' && request.url.path == _sessionsPath) {
        return _json({
          'sessions': [_session(branchId: _branchId, status: 'draft')],
          'capabilities': _capabilities(manage: true),
        }, 200);
      }
      if (request.method == 'GET' && request.url.path == _coursesPath) {
        return _json({'courses': [_course()], 'capabilities': _capabilities(manage: true)}, 200);
      }
      return _json({'error': 'not_found'}, 404);
    });
    await _mount(tester, client);
    await tester.tap(find.byKey(const ValueKey('training-sessions-branch-picker')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('North branch').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-edit-$_sessionId')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('training-session-status')));
    await tester.pumpAndSettle();
    expect(find.text('Draft'), findsWidgets);
    expect(find.text('Scheduled'), findsWidgets);
    expect(find.text('Cancelled'), findsWidgets);
    expect(find.text('Completed'), findsNothing);
  });
}
