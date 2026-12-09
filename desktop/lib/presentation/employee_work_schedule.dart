import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';
import 'overtime_decimal.dart';

final _overtimeFactorInput = RegExp(r'^[0-9]{1,3}(?:\.[0-9]{1,4})?$');
final _nonzeroDigit = RegExp(r'[1-9]');

String _scheduleText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _scheduleIsoDay(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

class _ScheduleSegmentControllers {
  _ScheduleSegmentControllers({required String start, required String end})
    : start = TextEditingController(text: start),
      end = TextEditingController(text: end);

  final TextEditingController start;
  final TextEditingController end;
  bool endsNextDay = false;

  void dispose() {
    start.dispose();
    end.dispose();
  }

  Map<String, Object?> toJson() => {
    'start_time': start.text.trim(),
    'end_time': end.text.trim(),
    'ends_next_day': endsNextDay,
  };
}

class _RotationWeekControllers {
  _RotationWeekControllers({
    required String start,
    required String end,
    this.endsNextDay = false,
  }) : start = TextEditingController(text: start),
       end = TextEditingController(text: end);

  final TextEditingController start;
  final TextEditingController end;
  bool endsNextDay;

  void dispose() {
    start.dispose();
    end.dispose();
  }

  Map<String, Object?> toJson() => {
    'start_time': start.text.trim(),
    'end_time': end.text.trim(),
    'ends_next_day': endsNextDay,
  };
}

class _ScheduledBreakControllers {
  _ScheduledBreakControllers({
    required String startAfterMinutes,
    required String durationMinutes,
  }) : startAfterMinutes = TextEditingController(text: startAfterMinutes),
       durationMinutes = TextEditingController(text: durationMinutes);

  final TextEditingController startAfterMinutes;
  final TextEditingController durationMinutes;

  void dispose() {
    startAfterMinutes.dispose();
    durationMinutes.dispose();
  }

  Map<String, Object?> toJson() => {
    'start_after_minutes': int.parse(startAfterMinutes.text.trim()),
    'duration_minutes': int.parse(durationMinutes.text.trim()),
  };
}

class EmployeeWorkScheduleDialog extends ConsumerStatefulWidget {
  const EmployeeWorkScheduleDialog({
    required this.company,
    required this.employee,
    required this.canManage,
    this.oneDay = false,
    this.groupEmployees = const [],
    super.key,
  });

  final Company company;
  final EmployeeRecord employee;
  final bool canManage;
  final bool oneDay;
  final List<EmployeeRecord> groupEmployees;

  @override
  ConsumerState<EmployeeWorkScheduleDialog> createState() =>
      _EmployeeWorkScheduleDialogState();
}

class _EmployeeWorkScheduleDialogState
    extends ConsumerState<EmployeeWorkScheduleDialog> {
  static const _dayOrder = [7, 1, 2, 3, 4, 5, 6];
  final _name = TextEditingController();
  final _start = TextEditingController(text: '09:00');
  final _end = TextEditingController(text: '18:00');
  final _effectiveFrom = TextEditingController();
  final _reason = TextEditingController();
  final _graceMinutes = TextEditingController(text: '0');
  final _beforeShiftGraceMinutes = TextEditingController(text: '0');
  final _afterShiftGraceMinutes = TextEditingController(text: '0');
  final _minimumOvertimeMinutes = TextEditingController(text: '0');
  final _overtimeFactors = {
    'workday': TextEditingController(text: '1'),
    'weekly_rest': TextEditingController(text: '1'),
    'company_holiday': TextEditingController(text: '1'),
  };
  final _requiredHours = TextEditingController();
  final List<_ScheduleSegmentControllers> _segments = [
    _ScheduleSegmentControllers(start: '09:00', end: '12:00'),
    _ScheduleSegmentControllers(start: '13:00', end: '18:00'),
  ];
  final List<_RotationWeekControllers> _rotationWeeks = [
    _RotationWeekControllers(start: '09:00', end: '17:00'),
    _RotationWeekControllers(start: '22:00', end: '06:00', endsNextDay: true),
  ];
  final List<_ScheduledBreakControllers> _breaks = [];
  final Set<int> _weekdays = {1, 2, 3, 4, 5};
  List<Map<String, dynamic>> _history = [];
  String _type = 'fixed';
  String _overrideKind = 'work';
  late String _operationId;
  String _breakPolicy = 'unpaid';
  int _roundingIntervalMinutes = 0;
  String _roundingMode = 'nearest';
  var _endsNextDay = false;
  var _loading = true;
  var _reviewing = false;
  var _saving = false;
  var _saved = false;
  var _groupPreviewReady = false;
  String? _error;
  int _assignedCount = 0;
  int _eligibleCount = 0;
  List<Map<String, dynamic>> _groupPreviewConflicts = [];

  bool get _flexible => _type == 'flexible' || _type == 'open';
  bool get _split => _type == 'split';
  bool get _rotating => _type == 'rotating';
  bool get _groupAssignment => widget.groupEmployees.length > 1;
  bool get _dateOnly => widget.oneDay && _overrideKind != 'work';

  @override
  void initState() {
    super.initState();
    _effectiveFrom.text = _scheduleIsoDay(DateTime.now());
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _start.dispose();
    _end.dispose();
    _effectiveFrom.dispose();
    _reason.dispose();
    _graceMinutes.dispose();
    _beforeShiftGraceMinutes.dispose();
    _afterShiftGraceMinutes.dispose();
    _minimumOvertimeMinutes.dispose();
    for (final factor in _overtimeFactors.values) {
      factor.dispose();
    }
    _requiredHours.dispose();
    for (final segment in _segments) {
      segment.dispose();
    }
    for (final week in _rotationWeeks) {
      week.dispose();
    }
    for (final scheduledBreak in _breaks) {
      scheduledBreak.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    if (_groupAssignment) {
      setState(() => _loading = false);
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = _scheduleText(
            context,
            'انتهت الجلسة. سجّل الدخول مجدداً.',
            'Your session ended. Sign in again.',
            'Votre session a expiré. Reconnectez-vous.',
          );
        });
      }
      return;
    }
    try {
      final rows = await ref
          .read(hostProvider)
          .employeeWorkSchedules(
            token,
            widget.company.id,
            widget.employee,
            oneDay: widget.oneDay,
          );
      if (mounted) setState(() => _history = rows);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              error is HostError && error.reason == ApiFailure.forbidden
              ? AppLocalizations.of(context)!.accessDenied
              : _scheduleText(
                  context,
                  'تعذّر تحميل سجل الدوام.',
                  'Could not load the work schedule history.',
                  'Impossible de charger l’historique des horaires.',
                ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String? _validate() {
    final date = _effectiveFrom.text.trim();
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
        DateTime.tryParse(date)?.toIso8601String().substring(0, 10) != date) {
      return _scheduleText(
        context,
        'أدخل تاريخاً صحيحاً بصيغة YYYY-MM-DD.',
        'Enter a valid date in YYYY-MM-DD format.',
        'Saisissez une date valide au format AAAA-MM-JJ.',
      );
    }
    if (_reason.text.runes.length > 500 || _reason.text.contains('\u0000')) {
      return _scheduleText(
        context,
        'الملاحظة تتجاوز 500 حرف.',
        'The note exceeds 500 characters.',
        'La note dépasse 500 caractères.',
      );
    }
    if (_dateOnly) return null;

    final name = _name.text.trim();
    if (name.isEmpty || name.runes.length > 120 || name.contains('\u0000')) {
      return _scheduleText(
        context,
        'أدخل اسم الدوام، حتى 120 حرفاً.',
        'Enter a schedule name up to 120 characters.',
        'Saisissez un nom d’horaire de 120 caractères maximum.',
      );
    }
    if (!widget.oneDay && _weekdays.isEmpty) {
      return _scheduleText(
        context,
        'اختر يوماً واحداً على الأقل.',
        'Select at least one weekday.',
        'Sélectionnez au moins un jour.',
      );
    }
    final timePattern = RegExp(r'^([01]\d|2[0-3]):[0-5]\d$');
    var invalidTime = false;
    if (_rotating) {
      if (_rotationWeeks.length < 2 || _rotationWeeks.length > 8) {
        invalidTime = true;
      } else {
        final patterns = <String>{};
        for (final week in _rotationWeeks) {
          final start = week.start.text.trim();
          final end = week.end.text.trim();
          if (!timePattern.hasMatch(start) || !timePattern.hasMatch(end)) {
            invalidTime = true;
            break;
          }
          if (week.endsNextDay
              ? end.compareTo(start) >= 0
              : end.compareTo(start) <= 0) {
            invalidTime = true;
            break;
          }
          patterns.add('$start/$end/${week.endsNextDay}');
        }
        if (patterns.length < 2) invalidTime = true;
      }
    } else if (_split) {
      if (_segments.length < 2 || _segments.length > 8) {
        invalidTime = true;
      } else {
        var previousEnd = -1;
        for (var index = 0; index < _segments.length; index++) {
          final segment = _segments[index];
          final start = segment.start.text.trim();
          final end = segment.end.text.trim();
          if (!timePattern.hasMatch(start) ||
              !timePattern.hasMatch(end) ||
              index < _segments.length - 1 && segment.endsNextDay) {
            invalidTime = true;
            break;
          }
          final startMinute = _minuteOfDay(start);
          final endMinute =
              _minuteOfDay(end) + (segment.endsNextDay ? 1440 : 0);
          if (endMinute <= startMinute || startMinute <= previousEnd) {
            invalidTime = true;
            break;
          }
          previousEnd = endMinute;
        }
      }
    } else {
      final start = _start.text.trim();
      final end = _end.text.trim();
      final noTimes = start.isEmpty && end.isEmpty;
      invalidTime =
          start.isEmpty != end.isEmpty ||
          (!noTimes &&
              (!timePattern.hasMatch(start) || !timePattern.hasMatch(end))) ||
          (_flexible && _endsNextDay) ||
          (!_flexible && noTimes) ||
          (!noTimes &&
              (_endsNextDay
                  ? end.compareTo(start) >= 0
                  : end.compareTo(start) <= 0));
    }
    if (invalidTime) {
      return _scheduleText(
        context,
        'تحقق من وقت البداية والنهاية. للدوام الليلي فعّل خيار اليوم التالي.',
        'Check the start and end times. For an overnight shift, enable the next-day option.',
        'Vérifiez les heures. Pour une nuit, activez l’option du jour suivant.',
      );
    }
    var previousBreakEnd = -1;
    for (final scheduledBreak in _breaks) {
      final start = int.tryParse(scheduledBreak.startAfterMinutes.text.trim());
      final duration = int.tryParse(scheduledBreak.durationMinutes.text.trim());
      if (start == null ||
          start < 0 ||
          duration == null ||
          duration < 1 ||
          duration > 480 ||
          start + duration > 1440 ||
          start < previousBreakEnd) {
        return _scheduleText(
          context,
          'تحقق من الاستراحات: حدّد الدقائق بعد بداية الدوام ومدة كل استراحة بدون تداخل.',
          'Check breaks: enter their start offset and duration without overlap.',
          'Vérifiez les pauses : indiquez leur décalage et durée sans chevauchement.',
        );
      }
      previousBreakEnd = start + duration;
    }
    final requiredWorkMinutes = _requiredWorkMinutesFromInput();
    if (requiredWorkMinutes == -1) {
      return _scheduleText(
        context,
        'أدخل ساعات مطلوبة بين 0.01 و24، حتى منزلتين عشريتين.',
        'Enter required hours from 0.01 to 24, with up to two decimal places.',
        'Saisissez une durée requise de 0,01 à 24 heures, avec deux décimales au maximum.',
      );
    }
    final grace = int.tryParse(_graceMinutes.text.trim());
    if (grace == null || grace < 0 || grace > 180) {
      return _scheduleText(
        context,
        'فترة السماح لازم تكون بين 0 و180 دقيقة.',
        'Grace period must be between 0 and 180 minutes.',
        'La tolérance doit être entre 0 et 180 minutes.',
      );
    }
    final beforeShiftGrace = int.tryParse(_beforeShiftGraceMinutes.text.trim());
    final afterShiftGrace = int.tryParse(_afterShiftGraceMinutes.text.trim());
    if (beforeShiftGrace == null ||
        beforeShiftGrace < 0 ||
        beforeShiftGrace > 180 ||
        afterShiftGrace == null ||
        afterShiftGrace < 0 ||
        afterShiftGrace > 180) {
      return _scheduleText(
        context,
        'سماحية ما قبل الدوام وما بعده لازم تكون بين 0 و180 دقيقة.',
        'Before-shift and after-shift grace must be from 0 to 180 minutes.',
        'Les tolérances avant et après le service doivent être de 0 à 180 minutes.',
      );
    }
    final minimumOvertime = int.tryParse(_minimumOvertimeMinutes.text.trim());
    if (minimumOvertime == null ||
        minimumOvertime < 0 ||
        minimumOvertime > 1440) {
      return AppLocalizations.of(context)!.dailyOvertimeMinimumInvalid;
    }
    if (_enteredOvertimeFactors.values.any(
      (value) =>
          !_overtimeFactorInput.hasMatch(value) ||
          !_nonzeroDigit.hasMatch(value),
    )) {
      return AppLocalizations.of(context)!.overtimeFactorInvalid;
    }
    return null;
  }

  Future<void> _review() async {
    final problem = _validate();
    setState(() {
      _error = problem;
      if (problem == null) {
        _operationId = newOperationId();
        _reviewing = true;
        _groupPreviewReady = false;
        _groupPreviewConflicts = [];
        _eligibleCount = 0;
      }
    });
    if (problem != null || !_groupAssignment) return;
    final token = ref.read(sessionProvider);
    if (token == null) {
      setState(() {
        _error = _scheduleText(
          context,
          'انتهت الجلسة. سجّل الدخول مجدداً.',
          'Your session ended. Sign in again.',
          'Votre session a expiré. Reconnectez-vous.',
        );
      });
      return;
    }
    setState(() => _saving = true);
    try {
      final preview = await ref.read(hostProvider).assignEmployeeWorkScheduleGroup(
        token,
        widget.company.id,
        _operationId,
        employees: widget.groupEmployees.map((employee) => employee.id).toList(),
        effectiveFrom: _effectiveFrom.text.trim(),
        schedule: {..._scheduleDraft(), 'preview_only': true},
      );
      final conflicts = preview['conflicts'];
      if (preview['preview_only'] != true ||
          preview['eligible_count'] is! int ||
          conflicts is! List ||
          conflicts.any((row) => row is! Map)) {
        throw const FormatException('Invalid work schedule preview response');
      }
      if (!mounted) return;
      setState(() {
        _eligibleCount = preview['eligible_count'] as int;
        _groupPreviewConflicts = conflicts
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList();
        _groupPreviewReady = _groupPreviewConflicts.isEmpty;
        if (_groupPreviewConflicts.isNotEmpty) {
          _error = _scheduleText(
            context,
            'توجد تعارضات في الدوام. عالجها قبل التعيين.',
            'Schedule conflicts were found. Resolve them before assigning.',
            'Des conflits d’horaires ont été détectés. Résolvez-les avant l’attribution.',
          );
        }
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _groupPreviewReady = false;
          _error = _saveError(error);
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Map<String, Object?> _scheduleDraft() => _dateOnly
      ? {'reason': _reason.text.trim()}
      : <String, Object?>{
          'name': _name.text.trim(),
          'type': _type,
          if (!widget.oneDay) 'weekdays': _weekdays.toList()..sort(),
          'start_time': _split
              ? _segments.first.start.text.trim()
              : _rotating
              ? _rotationWeeks.first.start.text.trim()
              : _start.text.trim().isEmpty
              ? null
              : _start.text.trim(),
          'end_time': _split
              ? _segments.last.end.text.trim()
              : _rotating
              ? _rotationWeeks.first.end.text.trim()
              : _end.text.trim().isEmpty
              ? null
              : _end.text.trim(),
          'ends_next_day': _split
              ? _segments.last.endsNextDay
              : _rotating
              ? _rotationWeeks.first.endsNextDay
              : _endsNextDay,
          'break_policy': _breakPolicy,
          'breaks': _breaks
              .map((scheduledBreak) => scheduledBreak.toJson())
              .toList(),
          'required_work_minutes': _requiredWorkMinutesFromInput(),
          'grace_minutes': int.parse(_graceMinutes.text.trim()),
          'before_shift_grace_minutes': int.parse(
            _beforeShiftGraceMinutes.text.trim(),
          ),
          'after_shift_grace_minutes': int.parse(
            _afterShiftGraceMinutes.text.trim(),
          ),
          'rounding_interval_minutes': _roundingIntervalMinutes,
          'rounding_mode': _roundingMode,
          'minimum_overtime_minutes': int.parse(
            _minimumOvertimeMinutes.text.trim(),
          ),
          'overtime_multipliers': _enteredOvertimeFactors,
          'reason': _reason.text.trim(),
          if (_split)
            'segments': _segments.map((segment) => segment.toJson()).toList(),
          if (_rotating)
            'rotation_weeks': _rotationWeeks
                .map((week) => week.toJson())
                .toList(),
        };

  Future<void> _save() async {
    if (_saving || !widget.canManage) return;
    if (_groupAssignment &&
        (!_groupPreviewReady || _groupPreviewConflicts.isNotEmpty)) {
      setState(() {
        _error = _scheduleText(
          context,
          'يجب إكمال مراجعة التعيين الجماعي دون تعارضات قبل التأكيد.',
          'Complete a conflict-free group assignment review before confirming.',
          'Terminez la vérification sans conflit avant de confirmer l’attribution groupée.',
        );
      });
      return;
    }
    final problem = _validate();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final schedule = _scheduleDraft();
    try {
      final client = ref.read(hostProvider);
      if (_groupAssignment) {
        final assignment = await client.assignEmployeeWorkScheduleGroup(
          token,
          widget.company.id,
          _operationId,
          employees: widget.groupEmployees
              .map((employee) => employee.id)
              .toList(),
          effectiveFrom: _effectiveFrom.text.trim(),
          schedule: schedule,
        );
        _assignedCount = assignment['assigned_count'] as int;
      } else {
        await client.changeEmployeeWorkSchedule(
          token,
          widget.company.id,
          widget.employee,
          _operationId,
          version: widget.employee.version,
          effectiveFrom: _effectiveFrom.text.trim(),
          overrideKind: widget.oneDay ? _overrideKind : null,
          schedule: schedule,
        );
      }
      _saved = true;
      _reviewing = false;
      await _load();
    } catch (error) {
      if (mounted) setState(() => _error = _saveError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _saveError(Object error) {
    final strings = AppLocalizations.of(context)!;
    if (error is HostError) {
      if (error.code == 'work_schedule_overlap') {
        final overlap = error.scheduleOverlap;
        if (overlap == null) return strings.workScheduleOverlap;
        final date = DateTime.tryParse(overlap.date);
        return strings.workScheduleOverlapAt(
          date == null
              ? overlap.date
              : MaterialLocalizations.of(context).formatShortDate(date),
          overlap.start,
          overlap.end,
        );
      }
      if (error.code == 'attendance_period_closed') {
        return strings.scheduleAffectsClosedAttendance;
      }
      if (error.reason == ApiFailure.forbidden) return strings.accessDenied;
      if (error.reason == ApiFailure.conflict) {
        return _scheduleText(
          context,
          'تغيّر ملف الموظف أو حالته. حدّث الدليل وأعد المحاولة.',
          'The employee record or status changed. Refresh and try again.',
          'Le dossier ou le statut a changé. Actualisez puis réessayez.',
        );
      }
    }
    return _scheduleText(
      context,
      'تعذّر حفظ الدوام. تحقق من البيانات والاتصال.',
      'Could not save the schedule. Check the details and connection.',
      'Impossible d’enregistrer. Vérifiez les données et la connexion.',
    );
  }

  String _groupConflictEmployeeLabel(Object? id) {
    for (final employee in widget.groupEmployees) {
      if (employee.id == id) return employee.employeeNo;
    }
    return id?.toString() ?? '';
  }

  Future<void> _pickDate() async {
    final current = DateTime.tryParse(_effectiveFrom.text) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: current,
      firstDate: DateTime(1920),
      lastDate: DateTime(2100),
    );
    if (picked != null && mounted) {
      setState(() {
        _effectiveFrom.text = _scheduleIsoDay(picked);
        _error = null;
      });
    }
  }

  String _overrideLabel(String kind) {
    final strings = AppLocalizations.of(context)!;
    return switch (kind) {
      'rest' => strings.oneDayRest,
      'inherit' => strings.oneDayRestore,
      _ => strings.oneDayWork,
    };
  }

  List<Widget> _dateFields() => [
    TextField(
      key: const ValueKey('work-schedule-effective-date'),
      controller: _effectiveFrom,
      enabled: widget.canManage && !_saving,
      decoration: InputDecoration(
        labelText: widget.oneDay
            ? AppLocalizations.of(context)!.oneDayDate
            : _scheduleText(
                context,
                'ساري من · YYYY-MM-DD',
                'Effective from · YYYY-MM-DD',
                'En vigueur le · AAAA-MM-JJ',
              ),
        suffixIcon: IconButton(
          key: const ValueKey('work-schedule-effective-date-picker'),
          onPressed: !widget.canManage || _saving ? null : _pickDate,
          icon: const Icon(Icons.calendar_month),
        ),
      ),
    ),
    TextField(
      key: const ValueKey('work-schedule-reason'),
      controller: _reason,
      maxLength: 500,
      maxLines: 2,
      enabled: widget.canManage && !_saving,
      decoration: InputDecoration(
        labelText: _scheduleText(
          context,
          'ملاحظة (اختياري)',
          'Note (optional)',
          'Note (facultative)',
        ),
      ),
    ),
  ];

  int _minuteOfDay(String value) =>
      int.parse(value.substring(0, 2)) * 60 + int.parse(value.substring(3, 5));

  int? _requiredWorkMinutesFromInput() {
    final raw = _requiredHours.text.trim();
    if (raw.isEmpty) return null;
    final match = RegExp(r'^(\d{1,2})(?:[.,](\d{1,2}))?$').firstMatch(raw);
    if (match == null) return -1;
    final hours = int.parse(match.group(1)!);
    final fraction = int.parse((match.group(2) ?? '').padRight(2, '0'));
    final minutes = hours * 60 + (fraction * 60 / 100).round();
    if (minutes < 1 || minutes > 1440) return -1;
    return minutes;
  }

  String _requiredWorkLabel(int minutes) =>
      '${minutes ~/ 60}:${(minutes % 60).toString().padLeft(2, '0')} ${_scheduleText(context, 'ساعة', 'h', 'h')}';

  String _requiredWorkSummary({int? minutes, required bool hasTimedSchedule}) {
    if (minutes != null) return _requiredWorkLabel(minutes);
    return hasTimedSchedule
        ? _scheduleText(
            context,
            'يُحسب من فترات العمل وفق سياسة الاستراحة',
            'Derived from scheduled work periods and break policy',
            'Calculé depuis les périodes travaillées et la politique de pause',
          )
        : _scheduleText(context, 'غير محددة', 'Not set', 'Non définies');
  }

  String _historyRequiredWorkText(Map<String, dynamic> entry) {
    final minutes = entry['required_work_minutes'] as int?;
    final hasTimedSchedule =
        (entry['start_time'] is String && entry['end_time'] is String) ||
        entry['segments'] is List ||
        entry['rotation_weeks'] is List;
    final summary = _requiredWorkSummary(
      minutes: minutes,
      hasTimedSchedule: hasTimedSchedule,
    );
    return _scheduleText(
      context,
      'العمل المطلوب: $summary',
      'Required work: $summary',
      'Travail requis : $summary',
    );
  }

  String _historyWeekdayText(Map<String, dynamic> entry) {
    final rawDays = entry['weekdays'];
    if (rawDays is! List) return '';
    final days = rawDays.whereType<int>().toSet();
    return _dayOrder.where(days.contains).map(_dayLabel).join(' · ');
  }

  String _historyName(Map<String, dynamic> entry) {
    final name = entry['name'];
    if (name is String && name.trim().isNotEmpty) return name;
    return _scheduleText(context, 'دوام', 'Work schedule', 'Horaire');
  }

  void _addSegment() {
    if (_segments.length >= 8) return;
    setState(() {
      final previous = _segments.last.end.text.trim();
      final previousMinute =
          RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(previous)
          ? _minuteOfDay(previous)
          : 18 * 60;
      final nextStartMinute = previousMinute + 60 < 22 * 60
          ? previousMinute + 60
          : 19 * 60;
      _segments.add(
        _ScheduleSegmentControllers(
          start: _minuteLabel(nextStartMinute),
          end: _minuteLabel(nextStartMinute + 60),
        ),
      );
    });
  }

  String _minuteLabel(int minute) =>
      '${(minute ~/ 60).toString().padLeft(2, '0')}:${(minute % 60).toString().padLeft(2, '0')}';

  void _removeSegment(int index) {
    if (_segments.length <= 2) return;
    setState(() {
      _segments.removeAt(index).dispose();
      if (index == _segments.length) _segments.last.endsNextDay = false;
    });
  }

  void _addRotationWeek() {
    if (_rotationWeeks.length >= 8) return;
    setState(() {
      const candidates = [
        ('14:00', '22:00', false),
        ('09:00', '17:00', false),
        ('22:00', '06:00', true),
        ('06:00', '14:00', false),
      ];
      final existing = _rotationWeeks
          .map(
            (week) =>
                '${week.start.text.trim()}/${week.end.text.trim()}/${week.endsNextDay}',
          )
          .toSet();
      final defaults = candidates.firstWhere(
        (candidate) => !existing.contains(
          '${candidate.$1}/${candidate.$2}/${candidate.$3}',
        ),
        orElse: () => candidates.first,
      );
      _rotationWeeks.add(
        _RotationWeekControllers(
          start: defaults.$1,
          end: defaults.$2,
          endsNextDay: defaults.$3,
        ),
      );
    });
  }

  void _removeRotationWeek(int index) {
    if (_rotationWeeks.length <= 2) return;
    setState(() => _rotationWeeks.removeAt(index).dispose());
  }

  void _addScheduledBreak() {
    if (_breaks.length >= 8) return;
    setState(() {
      final previous = _breaks.isEmpty
          ? 120
          : int.tryParse(_breaks.last.startAfterMinutes.text.trim()) ?? 120;
      final duration = _breaks.isEmpty
          ? 15
          : int.tryParse(_breaks.last.durationMinutes.text.trim()) ?? 15;
      _breaks.add(
        _ScheduledBreakControllers(
          startAfterMinutes:
              '${previous + duration + (_breaks.isEmpty ? 0 : 60)}',
          durationMinutes: '15',
        ),
      );
    });
  }

  void _removeScheduledBreak(int index) {
    setState(() => _breaks.removeAt(index).dispose());
  }

  String _scheduledBreaksText(Object? value) {
    if (value is! List || value.isEmpty) {
      return _scheduleText(
        context,
        'لا توجد استراحات مجدولة',
        'No scheduled breaks',
        'Aucune pause planifiée',
      );
    }
    return value
        .whereType<Map>()
        .map((scheduledBreak) {
          final start = scheduledBreak['start_after_minutes'] as int? ?? 0;
          final duration = scheduledBreak['duration_minutes'] as int? ?? 0;
          return _scheduleText(
            context,
            'بعد $start د · مدة $duration د',
            'After $start min · $duration min long',
            'Après $start min · durée $duration min',
          );
        })
        .join(' · ');
  }

  String _currentTimeRange() => _split
      ? _timeRange({
          'segments': _segments.map((segment) => segment.toJson()).toList(),
        })
      : _rotating
      ? _timeRange({
          'rotation_weeks': _rotationWeeks
              .map((week) => week.toJson())
              .toList(),
        })
      : _timeRange({
          'start_time': _start.text,
          'end_time': _end.text,
          'ends_next_day': _endsNextDay,
        });

  String _dayLabel(int day) => switch (day) {
    7 => _scheduleText(context, 'الأحد', 'Sun', 'Dim'),
    1 => _scheduleText(context, 'الاثنين', 'Mon', 'Lun'),
    2 => _scheduleText(context, 'الثلاثاء', 'Tue', 'Mar'),
    3 => _scheduleText(context, 'الأربعاء', 'Wed', 'Mer'),
    4 => _scheduleText(context, 'الخميس', 'Thu', 'Jeu'),
    5 => _scheduleText(context, 'الجمعة', 'Fri', 'Ven'),
    _ => _scheduleText(context, 'السبت', 'Sat', 'Sam'),
  };

  String _typeLabel(String type) => switch (type) {
    'morning' => _scheduleText(context, 'صباحي', 'Morning', 'Matin'),
    'evening' => _scheduleText(context, 'مسائي', 'Evening', 'Soir'),
    'night' => _scheduleText(context, 'ليلي', 'Night', 'Nuit'),
    'split' => _scheduleText(context, 'مقسّم', 'Split', 'Fractionné'),
    'flexible' => _scheduleText(context, 'مرن', 'Flexible', 'Flexible'),
    'rotating' => _scheduleText(context, 'متناوب', 'Rotating', 'Alternant'),
    'part_time' => _scheduleText(context, 'جزئي', 'Part-time', 'Temps partiel'),
    'open' => _scheduleText(context, 'مفتوح', 'Open', 'Ouvert'),
    _ => _scheduleText(context, 'ثابت', 'Fixed', 'Fixe'),
  };

  String _breakPolicyLabel(String policy) => switch (policy) {
    'paid' => _scheduleText(
      context,
      'استراحة مدفوعة',
      'Paid break',
      'Pause payée',
    ),
    _ => _scheduleText(
      context,
      'استراحة غير مدفوعة',
      'Unpaid break',
      'Pause non payée',
    ),
  };

  String _roundingIntervalLabel(int minutes) => minutes == 0
      ? _scheduleText(context, 'بدون تقريب', 'No rounding', 'Sans arrondi')
      : _scheduleText(
          context,
          '$minutes دقيقة',
          '$minutes min',
          '$minutes min',
        );

  String _roundingModeLabel(String mode) => switch (mode) {
    'down' => _scheduleText(context, 'للأسفل', 'Down', 'Inférieur'),
    'up' => _scheduleText(context, 'للأعلى', 'Up', 'Supérieur'),
    _ => _scheduleText(context, 'لأقرب قيمة', 'Nearest', 'Au plus proche'),
  };

  String _roundingSummary(int interval, String mode) => interval == 0
      ? _roundingIntervalLabel(0)
      : '${_roundingIntervalLabel(interval)} · ${_roundingModeLabel(mode)}';

  String _minimumOvertimeSummary(int minutes) {
    final strings = AppLocalizations.of(context)!;
    return minutes == 0
        ? strings.dailyOvertimeMinimumDisabled
        : strings.dailyOvertimeMinimumMinutes(minutes);
  }

  Map<String, String> get _enteredOvertimeFactors => {
    for (final entry in _overtimeFactors.entries)
      entry.key: normalizeOvertimeDecimal(entry.value.text),
  };

  Map<String, String> get _overtimeFactorLabels {
    final strings = AppLocalizations.of(context)!;
    return {
      'workday': strings.overtimeWorkdayFactor,
      'weekly_rest': strings.overtimeWeeklyRestFactor,
      'company_holiday': strings.overtimeCompanyHolidayFactor,
    };
  }

  String _overtimeFactorSummary(Map<String, dynamic> factors) {
    final language = Localizations.localeOf(context).languageCode;
    return [
      for (final entry in _overtimeFactorLabels.entries)
        '${entry.value} ×${formatOvertimeDecimal(factors[entry.key] as String? ?? '1', language)}',
    ].join('\n');
  }

  String _timeRange(Map<String, dynamic> entry) {
    final rotationWeeks = entry['rotation_weeks'];
    if (rotationWeeks is List && rotationWeeks.isNotEmpty) {
      return rotationWeeks.indexed
          .map((pair) {
            final index = pair.$1 + 1;
            final week = pair.$2;
            if (week is! Map) return '';
            final start = week['start_time'] as String? ?? '';
            final end = week['end_time'] as String? ?? '';
            final nextDay = week['ends_next_day'] == true ? ' (+1)' : '';
            return _scheduleText(
              context,
              'أسبوع $index: $start – $end$nextDay',
              'Week $index: $start – $end$nextDay',
              'Semaine $index : $start – $end$nextDay',
            );
          })
          .where((value) => value.isNotEmpty)
          .join(' · ');
    }
    final segments = entry['segments'];
    if (segments is List && segments.isNotEmpty) {
      return segments
          .whereType<Map>()
          .map((segment) {
            final start = segment['start_time'] as String? ?? '';
            final end = segment['end_time'] as String? ?? '';
            final nextDay = segment['ends_next_day'] == true ? ' (+1)' : '';
            return '$start – $end$nextDay';
          })
          .join(' · ');
    }
    final start = entry['start_time'] as String?;
    final end = entry['end_time'] as String?;
    if (start == null || end == null) {
      return _scheduleText(
        context,
        'دون ساعات ثابتة',
        'No fixed hours',
        'Sans heures fixes',
      );
    }
    return '$start – $end${entry['ends_next_day'] == true ? ' (+1)' : ''}';
  }

  Widget _historyList() => _history.isEmpty
      ? Text(
          _scheduleText(
            context,
            'لا توجد تغييرات دوام مسجلة.',
            'No work schedule changes recorded.',
            'Aucun changement d’horaire enregistré.',
          ),
        )
      : Column(
          children: [
            for (final entry in _history)
              if (entry['override_kind'] case final String kind
                  when kind != 'work')
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.event),
                  title: Text(_overrideLabel(kind)),
                  subtitle: Text(
                    [
                      entry['effective_from'],
                      if ((entry['reason'] as String? ?? '').isNotEmpty)
                        entry['reason'],
                    ].join('\n'),
                  ),
                )
              else
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.schedule),
                  title: Text(
                    '${_historyName(entry)} · ${_typeLabel(entry['type'] as String? ?? 'fixed')}',
                  ),
                  subtitle: Text(
                    [
                      '${entry['effective_from'] ?? ''} · ${_timeRange(entry)}',
                      if (_historyWeekdayText(entry) case final String weekdays
                          when weekdays.isNotEmpty)
                        weekdays,
                      _breakPolicyLabel(
                        entry['break_policy'] as String? ?? 'unpaid',
                      ),
                      _scheduledBreaksText(entry['breaks']),
                      _historyRequiredWorkText(entry),
                      _scheduleText(
                        context,
                        'سماحية قبل/بعد الدوام: ${entry['before_shift_grace_minutes'] ?? 0} / ${entry['after_shift_grace_minutes'] ?? 0} د',
                        'Before/after shift grace: ${entry['before_shift_grace_minutes'] ?? 0} / ${entry['after_shift_grace_minutes'] ?? 0} min',
                        'Tolérance avant/après : ${entry['before_shift_grace_minutes'] ?? 0} / ${entry['after_shift_grace_minutes'] ?? 0} min',
                      ),
                      _scheduleText(
                        context,
                        'تقريب دقائق العمل: ${_roundingSummary(entry['rounding_interval_minutes'] as int? ?? 0, entry['rounding_mode'] as String? ?? 'nearest')}',
                        'Work-minute rounding: ${_roundingSummary(entry['rounding_interval_minutes'] as int? ?? 0, entry['rounding_mode'] as String? ?? 'nearest')}',
                        'Arrondi des minutes : ${_roundingSummary(entry['rounding_interval_minutes'] as int? ?? 0, entry['rounding_mode'] as String? ?? 'nearest')}',
                      ),
                      '${AppLocalizations.of(context)!.dailyOvertimeMinimum} · '
                          '${_minimumOvertimeSummary(entry['minimum_overtime_minutes'] as int? ?? 0)}',
                      if (entry['overtime_multipliers']
                          case final Map<String, dynamic> factors)
                        _overtimeFactorSummary(factors),
                      _scheduleText(
                        context,
                        'سماح التأخير: ${entry['grace_minutes'] ?? 0} دقيقة',
                        'Late grace: ${entry['grace_minutes'] ?? 0} minutes',
                        'Tolérance de retard : ${entry['grace_minutes'] ?? 0} min',
                      ),
                      if ((entry['reason'] as String? ?? '').isNotEmpty)
                        entry['reason'] as String,
                    ].join('\n'),
                  ),
                ),
          ],
        );

  Widget _dayPicker() => Wrap(
    spacing: 6,
    runSpacing: 2,
    children: [
      for (final day in _dayOrder)
        FilterChip(
          key: ValueKey('work-schedule-day-$day'),
          label: Text(_dayLabel(day)),
          selected: _weekdays.contains(day),
          onSelected: !widget.canManage || _saving || _reviewing
              ? null
              : (selected) => setState(() {
                  if (selected) {
                    _weekdays.add(day);
                  } else {
                    _weekdays.remove(day);
                  }
                }),
        ),
    ],
  );

  Widget _splitEditor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (var index = 0; index < _segments.length; index++) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                _scheduleText(
                  context,
                  'فترة العمل ${index + 1}',
                  'Work period ${index + 1}',
                  'Période ${index + 1}',
                ),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (_segments.length > 2)
              IconButton(
                key: ValueKey('work-schedule-remove-segment-$index'),
                tooltip: _scheduleText(
                  context,
                  'حذف الفترة',
                  'Remove period',
                  'Supprimer la période',
                ),
                onPressed: !widget.canManage || _saving || _reviewing
                    ? null
                    : () => _removeSegment(index),
                icon: const Icon(Icons.remove_circle_outline),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: ValueKey('work-schedule-segment-start-$index'),
                controller: _segments[index].start,
                enabled: widget.canManage && !_saving && !_reviewing,
                decoration: InputDecoration(
                  labelText: _scheduleText(
                    context,
                    'من · HH:MM',
                    'Start · HH:MM',
                    'Début · HH:MM',
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: ValueKey('work-schedule-segment-end-$index'),
                controller: _segments[index].end,
                enabled: widget.canManage && !_saving && !_reviewing,
                decoration: InputDecoration(
                  labelText: _scheduleText(
                    context,
                    'إلى · HH:MM',
                    'End · HH:MM',
                    'Fin · HH:MM',
                  ),
                ),
              ),
            ),
          ],
        ),
        if (index == _segments.length - 1)
          CheckboxListTile(
            key: const ValueKey('work-schedule-segment-overnight'),
            contentPadding: EdgeInsets.zero,
            value: _segments[index].endsNextDay,
            onChanged: !widget.canManage || _saving || _reviewing
                ? null
                : (value) => setState(
                    () => _segments[index].endsNextDay = value ?? false,
                  ),
            title: Text(
              _scheduleText(
                context,
                'تنتهي الفترة الأخيرة في اليوم التالي',
                'The last period ends the next day',
                'La dernière période se termine le lendemain',
              ),
            ),
          ),
      ],
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          key: const ValueKey('work-schedule-add-segment'),
          onPressed:
              !widget.canManage ||
                  _saving ||
                  _reviewing ||
                  _segments.length >= 8
              ? null
              : _addSegment,
          icon: const Icon(Icons.add),
          label: Text(
            _scheduleText(
              context,
              'إضافة فترة عمل',
              'Add work period',
              'Ajouter une période',
            ),
          ),
        ),
      ),
    ],
  );

  Widget _rotationEditor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        _scheduleText(
          context,
          'يتكرر النمط من تاريخ السريان، 7 أيام لكل أسبوع في الدورة. أيام العمل مشتركة بين الأسابيع.',
          'The cycle starts on the effective date; each pattern lasts seven days. Workdays apply to all weeks.',
          'Le cycle commence à la date d’effet ; chaque motif dure sept jours. Les jours travaillés s’appliquent à toutes les semaines.',
        ),
      ),
      const SizedBox(height: 8),
      for (var index = 0; index < _rotationWeeks.length; index++) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                _scheduleText(
                  context,
                  'الأسبوع ${index + 1} من الدورة',
                  'Cycle week ${index + 1}',
                  'Semaine ${index + 1} du cycle',
                ),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            if (_rotationWeeks.length > 2)
              IconButton(
                key: ValueKey('work-schedule-remove-rotation-$index'),
                tooltip: _scheduleText(
                  context,
                  'حذف أسبوع',
                  'Remove week',
                  'Supprimer la semaine',
                ),
                onPressed: !widget.canManage || _saving || _reviewing
                    ? null
                    : () => _removeRotationWeek(index),
                icon: const Icon(Icons.remove_circle_outline),
              ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: ValueKey('work-schedule-rotation-start-$index'),
                controller: _rotationWeeks[index].start,
                enabled: widget.canManage && !_saving && !_reviewing,
                decoration: InputDecoration(
                  labelText: _scheduleText(
                    context,
                    'من · HH:MM',
                    'Start · HH:MM',
                    'Début · HH:MM',
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: ValueKey('work-schedule-rotation-end-$index'),
                controller: _rotationWeeks[index].end,
                enabled: widget.canManage && !_saving && !_reviewing,
                decoration: InputDecoration(
                  labelText: _scheduleText(
                    context,
                    'إلى · HH:MM',
                    'End · HH:MM',
                    'Fin · HH:MM',
                  ),
                ),
              ),
            ),
          ],
        ),
        CheckboxListTile(
          key: ValueKey('work-schedule-rotation-overnight-$index'),
          contentPadding: EdgeInsets.zero,
          value: _rotationWeeks[index].endsNextDay,
          onChanged: !widget.canManage || _saving || _reviewing
              ? null
              : (value) => setState(
                  () => _rotationWeeks[index].endsNextDay = value ?? false,
                ),
          title: Text(
            _scheduleText(
              context,
              'ينتهي هذا الدوام في اليوم التالي',
              'This shift ends the next day',
              'Ce service se termine le lendemain',
            ),
          ),
        ),
      ],
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          key: const ValueKey('work-schedule-add-rotation'),
          onPressed:
              !widget.canManage ||
                  _saving ||
                  _reviewing ||
                  _rotationWeeks.length >= 8
              ? null
              : _addRotationWeek,
          icon: const Icon(Icons.add),
          label: Text(
            _scheduleText(
              context,
              'إضافة أسبوع للدورة',
              'Add cycle week',
              'Ajouter une semaine au cycle',
            ),
          ),
        ),
      ),
    ],
  );

  Widget _scheduledBreakEditor() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        _scheduleText(
          context,
          'الاستراحات المجدولة: أدخل الدقائق من بداية الدوام ومدة كل استراحة. تطبّق سياسة الاستراحة أعلاه على الجميع.',
          'Scheduled breaks: enter minutes from shift start and each duration. The selected break policy applies to all breaks.',
          'Pauses planifiées : indiquez les minutes depuis le début du service et leur durée. La politique de pause choisie s’applique à toutes.',
        ),
      ),
      const SizedBox(height: 8),
      for (var index = 0; index < _breaks.length; index++) ...[
        Row(
          children: [
            Expanded(
              child: Text(
                _scheduleText(
                  context,
                  'استراحة ${index + 1}',
                  'Break ${index + 1}',
                  'Pause ${index + 1}',
                ),
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            IconButton(
              key: ValueKey('work-schedule-remove-break-$index'),
              tooltip: _scheduleText(
                context,
                'حذف الاستراحة',
                'Remove break',
                'Supprimer la pause',
              ),
              onPressed: !widget.canManage || _saving || _reviewing
                  ? null
                  : () => _removeScheduledBreak(index),
              icon: const Icon(Icons.remove_circle_outline),
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: ValueKey('work-schedule-break-offset-$index'),
                controller: _breaks[index].startAfterMinutes,
                enabled: widget.canManage && !_saving && !_reviewing,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: _scheduleText(
                    context,
                    'بعد بداية الدوام · دقائق',
                    'After shift start · minutes',
                    'Après le début · minutes',
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                key: ValueKey('work-schedule-break-duration-$index'),
                controller: _breaks[index].durationMinutes,
                enabled: widget.canManage && !_saving && !_reviewing,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: _scheduleText(
                    context,
                    'المدة · دقائق',
                    'Duration · minutes',
                    'Durée · minutes',
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          key: const ValueKey('work-schedule-add-break'),
          onPressed:
              !widget.canManage ||
                  _saving ||
                  _reviewing ||
                  _breaks.length >= 8
              ? null
              : _addScheduledBreak,
          icon: const Icon(Icons.add),
          label: Text(
            _scheduleText(
              context,
              'إضافة استراحة مجدولة',
              'Add scheduled break',
              'Ajouter une pause planifiée',
            ),
          ),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      widget.oneDay && !_saved
          ? AppLocalizations.of(context)!.oneDaySchedule
          : _groupAssignment
          ? _scheduleText(
              context,
              _saved ? 'تم تعيين الدوام للمجموعة' : 'تعيين الدوام للمجموعة',
              _saved
                  ? 'Schedule assigned to the group'
                  : 'Assign schedule to a group',
              _saved
                  ? 'Horaire attribué au groupe'
                  : 'Attribuer un horaire au groupe',
            )
          : _scheduleText(
              context,
              _saved ? 'تم تسجيل تغيير الدوام' : 'تغيير دوام الموظف',
              _saved ? 'Schedule change recorded' : 'Change work schedule',
              _saved ? 'Horaire mis à jour' : 'Modifier l’horaire',
            ),
    ),
    content: SizedBox(
      width: 620,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 680),
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_groupAssignment && !_reviewing && !_saved)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _scheduleText(
                            context,
                            'سيُطبّق الجدول على ${widget.groupEmployees.length} موظفين نشطين.',
                            'This schedule will apply to ${widget.groupEmployees.length} active employees.',
                            'Cet horaire sera appliqué à ${widget.groupEmployees.length} salariés actifs.',
                          ),
                        ),
                        subtitle: Text(
                          widget.groupEmployees
                              .map((employee) => employee.employeeNo)
                              .join(' · '),
                        ),
                      ),
                    if (_groupAssignment && _reviewing)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          _scheduleText(
                            context,
                            'تأكيد التعيين الجماعي',
                            'Review group assignment',
                            'Vérifier l’attribution groupée',
                          ),
                        ),
                        subtitle: Text(
                          '${widget.groupEmployees.length} · ${_effectiveFrom.text.trim()}',
                        ),
                      ),
                    if (_groupAssignment && _reviewing && _saving)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          _scheduleText(
                            context,
                            'جارٍ التحقق من التعارضات…',
                            'Checking for schedule conflicts…',
                            'Vérification des conflits d’horaires…',
                          ),
                        ),
                      ),
                    if (_groupAssignment &&
                        _reviewing &&
                        _groupPreviewReady)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Text(
                          _scheduleText(
                            context,
                            'لا توجد تعارضات. $_eligibleCount موظفين مؤهلين للتعيين.',
                            'No conflicts found. $_eligibleCount employees are eligible for assignment.',
                            'Aucun conflit détecté. $_eligibleCount salariés sont admissibles.',
                          ),
                        ),
                      ),
                    if (_groupAssignment && _reviewing)
                      for (final conflict in _groupPreviewConflicts)
                        ListTile(
                          dense: true,
                          leading: Icon(
                            Icons.warning_amber_rounded,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          title: Text(
                            '${_groupConflictEmployeeLabel(conflict['employee_id'])} · ${conflict['date'] ?? ''}',
                          ),
                          subtitle: Text(
                            '${conflict['start_time'] ?? ''}–${conflict['end_time'] ?? ''}',
                          ),
                        ),
                    if (_groupAssignment && _saved)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(
                          _scheduleText(
                            context,
                            'تم حفظ الدوام لـ $_assignedCount موظفين.',
                            'The schedule was saved for $_assignedCount employees.',
                            'L’horaire a été enregistré pour $_assignedCount salariés.',
                          ),
                        ),
                      ),
                    if (widget.oneDay && !_reviewing && !_saved) ...[
                      DropdownButtonFormField<String>(
                        key: const ValueKey('work-schedule-one-day-action'),
                        initialValue: _overrideKind,
                        decoration: InputDecoration(
                          labelText: AppLocalizations.of(context)!.oneDayAction,
                        ),
                        items: [
                          for (final kind in ['work', 'rest', 'inherit'])
                            DropdownMenuItem(
                              value: kind,
                              child: Text(_overrideLabel(kind)),
                            ),
                        ],
                        onChanged: !widget.canManage || _saving
                            ? null
                            : (kind) {
                                if (kind == null) return;
                                setState(() {
                                  _overrideKind = kind;
                                  _error = null;
                                });
                              },
                      ),
                      const SizedBox(height: 8),
                      Text(AppLocalizations.of(context)!.oneDayHelp),
                      ..._dateFields(),
                    ],
                    if (_saved) ...[
                      if (!widget.oneDay)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Text(
                            _scheduleText(
                              context,
                              'حُفظ التغيير. يُستخدم الدوام وسياسة الاستراحة في تقرير الحضور، دون استنتاج قاعدة أجور قانونية.',
                              'The schedule and break policy feed the attendance report; no statutory pay rule is inferred.',
                              'L’horaire et la politique de pause alimentent le rapport de présence ; aucune règle salariale légale n’est déduite.',
                            ),
                          ),
                        ),
                    ] else if (_reviewing && _dateOnly) ...[
                      ListTile(
                        title: Text(_overrideLabel(_overrideKind)),
                        subtitle: Text(_effectiveFrom.text.trim()),
                      ),
                      if (_reason.text.trim().isNotEmpty)
                        Text(_reason.text.trim()),
                    ] else if (_reviewing) ...[
                      ListTile(
                        title: Text(_name.text.trim()),
                        subtitle: Text(
                          '${_typeLabel(_type)} · ${_currentTimeRange()}',
                        ),
                      ),
                      ListTile(
                        title: Text(
                          _scheduleText(
                            context,
                            'سياسة الاستراحة',
                            'Break policy',
                            'Politique de pause',
                          ),
                        ),
                        subtitle: Text(_breakPolicyLabel(_breakPolicy)),
                      ),
                      ListTile(
                        title: Text(
                          _scheduleText(
                            context,
                            'الاستراحات المجدولة',
                            'Scheduled breaks',
                            'Pauses planifiées',
                          ),
                        ),
                        subtitle: Text(
                          _scheduledBreaksText(
                            _breaks
                                .map(
                                  (scheduledBreak) => scheduledBreak.toJson(),
                                )
                                .toList(),
                          ),
                        ),
                      ),
                      ListTile(
                        title: Text(
                          AppLocalizations.of(context)!.dailyOvertimeMinimum,
                        ),
                        subtitle: Text(
                          _minimumOvertimeSummary(
                            int.parse(_minimumOvertimeMinutes.text.trim()),
                          ),
                        ),
                      ),
                      if (_enteredOvertimeFactors.values.any(
                        (value) => value != '1',
                      ))
                        ListTile(
                          title: Text(
                            AppLocalizations.of(context)!.overtimeFactors,
                          ),
                          subtitle: Text(
                            _overtimeFactorSummary(_enteredOvertimeFactors),
                          ),
                        ),
                      ListTile(
                        title: Text(
                          _scheduleText(
                            context,
                            'تقريب دقائق العمل',
                            'Work-minute rounding',
                            'Arrondi des minutes de travail',
                          ),
                        ),
                        subtitle: Text(
                          _roundingSummary(
                            _roundingIntervalMinutes,
                            _roundingMode,
                          ),
                        ),
                      ),
                      ListTile(
                        title: Text(
                          _scheduleText(
                            context,
                            'ساعات العمل المطلوبة يومياً',
                            'Required work per day',
                            'Travail requis par jour',
                          ),
                        ),
                        subtitle: Text(
                          _requiredWorkSummary(
                            minutes: _requiredWorkMinutesFromInput(),
                            hasTimedSchedule: !_flexible,
                          ),
                        ),
                      ),
                      ListTile(
                        title: Text(
                          _scheduleText(
                            context,
                            'سماح التأخير',
                            'Late grace period',
                            'Tolérance de retard',
                          ),
                        ),
                        subtitle: Text('${_graceMinutes.text.trim()} min'),
                      ),
                      ListTile(
                        title: Text(
                          _scheduleText(
                            context,
                            'سماحية قبل/بعد الدوام',
                            'Before/after shift grace',
                            'Tolérance avant/après le service',
                          ),
                        ),
                        subtitle: Text(
                          '${_beforeShiftGraceMinutes.text.trim()} / ${_afterShiftGraceMinutes.text.trim()} min',
                        ),
                      ),
                      if (!widget.oneDay)
                        ListTile(
                          title: Text(
                            _scheduleText(
                              context,
                              'أيام الدوام',
                              'Workdays',
                              'Jours travaillés',
                            ),
                          ),
                          subtitle: Text(
                            _dayOrder
                                .where(_weekdays.contains)
                                .map(_dayLabel)
                                .join(' · '),
                          ),
                        ),
                      ListTile(
                        title: Text(
                          widget.oneDay
                              ? AppLocalizations.of(context)!.oneDayDate
                              : _scheduleText(
                                  context,
                                  'تاريخ السريان',
                                  'Effective date',
                                  'Date d’effet',
                                ),
                        ),
                        subtitle: Text(_effectiveFrom.text.trim()),
                      ),
                      if (_reason.text.trim().isNotEmpty)
                        ListTile(
                          title: Text(
                            _scheduleText(context, 'ملاحظة', 'Note', 'Note'),
                          ),
                          subtitle: Text(_reason.text.trim()),
                        ),
                    ] else if (!_dateOnly) ...[
                      TextField(
                        key: const ValueKey('work-schedule-name'),
                        controller: _name,
                        maxLength: 120,
                        enabled: widget.canManage && !_saving,
                        decoration: InputDecoration(
                          labelText: _scheduleText(
                            context,
                            'اسم الدوام *',
                            'Schedule name *',
                            'Nom de l’horaire *',
                          ),
                        ),
                      ),
                      DropdownButtonFormField<String>(
                        key: const ValueKey('work-schedule-type'),
                        initialValue: _type,
                        decoration: InputDecoration(
                          labelText: _scheduleText(
                            context,
                            'نوع الدوام',
                            'Schedule type',
                            'Type d’horaire',
                          ),
                        ),
                        items: [
                          for (final type in [
                            'fixed',
                            'morning',
                            'evening',
                            'night',
                            'split',
                            'flexible',
                            'rotating',
                            'part_time',
                            'open',
                          ])
                            if (!widget.oneDay || type != 'rotating')
                              DropdownMenuItem(
                                value: type,
                                child: Text(_typeLabel(type)),
                              ),
                        ],
                        onChanged: !widget.canManage || _saving
                            ? null
                            : (value) => setState(() {
                                final next = value ?? 'fixed';
                                if (_flexible &&
                                    next != 'flexible' &&
                                    next != 'open') {
                                  _start.text = '09:00';
                                  _end.text = '18:00';
                                } else if (!_flexible &&
                                    (next == 'flexible' || next == 'open')) {
                                  _start.clear();
                                  _end.clear();
                                  _beforeShiftGraceMinutes.text = '0';
                                  _afterShiftGraceMinutes.text = '0';
                                }
                                _type = next;
                              }),
                      ),
                      const SizedBox(height: 10),
                      _scheduledBreakEditor(),
                      const SizedBox(height: 10),
                      Text(
                        _scheduleText(
                          context,
                          'يُحسب الهدف تلقائياً من فترات العمل مع مراعاة سياسة الاستراحة. للدوام المرن أو المفتوح، أدخل هدفاً يومياً إذا كان مطلوباً.',
                          'Timed shifts derive a target from work periods and the break policy. Enter a daily target for flexible or open schedules when needed.',
                          'Les horaires fixes calculent la cible depuis les périodes travaillées selon la politique de pause. Saisissez une cible quotidienne pour les horaires flexibles ou ouverts si nécessaire.',
                        ),
                      ),
                      TextField(
                        key: const ValueKey('work-schedule-required-hours'),
                        controller: _requiredHours,
                        enabled: widget.canManage && !_saving && !_reviewing,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText: _scheduleText(
                            context,
                            'هدف ساعات العمل يومياً (اختياري، مثل 7.5)',
                            'Required hours per day (optional, e.g. 7.5)',
                            'Heures requises par jour (facultatif, ex. 7,5)',
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: DropdownButtonFormField<int>(
                              key: const ValueKey(
                                'work-schedule-rounding-interval',
                              ),
                              initialValue: _roundingIntervalMinutes,
                              decoration: InputDecoration(
                                labelText: _scheduleText(
                                  context,
                                  'تقريب مجموع دقائق اليوم',
                                  'Daily total rounding',
                                  'Arrondi du total quotidien',
                                ),
                              ),
                              items: [
                                for (final minutes in [0, 1, 5, 10, 15])
                                  DropdownMenuItem(
                                    value: minutes,
                                    child: Text(
                                      _roundingIntervalLabel(minutes),
                                    ),
                                  ),
                              ],
                              onChanged:
                                  !widget.canManage || _saving || _reviewing
                                  ? null
                                  : (value) => setState(
                                      () =>
                                          _roundingIntervalMinutes = value ?? 0,
                                    ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: DropdownButtonFormField<String>(
                              key: const ValueKey(
                                'work-schedule-rounding-mode',
                              ),
                              initialValue: _roundingMode,
                              decoration: InputDecoration(
                                labelText: _scheduleText(
                                  context,
                                  'اتجاه التقريب',
                                  'Rounding mode',
                                  'Mode d’arrondi',
                                ),
                              ),
                              items: [
                                for (final mode in ['nearest', 'down', 'up'])
                                  DropdownMenuItem(
                                    value: mode,
                                    child: Text(_roundingModeLabel(mode)),
                                  ),
                              ],
                              onChanged:
                                  !widget.canManage || _saving || _reviewing
                                  ? null
                                  : (value) => setState(
                                      () => _roundingMode = value ?? 'nearest',
                                    ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        _scheduleText(
                          context,
                          'يطبّق التقريب على مجموع دقائق العمل اليومي فقط؛ يبقى سجل البصمات والتأخير والعمل خارج الدوام بالدقائق الأصلية.',
                          'Rounding applies only to the daily worked-minute total; original punches, lateness, and out-of-shift minutes stay unchanged.',
                          'L’arrondi ne touche qu’au total quotidien travaillé ; les pointages originaux, retards et minutes hors horaire restent inchangés.',
                        ),
                      ),
                      TextField(
                        key: const ValueKey('work-schedule-minimum-overtime'),
                        controller: _minimumOvertimeMinutes,
                        enabled: widget.canManage && !_saving && !_reviewing,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: AppLocalizations.of(
                            context,
                          )!.dailyOvertimeMinimumInput,
                        ),
                      ),
                      Text(
                        AppLocalizations.of(context)!.dailyOvertimeMinimumHelp,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        AppLocalizations.of(context)!.overtimeFactors,
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      for (final entry in _overtimeFactorLabels.entries)
                        TextField(
                          key: ValueKey(
                            'work-schedule-overtime-factor-${entry.key}',
                          ),
                          controller: _overtimeFactors[entry.key],
                          enabled: widget.canManage && !_saving && !_reviewing,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(labelText: entry.value),
                        ),
                      Text(AppLocalizations.of(context)!.overtimeFactorHelp),
                      const SizedBox(height: 10),
                      TextField(
                        key: const ValueKey('work-schedule-grace-minutes'),
                        controller: _graceMinutes,
                        enabled: widget.canManage && !_saving && !_reviewing,
                        keyboardType: TextInputType.number,
                        decoration: InputDecoration(
                          labelText: _scheduleText(
                            context,
                            'سماح التأخير بالدقائق (0–180)',
                            'Late grace in minutes (0–180)',
                            'Tolérance en minutes (0–180)',
                          ),
                        ),
                      ),
                      if (!_flexible) ...[
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const ValueKey(
                                  'work-schedule-before-shift-grace',
                                ),
                                controller: _beforeShiftGraceMinutes,
                                enabled:
                                    widget.canManage && !_saving && !_reviewing,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: _scheduleText(
                                    context,
                                    'سماحية قبل الدوام · 0–180 د',
                                    'Before shift · 0–180 min',
                                    'Avant le service · 0–180 min',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                key: const ValueKey(
                                  'work-schedule-after-shift-grace',
                                ),
                                controller: _afterShiftGraceMinutes,
                                enabled:
                                    widget.canManage && !_saving && !_reviewing,
                                keyboardType: TextInputType.number,
                                decoration: InputDecoration(
                                  labelText: _scheduleText(
                                    context,
                                    'سماحية بعد الدوام · 0–180 د',
                                    'After shift · 0–180 min',
                                    'Après le service · 0–180 min',
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        Text(
                          _scheduleText(
                            context,
                            'تبقى دقائق العمل الفعلية كما هي؛ السماحية تقلل فقط الدقائق خارج الدوام المرسلة للمراجعة.',
                            'Actual worked minutes remain unchanged; these allowances only reduce out-of-shift minutes sent for review.',
                            'Les minutes réellement travaillées restent inchangées ; ces tolérances réduisent seulement les minutes hors horaire envoyées en révision.',
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      if (!widget.oneDay) ...[
                        Text(
                          _scheduleText(
                            context,
                            'أيام الأسبوع',
                            'Weekdays',
                            'Jours de la semaine',
                          ),
                          style: Theme.of(context).textTheme.titleSmall,
                        ),
                        _dayPicker(),
                      ],
                      if (_split)
                        _splitEditor()
                      else if (_rotating)
                        _rotationEditor()
                      else ...[
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                key: const ValueKey('work-schedule-start'),
                                controller: _start,
                                enabled:
                                    widget.canManage && !_saving && !_flexible,
                                decoration: InputDecoration(
                                  labelText: _scheduleText(
                                    context,
                                    'من · HH:MM',
                                    'Start · HH:MM',
                                    'Début · HH:MM',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextField(
                                key: const ValueKey('work-schedule-end'),
                                controller: _end,
                                enabled:
                                    widget.canManage && !_saving && !_flexible,
                                decoration: InputDecoration(
                                  labelText: _scheduleText(
                                    context,
                                    'إلى · HH:MM',
                                    'End · HH:MM',
                                    'Fin · HH:MM',
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        CheckboxListTile(
                          key: const ValueKey('work-schedule-overnight'),
                          contentPadding: EdgeInsets.zero,
                          value: _endsNextDay,
                          onChanged: !widget.canManage || _saving || _flexible
                              ? null
                              : (value) => setState(
                                  () => _endsNextDay = value ?? false,
                                ),
                          title: Text(
                            _scheduleText(
                              context,
                              'ينتهي في اليوم التالي (دوام ليلي)',
                              'Ends the next day (overnight)',
                              'Se termine le lendemain (nuit)',
                            ),
                          ),
                        ),
                      ],
                      DropdownButtonFormField<String>(
                        key: const ValueKey('work-schedule-break-policy'),
                        initialValue: _breakPolicy,
                        decoration: InputDecoration(
                          labelText: _scheduleText(
                            context,
                            'سياسة الاستراحة',
                            'Break policy',
                            'Politique de pause',
                          ),
                        ),
                        items: [
                          for (final policy in ['unpaid', 'paid'])
                            DropdownMenuItem(
                              value: policy,
                              child: Text(_breakPolicyLabel(policy)),
                            ),
                        ],
                        onChanged: !widget.canManage || _saving || _reviewing
                            ? null
                            : (value) => setState(
                                () => _breakPolicy = value ?? 'unpaid',
                              ),
                      ),
                      const SizedBox(height: 10),
                      if (!widget.oneDay) ..._dateFields(),
                    ],
                    if (_error != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                    if (!_groupAssignment) ...[
                      const Divider(height: 28),
                      Text(
                        widget.oneDay
                            ? AppLocalizations.of(
                                context,
                              )!.oneDayScheduleHistory
                            : _scheduleText(
                                context,
                                'سجل تغييرات الدوام',
                                'Work schedule history',
                                'Historique des horaires',
                              ),
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      _historyList(),
                    ],
                  ],
                ),
              ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: _saving ? null : () => Navigator.pop(context, _saved),
        child: Text(
          _scheduleText(
            context,
            _saved ? 'إغلاق' : 'إلغاء',
            _saved ? 'Close' : 'Cancel',
            _saved ? 'Fermer' : 'Annuler',
          ),
        ),
      ),
      if (!_saved && !_reviewing)
        FilledButton(
          onPressed: _loading || _saving || !widget.canManage ? null : _review,
          child: Text(
            _scheduleText(
              context,
              'مراجعة التغيير',
              'Review change',
              'Vérifier',
            ),
          ),
        ),
      if (!_saved && _reviewing) ...[
        TextButton(
          onPressed: _saving
              ? null
              : () => setState(() {
                  _reviewing = false;
                  _error = null;
                }),
          child: Text(_scheduleText(context, 'رجوع', 'Back', 'Retour')),
        ),
        FilledButton(
          onPressed: !widget.canManage ||
                  _saving ||
                  (_groupAssignment &&
                      (!_groupPreviewReady ||
                          _groupPreviewConflicts.isNotEmpty))
              ? null
              : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  _scheduleText(
                    context,
                    'تأكيد تغيير الدوام',
                    'Confirm schedule change',
                    'Confirmer',
                  ),
                ),
        ),
      ],
    ],
  );
}

