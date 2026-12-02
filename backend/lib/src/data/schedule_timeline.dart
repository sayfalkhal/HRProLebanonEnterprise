import 'dart:convert';

import 'package:postgres/postgres.dart';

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
}) async {
  final rows = await tx.execute(
    Sql.named('''
      SELECT h.holiday_on::text,h.name_ar,h.name_en,h.name_fr,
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
    final date = row[0] as String;
    final scope = row[5] as String;
    (byDay[date] ??= {})[
          scope == 'company' ? 'company_holiday' : 'public_reference'
        ] = {
      'name_ar': row[1],
      'name_en': row[2],
      'name_fr': row[3],
      'work_required': row[4] == true,
      'holiday_scope': scope,
      'source_reference': row[6] as String,
      'public_source_scope': row[7] as String,
      'public_date_status': row[8] as String,
      'applicability_status': row[9] as String,
    };
  }
  return byDay;
}
