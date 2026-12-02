import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';

class WorkScheduleCalendarDialog extends ConsumerStatefulWidget {
  const WorkScheduleCalendarDialog({
    required this.company,
    required this.branches,
    this.initialDate,
    super.key,
  });

  final Company company;
  final List<BranchRecord> branches;
  final DateTime? initialDate;

  @override
  ConsumerState<WorkScheduleCalendarDialog> createState() =>
      _WorkScheduleCalendarDialogState();
}

class _WorkScheduleCalendarDialogState
    extends ConsumerState<WorkScheduleCalendarDialog> {
  final _vertical = ScrollController();
  final _horizontal = ScrollController();
  late DateTime _anchor;
  var _month = false;
  var _branch = '';
  var _page = 1;
  var _request = 0;
  var _loading = true;
  bool? _denied;
  Map<String, dynamic>? _calendar;

  static const _employeeWidth = 160.0;
  double get _scaledLine => MediaQuery.textScalerOf(context).scale(20);
  double get _rowHeight => 2 * _scaledLine + 18;
  double get _headerHeight => 2 * _scaledLine + 14;

  DateTime _day(DateTime value) =>
      DateTime.utc(value.year, value.month, value.day);
  String _iso(DateTime value) => value.toIso8601String().substring(0, 10);

  (DateTime, DateTime) get _range {
    if (_month) {
      return (
        DateTime.utc(_anchor.year, _anchor.month),
        DateTime.utc(_anchor.year, _anchor.month + 1, 0),
      );
    }
    final monday = _anchor.subtract(Duration(days: _anchor.weekday - 1));
    return (monday, monday.add(const Duration(days: 6)));
  }

  @override
  void initState() {
    super.initState();
    _anchor = _day(widget.initialDate ?? DateTime.now());
    _load();
  }

  @override
  void dispose() {
    _vertical.dispose();
    _horizontal.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final request = ++_request;
    final token = ref.read(sessionProvider);
    final (first, last) = _range;
    if (_horizontal.hasClients) _horizontal.jumpTo(0);
    if (_vertical.hasClients) _vertical.jumpTo(0);
    setState(() {
      _loading = true;
      _denied = null;
      _calendar = null;
    });

    if (token == null) {
      setState(() {
        _denied = true;
        _loading = false;
      });
      return;
    }

    try {
      final result = await ref
          .read(hostProvider)
          .workScheduleCalendar(
            token,
            widget.company.id,
            from: _iso(first),
            to: _iso(last),
            page: _page,
            branch: _branch.isEmpty ? null : _branch,
          );
      if (mounted && request == _request) setState(() => _calendar = result);
    } catch (error) {
      if (mounted && request == _request) {
        setState(() {
          _denied = error is HostError && error.reason == ApiFailure.forbidden;
        });
      }
    } finally {
      if (mounted && request == _request) setState(() => _loading = false);
    }
  }

  void _movePeriod(int steps) {
    _anchor = _month
        ? DateTime.utc(_anchor.year, _anchor.month + steps)
        : _anchor.add(Duration(days: 7 * steps));
    _page = 1;
    _load();
  }

  Future<void> _pickDate() async {
    final selected = await showDatePicker(
      context: context,
      initialDate: _anchor,
      firstDate: DateTime(_anchor.year < 1920 ? _anchor.year : 1920),
      lastDate: DateTime(_anchor.year > 2100 ? _anchor.year : 2100, 12, 31),
    );
    if (selected == null || !mounted) return;
    _anchor = _day(selected);
    _page = 1;
    _load();
  }

  String _name(Object? values, String fallback) {
    if (values is! Map) return fallback;
    final language = Localizations.localeOf(context).languageCode;
    for (final key in [language, 'en', 'ar', 'fr']) {
      final name = values[key];
      if (name is String && name.trim().isNotEmpty) return name;
    }
    return fallback;
  }

  String _status(Map<String, dynamic> day) {
    final strings = AppLocalizations.of(context)!;
    return switch (day['status']) {
      'scheduled' => strings.workCalendarScheduled,
      'holiday_workday' => strings.workCalendarHolidayWork,
      'flexible' => strings.workCalendarFlexible,
      'holiday' => strings.workCalendarHoliday,
      'rest' => strings.workCalendarRest,
      _ => strings.workCalendarNoSchedule,
    };
  }

  List<String> _times(Map<String, dynamic> day) {
    if (day['segments'] case final List segments when segments.isNotEmpty) {
      return [
        for (final row in segments)
          '${row['start_time']}–${row['end_time']}${row['ends_next_day'] == true ? ' +1' : ''}',
      ];
    }
    if (day['start_time'] == null || day['end_time'] == null) return const [];
    return [
      '${day['start_time']}–${day['end_time']}${day['ends_next_day'] == true ? ' +1' : ''}',
    ];
  }

  Widget _box({
    required double width,
    required double height,
    required Widget child,
    bool shaded = false,
  }) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: height,
      alignment: AlignmentDirectional.centerStart,
      padding: const EdgeInsetsDirectional.symmetric(
        horizontal: 8,
        vertical: 4,
      ),
      decoration: BoxDecoration(
        color: shaded ? colors.surfaceContainerHighest : null,
        border: BorderDirectional(
          end: BorderSide(color: colors.outlineVariant),
          bottom: BorderSide(color: colors.outlineVariant),
        ),
      ),
      child: child,
    );
  }

  Widget _entry(Map<String, dynamic> day, double width) {
    final strings = AppLocalizations.of(context)!;
    final times = _times(day);
    final status = _status(day);
    final override = switch (day['override_kind']) {
      'work' => strings.oneDayWorkApplied,
      'rest' => strings.oneDayRestApplied,
      _ => '',
    };
    final conflicting = (day['conflicts_with'] as List?) ?? const [];
    final dates = MaterialLocalizations.of(context);
    final conflictLabel = conflicting.isEmpty
        ? null
        : strings.workCalendarOverlap(
            conflicting
                .map((date) {
                  final parsed = DateTime.tryParse(date as String);
                  return parsed == null ? date : dates.formatShortDate(parsed);
                })
                .join(' · '),
          );
    final hint = [
      status,
      if (day['schedule_name'] case final String name) name,
      if (override.isNotEmpty) override,
      ?conflictLabel,
      ...times,
    ].join('\n');
    return _box(
      width: width,
      height: _rowHeight,
      child: Tooltip(
        message: hint,
        child: Row(
          children: [
            if (conflictLabel != null) ...[
              Icon(
                Icons.warning_amber_rounded,
                size: 16,
                color: Theme.of(context).colorScheme.error,
                semanticLabel: conflictLabel,
              ),
              const SizedBox(width: 4),
            ],
            Expanded(
              child: Text(
                times.isEmpty ? status : times.join('\n'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textDirection: times.isEmpty ? null : TextDirection.ltr,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _grid(Map<String, dynamic> calendar) {
    final strings = AppLocalizations.of(context)!;
    final dates = calendar['days'] as List<dynamic>;
    final employees = calendar['employees'] as List<dynamic>;
    if (employees.isEmpty) {
      return Center(child: Text(strings.workCalendarEmpty));
    }
    final datesFormat = MaterialLocalizations.of(context);
    final textTheme = Theme.of(context).textTheme;

    return LayoutBuilder(
      builder: (context, bounds) {
        final cellWidth = _month
            ? 98.0
            : ((bounds.maxWidth - _employeeWidth) / dates.length)
                  .clamp(84.0, 150.0)
                  .toDouble();
        return Scrollbar(
          controller: _vertical,
          child: SingleChildScrollView(
            controller: _vertical,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  children: [
                    _box(
                      width: _employeeWidth,
                      height: _headerHeight,
                      shaded: true,
                      child: Text(
                        strings.workCalendarEmployee,
                        style: textTheme.titleSmall,
                      ),
                    ),
                    for (final employee in employees)
                      _box(
                        width: _employeeWidth,
                        height: _rowHeight,
                        child: Tooltip(
                          message: _name(
                            employee['names'],
                            employee['employee_no'] as String,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _name(
                                  employee['names'],
                                  employee['employee_no'] as String,
                                ),
                                style: textTheme.titleSmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              Text(
                                employee['employee_no'] as String,
                                style: textTheme.bodySmall,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                Expanded(
                  child: Scrollbar(
                    controller: _horizontal,
                    thumbVisibility: true,
                    child: SingleChildScrollView(
                      controller: _horizontal,
                      scrollDirection: Axis.horizontal,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                for (final date in dates)
                                  _box(
                                    width: cellWidth,
                                    height: _headerHeight,
                                    shaded: true,
                                    child: Tooltip(
                                      message: _name(
                                        date['holiday_names'],
                                        datesFormat.formatFullDate(
                                          DateTime.parse(
                                            date['date'] as String,
                                          ),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Text(
                                            datesFormat.formatShortMonthDay(
                                              DateTime.parse(
                                                date['date'] as String,
                                              ),
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if (date['holiday_names'] != null)
                                            Text(
                                              _name(
                                                date['holiday_names'],
                                                strings.workCalendarHoliday,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: textTheme.bodySmall,
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            for (final employee in employees)
                              Row(
                                children: [
                                  for (final day
                                      in employee['days'] as List<dynamic>)
                                    _entry(
                                      day as Map<String, dynamic>,
                                      cellWidth,
                                    ),
                                ],
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = AppLocalizations.of(context)!;
    final dates = MaterialLocalizations.of(context);
    final (first, last) = _range;
    final period = _month
        ? dates.formatMonthYear(first)
        : '${dates.formatShortMonthDay(first)} – ${dates.formatShortDate(last)}';

    return AlertDialog(
      title: Text(strings.workCalendar),
      content: SizedBox(
        width: 1060,
        height: 490,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SegmentedButton<bool>(
                  segments: [
                    ButtonSegment(
                      value: false,
                      label: Text(strings.workCalendarWeek),
                    ),
                    ButtonSegment(
                      value: true,
                      label: Text(strings.workCalendarMonth),
                    ),
                  ],
                  selected: {_month},
                  onSelectionChanged: (selection) {
                    _month = selection.single;
                    _page = 1;
                    _load();
                  },
                ),
                IconButton(
                  tooltip: strings.workCalendarPrevious,
                  onPressed: () => _movePeriod(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                TextButton(onPressed: _pickDate, child: Text(period)),
                IconButton(
                  tooltip: strings.workCalendarNext,
                  onPressed: () => _movePeriod(1),
                  icon: const Icon(Icons.chevron_right),
                ),
                if (widget.branches.any((branch) => !branch.archived))
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 220),
                    child: DropdownButton<String>(
                      key: const ValueKey('work-calendar-branch'),
                      value: _branch,
                      isExpanded: true,
                      items: [
                        DropdownMenuItem(
                          value: '',
                          child: Text(strings.workCalendarAllBranches),
                        ),
                        for (final branch in widget.branches.where(
                          (branch) => !branch.archived,
                        ))
                          DropdownMenuItem(
                            value: branch.id,
                            child: Text(
                              _name(branch.names, branch.code),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                      onChanged: (id) {
                        _branch = id ?? '';
                        _page = 1;
                        _load();
                      },
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _calendar != null
                  ? _grid(_calendar!)
                  : Center(
                      child: Wrap(
                        alignment: WrapAlignment.center,
                        children: [
                          Text(
                            _denied == true
                                ? strings.accessDenied
                                : strings.serverUnavailable,
                          ),
                          TextButton(
                            onPressed: _load,
                            child: Text(strings.retry),
                          ),
                        ],
                      ),
                    ),
            ),
            if (_calendar != null &&
                (_page > 1 || _calendar!['has_more'] == true))
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    IconButton(
                      tooltip: strings.workCalendarPreviousPage,
                      onPressed: _page > 1
                          ? () {
                              _page--;
                              _load();
                            }
                          : null,
                      icon: const Icon(Icons.chevron_left),
                    ),
                    Text(strings.workCalendarPage(_page)),
                    IconButton(
                      tooltip: strings.workCalendarNextPage,
                      onPressed: _calendar!['has_more'] == true
                          ? () {
                              _page++;
                              _load();
                            }
                          : null,
                      icon: const Icon(Icons.chevron_right),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(strings.close),
        ),
      ],
    );
  }
}
