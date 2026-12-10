import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/host_client.dart';
import 'leave_balance_policy_page.dart';
import 'leave_management.dart';
import 'leave_pay_policy_page.dart';

String _leaveCalendarText(
  BuildContext context,
  String ar,
  String en,
  String fr,
) => switch (Localizations.localeOf(context).languageCode) {
  'ar' => ar,
  'fr' => fr,
  _ => en,
};

class LeaveCalendarPage extends ConsumerStatefulWidget {
  const LeaveCalendarPage({
    required this.company,
    this.initialMonth,
    super.key,
  });

  final Company company;
  final DateTime? initialMonth;

  @override
  ConsumerState<LeaveCalendarPage> createState() => _LeaveCalendarPageState();
}

class _LeaveCalendarPageState extends ConsumerState<LeaveCalendarPage> {
  static const _pageSize = 50;
  static const _statuses = ['all', 'pending', 'approved'];
  static const _weekdays = [
    ('الاثنين', 'Mon', 'lun.'),
    ('الثلاثاء', 'Tue', 'mar.'),
    ('الأربعاء', 'Wed', 'mer.'),
    ('الخميس', 'Thu', 'jeu.'),
    ('الجمعة', 'Fri', 'ven.'),
    ('السبت', 'Sat', 'sam.'),
    ('الأحد', 'Sun', 'dim.'),
  ];

