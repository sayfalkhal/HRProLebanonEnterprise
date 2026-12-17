import 'dart:convert';
import 'dart:io';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/device_network.dart';
import '../data/attendance.dart';
import '../data/attendance_device_sync_store.dart';
import '../data/store.dart';
import 'directory_input.dart';

final class AttendanceRequest {
  AttendanceRequest(this.store, this.attendance)
    : deviceSyncStore = AttendanceDeviceSyncStore(store.pool);

  final Store store;
  final Attendance attendance;
  final AttendanceDeviceSyncStore deviceSyncStore;
  static final _route = RegExp(
    '^/v1/companies/($directoryUuid)/attendance(?:/(.*))?\$',
    caseSensitive: false,
  );
  static const _directions = {
    'in',
    'out',
    'break_start',
    'break_end',
    'unknown',
  };
  static const _periodEvents = {
    'submitted',
    'approved',
    'rejected',
    'closed',
    'reopened',
  };

  Future<bool> handle(HttpRequest request) async {
    final match = _route.firstMatch(request.uri.path);
    if (match == null) return false;
    final company = match.group(1)!.toLowerCase();
    final segments = match.group(2)?.split('/') ?? const <String>[];
    final token = bearerToken(request);
    final actor = token == null ? null : await store.sessionUser(token);
    if (actor == null) {
      jsonReply(request.response, 401, {'error': 'unauthorized'});
      return true;
    }
    try {
      if (segments.length == 1 &&
          segments[0] == 'night-window' &&
          request.method == 'GET') {
        jsonReply(request.response, 200, {
          'night_windows': await attendance.nightWindows(
            actor: actor,
            company: company,
          ),
        });
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'night-window' &&
          request.method == 'POST') {
        final body = await _body(request);
        final startTime = _text(body['start_time'], 5, required: true);
        final endTime = _text(body['end_time'], 5, required: true);
        final startMinute = _minuteOfDay(startTime, 'start_time');
        final endMinute = _minuteOfDay(endTime, 'end_time');
        if (startMinute == endMinute) {
          throw const FormatException(
            'Night window must be shorter than 24 hours',
          );
        }
        final window = await attendance.configureNightWindow(
          actor: actor,
          company: company,
          operation: operationId(request),
          effectiveFrom: _date(body['effective_from'], 'effective_from'),
          startMinute: startMinute,
          endMinute: endMinute,
        );
        jsonReply(request.response, 201, {'night_window': window});
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'holidays' &&
          request.method == 'GET') {
        final branchValue = request.uri.queryParameters['branch_id'];
        final employeeValue = request.uri.queryParameters['employee_id'];
        final contractValue = request.uri.queryParameters['contract_id'];
        final employmentTypeValue =
            request.uri.queryParameters['employment_type_id'];
        final employeeGroupValue =
            request.uri.queryParameters['employee_group_id'];
        if ((contractValue != null && employeeValue == null) ||
            (contractValue != null &&
                [branchValue, employmentTypeValue, employeeGroupValue]
                    .any((value) => value != null)) ||
            [
                  branchValue,
                  contractValue == null ? employeeValue : contractValue,
                  employmentTypeValue,
                  employeeGroupValue,
                ]
                .where((value) => value != null)
                .length >
            1) {
          throw const FormatException('Choose one holiday scope');
        }
        jsonReply(request.response, 200, {
          'holidays': await attendance.holidays(
            actor: actor,
            company: company,
            branch: branchValue == null ? null : _uuid(branchValue),
            employee: employeeValue == null ? null : _uuid(employeeValue),
            contractId: contractValue == null ? null : _uuid(contractValue),
            employmentType: employmentTypeValue == null
                ? null
                : _uuid(employmentTypeValue),
            employeeGroup: employeeGroupValue == null
                ? null
                : _uuid(employeeGroupValue),
          ),
        });
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'holidays' &&
          segments[2] == 'applicability-rules' &&
          request.method == 'GET') {
        final employeeValue = request.uri.queryParameters['employee_id'];
        final contractValue = request.uri.queryParameters['contract_id'];
        if (employeeValue == null || contractValue == null ||
            request.uri.queryParameters.keys.any(
              (key) => !{'employee_id', 'contract_id'}.contains(key),
            )) {
          throw const FormatException(
            'Employee and contract are required to read contract applicability',
          );
        }
        final holidays = await attendance.holidays(
          actor: actor,
          company: company,
          holiday: _uuid(segments[1]),
          employee: _uuid(employeeValue),
          contractId: _uuid(contractValue),
        );
        final holidayId = _uuid(segments[1]);
        final matching = holidays.where((holiday) => holiday['id'] == holidayId);
        if (matching.isEmpty) {
          throw const AttendanceResourceNotFound();
        }
        final ruleHistory = matching.first['applicability_rule_history'];
        jsonReply(request.response, 200, {
          'holiday_id': matching.first['id'],
          'holiday_on': matching.first['holiday_on'],
          'employee_id': _uuid(employeeValue),
          'contract_id': _uuid(contractValue),
          'contract_eligibility': matching.first['contract_eligibility_as_of'],
          'contract_eligibility_event_id':
              matching.first['contract_eligibility_event_id'],
          'contract_eligibility_effective_on':
              matching.first['contract_eligibility_effective_on'],
          'contract_eligibility_event_version':
              matching.first['contract_eligibility_event_version'],
          'rules': ruleHistory is List
              ? ruleHistory
                  .where(
                    (rule) =>
                        rule is Map && rule['contract_id'] == _uuid(contractValue),
                  )
                  .toList()
              : const <dynamic>[],
        });
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'holidays' &&
          request.method == 'POST') {
        final body = await _body(request);
        final workRequired = body['work_required'] ?? false;
        if (workRequired is! bool) {
          throw const FormatException('Invalid holiday work policy');
        }
        final nameAr = _text(body['name_ar'], 120);
        final nameEn = _text(body['name_en'], 120);
        final nameFr = _text(body['name_fr'], 120);
        final holidayScope = body['holiday_scope'] ?? 'company';
        if (holidayScope is! String ||
            !{'company', 'public_reference'}.contains(holidayScope)) {
          throw const FormatException('Invalid holiday scope');
        }
        final sourceReference = _text(body['source_reference'], 500);
        if (holidayScope == 'public_reference' && sourceReference.isEmpty) {
          throw const FormatException('Official source reference is required');
        }
        final publicSourceScope =
            body['public_source_scope'] ??
            (holidayScope == 'public_reference'
                ? 'other_official_source'
                : 'not_applicable');
        if (publicSourceScope is! String ||
            !{
              'not_applicable',
              'decree_15215',
              'prime_minister_memo',
              'bdl_banking_calendar',
              'other_official_source',
            }.contains(publicSourceScope) ||
            (holidayScope == 'public_reference' &&
                publicSourceScope == 'not_applicable') ||
            (holidayScope == 'company' &&
                publicSourceScope != 'not_applicable')) {
          throw const FormatException('Invalid public holiday source scope');
        }
        final publicDateStatus =
            body['public_date_status'] ??
            (holidayScope == 'public_reference'
                ? 'unverified'
                : 'not_applicable');
        if (publicDateStatus is! String ||
            !{
              'not_applicable',
              'confirmed',
              'tentative',
              'unverified',
            }.contains(publicDateStatus) ||
            (holidayScope == 'public_reference' &&
                publicDateStatus == 'not_applicable') ||
            (holidayScope == 'company' &&
                publicDateStatus != 'not_applicable')) {
          throw const FormatException('Invalid public holiday date status');
        }
        if (holidayScope == 'public_reference' && workRequired) {
          throw const FormatException(
            'Review applicability before setting the work policy',
          );
        }
        if (nameAr.isEmpty && nameEn.isEmpty && nameFr.isEmpty) {
          throw const FormatException('A holiday name is required');
        }
        final holiday = await attendance.createHoliday(
          actor: actor,
          company: company,
          operation: operationId(request),
          date: _date(body['holiday_on'], 'holiday_on'),
          nameAr: nameAr,
          nameEn: nameEn,
          nameFr: nameFr,
          workRequired: workRequired,
          holidayScope: holidayScope,
          sourceReference: sourceReference,
          publicSourceScope: publicSourceScope,
          publicDateStatus: publicDateStatus,
        );
        jsonReply(request.response, 201, {'holiday': holiday});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'holidays' &&
          segments[2] == 'applicability' &&
          request.method == 'POST') {
        final body = await _body(request);
        final applicability = body['applicability'];
        final workRequired = body['work_required'] ?? false;
        if (applicability is! String ||
            !{'applicable', 'not_applicable'}.contains(applicability) ||
            workRequired is! bool ||
            (applicability == 'not_applicable' && workRequired)) {
          throw const FormatException('Invalid public holiday review');
        }
        final result = await attendance.reviewHolidayApplicability(
          actor: actor,
          company: company,
          holiday: _uuid(segments[1]),
          operation: operationId(request),
          applicability: applicability,
          workRequired: workRequired,
          reason: _text(body['reason'], 500, required: true),
        );
        jsonReply(request.response, 201, {'review': result});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'holidays' &&
          segments[2] == 'applicability-rules' &&
          request.method == 'POST') {
        final body = await _body(request);
        final branchValue = body['branch_id'];
        final employeeValue = body['employee_id'];
        final contractValue = body['contract_id'];
        final employmentTypeValue = body['employment_type_id'];
        final employeeGroupValue = body['employee_group_id'];
        final invalidTarget = contractValue == null
            ? [branchValue, employeeValue, employmentTypeValue, employeeGroupValue]
                    .where((value) => value != null)
                    .length !=
                1
            : employeeValue == null ||
                [branchValue, employmentTypeValue, employeeGroupValue]
                    .any((value) => value != null);
        if (invalidTarget) {
          throw const FormatException('Choose one holiday rule target');
        }
        final applicability = body['applicability'];
        if (applicability is! String ||
            !{'applicable', 'not_applicable'}.contains(applicability)) {
          throw const FormatException('Invalid holiday applicability');
        }
        final result = await attendance.createHolidayApplicabilityRule(
          actor: actor,
          company: company,
          holiday: _uuid(segments[1]),
          branch: branchValue == null ? null : _uuid(branchValue),
          employee: employeeValue == null ? null : _uuid(employeeValue),
          contractId: contractValue == null ? null : _uuid(contractValue),
          employmentType: employmentTypeValue == null
              ? null
              : _uuid(employmentTypeValue),
          employeeGroup: employeeGroupValue == null
              ? null
              : _uuid(employeeGroupValue),
          operation: operationId(request),
          effectiveFrom: _date(body['effective_from'], 'effective_from'),
          applicability: applicability,
          reason: _text(body['reason'], 500, required: true),
        );
        jsonReply(request.response, 201, {'rule': result});
        return true;
      }
      if (segments.length == 2 &&
          segments[0] == 'holidays' &&
          segments[1] == 'calendar-import' &&
          request.method == 'POST') {
        final body = await _body(request);
        final year = body['calendar_year'];
        final rawEntries = body['entries'];
        if (year is! int ||
            year < 2000 ||
            year > 2100 ||
            rawEntries is! List ||
            rawEntries.isEmpty ||
            rawEntries.length > 100) {
          throw const FormatException('Invalid public holiday calendar');
        }
        final entries = rawEntries
            .map((raw) {
              if (raw is! Map<String, dynamic>) {
                throw const FormatException(
                  'Invalid public holiday calendar entry',
                );
              }
              final holidayOn = _date(raw['holiday_on'], 'holiday_on');
              if (DateTime.parse(holidayOn).year != year) {
                throw const FormatException(
                  'Calendar entry year does not match',
                );
              }
              final nameAr = _text(raw['name_ar'], 120);
              final nameEn = _text(raw['name_en'], 120);
              final nameFr = _text(raw['name_fr'], 120);
              if (nameAr.isEmpty && nameEn.isEmpty && nameFr.isEmpty) {
                throw const FormatException('A holiday name is required');
              }
              final sourceScope = raw['public_source_scope'];
              final dateStatus = raw['public_date_status'];
              if (sourceScope is! String ||
                  !{
                    'decree_15215',
                    'prime_minister_memo',
                    'bdl_banking_calendar',
                    'other_official_source',
                  }.contains(sourceScope) ||
                  dateStatus is! String ||
                  !{
                    'confirmed',
                    'tentative',
                    'unverified',
                  }.contains(dateStatus)) {
                throw const FormatException(
                  'Invalid public holiday source metadata',
                );
              }
              return <String, dynamic>{
                'holiday_on': holidayOn,
                'name_ar': nameAr,
                'name_en': nameEn,
                'name_fr': nameFr,
                'source_reference': _text(
                  raw['source_reference'],
                  500,
                  required: true,
                ),
                'public_source_scope': sourceScope,
                'public_date_status': dateStatus,
              };
            })
            .toList(growable: false);
        final result = await attendance.importPublicHolidayCalendar(
          actor: actor,
          company: company,
          operation: operationId(request),
          year: year,
          entries: entries,
        );
        jsonReply(request.response, 201, {'result': result});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'holidays' &&
          segments[2] == 'archive' &&
          request.method == 'POST') {
        final holiday = await attendance.archiveHoliday(
          actor: actor,
          company: company,
          holiday: _uuid(segments[1]),
          operation: operationId(request),
        );
        jsonReply(request.response, 200, {'holiday': holiday});
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'devices' &&
          request.method == 'GET') {
        jsonReply(request.response, 200, {
          'devices': await attendance.devices(actor: actor, company: company),
        });
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'devices' &&
          request.method == 'POST') {
        final body = await _body(request);
        final manufacturer = _text(body['manufacturer'], 20, required: true);
        if (!{
          'zkteco',
          'fingertec',
          'suprema',
          'generic',
        }.contains(manufacturer)) {
          throw const FormatException('Invalid device manufacturer');
        }
        final rawHost = _text(body['host'], 64);
        final host = rawHost.isEmpty
            ? null
            : InternetAddress.tryParse(rawHost)?.address;
        if (rawHost.isNotEmpty &&
            (host == null ||
                !isPrivateAttendanceDeviceAddress(
                  host,
                  allowLoopback:
                      Platform.environment['HRPRO_RUN_DB_TESTS'] == '1',
                ))) {
          throw const FormatException(
            'Attendance devices must use a private LAN IP address',
          );
        }
        final rawPort = body['port'];
        if (rawPort != null && rawPort is! int) {
          throw const FormatException('Invalid device port');
        }
        final port = rawPort as int?;
        if ((host == null) != (port == null) ||
            port != null && (port < 1 || port > 65535)) {
          throw const FormatException('Host and port must be valid together');
        }
        final branchValue = body['branch_id'];
        final branch = branchValue == null || branchValue == ''
            ? null
            : _uuid(branchValue);
        final device = await attendance.createDevice(
          actor: actor,
          company: company,
          operation: operationId(request),
          name: _text(body['name'], 120, required: true),
          manufacturer: manufacturer,
          model: _text(body['model'], 120),
          serialNumber: _text(body['serial_number'], 120),
          host: host,
          port: port,
          branch: branch,
        );
        jsonReply(request.response, 201, {'device': device});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'sync-settings' &&
          request.method == 'GET') {
        final settings = await deviceSyncStore.readSettings(
          actor: actor,
          company: company,
          device: _uuid(segments[1]),
        );
        jsonReply(request.response, 200, {'settings': settings.toJson()});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'sync-settings' &&
          request.method == 'POST') {
        final body = await _body(request);
        final automaticSync = body['automatic_sync'];
        final intervalMinutes = body['interval_minutes'];
        final rawRetryDelays =
            body['retry_delays_seconds'] ?? const <Object?>[];
        if (automaticSync is! bool ||
            intervalMinutes is! int ||
            intervalMinutes < 1 ||
            intervalMinutes > 1440 ||
            rawRetryDelays is! List ||
            rawRetryDelays.length > 4) {
          throw const FormatException('Invalid device sync settings');
        }
        final retryDelaysSeconds = <int>[];
        for (final delay in rawRetryDelays) {
          if (delay is! int || delay < 0 || delay > 604800) {
            throw const FormatException('Invalid device sync settings');
          }
          retryDelaysSeconds.add(delay);
        }
        final settings = await deviceSyncStore.updateSettings(
          actor: actor,
          company: company,
          device: _uuid(segments[1]),
          operationId: operationId(request),
          automaticSync: automaticSync,
          intervalMinutes: intervalMinutes,
          retryDelaysSeconds: retryDelaysSeconds,
        );
        jsonReply(request.response, 200, {'settings': settings.toJson()});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'sync-runs' &&
          request.method == 'GET') {
        final device = _uuid(segments[1]);
        final limit = _integer(
          request.uri.queryParameters['limit'],
          'limit',
          fallback: 100,
          maximum: 100,
        );
        final runs = await deviceSyncStore.listRuns(
          actor: actor,
          company: company,
          device: device,
          limit: limit,
        );
        final summaries = <Map<String, dynamic>>[];
        for (final run in runs) {
          final attempts = await deviceSyncStore.listAttemptResults(
            actor: actor,
            company: company,
            device: device,
            runId: run.id,
          );
          summaries.add({
            ...run.toJson(),
            'attempts': attempts
                .map((attempt) => attempt.toJson())
                .toList(growable: false),
          });
        }
        jsonReply(request.response, 200, {'runs': summaries});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'communication' &&
          request.method == 'POST') {
        final body = await _body(request);
        final rawHost = _text(body['host'], 64);
        final host = rawHost.isEmpty
            ? null
            : InternetAddress.tryParse(rawHost)?.address;
        if (rawHost.isNotEmpty &&
            (host == null ||
                !isPrivateAttendanceDeviceAddress(
                  host,
                  allowLoopback:
                      Platform.environment['HRPRO_RUN_DB_TESTS'] == '1',
                ))) {
          throw const FormatException(
            'Attendance devices must use a private LAN IP address',
          );
        }
        final portValue = body['port'];
        if (portValue != null && portValue is! int) {
          throw const FormatException('Invalid device port');
        }
        final port = portValue as int?;
        final timeoutSeconds = body['timeout_seconds'];
        if (timeoutSeconds is! int ||
            timeoutSeconds < 1 ||
            timeoutSeconds > 15) {
          throw const FormatException('Invalid device timeout');
        }
        if ((host == null) != (port == null) ||
            (port != null && (port < 1 || port > 65535))) {
          throw const FormatException('Host and port must be valid together');
        }
        final settings = await attendance.updateDeviceCommunicationSettings(
          actor: actor,
          company: company,
          device: _uuid(segments[1]),
          operation: operationId(request),
          host: host,
          port: port,
          timeoutMilliseconds: timeoutSeconds * 1000,
        );
        jsonReply(request.response, 201, {'settings': settings});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'test-connection' &&
          request.method == 'POST') {
        final result = await attendance.testDeviceConnection(
          actor: actor,
          company: company,
          device: _uuid(segments[1]),
          operation: operationId(request),
        );
        jsonReply(request.response, 201, {'result': result});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'logs' &&
          request.method == 'GET') {
        jsonReply(request.response, 200, {
          'logs': await attendance.deviceLogs(
            actor: actor,
            company: company,
            device: _uuid(segments[1]),
          ),
        });
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'import' &&
          request.method == 'POST') {
        final body = await _body(request);
        final format = body['format'];
        if (format is! String || !{'csv', 'excel'}.contains(format)) {
          throw const FormatException('Invalid device export format');
        }
        final rawRecords = body['records'];
        if (rawRecords is! List ||
            rawRecords.isEmpty ||
            rawRecords.length > 500) {
          throw const FormatException('Invalid device attendance records');
        }
        final records = rawRecords
            .map((raw) {
              if (raw is! Map<String, dynamic>) {
                throw const FormatException('Invalid device attendance record');
              }
              return <String, dynamic>{
                'external_user_code': _text(
                  raw['external_user_code'],
                  160,
                  required: true,
                ),
                'occurred_at': _timestamp(raw['occurred_at']),
                'direction': _direction(raw['direction']),
                'source_key': _text(raw['source_key'], 200),
              };
            })
            .toList(growable: false);
        final result = await attendance.importDeviceBatch(
          actor: actor,
          company: company,
          device: _uuid(segments[1]),
          operation: operationId(request),
          format: format,
          records: records,
        );
        jsonReply(request.response, 201, {'result': result});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'mappings' &&
          request.method == 'GET') {
        jsonReply(request.response, 200, {
          'mappings': await attendance.deviceMappings(
            actor: actor,
            company: company,
            device: _uuid(segments[1]),
          ),
        });
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'devices' &&
          segments[2] == 'mappings' &&
          request.method == 'POST') {
        final body = await _body(request);
        final mapped = await attendance.mapDeviceEmployee(
          actor: actor,
          company: company,
          device: _uuid(segments[1]),
          operation: operationId(request),
          externalUserCode: _text(
            body['external_user_code'],
            160,
            required: true,
          ),
          employee: _uuid(body['employee_id']),
        );
        jsonReply(request.response, 201, {'mapping': mapped});
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'punches' &&
          request.method == 'GET') {
        final query = request.uri.queryParametersAll;
        const allowedQueryParameters = {
          'from',
          'to',
          'employee',
          'limit',
          'offset',
        };
        if (query.keys.any((key) => !allowedQueryParameters.contains(key))) {
          throw const FormatException('Unsupported attendance query parameter');
        }
        String? queryValue(String name) {
          final values = query[name];
          if (values == null) return null;
          if (values.length != 1) {
            throw FormatException('Repeated attendance query parameter: $name');
          }
          return values.single;
        }

        final from = _date(queryValue('from'), 'from');
        final to = _date(queryValue('to'), 'to');
        if (to.compareTo(from) < 0 ||
            DateTime.parse(to).difference(DateTime.parse(from)).inDays > 62) {
          throw const FormatException('Invalid attendance range');
        }
        final employee = queryValue('employee');
        if (employee != null) _uuid(employee);
        final limit = _nonNegativeQueryInteger(
          queryValue('limit'),
          'limit',
          fallback: 10000,
          minimum: 1,
          maximum: 10000,
        );
        final offset = _nonNegativeQueryInteger(
          queryValue('offset'),
          'offset',
          fallback: 0,
          minimum: 0,
          maximum: 100000,
        );
        jsonReply(
          request.response,
          200,
          await attendance.list(
            actor: actor,
            company: company,
            from: from,
            to: to,
            employee: employee,
            limit: limit,
            offset: offset,
          ),
        );
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'punches' &&
          request.method == 'POST') {
        final body = await _body(request);
        final created = await attendance.recordManual(
          actor: actor,
          company: company,
          operation: operationId(request),
          employee: _uuid(body['employee_id']),
          occurredAt: _timestamp(body['occurred_at']),
          direction: _direction(body['direction']),
          reason: _text(body['reason'], 500, required: true),
        );
        jsonReply(request.response, 201, {'event': created});
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'unmapped' &&
          request.method == 'GET') {
        final query = request.uri.queryParameters;
        final rawBranch = query['branch_id'];
        final result = await attendance.unmapped(
          actor: actor,
          company: company,
          branch: rawBranch == null || rawBranch.isEmpty ? null : _uuid(rawBranch),
          page: _integer(query['page'], 'page', fallback: 1, maximum: 10000),
          pageSize: _integer(
            query['page_size'],
            'page_size',
            fallback: 50,
            maximum: 100,
          ),
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'overtime' &&
          request.method == 'GET') {
        final query = request.uri.queryParameters;
        final from = _date(query['from'], 'from');
        final to = _date(query['to'], 'to');
        final employee = _uuid(query['employee']);
        if (to.compareTo(from) < 0 ||
            DateTime.parse(to).difference(DateTime.parse(from)).inDays > 62) {
          throw const FormatException('Invalid overtime range');
        }
        jsonReply(request.response, 200, {
          'requests': await attendance.overtimeRequests(
            actor: actor,
            company: company,
            employee: employee,
            from: from,
            to: to,
          ),
        });
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'overtime' &&
          request.method == 'POST') {
        final body = await _body(request);
        final minutes = body['requested_minutes'];
        if (minutes is! int || minutes < 1 || minutes > 2880) {
          throw const FormatException('Invalid requested overtime minutes');
        }
        final created = await attendance.requestOvertime(
          actor: actor,
          company: company,
          operation: operationId(request),
          employee: _uuid(body['employee_id']),
          workDate: _date(body['work_date'], 'work_date'),
          requestedMinutes: minutes,
          reason: _text(body['reason'], 1000, required: true),
        );
        jsonReply(request.response, 201, {'request': created});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'overtime' &&
          segments[2] == 'cancel' &&
          request.method == 'POST') {
        final body = await _body(request);
        final cancelled = await attendance.cancelOvertimeDecision(
          actor: actor,
          company: company,
          request: _uuid(segments[1]),
          operation: operationId(request),
          effectiveOn: _date(body['effective_on'], 'effective_on'),
          reason: _text(body['reason'], 1000, required: true),
        );
        jsonReply(request.response, 200, {'overtime': cancelled});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'overtime' &&
          segments[2] == 'decision' &&
          request.method == 'POST') {
        final body = await _body(request);
        final decision = body['decision'];
        if (decision is! String ||
            !{'approved', 'rejected'}.contains(decision)) {
          throw const FormatException('Invalid overtime decision');
        }
        final rawMinutes = body['approved_minutes'];
        if ((decision == 'approved' &&
                (rawMinutes is! int || rawMinutes < 1 || rawMinutes > 2880)) ||
            (decision == 'rejected' && rawMinutes != null)) {
          throw const FormatException('Invalid approved overtime minutes');
        }
        final rawSettlementMethod = body['settlement_method'];
        if (decision == 'rejected' && body.containsKey('settlement_method')) {
          throw const FormatException(
            'Rejected overtime cannot have a settlement method',
          );
        }
        final settlementMethod = decision == 'approved'
            ? body.containsKey('settlement_method')
                ? rawSettlementMethod
                : 'cash'
            : null;
        if (decision == 'approved' &&
            (settlementMethod is! String ||
                !{'cash', 'compensatory_leave'}.contains(settlementMethod))) {
          throw const FormatException('Invalid overtime settlement method');
        }
        final result = await attendance.decideOvertime(
          actor: actor,
          company: company,
          request: _uuid(segments[1]),
          operation: operationId(request),
          decision: decision,
          approvedMinutes: rawMinutes as int?,
          settlementMethod: settlementMethod as String?,
          reason: _text(body['reason'], 1000, required: true),
        );
        jsonReply(request.response, 200, {'overtime': result});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'unmapped' &&
          segments[2] == 'assign' &&
          request.method == 'POST') {
        final body = await _body(request);
        final result = await attendance.assignUnmapped(
          actor: actor,
          company: company,
          punch: _uuid(segments[1]),
          employee: _uuid(body['employee_id']),
          operation: operationId(request),
          reason: _text(body['reason'], 1000, required: true),
        );
        jsonReply(request.response, 201, {'assignment': result});
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'reports' &&
          request.method == 'GET') {
        final query = request.uri.queryParameters;
        final from = _date(query['from'], 'from');
        final to = _date(query['to'], 'to');
        if (to.compareTo(from) < 0 ||
            DateTime.parse(to).difference(DateTime.parse(from)).inDays > 62) {
          throw const FormatException('Invalid attendance report range');
        }
        final employeeValue = query['employee'];
        if (employeeValue == null) {
          final branchValue = query['branch_id'];
          final branch = branchValue == null || branchValue.isEmpty
              ? null
              : _uuid(branchValue);
          jsonReply(request.response, 200, {
            'report': await attendance.reportPage(
              actor: actor,
              company: company,
              from: from,
              to: to,
              page: _integer(
                query['page'],
                'page',
                fallback: 1,
                maximum: 10000,
              ),
              pageSize: _integer(
                query['page_size'],
                'page_size',
                fallback: 25,
                maximum: 25,
              ),
              branch: branch,
            ),
          });
          return true;
        }
        final employee = _uuid(employeeValue);
        jsonReply(request.response, 200, {
          'report': await attendance.report(
            actor: actor,
            company: company,
            employee: employee,
            from: from,
            to: to,
          ),
        });
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'import' &&
          request.method == 'POST') {
        final body = await _body(request);
        final source = body['source'];
        if (source is! String || !{'csv', 'excel'}.contains(source)) {
          throw const FormatException('Invalid attendance source');
        }
        final rawRecords = body['records'];
        if (rawRecords is! List ||
            rawRecords.isEmpty ||
            rawRecords.length > 500) {
          throw const FormatException('Invalid attendance records');
        }
        final records = rawRecords
            .map((raw) {
              if (raw is! Map<String, dynamic>) {
                throw const FormatException('Invalid attendance record');
              }
              final employeeId = raw['employee_id'] == null
                  ? null
                  : _uuid(raw['employee_id']);
              final employeeCode = _text(raw['employee_code'], 160);
              if (employeeId == null && employeeCode.isEmpty) {
                throw const FormatException(
                  'Attendance record needs an employee code',
                );
              }
              return <String, dynamic>{
                'employee_id': employeeId,
                'employee_code': employeeCode,
                'occurred_at': _timestamp(raw['occurred_at']),
                'direction': _direction(raw['direction']),
                'source_key': _text(raw['source_key'], 200),
              };
            })
            .toList(growable: false);
        final result = await attendance.importBatch(
          actor: actor,
          company: company,
          operation: operationId(request),
          records: records,
          source: source,
        );
        jsonReply(request.response, 201, {'result': result});
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'corrections' &&
          request.method == 'GET') {
        final query = request.uri.queryParameters;
        final rawBranch = query['branch_id'];
        final result = await attendance.corrections(
          actor: actor,
          company: company,
          branch: rawBranch == null || rawBranch.isEmpty ? null : _uuid(rawBranch),
          page: _integer(query['page'], 'page', fallback: 1, maximum: 10000),
          pageSize: _integer(
            query['page_size'],
            'page_size',
            fallback: 50,
            maximum: 100,
          ),
        );
        jsonReply(request.response, 200, result);
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'corrections' &&
          request.method == 'POST') {
        final body = await _body(request);
        final result = await attendance.requestCorrection(
          actor: actor,
          company: company,
          operation: operationId(request),
          punch: _uuid(body['punch_id']),
          proposedAt: _timestamp(body['proposed_at']),
          proposedDirection: _direction(body['proposed_direction']),
          reason: _text(body['reason'], 1000, required: true),
        );
        jsonReply(request.response, 201, {'correction': result});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'corrections' &&
          segments[2] == 'decision' &&
          request.method == 'POST') {
        final body = await _body(request);
        final decision = body['decision'];
        if (decision is! String ||
            !{'approved', 'rejected'}.contains(decision)) {
          throw const FormatException('Invalid correction decision');
        }
        final result = await attendance.decideCorrection(
          actor: actor,
          company: company,
          correction: _uuid(segments[1]),
          operation: operationId(request),
          decision: decision,
          reason: _text(body['reason'], 1000, required: true),
        );
        jsonReply(request.response, 200, {'correction': result});
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'periods' &&
          request.method == 'GET') {
        jsonReply(request.response, 200, {
          'periods': await attendance.periods(actor: actor, company: company),
        });
        return true;
      }
      if (segments.length == 1 &&
          segments[0] == 'periods' &&
          request.method == 'POST') {
        final body = await _body(request);
        final startsOn = _date(body['starts_on'], 'starts_on');
        final endsOn = _date(body['ends_on'], 'ends_on');
        if (endsOn.compareTo(startsOn) < 0 ||
            DateTime.parse(endsOn).difference(DateTime.parse(startsOn)).inDays >
                62) {
          throw const FormatException('Invalid attendance period range');
        }
        final result = await attendance.createPeriod(
          actor: actor,
          company: company,
          operation: operationId(request),
          startsOn: startsOn,
          endsOn: endsOn,
        );
        jsonReply(request.response, 201, {'period': result});
        return true;
      }
      if (segments.length == 3 &&
          segments[0] == 'periods' &&
          segments[2] == 'events' &&
          request.method == 'POST') {
        final body = await _body(request);
        final event = body['event'];
        if (event is! String || !_periodEvents.contains(event)) {
          throw const FormatException('Invalid period event');
        }
        final result = await attendance.changePeriod(
          actor: actor,
          company: company,
          period: _uuid(segments[1]),
          operation: operationId(request),
          event: event,
          reason: _text(body['reason'], 1000),
        );
        jsonReply(request.response, 200, {'period': result});
        return true;
      }
      jsonReply(request.response, 405, {'error': 'method_not_allowed'});
    } on OperationDenied {
      jsonReply(request.response, 403, {'error': 'forbidden'});
    } on OperationConflict {
      jsonReply(request.response, 409, {'error': 'attendance_conflict'});
    } on AttendanceResourceNotFound {
      jsonReply(request.response, 404, {'error': 'not_found'});
    } on AttendanceReportTooLarge {
      jsonReply(request.response, 413, {
        'error': 'attendance_report_too_large',
      });
    } on ServerException catch (error) {
      switch (error.code) {
        case '23505' || 'P0409':
          jsonReply(request.response, 409, {'error': 'attendance_conflict'});
        case '23514' || '23503' || '22P02' || '22007' || '22P03':
          jsonReply(request.response, 400, {'error': 'invalid_attendance'});
        default:
          rethrow;
      }
    } on FormatException {
      jsonReply(request.response, 400, {'error': 'invalid_attendance'});
    }
    return true;
  }

  String _date(Object? value, String name) {
    if (value is! String || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) {
      throw FormatException('Invalid $name date');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null || parsed.toIso8601String().substring(0, 10) != value) {
      throw FormatException('Invalid $name date');
    }
    return value;
  }

  DateTime _timestamp(Object? value) {
    if (value is! String ||
        !RegExp(
          r'^\d{4}-\d{2}-\d{2}T.+(?:Z|[+-]\d{2}:\d{2})$',
        ).hasMatch(value)) {
      throw const FormatException('Timestamp must include an offset');
    }
    final parsed = DateTime.tryParse(value);
    if (parsed == null) throw const FormatException('Invalid timestamp');
    return parsed.toUtc();
  }

  int _minuteOfDay(Object? value, String name) {
    if (value is! String ||
        !RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(value)) {
      throw FormatException('Invalid $name time');
    }
    final parts = value.split(':');
    return int.parse(parts[0]) * 60 + int.parse(parts[1]);
  }

  int _integer(
    Object? value,
    String name, {
    required int fallback,
    required int maximum,
  }) {
    if (value == null) return fallback;
    final parsed = value is String ? int.tryParse(value) : null;
    if (parsed == null || parsed < 1 || parsed > maximum) {
      throw FormatException('Invalid $name');
    }
    return parsed;
  }

  int _nonNegativeQueryInteger(
    String? value,
    String name, {
    required int fallback,
    required int minimum,
    required int maximum,
  }) {
    if (value == null) return fallback;
    if (!RegExp(r'^(?:0|[1-9][0-9]*)$').hasMatch(value)) {
      throw FormatException('Invalid $name');
    }
    final parsed = int.tryParse(value);
    if (parsed == null || parsed < minimum || parsed > maximum) {
      throw FormatException('Invalid $name');
    }
    return parsed;
  }

  String _direction(Object? value) {
    if (value is! String || !_directions.contains(value)) {
      throw const FormatException('Invalid event direction');
    }
    return value;
  }

  String _uuid(Object? value) {
    if (value is! String || !RegExp('^$directoryUuid\$').hasMatch(value)) {
      throw const FormatException('Invalid identifier');
    }
    return value.toLowerCase();
  }

  String _text(Object? value, int maximum, {bool required = false}) {
    if (value == null && !required) return '';
    if (value is! String ||
        value.contains('\u0000') ||
        value.trim().runes.length > maximum ||
        required && value.trim().isEmpty) {
      throw const FormatException('Invalid text');
    }
    return value.trim();
  }

  Future<Map<String, dynamic>> _body(HttpRequest request) async {
    if (request.headers.contentType?.mimeType != 'application/json') {
      throw const FormatException('JSON is required');
    }
    final bytes = <int>[];
    await request.timeout(const Duration(seconds: 5)).forEach((chunk) {
      if (bytes.length + chunk.length > 131072) {
        throw const FormatException('Payload too large');
      }
      bytes.addAll(chunk);
    });
    final decoded = jsonDecode(utf8.decode(bytes));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('JSON object is required');
    }
    return decoded;
  }
}
