Warning: truncated output (original token count: 86570)
Total output lines: 8585

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../application/providers.dart';
import '../data/branch_record.dart';
import '../data/attendance_import.dart';
import '../data/host_client.dart';
import '../l10n/generated/app_localizations.dart';
import 'attendance_device_management.dart';
import 'overtime_decimal.dart';

String _attendanceText(BuildContext context, String ar, String en, String fr) =>
    switch (Localizations.localeOf(context).languageCode) {
      'ar' => ar,
      'fr' => fr,
      _ => en,
    };

String _dateOnly(DateTime value) =>
    '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')}';

const _attendancePunchPageSize = 200;
const _attendancePunchMaxOffset = 100000;

enum _HolidayContextIssue { denied, conflict, unavailable }

String _localTimestamp(DateTime value) {
  final offset = value.timeZoneOffset;
  final sign = offset.isNegative ? '-' : '+';
  final minutes = offset.inMinutes.abs();
  final zone =
      '$sign${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
  return '${_dateOnly(value)}T${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}:${value.second.toString().padLeft(2, '0')}$zone';
}

class _CalendarImportSource {
  const _CalendarImportSource({required this.bytes, required this.name});

  final List<int> bytes;
  final String name;
}

class _PendingAttendanceDeviceSyncSettings {
  const _PendingAttendanceDeviceSyncSettings({
    required this.operationId,
    required this.automaticSync,
    required this.intervalMinutes,
    required this.retryDelaysSeconds,
  });

  final String operationId;
  final bool automaticSync;
  final int intervalMinutes;
  final List<int> retryDelaysSeconds;
}

class AttendancePage extends ConsumerStatefulWidget {
  const AttendancePage({required this.company, super.key});
  final Company company;

  @override
  ConsumerState<AttendancePage> createState() => _AttendancePageState();
}

class _AttendancePageState extends ConsumerState<AttendancePage> {
  late final TextEditingController _from;
  late final TextEditingController _to;
  List<EmployeeRecord> _employees = [];
  List<BranchRecord> _branches = [];
  List<EmploymentTypeRecord> _employmentTypes = [];
  bool _employmentTypesUnavailable = false;
  Map<String, EmployeeBranchCapabilities> _employeeBranchCapabilities = {};
  List<Map<String, dynamic>> _events = [];
  var _eventsHasMore = false;
  int? _eventsNextOffset;
  var _eventsPageLoading = false;
  String? _eventsPageError;
  var _punchesRequestGeneration = 0;
  String? _punchesFrom;
  String? _punchesTo;
  String? _punchesEmployeeId;
  List<Map<String, dynamic>> _devices = [];
  List<Map<String, dynamic>> _holidays = [];
  String _holidayContext = 'company';
  String? _holidayContextTargetId;
  bool _holidayLoading = false;
  _HolidayContextIssue? _holidayLoadIssue;
  int _holidayRequestGeneration = 0;
  String? _holidaySessionToken;
  _AttendanceHolidayRuleDraft? _pendingHolidayRuleDraft;
  String? _pendingHolidayRuleDraftKey;
  String? _pendingHolidayRuleOperationId;
  List<Map<String, dynamic>> _nightWindows = [];
  final Map<String, List<Map<String, dynamic>>> _deviceMappings = {};
  final Map<String, List<Map<String, dynamic>>> _deviceLogs = {};
  final Map<String, _PendingAttendanceDeviceSyncSettings>
  _pendingDeviceSyncSettings = {};
  String? _loadingMappingsFor;
  String? _loadingDeviceLogsFor;
  List<Map<String, dynamic>> _unmapped = [];
  List<Map<String, dynamic>> _corrections = [];
  var _unmappedLoading = true;
  var _correctionsLoading = true;
  var _unmappedLoaded = false;
  var _correctionsLoaded = false;
  String? _unmappedBranchId;
  String? _correctionsBranchId;
  var _unmappedPage = 1;
  var _correctionsPage = 1;
  var _unmappedTotal = 0;
  var _correctionsTotal = 0;
  var _unmappedTotalPages = 0;
  var _correctionsTotalPages = 0;
  List<Map<String, dynamic>> _periods = [];
  List<Map<String, dynamic>> _overtimeRequests = [];
  Map<String, dynamic>? _report;
  Map<String, dynamic>? _companyReport;
  String? _reportEmployeeId;
  String? _reportBranchId;
  String? _reportError;
  String? _companyReportError;
  var _loading = true;
  var _working = false;
  var _reportLoading = false;
  var _companyReportLoading = false;
  var _companyReportPage = 1;
  var _canManage = false;
  var _canReadSensitive = false;
  String? _error;

  List<BranchRecord> get _holidayRuleBranches => _branches.where((branch) {
    final capabilities = _employeeBranchCapabilities[branch.id];
    return !branch.archived &&
        ((_canManage && _canReadSensitive) ||
            (capabilities?.canManageEmployees == true &&
                capabilities?.canReadSensitive == true));
  }).toList();

  List<EmployeeRecord> get _holidayRuleEmployees => _employees.where((employee) {
    return employee.status != 'archived' &&
        (_canReadSensitive || employee.canReadSensitive) &&
        _employeeCanManage(employee);
  }).toList();

  bool get _canShowHolidayCalendar =>
      _canReadSensitive ||
      _holidayRuleBranches.isNotEmpty ||
      _holidayRuleEmployees.isNotEmpty;

  bool get _canManageHolidayRuleContext {
    if (_holidayContext == 'employment_type') {
      return _canManage &&
          _canReadSensitive &&
          _holidayRuleEmploymentTypes.any(
            (type) => type.id == _holidayContextTargetId,
          );
    }
    if (_holidayContext == 'branch') {
      return _holidayRuleBranches.any(
        (branch) => branch.id == _holidayContextTargetId,
      );
    }
    if (_holidayContext == 'employee') {
      return _holidayRuleEmployees.any(
        (employee) => employee.id == _holidayContextTargetId,
      );
    }
    return false;
  }

  List<EmploymentTypeRecord> get _holidayRuleEmploymentTypes =>
      _canManage && _canReadSensitive
      ? _employmentTypes
            .where(
              (type) =>
                  type.companyId == widget.company.id && !type.archived,
            )
            .toList()
      : const [];

