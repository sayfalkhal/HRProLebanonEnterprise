import 'dart:convert';

import 'package:postgres/postgres.dart';

import '../application/idempotent_operations.dart';
import '../application/work_schedule_on_date.dart';
import '../security/field_cipher.dart';

/// Loads only the revisions that can influence the requested dates.
Future<Map<String, ScheduleTimeline>> readScheduleTimelines(
  Session tx,
  FieldCipher cipher, {
  required String company,
  required List<String> employees,
  required String from,
  required String to,
}) async {
  final timelines = {
    for (final employee in employees) employee: ScheduleTimeline(),
  };
  if (timelines.isEmpty) return timelines;

  final rows = await tx.execute(
    Sql.named('''
      WITH selected AS (
        SELECT value::uuid AS id
        FROM jsonb_array_elements_text(CAST(@employees AS jsonb))
      ), dated AS (
        SELECT DISTINCT ON (s.employee_id,s.effective_from,(s.override_kind IS NOT NULL))
          s.employee_id,s.effective_from,s.payload_ciphertext,s.override_kind
        FROM hr.employee_work_schedule_change s
        JOIN selected e ON e.id=s.employee_id
        WHERE s.company_id=CAST(@company AS uuid)
          AND s.effective_from BETWEEN CAST(@from AS date) AND CAST(@to AS date)
        ORDER BY s.employee_id,s.effective_from DESC,
          (s.override_kind IS NOT NULL),s.created_at DESC,s.id DESC
      ), prior AS (
        SELECT s.employee_id,s.effective_from,s.payload_ciphertext,s.override_kind
        FROM selected e
        JOIN LATERAL (
          SELECT employee_id,effective_from,payload_ciphertext,override_kind
          FROM hr.employee_work_schedule_change
          WHERE company_id=CAST(@company AS uuid) AND employee_id=e.id
            AND effective_from < CAST(@from AS date) AND override_kind IS NULL
          ORDER BY effective_from DESC,created_at DESC,id DESC LIMIT 1
        ) s ON true
      )
      SELECT employee_id::text,effective_from::text,payload_ciphertext,override_kind
      FROM dated
      UNION ALL
      SELECT employee_id::text,effective_from::text,payload_ciphertext,override_kind
      FROM prior
      ORDER BY 2 DESC
    '''),
    parameters: {
      'company': company,
      'employees': jsonEncode(employees),
      'from': from,
      'to': to,
    },
  );
  for (final row in rows) {
    final employee = row[0] as String;
    final date = row[1] as String;
    final data = {
      ...await cipher.decrypt(
        row[2] as List<int>,
        company: company,
        employee: employee,
      ),
      'effective_from': date,
    };
    final timeline = timelines[employee]!;
    if (row[3] == null) {
      timeline._regular.add(data);
    } else {
      timeline._overrides[date] = {...data, 'override_kind': row[3]};
    }
  }
  return timelines;
}

final class ScheduleTimeline {
  final _regular = <Map<String, dynamic>>[];
  final _overrides = <String, Map<String, dynamic>>{};
  final _resolved = <String, Map<String, dynamic>?>{};

  Map<String, dynamic>? regularOnDay(String day) {
    final change = _regular
        .where(
          (entry) => (entry['effective_from'] as String).compareTo(day) <= 0,
        )
        .firstOrNull;
    return change == null ? null : workScheduleOnDate(change, day);
  }

  Map<String, dynamic>? overrideOnDay(String day) => _overrides[day];

  Map<String, dynamic>? onDay(String day) => _resolved.putIfAbsent(
    day,
    () => applyScheduleOverride(regularOnDay(day), overrideOnDay(day)),
  );
}

Future<Map<String, Map<String, dynamic>>> readScheduleHolidays(
  Session tx, {
  required String company,
  required String from,
  required String to,
  String? employee,
}) async {
  if (employee != null) {
    final resolved = await readScheduleHolidaysByEmployee(
      tx,
      company: company,
      employees: [employee],
      from: from,
      to: to,
    );
    return resolved[employee] ?? <String, Map<String, dynamic>>{};
  }
  return _readCompanyScheduleHolidays(tx, company: company, from: from, to: to);
}

