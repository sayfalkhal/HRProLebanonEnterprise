import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/data/recruitment_referral_client.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

http.Response _json(Object value, [int status = 200]) => http.Response.bytes(
  utf8.encode(jsonEncode(value)),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

RecruitmentReferralClient _client(http.Client httpClient) =>
    RecruitmentReferralClient(
      HostClient(
        Uri.parse('https://api.example'),
        httpClient,
        allowLoopbackHttp: false,
      ),
    );

const _referral = RecruitmentReferral(
  id: 'referral-17',
  status: 'submitted',
  version: 4,
);

void main() {
  test('construction does not issue a request', () {
    var requestSent = false;
    final httpClient = MockClient((_) async {
      requestSent = true;
      return _json({});
    });
    addTearDown(httpClient.close);

    _client(httpClient);

    expect(requestSent, isFalse);
  });

  test('lists referral state and capabilities on the scoped route', () async {
    final requests = <http.Request>[];
    final httpClient = MockClient((request) async {
      requests.add(request);
      return _json({
        'items': [
          {
            'referral_id': _referral.id,
            'status': _referral.status,
            'version': _referral.version,
            'capabilities': {'manage': true},
          },
        ],
        'capabilities': {
          'read': true,
          'submit': false,
          'manage': false,
          'identity_source_available': true,
        },
      });
    });
    addTearDown(httpClient.close);

    final result = await _client(httpClient).list(
      token: 'access-token',
      company: 'company-a',
      request: 'request-17',
    );

    expect(requests, hasLength(1));
    expect(requests.single.method, 'GET');
    expect(
      requests.single.url.path,
      '/v1/companies/company-a/recruitment/requests/request-17/referrals',
    );
    expect(requests.single.url.queryParameters, isEmpty);
    expect(result.items.single.id, _referral.id);
    expect(result.items.single.status, 'submitted');
    expect(result.items.single.version, 4);
    expect(result.items.single.capabilities, {'manage': true});
    expect(result.capabilities, {
      'read': true,
      'submit': false,
      'manage': false,
      'identity_source_available': true,
    });
  });

  test('creates with only the opaque source token and operation ID', () async {
    late http.Request seen;
    final httpClient = MockClient((request) async {
      seen = request;
      return _json({
        'referral_id': _referral.id,
        'status': _referral.status,
        'version': _referral.version,
      }, 201);
    });
    addTearDown(httpClient.close);

    await _client(httpClient).create(
      token: 'access-token',
      company: 'company-a',
      request: 'request-17',
      sourceToken: 'opaque-consented-source-token',
      operationId: 'operation-create-1',
    );

    expect(seen.method, 'POST');
    expect(
      seen.url.path,
      '/v1/companies/company-a/recruitment/requests/request-17/referrals',
    );
    expect(seen.url.queryParameters, isEmpty);
    expect(seen.headers['x-operation-id'], 'operation-create-1');
    final body = Map<String, dynamic>.from(jsonDecode(seen.body) as Map);
    expect(body, {'source_token': 'opaque-consented-source-token'});
    expect(body.keys, isNot(contains('candidate_id')));
    expect(body.keys, isNot(contains('name')));
    expect(body.keys, isNot(contains('email')));
    expect(body.keys, isNot(contains('phone')));
    expect(body.keys, isNot(contains('cv')));
  });

  test('transitions use the request scoped route, operation ID, and version', () async {
    late http.Request seen;
    final httpClient = MockClient((request) async {
      seen = request;
      return _json({
        'referral_id': _referral.id,
        'status': 'under_review',
        'version': 5,
      });
    });
    addTearDown(httpClient.close);

    final updated = await _client(httpClient).transition(
      token: 'access-token',
      company: 'company-a',
      request: 'request-17',
      referral: _referral,
      toStatus: 'under_review',
      operationId: 'operation-transition-1',
    );

    expect(seen.method, 'POST');
    expect(
      seen.url.path,
      '/v1/companies/company-a/recruitment/requests/request-17/referrals/'
      'referral-17/transition',
    );
    expect(seen.url.queryParameters, isEmpty);
    expect(seen.headers['x-operation-id'], 'operation-transition-1');
    expect(seen.headers['if-match'], '4');
    expect(jsonDecode(seen.body), {'to_status': 'under_review'});
    expect(updated.status, 'under_review');
    expect(updated.version, 5);
  });

  test('rejects invalid transitions before contacting the transport', () async {
    var requestCount = 0;
    final httpClient = MockClient((_) async {
      requestCount++;
      return _json({});
    });
    addTearDown(httpClient.close);
    final api = _client(httpClient);

    await expectLater(
      api.transition(
        token: 'access-token',
        company: 'company-a',
        request: 'request-17',
        referral: _referral,
        toStatus: 'accepted',
        operationId: 'operation-invalid-1',
      ),
      throwsArgumentError,
    );
    await expectLater(
      api.transition(
        token: 'access-token',
        company: 'company-a',
        request: 'request-17',
        referral: const RecruitmentReferral(
          id: 'referral-18',
          status: 'under_review',
          version: 8,
        ),
        toStatus: 'withdrawn',
        operationId: 'operation-invalid-2',
      ),
      throwsArgumentError,
    );

    expect(requestCount, 0);
  });

  test('transition matrix permits only forward and withdrawal transitions', () async {
    const allowed = {
      'submitted': {'under_review', 'withdrawn'},
      'under_review': {'accepted', 'rejected'},
      'accepted': <String>{},
      'rejected': <String>{},
      'withdrawn': <String>{},
    };
    const states = [
      'submitted',
      'under_review',
      'accepted',
      'rejected',
      'withdrawn',
    ];

    final validRequests = <http.Request>[];
    final validHttpClient = MockClient((request) async {
      validRequests.add(request);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return _json({
        'referral_id': 'referral-matrix',
        'status': body['to_status'],
        'version': 2,
      });
    });
    addTearDown(validHttpClient.close);
    final validApi = _client(validHttpClient);

    for (final entry in allowed.entries) {
      for (final toStatus in entry.value) {
        final result = await validApi.transition(
          token: 'access-token',
          company: 'company-a',
          request: 'request-17',
          referral: RecruitmentReferral(
            id: 'referral-matrix',
            status: entry.key,
            version: 1,
          ),
          toStatus: toStatus,
          operationId: 'matrix-${entry.key}-$toStatus',
        );
        expect(result.status, toStatus);
      }
    }

    expect(validRequests, hasLength(4));
    expect(
      validRequests.map((request) => jsonDecode(request.body)['to_status']),
      containsAll(['under_review', 'withdrawn', 'accepted', 'rejected']),
    );

    var invalidRequestCount = 0;
    final invalidHttpClient = MockClient((_) async {
      invalidRequestCount++;
      return _json({});
    });
    addTearDown(invalidHttpClient.close);
    final invalidApi = _client(invalidHttpClient);

    for (final fromStatus in states) {
      for (final toStatus in states) {
        if (allowed[fromStatus]!.contains(toStatus)) continue;
        await expectLater(
          invalidApi.transition(
            token: 'access-token',
            company: 'company-a',
            request: 'request-17',
            referral: RecruitmentReferral(
              id: 'referral-matrix',
              status: fromStatus,
              version: 1,
            ),
            toStatus: toStatus,
            operationId: 'matrix-$fromStatus-$toStatus',
          ),
          throwsArgumentError,
          reason: '$fromStatus to $toStatus should be denied locally',
        );
      }
    }

    expect(invalidRequestCount, 0);
  });

  test('accepts only the referral status allowlist', () {
    for (final status in const [
      'submitted',
      'under_review',
      'accepted',
      'rejected',
      'withdrawn',
    ]) {
      expect(
        RecruitmentReferral.fromJson({
          'referral_id': 'referral-17',
          'status': status,
          'version': 1,
        }).status,
        status,
      );
    }

    for (final status in const ['pending', 'hired', 'deleted', '']) {
      expect(
        () => RecruitmentReferral.fromJson({
          'referral_id': 'referral-17',
          'status': status,
          'version': 1,
        }),
        throwsFormatException,
      );
    }
  });

  test('rejects personal data and unknown keys in response items', () async {
    for (final extra in const [
      {'candidate_name': 'Synthetic Candidate'},
      {'email': 'candidate@example.test'},
      {'phone': '+000000000'},
      {'cv': 'private document'},
      {'unexpected': true},
    ]) {
      final httpClient = MockClient((_) async => _json({
        'items': [
          {
            'referral_id': _referral.id,
            'status': _referral.status,
            'version': _referral.version,
            ...extra,
          },
        ],
        'capabilities': {'read': true},
      }));
      addTearDown(httpClient.close);

      await expectLater(
        _client(httpClient).list(
          token: 'access-token',
          company: 'company-a',
          request: 'request-17',
        ),
        throwsFormatException,
      );
    }
  });

  test('direct referral parsing rejects PII and unknown fields', () {
    for (final extra in const [
      {'candidate_name': 'Synthetic Candidate'},
      {'email': 'candidate@example.test'},
      {'phone': '+000000000'},
      {'cv': 'private document'},
      {'unexpected': true},
    ]) {
      expect(
        () => RecruitmentReferral.fromJson({
          'referral_id': _referral.id,
          'status': _referral.status,
          'version': _referral.version,
          ...extra,
        }),
        throwsFormatException,
      );
    }
  });

  test('capabilities accept only the allowlisted keys with boolean values', () async {
    for (final invalidCapabilities in const [
      {'candidate_email': 'candidate@example.test'},
      {'unknown': true},
      {'read': 'yes'},
    ]) {
      for (final perItem in [false, true]) {
        final httpClient = MockClient((_) async => _json({
          'items': [
            {
              'referral_id': _referral.id,
              'status': _referral.status,
              'version': _referral.version,
              if (perItem) 'capabilities': invalidCapabilities,
            },
          ],
          'capabilities': perItem ? <String, bool>{'read': true} : invalidCapabilities,
        }));
        addTearDown(httpClient.close);

        await expectLater(
          _client(httpClient).list(
            token: 'access-token',
            company: 'company-a',
            request: 'request-17',
          ),
          throwsFormatException,
        );
      }
    }
  });

  test('rejects unexpected top level and create response fields', () async {
    for (final response in [
      {
        'items': <Object>[],
        'capabilities': <String, Object>{},
        'employee_email': 'candidate@example.test',
      },
      {
        'referral_id': _referral.id,
        'status': _referral.status,
        'version': _referral.version,
        'candidate_name': 'Synthetic Candidate',
      },
    ]) {
      final httpClient = MockClient((_) async => _json(response));
      addTearDown(httpClient.close);
      final api = _client(httpClient);

      if (response.containsKey('items')) {
        await expectLater(
          api.list(
            token: 'access-token',
            company: 'company-a',
            request: 'request-17',
          ),
          throwsFormatException,
        );
      } else {
        await expectLater(
          api.create(
            token: 'access-token',
            company: 'company-a',
            request: 'request-17',
            sourceToken: 'opaque-consented-source-token',
            operationId: 'operation-create-2',
          ),
          throwsFormatException,
        );
      }
    }
  });

  test('maps authorization, concurrency, and rate limit failures', () async {
    const expected = {
      401: ApiFailure.unauthorized,
      403: ApiFailure.forbidden,
      409: ApiFailure.conflict,
      412: ApiFailure.conflict,
      429: ApiFailure.rateLimited,
    };

    for (final entry in expected.entries) {
      final httpClient = MockClient((_) async => _json({}, entry.key));
      addTearDown(httpClient.close);

      await expectLater(
        _client(httpClient).list(
          token: 'access-token',
          company: 'company-a',
          request: 'request-17',
        ),
        throwsA(
          isA<HostError>().having(
            (error) => error.reason,
            'reason',
            entry.value,
          ),
        ),
      );
    }
  });
}