  bool get _canReadAnyAttendance =>
      _canReadSensitive || _branches.any((branch) => branch.canReadAttendance);
  bool get _canManageAnyAttendance =>
      (_canManage && _canReadSensitive) ||
      _branches.any((branch) =>
          branch.canManageAttendance && branch.canReadAttendance);
  bool get _canUseAllBranches => _canManage && _canReadSensitive;
  bool _branchCanRead(String? branchId) => branchId == null
      ? _canReadSensitive
      : (_canReadSensitive ||
            _branches.any((branch) =>
                branch.id == branchId && branch.canReadAttendance));
  bool _branchCanManage(String? branchId) => branchId == null
      ? (_canManage && _canReadSensitive)
      : (_canManage && _canReadSensitive) ||
            _branches.any((branch) =>
                branch.id == branchId &&
                branch.canManageAttendance &&
                branch.canReadAttendance);
  bool _employeeCanRead(EmployeeRecord employee) =>
      _canReadSensitive || employee.canReadSensitive;
  bool _employeeCanManage(EmployeeRecord employee) =>
      (_canManage && _canReadSensitive) ||
      (employee.canManage && employee.canReadSensitive);
  bool _deviceCanRead(Map<String, dynamic> device) =>
      _canReadSensitive || device['can_read_attendance'] == true;
  bool _deviceCanManage(Map<String, dynamic> device) =>
      (_canManage && _canReadSensitive) ||
      (device['can_manage_attendance'] == true &&
          device['can_read_attendance'] == true);
  bool _overtimeCanManage(Map<String, dynamic> request) {
    final employee = _employees
        .where((item) => item.id == request['employee_id'])
        .firstOrNull;
    return employee != null && _employeeCanManage(employee);
  }
  bool _eventCanRead(Map<String, dynamic> event) {
    if (_canReadSensitive) return true;
    final employeeId = event['employee_id'] as String?;
    if (employeeId != null) {
      final employee = _employees
          .where((item) => item.id == employeeId)
          .firstOrNull;
      if (employee == null || !_employeeCanRead(employee)) return false;
    }
    final branchIds = <String>{
      if (event['branch_id'] is String) event['branch_id'] as String,
      if (event['employee_branch_id'] is String)
        event['employee_branch_id'] as String,
    };
    return branchIds.isNotEmpty && branchIds.every(_branchCanRead);
  }
  bool _eventCanManage(Map<String, dynamic> event) {
    if (_canManage && _canReadSensitive) return true;
    final sourceBranch = event['branch_id'] as String?;
    final employeeBranch = event['employee_branch_id'] as String?;
    if (sourceBranch != null &&
        employeeBranch != null &&
        sourceBranch != employeeBranch) {
      return false;
    }
    final employeeId = event['employee_id'] as String?;
    if (employeeId != null) {
      final employee = _employees
          .where((item) => item.id == employeeId)
          .firstOrNull;
      if (employee == null || !_employeeCanManage(employee)) return false;
    }
    final branchIds = <String>{
      if (event['branch_id'] is String) event['branch_id'] as String,
      if (event['employee_branch_id'] is String)
        event['employee_branch_id'] as String,
    };
    return branchIds.isNotEmpty && branchIds.every(_branchCanManage);
  }