Future<Map<String, Map<String, Map<String, dynamic>>>>
readScheduleHolidaysByEmployee(
  Session tx, {
  required String company,
  required List<String> employees,
  required String from,
  required String to,
}) async {
  if (employees.isEmpty) return {};
  final base = await _readCompanyScheduleHolidays(
    tx,
    company: company,
    from: from,
    to: to,
  );
  final selectedEmployees = await tx.execute(
    Sql.named('''
      SELECT e.id::text,e.branch_id::text,e.created_at::text
      FROM hr.employee e
      WHERE e.company_id=CAST(@company AS uuid)
        AND e.id=ANY(CAST(@employees AS uuid[]))
      FOR KEY SHARE
    '''),
    parameters: {'company': company, 'employees': employees},
  );
  final branchByEmployee = {
    for (final row in selectedEmployees) row[0] as String: row[1] as String?,
  };
  final createdAtByEmployee = {
    for (final row in selectedEmployees) row[0] as String: row[2] as String,
  };
  if (branchByEmployee.length != employees.toSet().length) {
    throw const OperationConflict();
  }
  final holidayRows = await tx.execute(
    Sql.named('''
      SELECT h.id::text,h.holiday_on::text
      FROM hr.attendance_company_holiday h
      WHERE h.company_id=CAST(@company AS uuid)
        AND h.holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)
        AND (h.archived_at IS NULL OR h.holiday_on <=
          (h.archived_at AT TIME ZONE 'Asia/Beirut')::date)
      ORDER BY h.holiday_on,h.id
    '''),
    parameters: {'company': company, 'from': from, 'to': to},
  );
  if (holidayRows.isEmpty) {
    return {for (final employee in employees) employee: {}};
  }
  final hiddenTypeRule = await tx.execute(
    Sql.named('''
      SELECT hr.attendance_has_hidden_type_holiday_rule(
        CAST(@company AS uuid),CAST(@employees AS uuid[]),
        CAST(@from AS date),CAST(@to AS date))
    '''),
    parameters: {
      'company': company,
      'employees': employees,
      'from': from,
      'to': to,
    },
  );
  if (hiddenTypeRule.single[0] == true) {
    throw const OperationDenied();
  }
  final hiddenGroupRule = await tx.execute(
    Sql.named('''
      SELECT hr.attendance_has_hidden_group_holiday_rule(
        CAST(@company AS uuid),CAST(@employees AS uuid[]),
        CAST(@from AS date),CAST(@to AS date))
    '''),
    parameters: {
      'company': company,
      'employees': employees,
      'from': from,
      'to': to,
    },
  );
  if (hiddenGroupRule.single[0] == true) {
    throw const OperationDenied();
  }
  final hiddenContractRule = await tx.execute(
    Sql.named('''
      SELECT hr.attendance_has_hidden_contract_holiday_rule(
        CAST(@company AS uuid),CAST(@employees AS uuid[]),
        CAST(@from AS date),CAST(@to AS date))
    '''),
    parameters: {
      'company': company,
      'employees': employees,
      'from': from,
      'to': to,
    },
  );
  if (hiddenContractRule.single[0] == true) {
    throw const OperationDenied();
  }
  final employmentTypeRows = await tx.execute(
    Sql.named('''
      SELECT id::text,employee_id::text,employment_type_id::text,
        effective_from::text
      FROM hr.employee_employment_type_assignment
      WHERE company_id=CAST(@company AS uuid)
        AND employee_id=ANY(CAST(@employees AS uuid[]))
        AND effective_from<=CAST(@to AS date)
      ORDER BY employee_id,effective_from DESC,created_at DESC,id DESC
    '''),
    parameters: {'company': company, 'employees': employees, 'to': to},
  );
  final employmentTypesByEmployee = <String, List<List<dynamic>>>{};
  for (final row in employmentTypeRows) {
    (employmentTypesByEmployee[row[1] as String] ??= []).add(row.toList());
  }
  final employeeGroupRows = await tx.execute(
    Sql.named('''
      SELECT id::text,employee_id::text,employee_group_id::text,
        membership_active,effective_from::text
      FROM hr.employee_group_assignment
      WHERE company_id=CAST(@company AS uuid)
        AND employee_id=ANY(CAST(@employees AS uuid[]))
        AND effective_from<=CAST(@to AS date)
      ORDER BY employee_id,employee_group_id,effective_from,created_at,id
    '''),
    parameters: {'company': company, 'employees': employees, 'to': to},
  );
  final employeeGroupsByEmployee = <String, List<List<dynamic>>>{};
  for (final row in employeeGroupRows) {
    (employeeGroupsByEmployee[row[1] as String] ??= []).add(row.toList());
  }
  final ruleRows = await tx.execute(
    Sql.named('''
      SELECT r.id::text,r.holiday_id::text,r.branch_id::text,
        r.employee_id::text,r.employment_type_id::text,r.employee_group_id::text,
        r.effective_from::text,r.applicability,r.reason_ciphertext,
        r.created_by::text,r.created_at::text,r.contract_id::text
      FROM hr.attendance_holiday_applicability_rule r
      JOIN hr.attendance_company_holiday h
        ON h.company_id=r.company_id AND h.id=r.holiday_id
      WHERE r.company_id=CAST(@company AS uuid)
        AND h.holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)
        AND r.effective_from<=h.holiday_on
      ORDER BY r.holiday_id,r.effective_from DESC,r.created_at DESC,r.id DESC
    '''),
    parameters: {'company': company, 'from': from, 'to': to},
  );
  final rulesByHoliday = <String, List<List<dynamic>>>{};
  for (final row in ruleRows) {
    (rulesByHoliday[row[1] as String] ??= []).add(row.toList());
  }
  final periodRows = await tx.execute(
    Sql.named('''
      SELECT p.id::text,p.starts_on::text,p.ends_on::text,
        latest.event,latest.id::text,latest.f26_holiday_snapshot_version,
        latest.created_at::text
      FROM hr.attendance_period p
      JOIN LATERAL (
        SELECT e.id,e.event,e.f26_holiday_snapshot_version,e.created_at
        FROM hr.attendance_period_event e
        WHERE e.company_id=p.company_id AND e.period_id=p.id
        ORDER BY e.sequence DESC LIMIT 1
      ) latest ON true
      WHERE p.company_id=CAST(@company AS uuid)
        AND p.starts_on<=CAST(@to AS date) AND p.ends_on>=CAST(@from AS date)
    '''),
    parameters: {'company': company, 'from': from, 'to': to},
  );
  final closedEventByDate = <String, Map<String, dynamic>>{};
  for (final row in periodRows) {
    if (row[3] != 'closed') continue;
    final start = DateTime.parse('${row[1]}T00:00:00Z');
    final end = DateTime.parse('${row[2]}T00:00:00Z');
    for (var day = start; !day.isAfter(end); day = day.add(const Duration(days: 1))) {
      final key = '${day.year.toString().padLeft(4, '0')}-'
          '${day.month.toString().padLeft(2, '0')}-'
          '${day.day.toString().padLeft(2, '0')}';
      closedEventByDate[key] = {
        'period_id': row[0],
        'event_id': row[4],
        'snapshot_version': row[5],
        'created_at': row[6],
      };
    }
  }
  final contractResolutionDates = <String>{};
  for (final entry in base.entries) {
    if (closedEventByDate.containsKey(entry.key)) continue;
    final canResolve = entry.value.values.any(
      (holiday) => holiday is Map<String, dynamic> &&
          holiday['applicability_status'] != 'review_required',
    );
    if (canResolve) contractResolutionDates.add(entry.key);
  }
  final contractEventRows = contractResolutionDates.isEmpty
      ? null
      : await tx.execute(
          Sql.named('''
            SELECT c.employee_id::text,c.id::text,c.starts_on::text,c.ends_on::text,
              e.id::text,e.event_version,e.effective_on::text,e.eligibility
            FROM hr.employee_contract c
            JOIN hr.attendance_holiday_applicability_rule r
              ON r.company_id=c.company_id AND r.employee_id=c.employee_id
              AND r.contract_id=c.id
            JOIN hr.attendance_company_holiday h
              ON h.company_id=r.company_id AND h.id=r.holiday_id
            LEFT JOIN hr.employee_contract_eligibility_event e
              ON e.company_id=c.company_id AND e.employee_id=c.employee_id
              AND e.contract_id=c.id AND e.effective_on<=CAST(@to AS date)
            WHERE c.company_id=CAST(@company AS uuid)
              AND c.employee_id=ANY(CAST(@employees AS uuid[]))
              AND h.holiday_on=ANY(CAST(@dates AS date[]))
              AND r.effective_from<=h.holiday_on
              AND NOT EXISTS (
                SELECT 1 FROM hr.attendance_holiday_applicability_rule direct
                WHERE direct.company_id=r.company_id
                  AND direct.holiday_id=r.holiday_id
                  AND direct.employee_id=r.employee_id
                  AND direct.contract_id IS NULL
                  AND direct.branch_id IS NULL
                  AND direct.employment_type_id IS NULL
                  AND direct.employee_group_id IS NULL
                  AND direct.effective_from<=h.holiday_on)
            ORDER BY c.employee_id,c.id,e.effective_on,e.event_version,e.id
          '''),
          parameters: {
            'company': company,
            'employees': employees,
            'dates': contractResolutionDates.toList(growable: false),
            'to': to,
          },
        );
  final contractEventsByKey = <String, List<List<dynamic>>>{};
  for (final row in contractEventRows ?? const []) {
    (contractEventsByKey['${row[0]}:${row[1]}'] ??= []).add(row.toList());
  }
  final f26CloseEventIds = closedEventByDate.values
      .where((event) => event['snapshot_version'] == 1)
      .map((event) => event['event_id'] as String)
      .toSet()
      .toList(growable: false);
  final snapshotSetRows = f26CloseEventIds.isEmpty
      ? null
      : await tx.execute(
          Sql.named('''
            SELECT ss.employee_id::text,ss.close_event_id::text,
              ss.branch_id_at_close::text,ss.expected_row_count,
              array_to_json(ss.expected_holiday_ids)::text,
              ss.expected_row_count=(
                SELECT count(*) FROM hr.attendance_period_holiday_snapshot s
                WHERE s.company_id=ss.company_id
                  AND s.period_id=ss.period_id
                  AND s.close_event_id=ss.close_event_id
                  AND s.employee_id=ss.employee_id)
              AND NOT EXISTS (
                SELECT 1 FROM unnest(ss.expected_holiday_ids) expected(holiday_id)
                WHERE NOT EXISTS (
                  SELECT 1 FROM hr.attendance_period_holiday_snapshot s
                  WHERE s.company_id=ss.company_id
                    AND s.period_id=ss.period_id
                    AND s.close_event_id=ss.close_event_id
                    AND s.employee_id=ss.employee_id
                    AND s.holiday_id=expected.holiday_id)) AS complete
            FROM hr.attendance_period_holiday_snapshot_set ss
            WHERE ss.company_id=CAST(@company AS uuid)
              AND ss.employee_id=ANY(CAST(@employees AS uuid[]))
              AND ss.close_event_id=ANY(CAST(@events AS uuid[]))
          '''),
          parameters: {
            'company': company,
            'employees': employees,
            'events': f26CloseEventIds,
          },
        );
  final snapshotSetsByKey = {
    for (final row in snapshotSetRows ?? const [])
      '${row[0]}:${row[1]}': {
        'branch_id_at_close': row[2],
        'expected_row_count': row[3],
        'expected_holiday_ids':
            (jsonDecode(row[4] as String) as List).cast<String>().toSet(),
        'complete': row[5] == true,
      },
  };
  final snapshotRows = await tx.execute(
    Sql.named('''
      SELECT s.employee_id::text,s.holiday_id::text,s.holiday_on::text,
        s.branch_id_at_close::text,s.base_applicability,s.applicability,
        s.work_required,s.applicability_source,s.rule_id::text,
        s.rule_effective_from::text,s.close_event_id::text,
        s.employment_type_id_at_close::text,
        s.employment_type_assignment_id_at_close::text,
        s.employment_type_effective_from_at_close::text,
        s.expected_rule_source_count
      FROM hr.attendance_period_holiday_snapshot s
      WHERE s.company_id=CAST(@company AS uuid)
        AND s.employee_id=ANY(CAST(@employees AS uuid[]))
        AND s.holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)
    '''),
    parameters: {'company': company, 'employees': employees, 'from': from, 'to': to},
  );
  final snapshotSourceRows = await tx.execute(
    Sql.named('''
            SELECT src.employee_id::text,src.holiday_id::text,
              src.close_event_id::text,src.rule_id::text,src.source_kind,
              src.effective_from::text,src.applicability,
              src.employee_group_id::text,
              src.employee_group_assignment_id::text,
              src.membership_effective_from::text,src.contract_id::text,
              src.contract_event_id::text,
              src.contract_event_version,
              src.contract_event_effective_on::text,
              src.contract_eligibility,e.id::text,e.event_version,
              e.effective_on::text,e.eligibility
            FROM hr.attendance_period_holiday_snapshot_rule_source src
            JOIN hr.attendance_period_holiday_snapshot s
              ON s.company_id=src.company_id
              AND s.close_event_id=src.close_event_id
              AND s.employee_id=src.employee_id
              AND s.holiday_id=src.holiday_id
            LEFT JOIN hr.employee_contract_eligibility_event e
              ON e.company_id=src.company_id
              AND e.employee_id=src.employee_id
              AND e.contract_id=src.contract_id
              AND e.id=src.contract_event_id
            WHERE src.company_id=CAST(@company AS uuid)
              AND src.employee_id=ANY(CAST(@employees AS uuid[]))
              AND s.holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)
            ORDER BY src.employee_id,src.holiday_id,src.close_event_id,
              src.source_kind,src.rule_id
          '''),
    parameters: {
      'company': company,
      'employees': employees,
      'from': from,
      'to': to,
    },
  );
  final ruleSourcesByKey = <String, List<Map<String, dynamic>>>{};
  for (final row in snapshotSourceRows) {
    final key = '${row[0]}:${row[1]}:${row[2]}';
    (ruleSourcesByKey[key] ??= <Map<String, dynamic>>[]).add({
      'rule_id': row[3],
      'source_kind': row[4],
      'effective_from': row[5],
      'applicability': row[6],
      if (row[4] == 'employee_group') ...{
        'employee_group_id': row[7],
        'employee_group_assignment_id': row[8],
        'membership_effective_from': row[9],
      },
      if (row[4] == 'contract') ...{
        'contract_id': row[10],
        'contract_event_id': row[11],
        'contract_event_version': row[12],
        'contract_event_effective_on': row[13],
        'contract_eligibility': row[14],
        'event_record_id': row[15],
        'event_record_version': row[16],
        'event_record_effective_on': row[17],
        'event_record_eligibility': row[18],
      },
    });
  }
  for (final row in snapshotRows) {
    final key = '${row[0]}:${row[1]}:${row[10]}';
    final sources = ruleSourcesByKey[key] ?? const <Map<String, dynamic>>[];
    final expectedSources = row[14] as int?;
    if (expectedSources == null) {
      if (sources.isNotEmpty) throw const OperationConflict();
      continue;
    }
    if (sources.length != expectedSources ||
        sources.any((source) => source['applicability'] != row[5])) {
      throw const OperationConflict();
    }
    for (final source in sources) {
      if (source['source_kind'] == 'contract' &&
          (source['contract_id'] == null ||
              source['contract_event_id'] == null ||
              source['contract_event_version'] == null ||
              source['contract_event_effective_on'] == null ||
              source['contract_eligibility'] != 'eligible' ||
              source['contract_event_id'] != source['event_record_id'] ||
              source['contract_event_version'] !=
                  source['event_record_version'] ||
              source['contract_event_effective_on'] !=
                  source['event_record_effective_on'] ||
              source['contract_eligibility'] !=
                  source['event_record_eligibility'] ||
              (source['contract_event_effective_on'] as String)
                      .compareTo(row[2] as String) >
                  0)) {
        throw const OperationConflict();
      }
    }
    if (expectedSources == 1 &&
        (sources.single['rule_id'] != row[8] ||
            sources.single['effective_from'] != row[9])) {
      throw const OperationConflict();
    }
    final sourceKinds = sources.map((source) => source['source_kind']).toSet();
    final validShape = switch (row[7]) {
      'company' => expectedSources == 0 && sourceKinds.isEmpty,
      'combined' => expectedSources >= 2 &&
          (sourceKinds.length >= 2 ||
              sources.every((source) => source['source_kind'] == 'contract')) &&
          sourceKinds.difference(
            {'branch', 'employment_type', 'employee_group', 'contract'},
          ).isEmpty,
      'employee_group' => expectedSources >= 1 &&
          sourceKinds.length == 1 && sourceKinds.contains('employee_group'),
      'branch' || 'employee' || 'employment_type' => expectedSources == 1 &&
          sourceKinds.length == 1 && sourceKinds.contains(row[7]),
      'contract' => expectedSources == 1 &&
          sourceKinds.length == 1 && sourceKinds.contains('contract'),
      _ => false,
    };
    if (!validShape) throw const OperationConflict();
  }
  final snapshotByKey = {
    for (final row in snapshotRows)
      '${row[0]}:${row[1]}:${row[10]}': row.toList(),
  };
  final branchChanges = await tx.execute(
    Sql.named('''
      SELECT h.employee_id::text,
        (h.occurred_at AT TIME ZONE 'Asia/Beirut')::date::text
      FROM hr.employee_history h
      WHERE h.company_id=CAST(@company AS uuid)
        AND h.employee_id=ANY(CAST(@employees AS uuid[]))
        AND 'branch_id'=ANY(h.changed_fields)
        AND (h.occurred_at AT TIME ZONE 'Asia/Beirut')::date>=CAST(@from AS date)
      ORDER BY h.employee_id,h.occurred_at,h.id
    '''),
    parameters: {'company': company, 'employees': employees, 'from': from},
  );
  final branchChangeDates = <String, Set<String>>{};
  for (final row in branchChanges) {
    (branchChangeDates[row[0] as String] ??= <String>{}).add(row[1] as String);
  }

  final result = <String, Map<String, Map<String, dynamic>>>{};
  for (final employee in employees) {
    final branch = branchByEmployee[employee];
    final byDay = <String, Map<String, dynamic>>{};
    for (final entry in base.entries) {
      final date = entry.key;
      final holidaysForDay = <String, dynamic>{};
      for (final scope in const ['company_holiday', 'public_reference']) {
        final source = entry.value[scope];
        if (source is! Map<String, dynamic>) continue;
        final holidayId = source['id'] as String;
        final closedEvent = closedEventByDate[date];
        final closeEventId = closedEvent?['event_id'] as String?;
        final snapshot = closeEventId == null
            ? null
            : snapshotByKey['$employee:$holidayId:$closeEventId'];
        final snapshotSet = closeEventId == null
            ? null
            : snapshotSetsByKey['$employee:$closeEventId'];
        Map<String, dynamic> resolved = Map<String, dynamic>.from(source);
        if (closedEvent != null && closedEvent['snapshot_version'] == 1) {
          if (snapshotSet == null) {
            final employeeCreated = DateTime.parse(createdAtByEmployee[employee]!);
            final eventCreated = DateTime.parse(closedEvent['created_at'] as String);
            if (!employeeCreated.isAfter(eventCreated)) {
              throw const OperationConflict();
            }
            resolved
              ..['base_applicability_status'] = source['applicability_status']
              ..['applicability_status'] = source['applicability_status']
              ..['applicability_source'] = 'company'
              ..['applicability_rule_id'] = null
              ..['applicability_effective_from'] = null
              ..['holiday_branch_id_snapshot'] = null;
          } else if (snapshotSet['complete'] != true) {
            throw const OperationConflict();
          } else if ((snapshotSet['expected_holiday_ids'] as Set<String>)
              .contains(holidayId)) {
            if (snapshot == null) throw const OperationConflict();
            resolved
              ..['base_applicability_status'] = snapshot[4]
              ..['applicability_status'] = snapshot[5]
              ..['work_required'] = snapshot[6]
              ..['applicability_source'] = snapshot[7]
              ..['applicability_rule_id'] = snapshot[8]
              ..['applicability_effective_from'] = snapshot[9]
              ..['holiday_branch_id_snapshot'] = snapshot[3]
              ..['employment_type_id_at_close'] = snapshot[11]
              ..['employment_type_assignment_id_at_close'] = snapshot[12]
              ..['employment_type_effective_from_at_close'] = snapshot[13]
              ..['applicability_rule_sources'] =
                  ruleSourcesByKey['$employee:$holidayId:$closeEventId'] ??
                      const <Map<String, dynamic>>[];
            resolved['employee_group_memberships_at_close'] = [
              for (final source in resolved['applicability_rule_sources'] as List)
                if (source is Map<String, dynamic> &&
                    source['source_kind'] == 'employee_group')
                  {
                    'employee_group_id': source['employee_group_id'],
                    'assignment_id': source['employee_group_assignment_id'],
                    'effective_from': source['membership_effective_from'],
                  },
            ];
          } else {
            // A marked close snapshots the exact holiday calendar for every
            // employee in its roster. Only post-close employees may use the
            // baseline without a marker; a rostered employee with an
            // unexpected holiday is incomplete/corrupt history.
            throw const OperationConflict();
          }
        } else if (snapshot != null) {
          resolved
            ..['base_applicability_status'] = snapshot[4]
            ..['applicability_status'] = snapshot[5]
            ..['work_required'] = snapshot[6]
            ..['applicability_source'] = snapshot[7]
            ..['applicability_rule_id'] = snapshot[8]
            ..['applicability_effective_from'] = snapshot[9]
            ..['holiday_branch_id_snapshot'] = snapshot[3]
            ..['employment_type_id_at_close'] = snapshot[11]
            ..['employment_type_assignment_id_at_close'] = snapshot[12]
            ..['employment_type_effective_from_at_close'] = snapshot[13]
            ..['applicability_rule_sources'] =
                ruleSourcesByKey['$employee:$holidayId:$closeEventId'] ??
                    const <Map<String, dynamic>>[];
          resolved['employee_group_memberships_at_close'] = [
            for (final source in resolved['applicability_rule_sources'] as List)
              if (source is Map<String, dynamic> &&
                  source['source_kind'] == 'employee_group')
                {
                  'employee_group_id': source['employee_group_id'],
                  'assignment_id': source['employee_group_assignment_id'],
                  'effective_from': source['membership_effective_from'],
                },
          ];
        } else if (closedEvent == null) {
          final baseStatus = source['applicability_status'] as String;
          final rules = rulesByHoliday[holidayId] ?? const <List<dynamic>>[];
          final directRule = rules.cast<List<dynamic>?>().firstWhere(
            (rule) => rule![3] == employee && rule[11] == null,
            orElse: () => null,
          );
          final branchRule = branch == null
              ? null
              : rules.cast<List<dynamic>?>().firstWhere(
                  (rule) => rule![2] == branch,
                  orElse: () => null,
                );
          final typeAssignments =
              employmentTypesByEmployee[employee] ?? const <List<dynamic>>[];
          final typeAssignment = typeAssignments.cast<List<dynamic>?>().firstWhere(
            (assignment) => assignment![3].compareTo(date) <= 0,
            orElse: () => null,
          );
          final employmentTypeId = typeAssignment?[2] as String?;
          final employmentTypeRule = employmentTypeId == null
              ? null
              : rules.cast<List<dynamic>?>().firstWhere(
                  (rule) => rule![4] == employmentTypeId,
                  orElse: () => null,
                );
          final groupEvents =
              employeeGroupsByEmployee[employee] ?? const <List<dynamic>>[];
          final latestGroupEvents = <String, List<dynamic>>{};
          for (final event in groupEvents) {
            if ((event[4] as String).compareTo(date) > 0) continue;
            latestGroupEvents[event[2] as String] = event;
          }
          final activeGroupEvents = latestGroupEvents.values
              .where((event) => event[3] == true)
              .toList();
          final groupRules = <List<dynamic>>[];
          for (final membership in activeGroupEvents) {
            final groupRule = rules.cast<List<dynamic>?>().firstWhere(
              (rule) => rule![5] == membership[2],
              orElse: () => null,
            );
            if (groupRule != null) {
              groupRules.add([
                ...groupRule,
                membership[0],
                membership[4],
              ]);
            }
          }
          final contractRules = <List<dynamic>>[];
          final resolvedContracts = <String>{};
          for (final contractRule in rules) {
            if (directRule != null || baseStatus == 'review_required') continue;
            final contractId = contractRule[11] as String?;
            if (contractId == null) continue;
            if (contractRule[3] != employee) continue;
            if (!resolvedContracts.add(contractId)) continue;
            final events =
                contractEventsByKey['$employee:$contractId'] ?? const [];
            if (events.isEmpty) throw const OperationConflict();
            final contract = events.first;
            final startsOn = contract[2] as String;
            final endsOn = contract[3] as String?;
            if (date.compareTo(startsOn) < 0 ||
                (endsOn != null && date.compareTo(endsOn) > 0)) {
              continue;
            }
            final asOfEvents = events
                .where((event) =>
                    event[6] != null && (event[6] as String).compareTo(date) <= 0)
                .toList();
            if (asOfEvents.isEmpty) throw const OperationConflict();
            asOfEvents.sort((left, right) {
              final byDate = (right[6] as String).compareTo(left[6] as String);
              if (byDate != 0) return byDate;
              return (right[5] as int).compareTo(left[5] as int);
            });
            final latestEvent = asOfEvents.first;
            if (asOfEvents.length > 1 &&
                asOfEvents[1][6] == latestEvent[6] &&
                asOfEvents[1][5] == latestEvent[5]) {
              throw const OperationConflict();
            }
            if (latestEvent[7] != 'eligible') continue;
            contractRules.add([
              ...contractRule,
              latestEvent[4],
              latestEvent[5],
              latestEvent[6],
              latestEvent[7],
            ]);
          }
          final hasAnyEffectiveTypeRule = rules.any(
            (rule) => rule[4] != null,
          );
          resolved
            ..['employment_type_id_at_close'] = employmentTypeId
            ..['employment_type_assignment_id_at_close'] = typeAssignment?[0]
            ..['employment_type_effective_from_at_close'] = typeAssignment?[3];
          resolved['employee_group_memberships_as_of'] = [
            for (final event in activeGroupEvents)
              {
                'employee_group_id': event[2],
                'assignment_id': event[0],
                'effective_from': event[4],
              },
          ];
          if (baseStatus != 'review_required') {
            if (employmentTypeId == null && hasAnyEffectiveTypeRule) {
              throw const OperationConflict();
            }
            final peerRules = <List<dynamic>>[
              if (branchRule != null) branchRule,
              if (employmentTypeRule != null) employmentTypeRule,
              ...groupRules,
              ...contractRules,
            ];
            final outcomes = directRule != null
                ? {directRule[7]}
                : peerRules.map((rule) => rule[7]).toSet();
            if (outcomes.length > 1) {
              throw const OperationConflict();
            }
            // The direct employee rule has precedence over lower scopes.
            // Otherwise branch, type, active group and eligible contract
            // selectors share a peer priority and must agree.
            final matchingRules = directRule == null
                ? peerRules
                : <List<dynamic>>[directRule];
            final resolutionRules = matchingRules;
            final hasLaterBranchMutation =
                (branchChangeDates[employee] ?? const <String>{}).any(
                  (changedOn) => changedOn.compareTo(date) >= 0,
                );
            if (hasLaterBranchMutation) {
              final mayApply = await tx.execute(
                Sql.named('''
                  SELECT hr.attendance_holiday_branch_rule_may_apply(
                    CAST(@company AS uuid),CAST(@employee AS uuid),
                    CAST(@holiday AS uuid),CAST(@holiday_on AS date))
                '''),
                parameters: {
                  'company': company,
                  'employee': employee,
                  'holiday': holidayId,
                  'holiday_on': date,
                },
              );
              if (mayApply.single[0] == true) {
                throw const OperationConflict();
              }
            }
            if (matchingRules.isNotEmpty) {
              final sources = <Map<String, dynamic>>[];
              for (final rule in resolutionRules) {
                final sourceKind = rule[2] != null
                    ? 'branch'
                    : rule[4] != null
                    ? 'employment_type'
                    : rule[11] != null
                    ? 'contract'
                    : rule[3] != null
                    ? 'employee'
                    : 'employee_group';
                sources.add({
                  'rule_id': rule[0],
                  'source_kind': sourceKind,
                  'effective_from': rule[6],
                  'applicability': rule[7],
                  if (sourceKind == 'employee_group') ...{
                    'employee_group_id': rule[5],
                    'employee_group_assignment_id': rule[12],
                    'membership_effective_from': rule[13],
                  },
                  if (sourceKind == 'contract') ...{
                    'contract_id': rule[11],
                    'contract_event_id': rule[12],
                    'contract_event_version': rule[13],
                    'contract_event_effective_on': rule[14],
                    'contract_eligibility': rule[15],
                  },
                });
              }
              final onlyGroup = resolutionRules.every((rule) => rule[5] != null);
              final sourceKind = resolutionRules.length == 1
                  ? sources.single['source_kind'] as String
                  : onlyGroup
                  ? 'employee_group'
                  : 'combined';
              resolved
                ..['base_applicability_status'] = baseStatus
                ..['applicability_status'] = outcomes.single
                ..['applicability_source'] = sourceKind
                ..['applicability_rule_id'] =
                    sourceKind == 'employee_group' || resolutionRules.length != 1
                        ? null
                        : resolutionRules.single[0]
                ..['applicability_effective_from'] =
                    sourceKind == 'employee_group' || resolutionRules.length != 1
                        ? null
                        : resolutionRules.single[6]
                ..['holiday_branch_id_snapshot'] = branch
                ..['applicability_rule_sources'] = sources;
            } else {
              resolved
                ..['base_applicability_status'] = baseStatus
                ..['applicability_status'] = baseStatus
                ..['applicability_source'] = 'company'
                ..['applicability_rule_id'] = null
                ..['applicability_effective_from'] = null
                ..['holiday_branch_id_snapshot'] = branch
                ..['applicability_rule_sources'] = const [];
            }
          } else {
            // Preserve the employee's roster branch for a later close
            // snapshot without resolving an unreviewed public reference.
            resolved
              ..['base_applicability_status'] = baseStatus
              ..['applicability_status'] = baseStatus
              ..['applicability_source'] = 'company'
              ..['applicability_rule_id'] = null
              ..['applicability_effective_from'] = null
              ..['holiday_branch_id_snapshot'] = branch
              ..['applicability_rule_sources'] = const [];
          }
        } else {
          // Existing closed periods predate F26 snapshots; retain the company
          // baseline rather than applying newly introduced scoped rules.
          resolved
            ..['base_applicability_status'] = source['applicability_status']
            ..['applicability_status'] = source['applicability_status']
            ..['applicability_source'] = 'company'
            ..['applicability_rule_id'] = null
            ..['applicability_effective_from'] = null
            ..['holiday_branch_id_snapshot'] = null
            ..['applicability_rule_sources'] = const [];
        }
        holidaysForDay[scope] = resolved;
      }
      if (holidaysForDay.isNotEmpty) byDay[date] = holidaysForDay;
    }
    result[employee] = byDay;
  }
  return result;
}