  late DateTime _month;
  late DateTime _selectedDay;
  Map<String, Map<String, dynamic>> _days = {};
  List<Map<String, dynamic>> _events = [];
  List<Map<String, dynamic>> _holidays = [];
  String _status = 'all';
  int _page = 1;
  int _total = 0;
  int _totalPages = 1;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialMonth ?? DateTime.now();
    _month = DateTime(initial.year, initial.month);
    final lastDay = DateTime(_month.year, _month.month + 1, 0).day;
    _selectedDay = DateTime(
      _month.year,
      _month.month,
      min(initial.day, lastDay),
    );
    _load();
  }

  String _isoDate(DateTime date) => date.toIso8601String().substring(0, 10);

  String _monthLabel(BuildContext context) {
    const months = {
      'ar': [
        'يناير',
        'فبراير',
        'مارس',
        'أبريل',
        'مايو',
        'يونيو',
        'يوليو',
        'أغسطس',
        'سبتمبر',
        'أكتوبر',
        'نوفمبر',
        'ديسمبر',
      ],
      'en': [
        'January',
        'February',
        'March',
        'April',
        'May',
        'June',
        'July',
        'August',
        'September',
        'October',
        'November',
        'December',
      ],
      'fr': [
        'janvier',
        'février',
        'mars',
        'avril',
        'mai',
        'juin',
        'juillet',
        'août',
        'septembre',
        'octobre',
        'novembre',
        'décembre',
      ],
    };
    final language = Localizations.localeOf(context).languageCode;
    final month = (months[language] ?? months['en']!)[_month.month - 1];
    return '$month ${_month.year}';
  }

  String _selectedDayLabel(BuildContext context) {
    const months = {
      'ar': [
        'يناير',
        'فبراير',
        'مارس',
        'أبريل',
        'مايو',
        'يونيو',
        'يوليو',
        'أغسطس',
        'سبتمبر',
        'أكتوبر',
        'نوفمبر',
        'ديسمبر',
      ],
      'en': [
        'January',
        'February',
        'March',
        'April',
        'May',
        'June',
        'July',
        'August',
        'September',
        'October',
        'November',
        'December',
      ],
      'fr': [
        'janvier',
        'février',
        'mars',
        'avril',
        'mai',
        'juin',
        'juillet',
        'août',
        'septembre',
        'octobre',
        'novembre',
        'décembre',
      ],
    };
    final language = Localizations.localeOf(context).languageCode;
    final month = (months[language] ?? months['en']!)[_selectedDay.month - 1];
    return switch (language) {
      'ar' => '${_selectedDay.day} $month ${_selectedDay.year}',
      'fr' => '${_selectedDay.day} $month ${_selectedDay.year}',
      _ => '$month ${_selectedDay.day}, ${_selectedDay.year}',
    };
  }

  DateTime get _monthEnd => DateTime(_month.year, _month.month + 1, 0);

  Future<void> _load({int page = 1}) async {
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await ref
          .read(hostProvider)
          .companyLeaveCalendar(
            token,
            widget.company.id,
            from: _isoDate(_month),
            to: _isoDate(_monthEnd),
            day: _isoDate(_selectedDay),
            status: _status,
            page: page,
            pageSize: _pageSize,
          );
      if (!mounted) return;
      setState(() {
        _days = {
          for (final item in (result['days'] as List).cast<Map>())
            '${item['date']}': Map<String, dynamic>.from(item),
        };
        _events = (result['events'] as List)
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
        _holidays = (result['holidays'] as List? ?? const [])
            .map((row) => Map<String, dynamic>.from(row as Map))
            .toList(growable: false);
        _page = result['page'] as int;
        _total = result['total'] as int;
        _totalPages = result['total_pages'] as int;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = _leaveCalendarText(
            context,
            'تعذّر تحميل تقويم الإجازات. تحقق من الاتصال وصلاحية قراءة البيانات الحساسة.',
            'Could not load the leave calendar. Check connectivity and sensitive-data access.',
            'Impossible de charger le calendrier. Vérifiez la connexion et l’accès aux données sensibles.',
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _moveMonth(int change) {
    final next = DateTime(_month.year, _month.month + change);
    setState(() {
      _month = next;
      _selectedDay = next;
    });
    _load();
  }

  void _selectDay(DateTime day) {
    if (day.year != _month.year || day.month != _month.month) return;
    setState(() {
      _selectedDay = day;
    });
    _load();
  }

  String _typeLabel(BuildContext context, String? type) => switch (type) {
    'annual' => _leaveCalendarText(context, 'سنوية', 'Annual', 'Annuel'),
    'sick' => _leaveCalendarText(context, 'مرضية', 'Sick', 'Maladie'),
    'unpaid' => _leaveCalendarText(
      context,
      'من دون أجر',
      'Unpaid',
      'Sans solde',
    ),
    'personal' => _leaveCalendarText(context, 'شخصية', 'Personal', 'Personnel'),
    _ => _leaveCalendarText(context, 'أخرى', 'Other', 'Autre'),
  };

  String _holidayName(BuildContext context, Map<String, dynamic> holiday) {
    final language = Localizations.localeOf(context).languageCode;
    final key = switch (language) {
      'ar' => 'name_ar',
      'fr' => 'name_fr',
      _ => 'name_en',
    };
    return holiday[key] as String? ?? holiday['name_en'] as String? ?? '';
  }

  String _holidayStatus(BuildContext context, Map<String, dynamic> holiday) {
    final scope = holiday['holiday_scope'];
    final applicability = holiday['applicability_status'];
    if (scope == 'company') {
      return _leaveCalendarText(
        context,
        'عطلة الشركة',
        'Company holiday',
        'Congé de l’entreprise',
      );
    }
    final state = switch (applicability) {
      'applicable' => _leaveCalendarText(
        context,
        'مراجع: منطبق',
        'Reviewed: applicable',
        'Vérifié : applicable',
      ),
      'not_applicable' => _leaveCalendarText(
        context,
        'مراجع: غير منطبق',
        'Reviewed: not applicable',
        'Vérifié : non applicable',
      ),
      _ => _leaveCalendarText(
        context,
        'مرجع بانتظار مراجعة الشركة',
        'Reference awaiting company review',
        'Référence à vérifier par l’entreprise',
      ),
    };
    final confidence = switch (holiday['public_date_status']) {
      'confirmed' => _leaveCalendarText(
        context,
        'مؤكد',
        'Confirmed',
        'Confirmé',
      ),
      'tentative' => _leaveCalendarText(
        context,
        'مبدئي',
        'Tentative',
        'Provisoire',
      ),
      _ => _leaveCalendarText(
        context,
        'غير متحقق',
        'Unverified',
        'Non vérifié',
      ),
    };
    return '$state · $confidence';
  }

  String _statusLabel(BuildContext context, String? status) => switch (status) {
    'approved' => _leaveCalendarText(
      context,
      'موافق عليها',
      'Approved',
      'Approuvée',
    ),
    _ => _leaveCalendarText(context, 'بانتظار القرار', 'Pending', 'En attente'),
  };

  Set<String> _overlappingEventIds() {
    final overlapping = <String>{};
    for (var leftIndex = 0; leftIndex < _events.length; leftIndex++) {
      final left = _events[leftIndex];
      final leftId = left['id'];
      final employeeId = left['employee_id'];
      final leftStart = DateTime.tryParse(left['starts_on']?.toString() ?? '');
      final leftEnd = DateTime.tryParse(left['ends_on']?.toString() ?? '');
      if (leftId is! String ||
          employeeId is! String ||
          leftStart == null ||
          leftEnd == null ||
          leftEnd.isBefore(leftStart)) {
        continue;
      }
      for (var rightIndex = leftIndex + 1;
          rightIndex < _events.length;
          rightIndex++) {
        final right = _events[rightIndex];
        if (right['employee_id'] != employeeId) continue;
        final rightId = right['id'];
        final rightStart = DateTime.tryParse(
          right['starts_on']?.toString() ?? '',
        );
        final rightEnd = DateTime.tryParse(
          right['ends_on']?.toString() ?? '',
        );
        if (rightId is! String ||
            rightStart == null ||
            rightEnd == null ||
            rightEnd.isBefore(rightStart) ||
            leftStart.isAfter(rightEnd) ||
            leftEnd.isBefore(rightStart)) {
          continue;
        }
        overlapping.add(leftId);
        overlapping.add(rightId);
      }
    }
    return overlapping;
  }

  String _eventDateLabel(
    BuildContext context,
    Map<String, dynamic> event,
    Set<String> overlappingEventIds,
  ) {
    final dates = '${event['starts_on']} — ${event['ends_on']}';
    if (!overlappingEventIds.contains(event['id'])) return dates;
    final overlap = _leaveCalendarText(
      context,
      'تداخل تاريخي؛ راجع الطلبات',
      'Date overlap; review requests',
      'Chevauchement de dates ; vérifier les demandes',
    );
    return '$dates · $overlap';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final monthLabel = _monthLabel(context);
    final overlappingEventIds = _overlappingEventIds();
    final weekdayOffset = _month.weekday - DateTime.monday;
    final gridStart = _month.subtract(Duration(days: weekdayOffset));
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _leaveCalendarText(
            context,
            'تقويم الإجازات',
            'Leave calendar',
            'Calendrier des congés',
          ),
        ),
        actions: [
          if (widget.company.canReadSensitive)
            IconButton(
              key: const ValueKey('leave-calendar-balance-policies'),
              tooltip: _leaveCalendarText(
                context,
                'إعدادات أرصدة الإجازات',
                'Leave balance policies',
                'Règles des soldes de congés',
              ),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      LeaveBalancePolicyPage(company: widget.company),
                ),
              ),
              icon: const Icon(Icons.account_balance_wallet_outlined),
            ),
          if (widget.company.canManage)
            IconButton(
              key: const ValueKey('leave-calendar-pay-policies'),
              tooltip: _leaveCalendarText(
                context,
                'سياسات أجر الإجازات',
                'Leave pay policies',
                'Règles de rémunération des congés',
              ),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => LeavePayPolicyPage(company: widget.company),
                ),
              ),
              icon: const Icon(Icons.payments_outlined),
            ),
          IconButton(
            key: const ValueKey('leave-calendar-requests'),
            tooltip: _leaveCalendarText(
              context,
              'طلبات الإجازات',
              'Review requests',
              'Demandes de congé',
            ),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => LeaveManagementPage(company: widget.company),
              ),
            ),
            icon: const Icon(Icons.inbox_outlined),
          ),
          IconButton(
            key: const ValueKey('leave-calendar-refresh'),
            tooltip: _leaveCalendarText(
              context,
              'تحديث',
              'Refresh',
              'Actualiser',
            ),
            onPressed: _loading ? null : () => _load(page: _page),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final padding = constraints.maxWidth >= 1000 ? 32.0 : 12.0;
          return SingleChildScrollView(
            padding: EdgeInsets.all(padding),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1100),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 12,
                      runSpacing: 8,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              key: const ValueKey('leave-calendar-previous'),
                              tooltip: _leaveCalendarText(
                                context,
                                'الشهر السابق',
                                'Previous month',
                                'Mois précédent',
                              ),
                              onPressed: _loading ? null : () => _moveMonth(-1),
                              icon: const Icon(Icons.chevron_left),
                            ),
                            SizedBox(
                              width: 190,
                              child: Text(
                                monthLabel,
                                textAlign: TextAlign.center,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            IconButton(
                              key: const ValueKey('leave-calendar-next'),
                              tooltip: _leaveCalendarText(
                                context,
                                'الشهر التالي',
                                'Next month',
                                'Mois suivant',
                              ),
                              onPressed: _loading ? null : () => _moveMonth(1),
                              icon: const Icon(Icons.chevron_right),
                            ),
                          ],
                        ),
                        SizedBox(
                          width: 240,
                          child: DropdownButtonFormField<String>(
                            key: const ValueKey('leave-calendar-status'),
                            initialValue: _status,
                            decoration: InputDecoration(
                              labelText: _leaveCalendarText(
                                context,
                                'الحالة',
                                'Status',
                                'Statut',
                              ),
                            ),
                            items: [
                              for (final status in _statuses)
                                DropdownMenuItem(
                                  value: status,
                                  child: SizedBox(
                                    width: 190,
                                    child: Text(
                                      switch (status) {
                                        'pending' => _statusLabel(
                                          context,
                                          status,
                                        ),
                                        'approved' => _statusLabel(
                                          context,
                                          status,
                                        ),
                                        _ => _leaveCalendarText(
                                          context,
                                          'المعلّقة والموافق عليها',
                                          'Pending and approved',
                                          'En attente et approuvées',
                                        ),
                                      },
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                            ],
                            onChanged: _loading
                                ? null
                                : (value) {
                                    if (value == null) return;
                                    setState(() => _status = value);
                                    _load();
                                  },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else if (_error != null)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(20),
                          child: Column(
                            children: [
                              Icon(Icons.lock_outline, color: colors.error),
                              const SizedBox(height: 8),
                              Text(_error!, textAlign: TextAlign.center),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                onPressed: () => _load(page: _page),
                                icon: const Icon(Icons.refresh),
                                label: Text(
                                  _leaveCalendarText(
                                    context,
                                    'إعادة المحاولة',
                                    'Retry',
                                    'Réessayer',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          for (final weekday in _weekdays)
                            Expanded(
                              child: Center(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    switch (Localizations.localeOf(
                                      context,
                                    ).languageCode) {
                                      'ar' => weekday.$1,
                                      'fr' => weekday.$3,
                                      _ => weekday.$2,
                                    },
                                    style: Theme.of(
                                      context,
                                    ).textTheme.labelLarge,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      GridView.builder(
                        key: const ValueKey('leave-calendar-grid'),
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: 42,
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 7,
                              mainAxisSpacing: 4,
                              crossAxisSpacing: 4,
                              mainAxisExtent: 78,
                            ),
                        itemBuilder: (context, index) {
                          final day = gridStart.add(Duration(days: index));
                          final inMonth = day.month == _month.month;
                          final selected =
                              _isoDate(day) == _isoDate(_selectedDay);
                          final counts = _days[_isoDate(day)];
                          final pending = counts?['pending'] as int? ?? 0;
                          final approved = counts?['approved'] as int? ?? 0;
                          return Opacity(
                            opacity: inMonth ? 1 : 0.38,
                            child: Card(
                              margin: EdgeInsets.zero,
                              color: selected ? colors.primaryContainer : null,
                              child: InkWell(
                                key: ValueKey(
                                  'leave-calendar-day-${_isoDate(day)}',
                                ),
                                onTap: inMonth && !_loading
                                    ? () => _selectDay(day)
                                    : null,
                                borderRadius: BorderRadius.circular(12),
                                child: Padding(
                                  padding: const EdgeInsets.all(5),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('${day.day}'),
                                      if (_holidays.any(
                                        (holiday) =>
                                            holiday['holiday_on'] ==
                                            _isoDate(day),
                                      ))
                                        Tooltip(
                                          message: _leaveCalendarText(
                                            context,
                                            'مرجع عطلة؛ راجع حالة الشركة',
                                            'Holiday reference; review company status',
                                            'Référence de jour férié ; vérifier le statut de l’entreprise',
                                          ),
                                          child: Icon(
                                            Icons.celebration_outlined,
                                            size: 15,
                                            color: colors.secondary,
                                          ),
                                        ),
                                      const Spacer(),
                                      if (pending > 0 || approved > 0)
                                        Wrap(
                                          spacing: 4,
                                          children: [
                                            if (pending > 0)
                                              _CalendarCount(
                                                color: colors.tertiary,
                                                count: pending,
                                              ),
                                            if (approved > 0)
                                              _CalendarCount(
                                                color: colors.primary,
                                                count: approved,
                                              ),
                                          ],
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 20),
                      Text(
                        _selectedDayLabel(context),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Card(
                        key: const ValueKey('leave-calendar-date-level-notice'),
                        color: colors.surfaceContainerHighest,
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _leaveCalendarText(
                              context,
                              'يعرض التقويم تداخل الإجازات على مستوى التاريخ فقط. لا يمكن حسم تعارضات الساعات أو أنصاف الأيام حتى تتوفر بيانات زمنية في الخدمة.',
                              'This calendar shows leave overlap by date only. Hourly and half-day conflicts cannot be resolved until the service provides time-level data.',
                              'Ce calendrier affiche les chevauchements par date uniquement. Les conflits horaires ou de demi-journée ne peuvent pas être déterminés sans données horaires du service.',
                            ),
                          ),
                        ),
                      ),
                      for (final holiday in _holidays.where(
                        (item) => item['holiday_on'] == _isoDate(_selectedDay),
                      ))
                        Card(
                          key: ValueKey(
                            'leave-calendar-holiday-${holiday['id']}',
                          ),
                          child: ListTile(
                            leading: const Icon(Icons.celebration_outlined),
                            title: Text(_holidayName(context, holiday)),
                            subtitle: Text(_holidayStatus(context, holiday)),
                          ),
                        ),
                      if (_events.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(20),
                          child: Text(
                            _leaveCalendarText(
                              context,
                              'لا توجد إجازات معلّقة أو موافق عليها في هذا اليوم.',
                              'No pending or approved leave overlaps this day.',
                              'Aucun congé en attente ou approuvé ne chevauche ce jour.',
                            ),
                            textAlign: TextAlign.center,
                          ),
                        )
                      else
                        for (final event in _events)
                          Card(
                            key: ValueKey(
                              'leave-calendar-event-${event['id']}',
                            ),
                            child: ListTile(
                              leading: Icon(
                                event['status'] == 'approved'
                                    ? Icons.event_available_outlined
                                    : Icons.event_busy_outlined,
                              ),
                              title: Text(
                                '${event['employee_no']} · ${_typeLabel(context, event['leave_type'] as String?)}',
                              ),
                              subtitle: Text(
                                _eventDateLabel(
                                  context,
                                  event,
                                  overlappingEventIds,
                                ),
                                textDirection: TextDirection.ltr,
                              ),
                              trailing: Chip(
                                label: Text(
                                  _statusLabel(
                                    context,
                                    event['status'] as String?,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          IconButton(
                            key: const ValueKey('leave-calendar-page-previous'),
                            tooltip: _leaveCalendarText(
                              context,
                              'الصفحة السابقة',
                              'Previous page',
                              'Page précédente',
                            ),
                            onPressed: _page <= 1 || _loading
                                ? null
                                : () => _load(page: _page - 1),
                            icon: const Icon(Icons.chevron_left),
                          ),
                          Text(
                            _leaveCalendarText(
                              context,
                              'صفحة $_page من $_totalPages · $_total طلب',
                              'Page $_page of $_totalPages · $_total requests',
                              'Page $_page sur $_totalPages · $_total demandes',
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('leave-calendar-page-next'),
                            tooltip: _leaveCalendarText(
                              context,
                              'الصفحة التالية',
                              'Next page',
                              'Page suivante',
                            ),
                            onPressed: _page >= _totalPages || _loading
                                ? null
                                : () => _load(page: _page + 1),
                            icon: const Icon(Icons.chevron_right),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CalendarCount extends StatelessWidget {
  const _CalendarCount({required this.color, required this.count});

  final Color color;
  final int count;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, size: 7, color: color),
      const SizedBox(width: 2),
      Text('$count', style: Theme.of(context).textTheme.labelSmall),
    ],
  );
}