  Future<void> _loadUnmapped({int page = 1}) async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) setState(() => _unmappedLoading = false);
      return;
    }
    final branchId = _unmappedBranchId;
    setState(() {
      _unmappedLoading = true;
      _unmappedLoaded = false;
    });
    try {
      final result = await ref
          .read(hostProvider)
          .unmappedAttendanceEvents(
            token,
            widget.company.id,
            branchId: branchId,
            page: page,
          );
      if (mounted &&
          ref.read(sessionProvider) == token &&
          branchId == _unmappedBranchId) {
        setState(() {
          _unmapped = result.items.where(_eventCanRead).toList();
          _unmappedPage = result.page;
          _unmappedTotal = result.total;
          _unmappedTotalPages = result.totalPages;
          _unmappedLoaded = true;
        });
      }
    } catch (error) {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          branchId == _unmappedBranchId) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          branchId == _unmappedBranchId) {
        setState(() => _unmappedLoading = false);
      }
    }
  }

  Future<void> _loadCorrections({int page = 1}) async {
    final token = ref.read(sessionProvider);
    if (token == null) {
      if (mounted) setState(() => _correctionsLoading = false);
      return;
    }
    final branchId = _correctionsBranchId;
    setState(() {
      _correctionsLoading = true;
      _correctionsLoaded = false;
    });
    try {
      final result = await ref
          .read(hostProvider)
          .attendanceCorrections(
            token,
            widget.company.id,
            branchId: branchId,
            page: page,
          );
      if (mounted &&
          ref.read(sessionProvider) == token &&
          branchId == _correctionsBranchId) {
        setState(() {
          _corrections = result.items.where(_eventCanRead).toList();
          _correctionsPage = result.page;
          _correctionsTotal = result.total;
          _correctionsTotalPages = result.totalPages;
          _correctionsLoaded = true;
        });
      }
    } catch (error) {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          branchId == _correctionsBranchId) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          branchId == _correctionsBranchId) {
        setState(() => _correctionsLoading = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _from = TextEditingController(
      text: _dateOnly(DateTime(now.year, now.month)),
    );
    _to = TextEditingController(
      text: _dateOnly(DateTime(now.year, now.month + 1, 0)),
    );
    _load();
  }

  @override
  void dispose() {
    _from.dispose();
    _to.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final generation = ++_punchesRequestGeneration;
    _holidayRequestGeneration++;
    final token = ref.read(sessionProvider);
    if (_holidaySessionToken != token) {
      _holidaySessionToken = token;
      _holidayContext = 'company';
      _holidayContextTargetId = null;
      _pendingHolidayRuleDraft = null;
      _pendingHolidayRuleDraftKey = null;
      _pendingHolidayRuleOperationId = null;
    }
    final from = _from.text.trim();
    final to = _to.text.trim();
    if (token == null) {
      if (mounted) {
        setState(() {
          _employees = [];
          _branches = [];
          _employmentTypes = [];
          _employmentTypesUnavailable = false;
          _employeeBranchCapabilities = {};
          _events = [];
          _eventsHasMore = false;
          _eventsNextOffset = null;
          _eventsPageLoading = false;
          _eventsPageError = null;
          _punchesFrom = from;
          _punchesTo = to;
          _punchesEmployeeId = null;
          _devices = [];
          _holidays = [];
          _holidayLoading = false;
          _holidayLoadIssue = null;
          _holidayContext = 'company';
          _holidayContextTargetId = null;
          _pendingHolidayRuleDraft = null;
          _pendingHolidayRuleDraftKey = null;
          _pendingHolidayRuleOperationId = null;
          _nightWindows = [];
          _unmapped = [];
          _corrections = [];
          _unmappedLoaded = false;
          _correctionsLoaded = false;
          _unmappedBranchId = null;
          _correctionsBranchId = null;
          _unmappedTotal = 0;
          _correctionsTotal = 0;
          _unmappedTotalPages = 0;
          _correctionsTotalPages = 0;
          _unmappedPage = 1;
          _correctionsPage = 1;
          _deviceMappings.clear();
          _deviceLogs.clear();
          _loadingMappingsFor = null;
          _loadingDeviceLogsFor = null;
          _periods = [];
          _overtimeRequests = [];
          _report = null;
          _companyReport = null;
          _reportLoading = false;
          _companyReportLoading = false;
          _reportEmployeeId = null;
          _reportBranchId = null;
          _canManage = false;
          _canReadSensitive = false;
          _error = null;
          _loading = false;
          _unmappedLoading = false;
          _correctionsLoading = false;
        });
      }
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _employees = [];
      _branches = [];
      _employeeBranchCapabilities = {};
      _events = [];
      _eventsHasMore = false;
      _eventsNextOffset = null;
      _eventsPageLoading = false;
      _eventsPageError = null;
      _punchesFrom = from;
      _punchesTo = to;
      _punchesEmployeeId = null;
      _devices = [];
      _holidays = [];
      _holidayLoading = false;
      _holidayLoadIssue = null;
      _nightWindows = [];
      _unmapped = [];
      _corrections = [];
      _unmappedLoading = true;
      _correctionsLoading = true;
      _unmappedLoaded = false;
      _correctionsLoaded = false;
      _unmappedPage = 1;
      _correctionsPage = 1;
      _unmappedTotal = 0;
      _correctionsTotal = 0;
      _unmappedTotalPages = 0;
      _correctionsTotalPages = 0;
      _deviceMappings.clear();
      _deviceLogs.clear();
      _loadingMappingsFor = null;
      _loadingDeviceLogsFor = null;
      _periods = [];
      _overtimeRequests = [];
      _report = null;
      _companyReport = null;
      _reportLoading = false;
      _companyReportLoading = false;
      _canManage = false;
      _canReadSensitive = false;
    });
    try {
      final host = ref.read(hostProvider);
      final directory = await host.employees(token, widget.company.id);
      final branchDirectory = await host.listBranches(token, widget.company.id);
      final branches = branchDirectory.items.where((b) => !b.archived).toList();
      var employmentTypes = <EmploymentTypeRecord>[];
      var employmentTypesUnavailable = false;
      if (directory.canManage && directory.canReadSensitive) {
        try {
          final typeDirectory = await host.employmentTypes(
            token,
            widget.company.id,
          );
          employmentTypes = typeDirectory.items;
        } catch (_) {
          employmentTypes = [];
          employmentTypesUnavailable = true;
        }
      }
      final branchOnly = !directory.canReadSensitive;
      final readableBranches = branches
          .where((branch) => branch.canReadAttendance)
          .toList();
      String? chooseBranch(String? selected) {
        if (selected != null &&
            branches.any((branch) =>
                branch.id == selected &&
                (directory.canReadSensitive || branch.canReadAttendance))) {
          return selected;
        }
        return branchOnly ? readableBranches.firstOrNull?.id : null;
      }

      final selectedBranch = chooseBranch(_correctionsBranchId);
      final selectedUnmappedBranch = chooseBranch(_unmappedBranchId);
      final reportBranch = chooseBranch(_reportBranchId);
      final reportEmployee = directory.items
              .where((employee) =>
                  employee.id == _reportEmployeeId &&
                  employee.canReadSensitive)
              .firstOrNull
              ?.id ??
          directory.items
              .where((employee) => employee.canReadSensitive)
              .firstOrNull
              ?.id;
      final devices = await host.attendanceDevices(token, widget.company.id);
      final nightWindows = directory.canReadSensitive
          ? await host.attendanceNightWindows(token, widget.company.id)
          : <Map<String, dynamic>>[];
      final punchPage = branchOnly && reportEmployee == null
          ? null
          : await host.attendancePunches(
              token,
              widget.company.id,
              from: from,
              to: to,
              employeeId: branchOnly ? reportEmployee : null,
              limit: _attendancePunchPageSize,
              offset: 0,
            );
      final punchEmployeeId = branchOnly ? reportEmployee : null;
      final emptyQueue = (
        items: <Map<String, dynamic>>[],
        page: 1,
        pageSize: 50,
        total: 0,
        totalPages: 0,
        branchId: null as String?,
      );
      final corrections = branchOnly && selectedBranch == null
          ? emptyQueue
          : await host.attendanceCorrections(
              token,
              widget.company.id,
              branchId: selectedBranch,
            );
      final unmapped = branchOnly && selectedUnmappedBranch == null
          ? emptyQueue
          : await host.unmappedAttendanceEvents(
              token,
              widget.company.id,
              branchId: selectedUnmappedBranch,
            );
      final periods = directory.canReadSensitive
          ? await host.attendancePeriods(token, widget.company.id)
          : <Map<String, dynamic>>[];
      if (mounted &&
          ref.read(sessionProvider) == token &&
          generation == _punchesRequestGeneration) {
        setState(() {
          _employees = directory.items;
          _branches = branches;
          _employmentTypes = employmentTypes;
          _employmentTypesUnavailable = employmentTypesUnavailable;
          _employeeBranchCapabilities = directory.branchCapabilities;
          _reportEmployeeId = reportEmployee;
          _reportBranchId = reportBranch;
          _correctionsBranchId = selectedBranch;
          _unmappedBranchId = selectedUnmappedBranch;
          _canManage = directory.canManage;
          _canReadSensitive = directory.canReadSensitive;
          _devices = devices;
          _holidays = [];
          _holidayLoadIssue = null;
          _nightWindows = nightWindows;
          _events = (punchPage?.events ?? const <Map<String, dynamic>>[])
              .where(_eventCanRead)
              .toList();
          _eventsHasMore = punchPage?.hasMore ?? false;
          _eventsNextOffset = punchPage?.nextOffset;
          _eventsPageError = null;
          _eventsPageLoading = false;
          _punchesFrom = from;
          _punchesTo = to;
          _punchesEmployeeId = punchEmployeeId;
          _unmapped = unmapped.items.where(_eventCanRead).toList();
          _unmappedPage = unmapped.page;
          _unmappedTotal = unmapped.total;
          _unmappedTotalPages = unmapped.totalPages;
          _unmappedLoaded = true;
          _corrections = corrections.items.where(_eventCanRead).toList();
          _correctionsPage = corrections.page;
          _correctionsTotal = corrections.total;
          _correctionsTotalPages = corrections.totalPages;
          _correctionsLoaded = true;
          _periods = periods;
        });
        await _loadHolidayContext();
      }
    } catch (error) {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          generation == _punchesRequestGeneration) {
        setState(() {
          _events = [];
          _eventsHasMore = false;
          _eventsNextOffset = null;
          _eventsPageLoading = false;
          _eventsPageError = null;
          _error = error is HostError && error.reason == ApiFailure.forbidden
              ? _attendanceText(
                  context,
                  'يلزمك وصول لبيانات الموظفين الحساسة لعرض الحضور.',
                  'Sensitive employee access is required to view attendance.',
                  'L’accès aux données sensibles des employés est requis.',
                )
              : _attendanceText(
                  context,
                  'تعذّر تحميل الحضور. تحقق من التواريخ والاتصال.',
                  'Could not load attendance. Check the dates and connection.',
                  'Impossible de charger les présences. Vérifiez les dates et la connexion.',
                );
        });
      }
    } finally {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          generation == _punchesRequestGeneration) {
        setState(() {
          _loading = false;
          _unmappedLoading = false;
          _correctionsLoading = false;
        });
      }
    }
  }

  Future<void> _loadHolidayContext() async {
    final generation = ++_holidayRequestGeneration;
    final token = ref.read(sessionProvider);
    final selectedContext = _holidayContext;
    final selectedTargetId = _holidayContextTargetId;
    if (token == null) {
      if (mounted) {
        setState(() {
          _holidays = [];
          _holidayLoading = false;
          _holidayLoadIssue = null;
        });
      }
      return;
    }

    String? branchId;
    String? employeeId;
    if (selectedContext == 'company') {
      if (!_canReadSensitive) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = null;
          });
        }
        return;
      }
    } else if (selectedContext == 'employment_type') {
      if (selectedTargetId == null) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = null;
          });
        }
        return;
      }
      if (_employmentTypesUnavailable) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = null;
          });
        }
        return;
      }
      if (!_canManage ||
          !_canReadSensitive ||
          !_holidayRuleEmploymentTypes.any(
            (type) => type.id == selectedTargetId,
          )) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = _HolidayContextIssue.denied;
          });
        }
        return;
      }
    } else if (selectedContext == 'branch') {
      if (selectedTargetId == null) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = null;
          });
        }
        return;
      }
      if (!_holidayRuleBranches.any((branch) => branch.id == selectedTargetId)) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = _HolidayContextIssue.denied;
          });
        }
        return;
      }
      branchId = selectedTargetId;
    } else if (selectedContext == 'employee') {
      if (selectedTargetId == null) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = null;
          });
        }
        return;
      }
      if (!_holidayRuleEmployees.any(
        (employee) => employee.id == selectedTargetId,
      )) {
        if (mounted) {
          setState(() {
            _holidays = [];
            _holidayLoading = false;
            _holidayLoadIssue = _HolidayContextIssue.denied;
          });
        }
        return;
      }
      employeeId = selectedTargetId;
    } else {
      if (mounted) {
        setState(() {
          _holidays = [];
          _holidayLoading = false;
          _holidayLoadIssue = _HolidayContextIssue.denied;
        });
      }
      return;
    }

    setState(() {
      _holidays = [];
      _holidayLoading = true;
      _holidayLoadIssue = null;
    });
    try {
      final holidays = await ref
          .read(hostProvider)
          .attendanceHolidays(
            token,
            widget.company.id,
            branchId: branchId,
            employeeId: employeeId,
            employmentTypeId: selectedContext == 'employment_type'
                ? selectedTargetId
                : null,
          );
      if (mounted &&
          ref.read(sessionProvider) == token &&
          generation == _holidayRequestGeneration &&
          _holidayContext == selectedContext &&
          _holidayContextTargetId == selectedTargetId) {
        setState(() {
          _holidays = holidays;
          _holidayLoading = false;
          _holidayLoadIssue = null;
        });
      }
    } catch (error) {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          generation == _holidayRequestGeneration &&
          _holidayContext == selectedContext &&
          _holidayContextTargetId == selectedTargetId) {
        setState(() {
          _holidays = [];
          _holidayLoading = false;
          _holidayLoadIssue = switch (error) {
            HostError(reason: ApiFailure.forbidden) =>
              _HolidayContextIssue.denied,
            HostError(reason: ApiFailure.conflict) =>
              _HolidayContextIssue.conflict,
            _ => _HolidayContextIssue.unavailable,
          };
        });
      }
    }
  }

  Future<void> _loadMorePunchEvents() async {
    final nextOffset = _eventsNextOffset;
    final token = ref.read(sessionProvider);
    final from = _punchesFrom;
    final to = _punchesTo;
    final generation = _punchesRequestGeneration;
    if (token == null ||
        from == null ||
        to == null ||
        !_eventsHasMore ||
        nextOffset == null ||
        nextOffset > _attendancePunchMaxOffset ||
        _loading ||
        _working ||
        _eventsPageLoading) {
      return;
    }
    final employeeId = _punchesEmployeeId;
    setState(() {
      _eventsPageLoading = true;
      _eventsPageError = null;
    });
    try {
      final page = await ref
          .read(hostProvider)
          .attendancePunches(
            token,
            widget.company.id,
            from: from,
            to: to,
            employeeId: employeeId,
            limit: _attendancePunchPageSize,
            offset: nextOffset,
          );
      if (!mounted ||
          generation != _punchesRequestGeneration ||
          token != ref.read(sessionProvider)) {
        return;
      }
      final events = page.events.where(_eventCanRead).toList();
      setState(() {
        _events = [..._events, ...events];
        _eventsHasMore = page.hasMore;
        _eventsNextOffset = page.nextOffset;
      });
    } catch (error) {
      if (!mounted ||
          generation != _punchesRequestGeneration ||
          token != ref.read(sessionProvider)) {
        return;
      }
      final denied = error is HostError && error.reason == ApiFailure.forbidden;
      setState(() {
        _eventsPageError = denied
            ? _attendanceText(
                context,
                'تغيّرت صلاحية عرض الحضور. حدّث الصفحة لإعادة تحميل السجل.',
                'Attendance access changed. Refresh to reload the history.',
                'L’accès aux présences a changé. Actualisez pour recharger le journal.',
              )
            : _attendanceText(
                context,
                'تعذّر تحميل المزيد من الحركات. حاول مجدداً.',
                'Could not load more movements. Try again.',
                'Impossible de charger davantage de mouvements. Réessayez.',
              );
        if (denied) {
          _events = [];
          _eventsHasMore = false;
          _eventsNextOffset = null;
        }
      });
    } finally {
      if (mounted &&
          generation == _punchesRequestGeneration &&
          token == ref.read(sessionProvider)) {
        setState(() => _eventsPageLoading = false);
      }
    }
  }

  Future<void> _loadReport() async {
    final employee = _reportEmployeeId;
    final token = ref.read(sessionProvider);
    final selectedEmployee = _employees
        .where((item) => item.id == employee)
        .firstOrNull;
    if (token == null ||
        employee == null ||
        selectedEmployee == null ||
        !_employeeCanRead(selectedEmployee) ||
        _reportLoading) return;
    setState(() {
      _reportLoading = true;
      _reportError = null;
      _report = null;
    });
    try {
      final report = await ref
          .read(hostProvider)
          .attendanceReport(
            token,
            widget.company.id,
            employeeId: employee,
            from: _from.text.trim(),
            to: _to.text.trim(),
          );
      final overtimeRequests = await ref
          .read(hostProvider)
          .attendanceOvertimeRequests(
            token,
            widget.company.id,
            employeeId: employee,
            from: _from.text.trim(),
            to: _to.text.trim(),
          );
      if (mounted &&
          ref.read(sessionProvider) == token &&
          _reportEmployeeId == employee) {
        setState(() {
          _report = report;
          _overtimeRequests = overtimeRequests;
        });
      }
    } catch (_) {
      if (mounted &&
          ref.read(sessionProvider) == token &&
          _reportEmployeeId == employee) {
        setState(() {
          _reportError = _attendanceText(
            context,
            'تعذّر احتساب التقرير. تحقق من الفترة والاتصال والصلاحيات.',
            'Could not calculate the report. Check the period, connection, and access.',
            'Impossible de calculer le rapport. Vérifiez la période, la connexion et les accès.',
          );
        });
      }
    } finally {
      if (mounted && ref.read(sessionProvider) == token) {
        setState(() => _reportLoading = false);
      }
    }
  }

  Future<void> _loadCompanyReport({int page = 1}) async {
    final token = ref.read(sessionProvider);
    if (token == null ||
        _companyReportLoading ||
        (!_canReadSensitive &&
            (_reportBranchId == null || !_branchCanRead(_reportBranchId)))) return;
    setState(() {
      _companyReportLoading = true;
      _companyReportError = null;
      _companyReport = null;
      _companyReportPage = page;
    });
    try {
      final report = await ref
          .read(hostProvider)
          .attendanceCompanyReport(
            token,
            widget.company.id,
            from: _from.text.trim(),
            to: _to.text.trim(),
            page: page,
            branchId: _reportBranchId,
          );
      if (mounted && ref.read(sessionProvider) == token) {
        setState(() => _companyReport = report);
      }
    } catch (_) {
      if (mounted && ref.read(sessionProvider) == token) {
        setState(() {
          _companyReportError = _attendanceText(
            context,
            'تعذّر تحميل تقرير الفروع. تحقق من الفترة والفرع والصلاحيات.',
            'Could not load the branch report. Check the dates, branch, and access.',
            'Impossible de charger le rapport des branches. Vérifiez les dates, la branche et les accès.',
          );
        });
      }
    } finally {
      if (mounted && ref.read(sessionProvider) == token) {
        setState(() => _companyReportLoading = false);
      }
    }
  }

  Future<void> _requestOvertime(Map<String, dynamic> day) async {
    final employee = _employees
        .where((item) => item.id == _reportEmployeeId)
        .firstOrNull;
    if (employee == null || !_employeeCanManage(employee) || _working) return;
    final potential =
        day['overtime_reviewable_minutes'] as int? ??
        (day['overtime_before_minutes'] as int? ?? 0) +
            (day['overtime_after_minutes'] as int? ?? 0);
    if (potential < 1) return;
    final value = await showDialog<_OvertimeRequestValue>(
      context: context,
      builder: (_) => _OvertimeRequestDialog(maximum: potential),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    final employeeId = _reportEmployeeId;
    if (token == null || employeeId == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .requestAttendanceOvertime(
            token,
            widget.company.id,
            newOperationId(),
            employeeId: employeeId,
            workDate: day['date'] as String,
            requestedMinutes: value.minutes,
            reason: value.reason,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _attendanceText(
                context,
                'أُرسلت ساعات العمل للمراجعة.',
                'Work hours submitted for review.',
                'Heures de travail envoyées pour révision.',
              ),
            ),
          ),
        );
      }
      await _loadReport();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _decideOvertime(Map<String, dynamic> request) async {
    final employee = _employees
        .where((item) => item.id == request['employee_id'])
        .firstOrNull;
    if (employee == null || !_employeeCanManage(employee) || _working) return;
    final value = await show…68570 tokens truncated…ble',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(
                    () => _applicability = value ?? 'not_applicable',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey('attendance-holiday-rule-reason'),
                  controller: _reason,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'سبب القاعدة',
                      'Rule reason',
                      'Motif de la règle',
                    ),
                  ),
                  validator: (value) => (value?.trim() ?? '').isNotEmpty
                      ? null
                      : _attendanceText(
                          context,
                          'اكتب سبب القاعدة.',
                          'Enter a reason for the rule.',
                          'Saisissez le motif de la règle.',
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('attendance-holiday-rule-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('attendance-holiday-rule-submit'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.of(context).pop(
              _AttendanceHolidayRuleDraft(
                effectiveFrom: _effectiveFrom.text.trim(),
                applicability: _applicability,
                reason: _reason.text.trim(),
              ),
            );
          },
          child: Text(
            _attendanceText(context, 'حفظ القاعدة', 'Save rule', 'Enregistrer'),
          ),
        ),
      ],
    );
  }
}