Future<Map<String, Map<String, dynamic>>> _readCompanyScheduleHolidays(
  Session tx, {
  required String company,
  required String from,
  required String to,
}) async {
  final rows = await tx.execute(
    Sql.named('''
      SELECT h.id::text,h.holiday_on::text,h.name_ar,h.name_en,h.name_fr,
        CASE WHEN h.holiday_scope='company' THEN h.work_required
          ELSE COALESCE(review.work_required,false) END,
        h.holiday_scope,h.source_reference,h.public_source_scope,
        h.public_date_status,
        CASE WHEN h.holiday_scope='company' THEN 'applicable'
          ELSE COALESCE(review.applicability,'review_required') END
      FROM hr.attendance_company_holiday h
      LEFT JOIN LATERAL (
        SELECT r.applicability,r.work_required
        FROM hr.attendance_holiday_applicability_review r
        WHERE r.company_id=h.company_id AND r.holiday_id=h.id
        ORDER BY r.created_at DESC,r.id DESC LIMIT 1
      ) review ON true
      WHERE h.company_id=CAST(@company AS uuid)
        AND h.holiday_on BETWEEN CAST(@from AS date) AND CAST(@to AS date)
        AND (h.archived_at IS NULL OR h.holiday_on <=
          (h.archived_at AT TIME ZONE 'Asia/Beirut')::date)
      ORDER BY h.holiday_on,h.created_at,h.id
    '''),
    parameters: {'company': company, 'from': from, 'to': to},
  );
  final byDay = <String, Map<String, dynamic>>{};
  for (final row in rows) {
    final date = row[1] as String;
    final scope = row[6] as String;
    (byDay[date] ??= {})[
          scope == 'company' ? 'company_holiday' : 'public_reference'
        ] = <String, dynamic>{
      'id': row[0],
      'name_ar': row[2],
      'name_en': row[3],
      'name_fr': row[4],
      'work_required': row[5] == true,
      'holiday_scope': scope,
      'source_reference': row[7] as String,
      'public_source_scope': row[8] as String,
      'public_date_status': row[9] as String,
      'applicability_status': row[10] as String,
      'base_applicability_status': row[10] as String,
      'applicability_source': 'company',
      'applicability_rule_id': null,
      'applicability_effective_from': null,
      'holiday_branch_id_snapshot': null,
    };
  }
  return byDay;
}