class _AttendanceHolidayApplicabilityDraft {
  const _AttendanceHolidayApplicabilityDraft({
    required this.applicability,
    required this.workRequired,
    required this.reason,
  });

  final String applicability;
  final bool workRequired;
  final String reason;
}

class _AttendanceHolidayApplicabilityDialog extends StatefulWidget {
  const _AttendanceHolidayApplicabilityDialog({required this.holiday});

  final Map<String, dynamic> holiday;

  @override
  State<_AttendanceHolidayApplicabilityDialog> createState() =>
      _AttendanceHolidayApplicabilityDialogState();
}

class _AttendanceHolidayApplicabilityDialogState
    extends State<_AttendanceHolidayApplicabilityDialog> {
  final _formKey = GlobalKey<FormState>();
  final _reason = TextEditingController();
  late String _applicability;
  late bool _workRequired;

  @override
  void initState() {
    super.initState();
    _applicability = widget.holiday['applicability_status'] == 'applicable'
        ? 'applicable'
        : 'not_applicable';
    _workRequired = widget.holiday['work_required'] == true;
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final holidayName = _attendanceHolidayName(context, widget.holiday);
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'مراجعة الانطباق',
          'Review applicability',
          'Vérifier l’applicabilité du jour férié',
        ),
      ),
      content: SizedBox(
        width: 480,
        child: Form(
          key: _formKey,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${widget.holiday['holiday_on']} · $holidayName'),
                const SizedBox(height: 8),
                Text('${widget.holiday['source_reference'] ?? ''}'),
                const SizedBox(height: 12),
                Text(
                  _attendanceText(
                    context,
                    'المصدر يثبت التاريخ ونطاق المرجع. سجّل قرار الانطباق لهذا النطاق مع سببه. لا يُحسب بدل قانوني.',
                    'The source records the date and reference scope. Record the applicability decision for this scope with its reason. No legal premium is calculated.',
                    'La source établit la date et la portée de la référence. Enregistrez la décision d’applicabilité pour ce périmètre avec son motif. Aucune majoration légale n’est calculée.',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey('attendance-holiday-applicability'),
                  initialValue: _applicability,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'قرار الانطباق',
                      'Applicability decision',
                      'Décision d’applicabilité',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'applicable',
                      child: Text(
                        _attendanceText(
                          context,
                          'ينطبق',
                          'Applicable',
                          'Applicable',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'not_applicable',
                      child: Text(
                        _attendanceText(
                          context,
                          'لا ينطبق',
                          'Not applicable',
                          'Non applicable',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(() {
                    _applicability = value ?? 'not_applicable';
                    if (_applicability == 'not_applicable') {
                      _workRequired = false;
                    }
                  }),
                ),
                if (_applicability == 'applicable')
                  SwitchListTile(
                    key: const ValueKey(
                      'attendance-public-holiday-work-required',
                    ),
                    contentPadding: EdgeInsets.zero,
                    value: _workRequired,
                    onChanged: (value) => setState(() => _workRequired = value),
                    title: Text(
                      _attendanceText(
                        context,
                        'الدوام مجدول في هذا النطاق',
                        'Work is scheduled in this scope',
                        'Le travail est prévu dans ce périmètre',
                      ),
                    ),
                  ),
                TextFormField(
                  key: const ValueKey('attendance-holiday-review-reason'),
                  controller: _reason,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'سبب القرار',
                      'Decision reason',
                      'Motif de la décision',
                    ),
                  ),
                  validator: (value) => (value?.trim() ?? '').isEmpty
                      ? _attendanceText(
                          context,
                          'اكتب سبب المراجعة.',
                          'Enter a review reason.',
                          'Saisissez un motif de révision.',
                        )
                      : null,
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('attendance-holiday-review-submit'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(
              context,
              _AttendanceHolidayApplicabilityDraft(
                applicability: _applicability,
                workRequired: _workRequired,
                reason: _reason.text.trim(),
              ),
            );
          },
          child: Text(
            _attendanceText(
              context,
              'حفظ القرار',
              'Save review',
              'Enregistrer',
            ),
          ),
        ),
      ],
    );
  }
}

String _attendanceHolidayName(
  BuildContext context,
  Map<String, dynamic> holiday,
) {
  final locale = Localizations.localeOf(context).languageCode;
  final preferred = switch (locale) {
    'ar' => 'name_ar',
    'fr' => 'name_fr',
    _ => 'name_en',
  };
  return [preferred, 'name_en', 'name_ar', 'name_fr']
      .map((key) => holiday[key] as String? ?? '')
      .firstWhere((value) => value.trim().isNotEmpty, orElse: () => '');
}

class _AttendanceDeviceDraft {
  const _AttendanceDeviceDraft({
    required this.name,
    required this.manufacturer,
    required this.model,
    required this.serialNumber,
    required this.host,
    required this.port,
    required this.branchId,
  });
  final String name, manufacturer, model, serialNumber, host;
  final int? port;
  final String? branchId;
}

class _AttendanceDeviceDialog extends StatefulWidget {
  const _AttendanceDeviceDialog({
    required this.branches,
    required this.allowNoBranch,
    this.initialBranchId,
  });
  final List<BranchRecord> branches;
  final bool allowNoBranch;
  final String? initialBranchId;

  @override
  State<_AttendanceDeviceDialog> createState() =>
      _AttendanceDeviceDialogState();
}

class _AttendanceDeviceDialogState extends State<_AttendanceDeviceDialog> {
  final _formKey = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _model = TextEditingController();
  final _serial = TextEditingController();
  final _host = TextEditingController();
  final _port = TextEditingController();
  String _manufacturer = 'generic';
  String? _branchId;

  @override
  void initState() {
    super.initState();
    _branchId = widget.initialBranchId;
  }

  @override
  void dispose() {
    _name.dispose();
    _model.dispose();
    _serial.dispose();
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _attendanceText(
        context,
        'إضافة جهاز بصمة',
        'Register attendance device',
        'Ajouter un appareil',
      ),
    ),
    content: SizedBox(
      width: 480,
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _attendanceText(
                  context,
                  'هذه البيانات لتجهيز الربط لاحقاً فقط؛ لن يتم الاتصال بالجهاز.',
                  'These details prepare a future integration; the device will not be contacted.',
                  'Ces détails préparent une future intégration ; l’appareil ne sera pas contacté.',
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                key: const ValueKey('attendance-device-name'),
                controller: _name,
                maxLength: 120,
                validator: (value) => value == null || value.trim().isEmpty
                    ? _attendanceText(
                        context,
                        'أدخل اسم الجهاز.',
                        'Enter a device name.',
                        'Saisissez un nom.',
                      )
                    : null,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'اسم الجهاز',
                    'Device name',
                    'Nom',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                key: const ValueKey('attendance-device-manufacturer'),
                initialValue: _manufacturer,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'الشركة المصنّعة',
                    'Manufacturer',
                    'Fabricant',
                  ),
                ),
                items: [
                  for (final maker in const [
                    'generic',
                    'zkteco',
                    'fingertec',
                    'suprema',
                  ])
                    DropdownMenuItem(value: maker, child: Text(maker)),
                ],
                onChanged: (value) =>
                    setState(() => _manufacturer = value ?? 'generic'),
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const ValueKey('attendance-device-model'),
                controller: _model,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'الموديل',
                    'Model',
                    'Modèle',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const ValueKey('attendance-device-serial'),
                controller: _serial,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'الرقم التسلسلي (اختياري)',
                    'Serial number (optional)',
                    'Numéro de série (facultatif)',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const ValueKey('attendance-device-host'),
                controller: _host,
                maxLength: 64,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'عنوان IP (اختياري)',
                    'IP address (optional)',
                    'Adresse IP (facultative)',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const ValueKey('attendance-device-port'),
                controller: _port,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'المنفذ (اختياري)',
                    'Port (optional)',
                    'Port (facultatif)',
                  ),
                ),
                validator: (value) {
                  final port = value == null || value.trim().isEmpty
                      ? null
                      : int.tryParse(value.trim());
                  if ((value?.trim().isNotEmpty ?? false) &&
                      (port == null || port < 1 || port > 65535)) {
                    return _attendanceText(
                      context,
                      'المنفذ لازم يكون بين 1 و65535.',
                      'Port must be between 1 and 65535.',
                      'Le port doit être entre 1 et 65535.',
                    );
                  }
                  if ((_host.text.trim().isEmpty) != (port == null)) {
                    return _attendanceText(
                      context,
                      'أدخل عنوان IP والمنفذ معاً.',
                      'Enter both the IP address and port.',
                      'Saisissez l’adresse IP et le port ensemble.',
                    );
                  }
                  return null;
                },
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String?>(
                key: const ValueKey('attendance-device-branch'),
                initialValue: _branchId,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    widget.allowNoBranch
                        ? 'الفرع (اختياري)'
                        : 'الفرع',
                    widget.allowNoBranch
                        ? 'Branch (optional)'
                        : 'Branch',
                    widget.allowNoBranch
                        ? 'Succursale (facultative)'
                        : 'Branche',
                  ),
                ),
                items: [
                  if (widget.allowNoBranch)
                    DropdownMenuItem<String?>(
                      value: null,
                      child: Text(
                        _attendanceText(
                          context,
                          'بدون فرع',
                          'No branch',
                          'Sans succursale',
                        ),
                      ),
                    ),
                  for (final branch in widget.branches.where(
                    (item) => !item.archived,
                  ))
                    DropdownMenuItem<String?>(
                      value: branch.id,
                      child: Text(branch.code),
                    ),
                ],
                onChanged: (value) => setState(() => _branchId = value),
                validator: (value) => !widget.allowNoBranch && value == null
                    ? _attendanceText(
                        context,
                        'اختر فرعاً.',
                        'Select a branch.',
                        'Sélectionnez une branche.',
                      )
                    : null,
              ),
            ],
          ),
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('attendance-device-save'),
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          Navigator.pop(
            context,
            _AttendanceDeviceDraft(
              name: _name.text.trim(),
              manufacturer: _manufacturer,
              model: _model.text.trim(),
              serialNumber: _serial.text.trim(),
              host: _host.text.trim(),
              port: int.tryParse(_port.text.trim()),
              branchId: _branchId,
            ),
          );
        },
        child: Text(
          _attendanceText(context, 'حفظ الإعداد', 'Save setup', 'Enregistrer'),
        ),
      ),
    ],
  );
}

class _AttendanceDeviceCommunicationDraft {
  const _AttendanceDeviceCommunicationDraft({
    required this.host,
    required this.port,
    required this.timeoutSeconds,
  });

  final String? host;
  final int? port;
  final int timeoutSeconds;
}

class _AttendanceDeviceCommunicationDialog extends StatefulWidget {
  const _AttendanceDeviceCommunicationDialog({required this.device});
  final Map<String, dynamic> device;

  @override
  State<_AttendanceDeviceCommunicationDialog> createState() =>
      _AttendanceDeviceCommunicationDialogState();
}

class _AttendanceDeviceCommunicationDialogState
    extends State<_AttendanceDeviceCommunicationDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _host;
  late final TextEditingController _port;
  late final TextEditingController _timeout;

  @override
  void initState() {
    super.initState();
    _host = TextEditingController(text: widget.device['host'] as String? ?? '');
    _port = TextEditingController(
      text: widget.device['port']?.toString() ?? '',
    );
    final milliseconds = widget.device['connection_timeout_ms'] as int? ?? 3000;
    _timeout = TextEditingController(
      text: (milliseconds / 1000).ceil().toString(),
    );
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    _timeout.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _attendanceText(
        context,
        'إعدادات اتصال جهاز البصمة',
        'Attendance device communication settings',
        'Paramètres de communication de l’appareil',
      ),
    ),
    content: SizedBox(
      width: 440,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _attendanceText(
                context,
                'استخدم عنوان IP خاصاً بالشبكة المحلية. حفظ الإعداد لا يتصل بالجهاز؛ الاختبار يحتاج ضغطاً منفصلاً.',
                'Use a private LAN IP address. Saving does not connect; testing requires a separate explicit click.',
                'Utilisez une adresse IP privée du LAN. L’enregistrement ne contacte pas l’appareil ; le test exige un clic distinct.',
              ),
            ),
            const SizedBox(height: 14),
            TextFormField(
              key: const ValueKey('attendance-device-settings-host'),
              controller: _host,
              maxLength: 64,
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'عنوان IP الخاص',
                  'Private IP address',
                  'Adresse IP privée',
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const ValueKey('attendance-device-settings-port'),
              controller: _port,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              validator: (value) {
                final hostEmpty = _host.text.trim().isEmpty;
                final portEmpty = value == null || value.trim().isEmpty;
                if (hostEmpty != portEmpty) {
                  return _attendanceText(
                    context,
                    'أدخل العنوان والمنفذ معاً أو اتركهما فارغين.',
                    'Enter both address and port, or leave both empty.',
                    'Saisissez l’adresse et le port ensemble, ou laissez les deux vides.',
                  );
                }
                final port = int.tryParse(value?.trim() ?? '');
                if (!portEmpty && (port == null || port < 1 || port > 65535)) {
                  return _attendanceText(
                    context,
                    'المنفذ بين 1 و65535.',
                    'Port must be between 1 and 65535.',
                    'Le port doit être compris entre 1 et 65535.',
                  );
                }
                return null;
              },
              decoration: InputDecoration(
                labelText: _attendanceText(context, 'المنفذ', 'Port', 'Port'),
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              key: const ValueKey('attendance-device-settings-timeout'),
              controller: _timeout,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              validator: (value) {
                final seconds = int.tryParse(value?.trim() ?? '');
                return seconds == null || seconds < 1 || seconds > 15
                    ? _attendanceText(
                        context,
                        'المهلة من 1 إلى 15 ثانية.',
                        'Timeout must be 1–15 seconds.',
                        'Le délai doit être de 1 à 15 secondes.',
                      )
                    : null;
              },
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'مهلة اختبار TCP (ثوانٍ)',
                  'TCP test timeout (seconds)',
                  'Délai du test TCP (secondes)',
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        key: const ValueKey('attendance-device-settings-save'),
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          Navigator.pop(
            context,
            _AttendanceDeviceCommunicationDraft(
              host: _host.text.trim().isEmpty ? null : _host.text.trim(),
              port: _port.text.trim().isEmpty
                  ? null
                  : int.parse(_port.text.trim()),
              timeoutSeconds: int.parse(_timeout.text.trim()),
            ),
          );
        },
        child: Text(_attendanceText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _AttendanceDeviceMappingDraft {
  const _AttendanceDeviceMappingDraft({
    required this.externalUserCode,
    required this.employeeId,
  });
  final String externalUserCode, employeeId;
}

class _AttendanceDeviceMappingDialog extends StatefulWidget {
  const _AttendanceDeviceMappingDialog({required this.employees});
  final List<EmployeeRecord> employees;

  @override
  State<_AttendanceDeviceMappingDialog> createState() =>
      _AttendanceDeviceMappingDialogState();
}

class _AttendanceDeviceMappingDialogState
    extends State<_AttendanceDeviceMappingDialog> {
  final _formKey = GlobalKey<FormState>();
  final _code = TextEditingController();
  String? _employeeId;

  @override
  void initState() {
    super.initState();
    _employeeId = widget.employees
        .where((employee) => employee.status == 'active')
        .firstOrNull
        ?.id;
  }

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final employees = widget.employees
        .where((employee) => employee.status == 'active')
        .toList();
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'ربط رمز الجهاز بموظف',
          'Map device code to employee',
          'Associer un code à un employé',
        ),
      ),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                key: const ValueKey('attendance-device-user-code'),
                controller: _code,
                maxLength: 160,
                validator: (value) => value == null || value.trim().isEmpty
                    ? _attendanceText(
                        context,
                        'أدخل الرمز الظاهر في الجهاز.',
                        'Enter the code shown on the device.',
                        'Saisissez le code de l’appareil.',
                      )
                    : null,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'رمز المستخدم في الجهاز',
                    'Device user code',
                    'Code utilisateur de l’appareil',
                  ),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const ValueKey('attendance-device-map-employee'),
                initialValue: _employeeId,
                validator: (value) => value == null
                    ? _attendanceText(
                        context,
                        'اختر موظفاً نشطاً.',
                        'Choose an active employee.',
                        'Choisissez un employé actif.',
                      )
                    : null,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'الموظف',
                    'Employee',
                    'Employé',
                  ),
                ),
                items: [
                  for (final employee in employees)
                    DropdownMenuItem(
                      value: employee.id,
                      child: Text(employee.employeeNo),
                    ),
                ],
                onChanged: (value) => setState(() => _employeeId = value),
              ),
              const SizedBox(height: 8),
              Text(
                _attendanceText(
                  context,
                  'الرمز يُحفظ مشفّراً. إذا تغيّر الربط، يُضاف سجل جديد مع الاحتفاظ بالتاريخ.',
                  'The code is encrypted. Changes add a new mapping while preserving history.',
                  'Le code est chiffré. Les changements ajoutent un historique sans écraser l’ancien.',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        FilledButton(
          key: const ValueKey('attendance-device-map-save'),
          onPressed: () {
            if (!_formKey.currentState!.validate()) return;
            Navigator.pop(
              context,
              _AttendanceDeviceMappingDraft(
                externalUserCode: _code.text.trim(),
                employeeId: _employeeId!,
              ),
            );
          },
          child: Text(
            _attendanceText(
              context,
              'حفظ الربط',
              'Save mapping',
              'Enregistrer le lien',
            ),
          ),
        ),
      ],
    );
  }
}

class _OvertimeDecisionValue {
  const _OvertimeDecisionValue({
    required this.decision,
    required this.approvedMinutes,
    required this.reason,
  });
  final String decision;
  final int? approvedMinutes;
  final String reason;
}

class _OvertimeDecisionDialog extends StatefulWidget {
  const _OvertimeDecisionDialog({required this.request});
  final Map<String, dynamic> request;

  @override
  State<_OvertimeDecisionDialog> createState() =>
      _OvertimeDecisionDialogState();
}

class _OvertimeDecisionDialogState extends State<_OvertimeDecisionDialog> {
  late final TextEditingController _minutes;
  final _reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    _minutes = TextEditingController(
      text: '${widget.request['requested_minutes']}',
    );
  }

  @override
  void dispose() {
    _minutes.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final minutes = int.tryParse(_minutes.text);
    final maximum = widget.request['requested_minutes'] as int;
    final valid =
        minutes != null &&
        minutes > 0 &&
        minutes <= maximum &&
        _reason.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'مراجعة طلب ساعات العمل',
          'Review work hours request',
          'Examiner la demande de révision des heures',
        ),
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${widget.request['work_date']} · ${widget.request['employee_no']} · ${widget.request['reason']}',
            ),
            const SizedBox(height: 8),
            Text(
              _attendanceText(
                context,
                'المطلوب ${widget.request['requested_minutes']} دقيقة؛ الحد وفق التقرير الحالي ${widget.request['potential_minutes']} دقيقة.',
                'Requested: ${widget.request['requested_minutes']} minutes; current report limit: ${widget.request['potential_minutes']} minutes.',
                'Demandé : ${widget.request['requested_minutes']} minutes ; limite du rapport : ${widget.request['potential_minutes']} minutes.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('overtime-decision-minutes'),
              controller: _minutes,
              onChanged: (_) => setState(() {}),
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'الدقائق المعتمدة',
                  'Minutes approved',
                  'Minutes approuvées',
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('overtime-decision-reason'),
              controller: _reason,
              onChanged: (_) => setState(() {}),
              maxLength: 1000,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'سبب القرار',
                  'Decision reason',
                  'Motif de la décision',
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
        ),
        TextButton(
          onPressed: _reason.text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  _OvertimeDecisionValue(
                    decision: 'rejected',
                    approvedMinutes: null,
                    reason: _reason.text.trim(),
                  ),
                ),
          child: Text(_attendanceText(context, 'رفض', 'Reject', 'Refuser')),
        ),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(
                  context,
                  _OvertimeDecisionValue(
                    decision: 'approved',
                    approvedMinutes: minutes,
                    reason: _reason.text.trim(),
                  ),
                )
              : null,
          child: Text(
            _attendanceText(context, 'اعتماد', 'Approve', 'Approuver'),
          ),
        ),
      ],
    );
  }
}
