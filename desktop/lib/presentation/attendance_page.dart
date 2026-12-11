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
  List<EmployeeGroupRecord> _employeeGroups = [];
  bool _employeeGroupsUnavailable = false;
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
      _holidayRuleEmployees.isNotEmpty ||
      _holidayRuleEmployeeGroups.isNotEmpty;

  bool get _canManageHolidayRuleContext {
    if (_holidayContext == 'employment_type') {
      return _canManage &&
          _canReadSensitive &&
          _holidayRuleEmploymentTypes.any(
            (type) => type.id == _holidayContextTargetId,
          );
    }
    if (_holidayContext == 'employee_group') {
      return _canManage &&
          _canReadSensitive &&
          _holidayRuleEmployeeGroups.any(
            (group) => group.id == _holidayContextTargetId,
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

  List<EmployeeGroupRecord> get _holidayRuleEmployeeGroups =>
      _canManage && _canReadSensitive
      ? _employeeGroups
            .where((group) =>
                (group.companyId.isEmpty ||
                    group.companyId == widget.company.id) &&
                !group.archived)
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
          _employeeGroups = [];
          _employeeGroupsUnavailable = false;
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
      _employmentTypes = [];
      _employmentTypesUnavailable = false;
      _employeeGroups = [];
      _employeeGroupsUnavailable = false;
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
      var employeeGroups = <EmployeeGroupRecord>[];
      var employeeGroupsUnavailable = false;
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
        try {
          final groupDirectory = await host.employeeGroups(
            token,
            widget.company.id,
          );
          employeeGroups = groupDirectory.items;
        } catch (_) {
          employeeGroups = [];
          employeeGroupsUnavailable = true;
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
          _employeeGroups = employeeGroups;
          _employeeGroupsUnavailable = employeeGroupsUnavailable;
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
    } else if (selectedContext == 'employee_group') {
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
      if (_employeeGroupsUnavailable) {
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
          !_holidayRuleEmployeeGroups.any(
            (group) => group.id == selectedTargetId,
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
            employeeGroupId: selectedContext == 'employee_group'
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
    final value = await showDialog<_OvertimeDecisionValue>(
      context: context,
      builder: (_) => _OvertimeDecisionDialog(request: request),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .decideAttendanceOvertime(
            token,
            widget.company.id,
            request['id'] as String,
            newOperationId(),
            decision: value.decision,
            approvedMinutes: value.approvedMinutes,
            reason: value.reason,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              value.decision == 'approved'
                  ? _attendanceText(
                      context,
                      'تم اعتماد الإضافي.',
                      'Overtime approved.',
                      'Heures supplémentaires approuvées.',
                    )
                  : _attendanceText(
                      context,
                      'تم رفض طلب الإضافي.',
                      'Overtime request rejected.',
                      'Demande d’heures supplémentaires refusée.',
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

  Future<void> _manualPunch() async {
    final eligibleEmployees = _employees
        .where(_employeeCanManage)
        .toList();
    if (!_canManageAnyAttendance || _working || eligibleEmployees.isEmpty) {
      return;
    }
    final value = await showDialog<_ManualPunchValue>(
      context: context,
      builder: (_) => _ManualPunchDialog(employees: eligibleEmployees),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      final duplicate = await ref
          .read(hostProvider)
          .recordAttendancePunch(
            token,
            widget.company.id,
            newOperationId(),
            employeeId: value.employee.id,
            occurredAt: _localTimestamp(value.at),
            direction: value.direction,
            reason: value.reason,
          );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            duplicate
                ? _attendanceText(
                    context,
                    'هذه الحركة مكررة.',
                    'This movement is a duplicate.',
                    'Cette opération est en double.',
                  )
                : _attendanceText(
                    context,
                    'تم تسجيل الحركة.',
                    'Movement recorded.',
                    'Mouvement enregistré.',
                  ),
          ),
        ),
      );
      await _load();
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

  Future<void> _correctEvent(Map<String, dynamic> event) async {
    if (!_eventCanManage(event) || _working) return;
    final value = await showDialog<_CorrectionValue>(
      context: context,
      builder: (_) => _AttendanceCorrectionDialog(
        event: event,
        directionLabels: {
          for (final direction in [
            'in',
            'out',
            'break_start',
            'break_end',
            'unknown',
          ])
            direction: _directionLabel(direction),
        },
      ),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .requestAttendanceCorrection(
            token,
            widget.company.id,
            newOperationId(),
            punchId: event['id'] as String,
            proposedAt: value.proposedAt,
            proposedDirection: value.direction,
            reason: value.reason,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _attendanceText(
                context,
                'أُرسل التصحيح للمراجعة؛ الحركة الأصلية بقيت محفوظة.',
                'Correction submitted for review; the original movement is preserved.',
                'Correction envoyée pour examen ; le mouvement original est conservé.',
              ),
            ),
          ),
        );
      }
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_correctionErrorText(error))));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _assignUnmappedEvent(Map<String, dynamic> event) async {
    final eligibleEmployees = _employees.where((employee) {
      if (!_employeeCanManage(employee)) return false;
      final employeeBranch = employee.branchId;
      final sourceBranch = event['branch_id'] as String?;
      if (_canUseAllBranches) return true;
      return sourceBranch != null && employeeBranch == sourceBranch;
    }).toList();
    if (event['can_assign'] != true ||
        !_eventCanManage(event) ||
        _working ||
        eligibleEmployees.isEmpty) {
      return;
    }
    final value = await showDialog<_AssignmentValue>(
      context: context,
      builder: (_) =>
          _AttendanceAssignmentDialog(
            employees: eligibleEmployees,
            event: event,
          ),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .assignUnmappedAttendanceEvent(
            token,
            widget.company.id,
            event['id'] as String,
            value.employeeId,
            newOperationId(),
            reason: value.reason,
          );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _attendanceText(
                context,
                'تم ربط الحركة بالموظف؛ سجل البصمة الأصلي لم يتغير.',
                'Movement assigned to the employee; the original punch is preserved.',
                'Mouvement associé à l’employé ; le pointage original est conservé.',
              ),
            ),
          ),
        );
      }
      await _load();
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

  Future<void> _decideCorrection(
    Map<String, dynamic> correction,
    String decision,
  ) async {
    if (correction['can_decide'] != true || _working) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _AttendanceReasonDialog(
        title: decision == 'approved'
            ? _attendanceText(
                context,
                'اعتماد التصحيح',
                'Approve correction',
                'Approuver la correction',
              )
            : _attendanceText(
                context,
                'رفض التصحيح',
                'Reject correction',
                'Rejeter la correction',
              ),
        required: true,
      ),
    );
    if (reason == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .decideAttendanceCorrection(
            token,
            widget.company.id,
            correction['id'] as String,
            newOperationId(),
            decision: decision,
            reason: reason,
          );
      await _load();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_correctionErrorText(error))));
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _createPeriod() async {
    if (!_canManage || !_canReadSensitive || _working) return;
    final value = await showDialog<_PeriodValue>(
      context: context,
      builder: (_) => _AttendancePeriodDialog(
        startsOn: _from.text.trim(),
        endsOn: _to.text.trim(),
      ),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .createAttendancePeriod(
            token,
            widget.company.id,
            newOperationId(),
            startsOn: value.startsOn,
            endsOn: value.endsOn,
          );
      await _load();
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

  Future<void> _registerDevice() async {
    if (!_canManageAnyAttendance || _working) return;
    final companyScope = _canManage && _canReadSensitive;
    final allowedBranches = _branches
        .where((branch) => branch.canManageAttendance && branch.canReadAttendance)
        .toList();
    final value = await showDialog<_AttendanceDeviceDraft>(
      context: context,
      builder: (_) => _AttendanceDeviceDialog(
        branches: companyScope ? _branches : allowedBranches,
        allowNoBranch: companyScope,
        initialBranchId: companyScope ? null : allowedBranches.firstOrNull?.id,
      ),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .registerAttendanceDevice(
            token,
            widget.company.id,
            newOperationId(),
            name: value.name,
            manufacturer: value.manufacturer,
            model: value.model,
            serialNumber: value.serialNumber,
            host: value.host,
            port: value.port,
            branchId: value.branchId,
          );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _attendanceText(
                context,
                'تم حفظ الجهاز كإعداد محلي؛ لم يتم الاتصال به.',
                'Device saved locally; no connection was made.',
                'Appareil enregistré localement ; aucune connexion établie.',
              ),
            ),
          ),
        );
      }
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

  Future<void> _editDeviceCommunication(Map<String, dynamic> device) async {
    if (!_deviceCanManage(device) || _working) return;
    final value = await showDialog<_AttendanceDeviceCommunicationDraft>(
      context: context,
      builder: (_) => _AttendanceDeviceCommunicationDialog(device: device),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .updateAttendanceDeviceCommunicationSettings(
            token,
            widget.company.id,
            device['id'] as String,
            newOperationId(),
            host: value.host,
            port: value.port,
            timeoutSeconds: value.timeoutSeconds,
          );
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _attendanceText(
                context,
                'حُفظت إعدادات الاتصال. أُعيدت الحالة إلى غير مختبر حتى تضغط اختبار TCP.',
                'Communication settings saved. Status is untested until you run the TCP test.',
                'Paramètres enregistrés. Le statut reste non testé jusqu’au test TCP.',
              ),
            ),
          ),
        );
      }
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

  Future<void> _testDeviceConnection(Map<String, dynamic> device) async {
    if (!_deviceCanManage(device) || _working) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _attendanceText(
            context,
            'اختبار اتصال الجهاز',
            'Test device connection',
            'Tester la connexion',
          ),
        ),
        content: Text(
          _attendanceText(
            context,
            'سيحاول الخادم فتح اتصال TCP قصير إلى ${device['host']}:${device['port']} ضمن الشبكة الخاصة. هذا يفحص المنفذ فقط؛ لا يختبر تسجيل الدخول أو بروتوكول الشركة المصنّعة ولا ينقل بيانات. تابع فقط إذا كنت مخولاً لاختبار هذا الجهاز.',
            'The host will make a short TCP connection to ${device['host']}:${device['port']} on the private network. This checks only port reachability; it does not authenticate, verify the vendor protocol, or transfer records. Continue only if you are authorized to test this device.',
            'Le serveur ouvrira une courte connexion TCP vers ${device['host']}:${device['port']} sur le réseau privé. Cela vérifie uniquement le port, sans authentification, validation du protocole ni transfert de données. Continuez uniquement si vous êtes autorisé à tester cet appareil.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              _attendanceText(context, 'اختبار TCP', 'Test TCP', 'Tester TCP'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final deviceId = device['id'] as String;
    setState(() => _working = true);
    try {
      final result = await ref
          .read(hostProvider)
          .testAttendanceDeviceConnection(
            token,
            widget.company.id,
            deviceId,
            newOperationId(),
          );
      _deviceLogs.remove(deviceId);
      await _load();
      await _loadDeviceLogs(deviceId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(_deviceConnectionTestMessage(result['message_code'])),
          ),
        );
      }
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

  String _deviceConnectionTestMessage(Object? code) => switch (code) {
    'tcp_port_reachable_protocol_unverified' => _attendanceText(
      context,
      'منفذ TCP متاح؛ بروتوكول الجهاز وتسجيل الدخول غير مختبرين.',
      'TCP port reachable; device protocol and login are unverified.',
      'Port TCP accessible ; protocole et authentification non vérifiés.',
    ),
    'tcp_connection_timed_out' => _attendanceText(
      context,
      'انتهت مهلة اتصال TCP.',
      'The TCP connection timed out.',
      'Le délai de connexion TCP a expiré.',
    ),
    'tcp_connection_refused' => _attendanceText(
      context,
      'رفض الجهاز الاتصال على هذا المنفذ.',
      'The device refused the connection on this port.',
      'L’appareil a refusé la connexion sur ce port.',
    ),
    'private_lan_address_required' => _attendanceText(
      context,
      'اختبار الاتصال مسموح فقط بعنوان خاص داخل الشبكة المحلية.',
      'Connection tests require a private LAN address.',
      'Le test nécessite une adresse privée du réseau local.',
    ),
    _ => _attendanceText(
      context,
      'تعذّر الوصول إلى منفذ TCP. راجع العنوان والمنفذ وسجل الجهاز.',
      'The TCP port could not be reached. Check the address, port, and device log.',
      'Le port TCP est inaccessible. Vérifiez l’adresse, le port et le journal.',
    ),
  };

  Future<void> _loadDeviceMappings(String deviceId) async {
    if (_deviceMappings.containsKey(deviceId) || _loadingMappingsFor != null) {
      return;
    }
    final device = _devices.where((item) => item['id'] == deviceId).firstOrNull;
    if (device == null || !_deviceCanRead(device)) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _loadingMappingsFor = deviceId);
    try {
      final mappings = await ref
          .read(hostProvider)
          .attendanceDeviceMappings(token, widget.company.id, deviceId);
      if (mounted) setState(() => _deviceMappings[deviceId] = mappings);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted) setState(() => _loadingMappingsFor = null);
    }
  }

  Future<void> _loadDeviceLogs(String deviceId) async {
    if (_deviceLogs.containsKey(deviceId) || _loadingDeviceLogsFor != null) {
      return;
    }
    final device = _devices.where((item) => item['id'] == deviceId).firstOrNull;
    if (device == null || !_deviceCanRead(device)) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _loadingDeviceLogsFor = deviceId);
    try {
      final logs = await ref
          .read(hostProvider)
          .attendanceDeviceLogs(token, widget.company.id, deviceId);
      if (mounted) setState(() => _deviceLogs[deviceId] = logs);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_errorText(error))));
      }
    } finally {
      if (mounted) setState(() => _loadingDeviceLogsFor = null);
    }
  }

  Future<void> _openAttendanceDeviceMonitor() async {
    final devices = _devices.where(_deviceCanRead).toList();
    if (devices.isEmpty) return;
    final syncSettings = <String, Map<String, dynamic>>{};
    final syncRuns = <String, List<Map<String, dynamic>>>{};
    final token = ref.read(sessionProvider);
    for (final device in devices) {
      final deviceId = device['id'] as String?;
      if (deviceId == null) continue;
      if (!_deviceLogs.containsKey(deviceId)) await _loadDeviceLogs(deviceId);
      if (token != null) {
        try {
          syncSettings[deviceId] = await ref
              .read(hostProvider)
              .attendanceDeviceSyncSettings(
                token,
                widget.company.id,
                deviceId,
              );
        } catch (_) {
          // Keep the existing attendance-device snapshot if sync settings
          // are unavailable; it still contains the saved automatic-sync flag.
        }
        try {
          syncRuns[deviceId] = await ref
              .read(hostProvider)
              .attendanceDeviceSyncRuns(
                token,
                widget.company.id,
                deviceId,
              );
        } catch (_) {
          // Run history is supplemental; keep the existing device/log summary.
        }
      }
    }
    if (!mounted) return;

    final records = devices.map((device) {
      final deviceId = device['id'] as String? ?? '';
      final savedSettings = syncSettings[deviceId];
      final branch = _branches
          .where((value) => value.id == device['branch_id'])
          .firstOrNull;
      final rawLogs = _deviceLogs[deviceId] ?? const <Map<String, dynamic>>[];
      return AttendanceDeviceRecord(
        id: deviceId,
        name: device['name'] as String? ?? '',
        manufacturer: [device['manufacturer'], device['model']]
            .whereType<String>()
            .where((part) => part.isNotEmpty)
            .join(' '),
        connectionStatus: device['connection_status'] as String? ?? 'unknown',
        branchName: branch?.code,
        lastConnectionTestAt: _deviceDateTime(
          device['last_connection_test_at'],
        ),
        lastSyncAt: _deviceDateTime(device['last_sync_at']),
        automaticSync: savedSettings == null
            ? device['automatic_sync'] == true
            : savedSettings['automatic_sync'] == true,
        syncIntervalMinutes:
            syncSettings[deviceId]?['interval_minutes'] is int
            ? syncSettings[deviceId]!['interval_minutes'] as int
            : null,
        retryDelaysSeconds: _deviceIntList(
          syncSettings[deviceId]?['retry_delays_seconds'],
        ),
        syncExecutionEnabled:
            savedSettings?['execution_enabled'] == true,
        syncSettingsLoaded: savedSettings != null,
        canManage: _deviceCanManage(device),
        logs: [
          for (final log in rawLogs)
            AttendanceDeviceLogEntry(
              operation: log['operation'] as String? ?? 'unknown',
              outcome: log['outcome'] as String? ?? 'unknown',
              errorCode: log['error_code'] as String?,
              createdAt: _deviceDateTime(log['created_at']),
            ),
        ],
        syncRuns: [
          for (final run in syncRuns[deviceId] ?? const [])
            AttendanceDeviceSyncRunEntry(
              status: run['status'] as String? ?? 'unknown',
              scheduledAt: _deviceDateTime(run['scheduled_at']),
              attemptCount: _deviceNonNegativeInt(run['attempt_count']),
              attempts: [
                if (run['attempts'] is List)
                  for (final attempt in (run['attempts'] as List)
                      .whereType<Map>())
                    AttendanceDeviceSyncAttemptEntry(
                      attemptNumber: _deviceNonNegativeInt(
                        attempt['attempt_number'],
                      ),
                      outcome: attempt['outcome'] as String? ?? 'unknown',
                      errorCode: attempt['error_code'] as String?,
                      recordsSeen: _deviceNonNegativeInt(
                        attempt['records_seen'],
                      ),
                      recordsImported: _deviceNonNegativeInt(
                        attempt['records_imported'],
                      ),
                      recordsDuplicates: _deviceNonNegativeInt(
                        attempt['records_duplicates'],
                      ),
                      recordsUnmapped: _deviceNonNegativeInt(
                        attempt['records_unmapped'],
                      ),
                      createdAt: _deviceDateTime(attempt['created_at']),
                    ),
              ],
            ),
        ],
      );
    }).toList(growable: false);

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => AttendanceDeviceManagement(
          devices: records,
          // The route only receives devices the current user's scoped read
          // permissions allow them to see.
          canReadSensitive: true,
          canManage: false,
          onSaveScheduleSettings: (
            device,
            automaticSync,
            intervalMinutes,
            retryDelaysSeconds,
          ) async {
            final sessionToken = ref.read(sessionProvider);
            if (sessionToken == null) throw StateError('Session expired.');
            var pending = _pendingDeviceSyncSettings[device.id];
            if (pending == null ||
                pending.automaticSync != automaticSync ||
                pending.intervalMinutes != intervalMinutes ||
                pending.retryDelaysSeconds.join(',') !=
                    retryDelaysSeconds.join(',')) {
              pending = _PendingAttendanceDeviceSyncSettings(
                operationId: newOperationId(),
                automaticSync: automaticSync,
                intervalMinutes: intervalMinutes,
                retryDelaysSeconds: List<int>.unmodifiable(retryDelaysSeconds),
              );
              _pendingDeviceSyncSettings[device.id] = pending;
            }
            final saved = await ref
                .read(hostProvider)
                .updateAttendanceDeviceSyncSettings(
                  sessionToken,
                  widget.company.id,
                  device.id,
                  pending.operationId,
                  automaticSync: automaticSync,
                  intervalMinutes: intervalMinutes,
                  retryDelaysSeconds: retryDelaysSeconds,
                );
            _pendingDeviceSyncSettings.remove(device.id);
            await _load();
            return saved;
          },
        ),
      ),
    );
  }

  DateTime? _deviceDateTime(Object? value) =>
      value is String ? DateTime.tryParse(value)?.toLocal() : null;

  List<int> _deviceIntList(Object? value) => value is List
      ? value.whereType<int>().toList(growable: false)
      : const [];

  int _deviceNonNegativeInt(Object? value) =>
      value is int && value >= 0 ? value : 0;

  Future<void> _mapDeviceEmployee(String deviceId) async {
    final device = _devices.where((item) => item['id'] == deviceId).firstOrNull;
    final employees = _employees.where((employee) {
      if (!_employeeCanManage(employee)) return false;
      if (_canUseAllBranches) return true;
      return device?['branch_id'] != null &&
          employee.branchId == device?['branch_id'];
    }).toList();
    if (device == null ||
        !_deviceCanManage(device) ||
        _working ||
        employees.isEmpty) {
      return;
    }
    final value = await showDialog<_AttendanceDeviceMappingDraft>(
      context: context,
      builder: (_) => _AttendanceDeviceMappingDialog(employees: employees),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .mapAttendanceDeviceEmployee(
            token,
            widget.company.id,
            deviceId,
            newOperationId(),
            externalUserCode: value.externalUserCode,
            employeeId: value.employeeId,
          );
      _deviceMappings.remove(deviceId);
      await _loadDeviceMappings(deviceId);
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

  String _holidayContextIssueText(_HolidayContextIssue issue) => switch (issue) {
    _HolidayContextIssue.denied => _attendanceText(
      context,
      'ما عندك صلاحية لعرض انطباق العطلة بهذا النطاق.',
      'You do not have permission to view holiday applicability in this scope.',
      'Vous n’avez pas l’autorisation de consulter l’applicabilité à cette portée.',
    ),
    _HolidayContextIssue.conflict => _attendanceText(
      context,
      'تعذّر تحميل انطباق العطلة بسبب تعارض. لم يتم استخدام نطاق بديل.',
      'Holiday applicability could not be loaded because of a conflict. No alternate scope was used.',
      'L’applicabilité n’a pas pu être chargée en raison d’un conflit. Aucun autre périmètre n’a été utilisé.',
    ),
    _HolidayContextIssue.unavailable => _attendanceText(
      context,
      'تعذّر تحميل انطباق العطلة لهذا النطاق.',
      'Could not load holiday applicability for this scope.',
      'Impossible de charger l’applicabilité des jours fériés pour ce périmètre.',
    ),
  };

  String _holidayRuleWriteErrorText(Object error) => switch (error) {
    HostError(reason: ApiFailure.forbidden) => _attendanceText(
      context,
      'ما عندك صلاحية لإدارة انطباق العطلة بهذا النطاق.',
      'You do not have permission to manage holiday applicability in this scope.',
      'Vous n’avez pas l’autorisation de gérer l’applicabilité à cette portée.',
    ),
    HostError(reason: ApiFailure.conflict) => _attendanceText(
      context,
      'تعذّر حفظ القاعدة بسبب تعارض أو فترة حضور مقفلة. بقيت بيانات النموذج محفوظة.',
      'The rule could not be saved because of a conflict or closed attendance period. Your form values were kept.',
      'La règle n’a pas pu être enregistrée en raison d’un conflit ou d’une période de présence clôturée. Les valeurs du formulaire sont conservées.',
    ),
    _ => _attendanceText(
      context,
      'تعذّر حفظ قاعدة انطباق العطلة.',
      'Could not save the holiday applicability rule.',
      'Impossible d’enregistrer la règle d’applicabilité.',
    ),
  };

  bool _holidayHasResolvedApplicability(Map<String, dynamic> holiday) =>
      holiday['applicability_status'] == 'applicable' ||
      holiday['applicability_status'] == 'not_applicable';

  Future<void> _createHolidayApplicabilityRule(
    Map<String, dynamic> holiday,
  ) async {
    if (!_canManageHolidayRuleContext ||
        !_holidayHasResolvedApplicability(holiday) ||
        _working) {
      return;
    }
    final contextKey = '$_holidayContext|$_holidayContextTargetId|${holiday['id']}';
    final selectedContext = _holidayContext;
    final selectedTargetId = _holidayContextTargetId;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    final initial = _pendingHolidayRuleDraftKey == contextKey
        ? _pendingHolidayRuleDraft
        : null;
    final value = await showDialog<_AttendanceHolidayRuleDraft>(
      context: context,
      builder: (_) => _AttendanceHolidayRuleDialog(
        holiday: holiday,
        initial: initial,
      ),
    );
    if (value == null || !mounted) return;
    if (ref.read(sessionProvider) != token ||
        _holidayContext != selectedContext ||
        _holidayContextTargetId != selectedTargetId ||
        !_canManageHolidayRuleContext) {
      return;
    }
    final branchId = selectedContext == 'branch'
        ? selectedTargetId
        : null;
    final employeeId = selectedContext == 'employee'
        ? selectedTargetId
        : null;
    final employmentTypeId = selectedContext == 'employment_type'
        ? selectedTargetId
        : null;
    final employeeGroupId = selectedContext == 'employee_group'
        ? selectedTargetId
        : null;
    final pendingDraft = _pendingHolidayRuleDraft;
    final isRetryOfSameRequest =
        _pendingHolidayRuleDraftKey == contextKey &&
        pendingDraft?.effectiveFrom == value.effectiveFrom &&
        pendingDraft?.applicability == value.applicability &&
        pendingDraft?.reason == value.reason &&
        _pendingHolidayRuleOperationId != null;
    final operationId = isRetryOfSameRequest
        ? _pendingHolidayRuleOperationId!
        : newOperationId();
    setState(() {
      _pendingHolidayRuleDraft = value;
      _pendingHolidayRuleDraftKey = contextKey;
      _pendingHolidayRuleOperationId = operationId;
      _working = true;
    });
    try {
      await ref
          .read(hostProvider)
          .createAttendanceHolidayApplicabilityRule(
            token,
            widget.company.id,
            holiday['id'] as String,
            operationId,
            branchId: branchId,
            employeeId: employeeId,
            employmentTypeId: employmentTypeId,
            employeeGroupId: employeeGroupId,
            effectiveFrom: value.effectiveFrom,
            applicability: value.applicability,
            reason: value.reason,
          );
      if (!mounted) return;
      setState(() {
        _pendingHolidayRuleDraft = null;
        _pendingHolidayRuleDraftKey = null;
        _pendingHolidayRuleOperationId = null;
      });
      await _loadHolidayContext();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _attendanceText(
                context,
                'تمت إضافة قاعدة انطباق العطلة.',
                'Holiday applicability rule added.',
                'Règle d’applicabilité du jour férié ajoutée.',
              ),
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _pendingHolidayRuleDraft = value;
          _pendingHolidayRuleDraftKey = contextKey;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_holidayRuleWriteErrorText(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _createHoliday() async {
    if (!_canManage || !_canReadSensitive || _working) return;
    final value = await showDialog<_AttendanceHolidayDraft>(
      context: context,
      builder: (_) => const _AttendanceHolidayDialog(),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .createAttendanceHoliday(
            token,
            widget.company.id,
            newOperationId(),
            holidayOn: value.date,
            nameAr: value.nameAr,
            nameEn: value.nameEn,
            nameFr: value.nameFr,
            workRequired: value.workRequired,
            holidayScope: value.holidayScope,
            sourceReference: value.sourceReference,
            publicSourceScope: value.publicSourceScope,
            publicDateStatus: value.publicDateStatus,
          );
      await _load();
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

  Future<void> _importPublicHolidayCalendar({bool bundled2026 = false}) async {
    if (!_canManage || !_canReadSensitive || _working) return;
    setState(() => _working = true);
    try {
      late final _CalendarImportSource picked;
      if (bundled2026) {
        final asset = await rootBundle.load(
          'assets/data/official_public_holidays_2026.csv',
        );
        picked = _CalendarImportSource(
          bytes: asset.buffer.asUint8List(
            asset.offsetInBytes,
            asset.lengthInBytes,
          ),
          name: 'official_public_holidays_2026.csv',
        );
      } else {
        final file = await ref.read(attendanceImportFilesProvider).pick();
        if (file == null || !mounted) return;
        picked = _CalendarImportSource(bytes: file.bytes, name: file.name);
      }
      final preview = PublicHolidayCalendarPreview.parse(
        picked.bytes,
        picked.name,
      );
      final year = preview.calendarYear;
      if (preview.invalidCount > 0 || year == null) {
        throw const FormatException('public_calendar_rows_invalid');
      }
      if (!mounted) return;
      setState(() => _working = false);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _attendanceText(
              context,
              'مراجعة تقويم العطل',
              'Review holiday calendar',
              'Vérifier le calendrier',
            ),
          ),
          content: Text(
            _attendanceText(
              context,
              'الملف: ${picked.name}\nالسنة: $year\nالمراجع: ${preview.validCount}\nستُضاف المراجع بانتظار مراجعة انطباقها على الشركة. التواريخ الموجودة مسبقاً ستُتخطى. هذا الاستيراد لا يحدد حقوقاً قانونية أو بدلات.',
              'File: ${picked.name}\nYear: $year\nReferences: ${preview.validCount}\nImported references will wait for company applicability review. Dates already present are skipped. This import does not determine legal entitlements or premiums.',
              'Fichier : ${picked.name}\nAnnée : $year\nRéférences : ${preview.validCount}\nLes références importées attendront la vérification de leur applicabilité à l’entreprise. Les dates déjà présentes seront ignorées. Cet import ne détermine aucun droit légal ni majoration.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                _attendanceText(context, 'إلغاء', 'Cancel', 'Annuler'),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                _attendanceText(context, 'استيراد', 'Import', 'Importer'),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      setState(() => _working = true);
      final token = ref.read(sessionProvider);
      if (token == null) return;
      final result = await ref
          .read(hostProvider)
          .importAttendancePublicHolidayCalendar(
            token,
            widget.company.id,
            newOperationId(),
            calendarYear: year,
            entries: [for (final row in preview.rows) row.toRequestEntry()],
          );
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _attendanceText(
              context,
              'أُضيف ${result['imported_count']} مرجع، وتُخطّي ${result['skipped_count']} تاريخ مكرر. المراجع الجديدة بانتظار مراجعة الشركة.',
              'Imported ${result['imported_count']} references; skipped ${result['skipped_count']} existing dates. New references await company review.',
              '${result['imported_count']} références importées ; ${result['skipped_count']} dates existantes ignorées. Les nouvelles références attendent la vérification de l’entreprise.',
            ),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(_holidayCalendarErrorText(error))),
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _reviewHolidayApplicability(Map<String, dynamic> holiday) async {
    if (!_canManage ||
        !_canReadSensitive ||
        _working ||
        holiday['holiday_scope'] != 'public_reference') {
      return;
    }
    final value = await showDialog<_AttendanceHolidayApplicabilityDraft>(
      context: context,
      builder: (_) => _AttendanceHolidayApplicabilityDialog(holiday: holiday),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .reviewAttendanceHolidayApplicability(
            token,
            widget.company.id,
            holiday['id'] as String,
            newOperationId(),
            applicability: value.applicability,
            workRequired: value.workRequired,
            reason: value.reason,
          );
      await _load();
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

  Future<void> _configureNightWindow() async {
    if (!_canManage || !_canReadSensitive || _working) return;
    final value = await showDialog<_AttendanceNightWindowDraft>(
      context: context,
      builder: (_) => const _AttendanceNightWindowDialog(),
    );
    if (value == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .configureAttendanceNightWindow(
            token,
            widget.company.id,
            newOperationId(),
            effectiveFrom: value.effectiveFrom,
            startTime: value.startTime,
            endTime: value.endTime,
          );
      await _load();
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

  Widget _attendanceNightWindowCard() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.nightlight_outlined),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _attendanceText(
                    context,
                    'نافذة ساعات العمل الليلية',
                    'Night-work window',
                    'Plage de travail de nuit',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (_canManage && _canReadSensitive)
                FilledButton.tonalIcon(
                  key: const ValueKey('attendance-night-window-add'),
                  onPressed: _working ? null : _configureNightWindow,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _attendanceText(
                      context,
                      'إضافة إعداد',
                      'Add setting',
                      'Ajouter un réglage',
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _attendanceText(
              context,
              'يُصنّف التقرير دقائق العمل الواقعة ضمن النافذة المضبوطة. الإعداد يسري من تاريخ محدد، ويُحفظ كسجل تاريخي. لا يحسب بدلًا قانونيًا أو مبلغ راتب.',
              'Reports classify worked minutes that overlap this company-set window. Each setting starts on a chosen date and is kept in history. This does not calculate a legal premium or payroll amount.',
              'Les rapports classent les minutes travaillées dans cette plage définie par l’entreprise. Chaque réglage est daté et conservé dans l’historique. Aucun supplément légal ni montant de paie n’est calculé.',
            ),
          ),
          Text(
            _attendanceText(
              context,
              'التوقيت: بيروت',
              'Time zone: Beirut',
              'Fuseau horaire : Beyrouth',
            ),
          ),
          if (_nightWindows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _attendanceText(
                  context,
                  'ما في نافذة مضبوطة؛ التقرير ما رح يصنّف ساعات ليلية.',
                  'No window is configured; reports will not classify night-work minutes.',
                  'Aucune plage configurée ; les rapports ne classeront pas les heures de nuit.',
                ),
              ),
            )
          else
            ..._nightWindows.map(
              (window) => ListTile(
                dense: true,
                leading: const Icon(Icons.schedule_outlined),
                title: Text('${window['start_time']}–${window['end_time']}'),
                subtitle: Text(
                  _attendanceText(
                    context,
                    'ساري من ${window['effective_from']} · ${window['timezone']}',
                    'Effective ${window['effective_from']} · ${window['timezone']}',
                    'En vigueur le ${window['effective_from']} · ${window['timezone']}',
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
  );

  Future<void> _archiveHoliday(Map<String, dynamic> holiday) async {
    if (!_canManage || !_canReadSensitive || _working) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          _attendanceText(
            context,
            'أرشفة يوم العطلة؟',
            'Archive this holiday?',
            'Archiver ce jour férié ?',
          ),
        ),
        content: Text('${holiday['holiday_on']} · ${_holidayName(holiday)}'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_attendanceText(context, 'رجوع', 'Cancel', 'Annuler')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              _attendanceText(context, 'أرشفة', 'Archive', 'Archiver'),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .archiveAttendanceHoliday(
            token,
            widget.company.id,
            holiday['id'] as String,
            newOperationId(),
          );
      await _load();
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

  String _holidayName(Map<String, dynamic> holiday) {
    return _attendanceHolidayName(context, holiday);
  }

  String _publicSourceScopeLabel(String? value) => switch (value) {
    'decree_15215' => _attendanceText(
      context,
      'المرسوم 15215',
      'Decree 15215',
      'Décret 15215',
    ),
    'prime_minister_memo' => _attendanceText(
      context,
      'مذكرة رئاسة مجلس الوزراء',
      'Prime Minister’s memo',
      'Note du Conseil des ministres',
    ),
    'bdl_banking_calendar' => _attendanceText(
      context,
      'تقويم مصرف لبنان للمصارف والقطاع العام',
      'BDL calendar for banking and public sectors',
      'Calendrier BDL bancaire et secteur public',
    ),
    _ => _attendanceText(
      context,
      'مصدر رسمي آخر',
      'Other official source',
      'Autre source officielle',
    ),
  };

  String _publicDateStatusLabel(String? value) => switch (value) {
    'confirmed' => _attendanceText(
      context,
      'تاريخ مؤكد',
      'Confirmed date',
      'Date confirmée',
    ),
    'tentative' => _attendanceText(
      context,
      'تاريخ مؤقت',
      'Tentative date',
      'Date provisoire',
    ),
    _ => _attendanceText(
      context,
      'بحاجة إلى تحقق',
      'Date unverified',
      'Date à vérifier',
    ),
  };

  String _applicabilityStatusLabel(String? value) => switch (value) {
    'applicable' => _attendanceText(
      context,
      'ينطبق على الشركة',
      'Applicable to company',
      'Applicable à l’entreprise',
    ),
    'not_applicable' => _attendanceText(
      context,
      'لا ينطبق على الشركة',
      'Not applicable to company',
      'Non applicable à l’entreprise',
    ),
    _ => _attendanceText(
      context,
      'بانتظار مراجعة الشركة',
      'Company review required',
      'Révision requise par l’entreprise',
    ),
  };

  Future<void> _changePeriod(Map<String, dynamic> period, String event) async {
    if (!_canManage || _working) return;
    if ((event == 'approved' || event == 'rejected') &&
        period['can_decide'] != true) {
      return;
    }
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _AttendanceReasonDialog(
        title: _periodEventLabel(event),
        required: true,
      ),
    );
    if (reason == null || !mounted) return;
    final token = ref.read(sessionProvider);
    if (token == null) return;
    setState(() => _working = true);
    try {
      await ref
          .read(hostProvider)
          .changeAttendancePeriod(
            token,
            widget.company.id,
            period['id'] as String,
            newOperationId(),
            event: event,
            reason: reason,
          );
      await _load();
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

  String _periodEventLabel(String event) => switch (event) {
    'submitted' => _attendanceText(
      context,
      'إرسال للموافقة',
      'Submit for approval',
      'Soumettre pour approbation',
    ),
    'approved' => _attendanceText(context, 'موافقة', 'Approve', 'Approuver'),
    'rejected' => _attendanceText(context, 'رفض', 'Reject', 'Rejeter'),
    'closed' => _attendanceText(
      context,
      'إقفال الفترة',
      'Close period',
      'Clôturer la période',
    ),
    _ => _attendanceText(
      context,
      'إعادة فتح الفترة',
      'Reopen period',
      'Rouvrir la période',
    ),
  };

  List<String> _periodActions(Map<String, dynamic> period) =>
      switch (period['status']) {
        'open' || 'reopened' => ['submitted'],
        'submitted' when period['can_decide'] == true => [
          'approved',
          'rejected',
        ],
        'approved' => ['closed'],
        'closed' || 'rejected' => ['reopened'],
        _ => const [],
      };

  String _periodStatusLabel(String status) => switch (status) {
    'open' => _attendanceText(context, 'مفتوحة', 'Open', 'Ouverte'),
    'submitted' => _attendanceText(
      context,
      'بانتظار الموافقة',
      'Awaiting approval',
      'En attente d’approbation',
    ),
    'approved' => _attendanceText(context, 'معتمدة', 'Approved', 'Approuvée'),
    'rejected' => _attendanceText(context, 'مرفوضة', 'Rejected', 'Rejetée'),
    'closed' => _attendanceText(context, 'مقفلة', 'Closed', 'Clôturée'),
    _ => _attendanceText(context, 'أعيد فتحها', 'Reopened', 'Rouverte'),
  };

  String _correctionStatusLabel(String status) => switch (status) {
    'pending' => _attendanceText(
      context,
      'بانتظار المراجعة',
      'Pending review',
      'En attente de révision',
    ),
    'approved' => _attendanceText(context, 'معتمد', 'Approved', 'Approuvée'),
    _ => _attendanceText(context, 'مرفوض', 'Rejected', 'Rejetée'),
  };

  String _reportStatusLabel(String status) => switch (status) {
    'scheduled' => _attendanceText(
      context,
      'دوام مجدول',
      'Scheduled',
      'Planifié',
    ),
    'day_off' => _attendanceText(
      context,
      'يوم عطلة',
      'Day off',
      'Jour de repos',
    ),
    'flexible' => _attendanceText(
      context,
      'دوام مرن',
      'Flexible',
      'Horaire flexible',
    ),
    'holiday' => _attendanceText(
      context,
      'عطلة الشركة',
      'Company holiday',
      'Jour férié de l’entreprise',
    ),
    'holiday_workday' => _attendanceText(
      context,
      'دوام مطلوب في العطلة',
      'Work required on holiday',
      'Travail requis pendant le jour férié',
    ),
    'absence_justified' => _attendanceText(
      context,
      'غياب مبرر بإجازة معتمدة',
      'Absence justified by approved leave',
      'Absence justifiée par un congé approuvé',
    ),
    'absence_unjustified' => _attendanceText(
      context,
      'غياب دون إجازة معتمدة',
      'Absence without approved leave',
      'Absence sans congé approuvé',
    ),
    _ => _attendanceText(
      context,
      'لا يوجد جدول',
      'No schedule',
      'Aucun horaire',
    ),
  };

  String _overtimeStatusLabel(String status) => switch (status) {
    'pending' => _attendanceText(
      context,
      'بانتظار مراجعة ساعات العمل',
      'Awaiting hours review',
      'En attente de révision des heures',
    ),
    'approved' => _attendanceText(
      context,
      'ساعات عمل معتمدة',
      'Work hours approved',
      'Heures de travail approuvées',
    ),
    _ => _attendanceText(
      context,
      'طلب مراجعة الساعات مرفوض',
      'Hours review rejected',
      'Révision des heures refusée',
    ),
  };

  String _minutesLabel(int minutes) {
    final hours = minutes ~/ 60;
    final remainder = (minutes % 60).toString().padLeft(2, '0');
    return '$hours:$remainder';
  }

  String _signedMinutesLabel(int minutes) =>
      '${minutes > 0
          ? '+'
          : minutes < 0
          ? '−'
          : ''}${_minutesLabel(minutes.abs())}';

  String _roundingModeLabel(Object? mode) => switch (mode) {
    'down' => _attendanceText(context, 'للأسفل', 'Down', 'Inférieur'),
    'up' => _attendanceText(context, 'للأعلى', 'Up', 'Supérieur'),
    _ => _attendanceText(context, 'لأقرب قيمة', 'Nearest', 'Au plus proche'),
  };

  String _reportField(String ar, String en, String fr, String value) =>
      '${_attendanceText(context, ar, en, fr)}: $value';

  String _overtimeDecimalLabel(String value) => formatOvertimeDecimal(
    value,
    Localizations.localeOf(context).languageCode,
  );

  String _weightedOvertimeLabel(String value) =>
      '${_overtimeDecimalLabel(value)} ${AppLocalizations.of(context)!.overtimeWeightedMinutesUnit}';

  List<Widget> _overtimeDetails(Map<String, dynamic> day) {
    final minimum = day['minimum_overtime_minutes'] as int? ?? 0;
    final factor = day['overtime_factor'] as String?;
    final weighted = day['weighted_overtime_reviewable_minutes'] as String?;
    final showWeighted =
        factor != null && factor != '1' && weighted != null && weighted != '0';
    if (minimum == 0 && !showWeighted) return const [];
    final strings = AppLocalizations.of(context)!;
    final candidate = day['overtime_candidate_minutes'] as int? ?? 0;
    return [
      if (minimum > 0)
        Text(
          '${strings.dailyOvertimeMinimum} · '
          '${strings.dailyOvertimeMinimumMinutes(minimum)}',
        ),
      if (minimum > 0 && candidate > 0) ...[
        Text('${strings.dailyOvertimeCandidate} · ${_minutesLabel(candidate)}'),
        Text(
          '${strings.dailyOvertimeMinimumCheck} · '
          '${day['overtime_minimum_met'] == true ? strings.dailyOvertimeQualifies : strings.dailyOvertimeDoesNotQualify}',
        ),
      ],
      if (showWeighted)
        Text(
          '${strings.overtimeWeightedReviewable} · '
          '${_weightedOvertimeLabel(weighted)} · ×${_overtimeDecimalLabel(factor)}',
        ),
    ];
  }

  List<Widget> _weightedOvertimeRequestDetails(Map<String, dynamic> request) {
    final factor = request['overtime_factor'] as String?;
    if (factor == null || factor == '1') return const [];
    final strings = AppLocalizations.of(context)!;
    return [
      Text('${strings.overtimeMultiplier} ×${_overtimeDecimalLabel(factor)}'),
      if (request['weighted_requested_minutes'] case final String minutes)
        Text(
          '${strings.overtimeWeightedRequested} · ${_weightedOvertimeLabel(minutes)}',
        ),
      if (request['weighted_approved_minutes'] case final String minutes)
        Text(
          '${strings.overtimeWeightedApproved} · ${_weightedOvertimeLabel(minutes)}',
        ),
    ];
  }

  Future<void> _importFile({String? deviceId}) async {
    final device = deviceId == null
        ? null
        : _devices.where((item) => item['id'] == deviceId).firstOrNull;
    if (_working ||
        (deviceId == null && !(_canManage && _canReadSensitive)) ||
        (deviceId != null &&
            (device == null || !_deviceCanManage(device)))) return;
    final deviceExport = deviceId != null;
    setState(() => _working = true);
    try {
      final picked = await ref.read(attendanceImportFilesProvider).pick();
      if (picked == null || !mounted) return;
      final preview = AttendanceImportPreview.parse(
        picked.bytes,
        picked.name,
        deviceExport: deviceExport,
      );
      final validRows = preview.rows.where((row) => row.isValid).toList();
      if (validRows.isEmpty) {
        throw const FormatException('attendance_rows_missing');
      }
      final importEmployees = device == null || _canUseAllBranches
          ? _employees
          : _employees.where((employee) =>
                employee.branchId == device['branch_id'] &&
                _employeeCanManage(employee));
      final employeeByNumber = {
        for (final employee in importEmployees)
          employee.employeeNo.toUpperCase(): employee,
      };
      final unmapped = validRows
          .where(
            (row) =>
                !employeeByNumber.containsKey(row.employeeCode.toUpperCase()),
          )
          .length;
      final deviceName = _devices
          .where((device) => device['id'] == deviceId)
          .firstOrNull?['name'];
      final importSummary = deviceExport
          ? _attendanceText(
              context,
              'الجهاز: $deviceName\nالحركات الصالحة: ${preview.validCount}\nالصفوف غير الصالحة: ${preview.invalidCount}\nستُطابق الأكواد مع الربط المحفوظ لهذا الجهاز؛ الأكواد غير المعروفة تبقى مشفّرة للمراجعة. يجب أن يتضمن الوقت فرقاً زمنياً مثل +03:00 أو Z. لن يتم الاتصال بالجهاز.',
              'Device: $deviceName\nValid movements: ${preview.validCount}\nInvalid rows: ${preview.invalidCount}\nCodes will use this device’s saved mappings; unknown codes remain encrypted for review. Timestamps must include an offset such as +03:00 or Z. The device will not be contacted.',
              'Appareil : $deviceName\nMouvements valides : ${preview.validCount}\nLignes invalides : ${preview.invalidCount}\nLes codes utiliseront les correspondances enregistrées pour cet appareil ; les codes inconnus restent chiffrés pour révision. Les horodatages doivent inclure un décalage tel que +03:00 ou Z. Aucun contact avec l’appareil.',
            )
          : _attendanceText(
              context,
              'الملف: ${picked.name}\nالحركات الصالحة: ${preview.validCount}\nالصفوف غير الصالحة: ${preview.invalidCount}\nغير المعيّنة لموظف: $unmapped\nلن تُستورد الصفوف غير الصالحة.',
              'File: ${picked.name}\nValid movements: ${preview.validCount}\nInvalid rows: ${preview.invalidCount}\nNot matched to an employee: $unmapped\nInvalid rows will be skipped.',
              'Fichier : ${picked.name}\nMouvements valides : ${preview.validCount}\nLignes invalides : ${preview.invalidCount}\nSans employé associé : $unmapped\nLes lignes invalides seront ignorées.',
            );
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _attendanceText(
              context,
              'مراجعة الاستيراد',
              'Review import',
              'Vérifier l’importation',
            ),
          ),
          content: Text(importSummary),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(
                _attendanceText(context, 'إلغاء', 'Cancel', 'Annuler'),
              ),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                _attendanceText(context, 'استيراد', 'Import', 'Importer'),
              ),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
      final token = ref.read(sessionProvider);
      if (token == null) return;
      final host = ref.read(hostProvider);
      final result = deviceExport
          ? await host.importAttendanceDeviceRecords(
              token,
              widget.company.id,
              deviceId,
              newOperationId(),
              format: preview.source,
              records: [
                for (final row in validRows)
                  {
                    'external_user_code': row.employeeCode,
                    'occurred_at': row.occurredAt,
                    'direction': row.direction,
                    'source_key': row.sourceKey,
                  },
              ],
            )
          : await host.importAttendanceRecords(
              token,
              widget.company.id,
              newOperationId(),
              source: preview.source,
              records: [
                for (final row in validRows)
                  {
                    'employee_id':
                        employeeByNumber[row.employeeCode.toUpperCase()]?.id,
                    'employee_code': row.employeeCode,
                    'occurred_at': row.occurredAt,
                    'direction': row.direction,
                    'source_key': row.sourceKey,
                  },
              ],
            );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _attendanceText(
              context,
              'تم استيراد ${result['imported']} حركة؛ مكررة: ${result['duplicates']}، غير معيّنة: ${result['unmapped']}.',
              'Imported ${result['imported']} movements; duplicates: ${result['duplicates']}, unmapped: ${result['unmapped']}.',
              '${result['imported']} mouvements importés ; doublons : ${result['duplicates']}, sans correspondance : ${result['unmapped']}.',
            ),
          ),
        ),
      );
      await _load();
      if (deviceId != null) {
        _deviceLogs.remove(deviceId);
        await _loadDeviceLogs(deviceId);
      }
    } on FormatException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(_fileErrorText(error.message))));
      }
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

  String _fileErrorText(String code) => switch (code) {
    'attendance_file_size' => _attendanceText(
      context,
      'حجم الملف غير صالح؛ الحد 5 ميغابايت.',
      'File size must be under 5 MB.',
      'Le fichier doit faire moins de 5 Mo.',
    ),
    'attendance_headers_required' => _attendanceText(
      context,
      'يلزم أعمدة employee_no وoccurred_at وdirection.',
      'Required columns: employee_no, occurred_at, direction.',
      'Colonnes requises : employee_no, occurred_at, direction.',
    ),
    'attendance_device_headers_required' => _attendanceText(
      context,
      'يلزم أعمدة device_user_code وoccurred_at وdirection.',
      'Required columns: device_user_code, occurred_at, direction.',
      'Colonnes requises : device_user_code, occurred_at, direction.',
    ),
    'attendance_device_user_code' => _attendanceText(
      context,
      'رمز مستخدم الجهاز مفقود أو أطول من الحد.',
      'Device user code is missing or too long.',
      'Le code utilisateur de l’appareil est manquant ou trop long.',
    ),
    'attendance_headers_duplicate' => _attendanceText(
      context,
      'يوجد عنوان عمود مكرر.',
      'A column heading is duplicated.',
      'Un en-tête de colonne est dupliqué.',
    ),
    'attendance_file_limits' => _attendanceText(
      context,
      'الحد 500 صف و16 عموداً.',
      'The limit is 500 rows and 16 columns.',
      'La limite est de 500 lignes et 16 colonnes.',
    ),
    _ => _attendanceText(
      context,
      'تعذّرت قراءة الملف أو تنسيقه غير صالح.',
      'The file could not be read or its format is invalid.',
      'Le fichier est illisible ou son format est invalide.',
    ),
  };

  Widget _attendanceDevicesCard() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.fingerprint),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _attendanceText(
                    context,
                    'أجهزة البصمة وربط الموظفين',
                    'Attendance devices and employee mappings',
                    'Appareils de présence et correspondances',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (_canManageAnyAttendance)
                FilledButton.tonalIcon(
                  key: const ValueKey('attendance-device-add'),
                  onPressed: _working ? null : _registerDevice,
                  icon: const Icon(Icons.add),
                  label: Text(
                    _attendanceText(
                      context,
                      'إضافة جهاز',
                      'Add device',
                      'Ajouter',
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _attendanceText(
              context,
              'إعداد الاتصال لا يتصل بالجهاز. اختبار TCP يبدأ فقط عند ضغطك، ويفحص المنفذ داخل LAN من دون تسجيل دخول أو تحقق بروتوكول المصنّع. حفظ إعدادات الجدولة يخزنها فقط؛ التنفيذ الآلي معطل، والاستيراد اليدوي متاح.',
              'Saving communication settings does not contact a device. A TCP probe runs only when you click it and checks LAN port reachability without login or vendor-protocol validation. Saving schedule settings stores configuration only; scheduled execution is disabled, and manual import is available.',
              'L’enregistrement des paramètres de connexion ne contacte pas l’appareil. Le test TCP démarre uniquement sur clic et vérifie le port LAN, sans authentification ni validation du protocole. Les paramètres de planification sont stockés uniquement ; l’exécution reste désactivée et l’import manuel est disponible.',
            ),
          ),
          if (_devices.any(_deviceCanRead))
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: Padding(
                padding: const EdgeInsets.only(top: 10),
                child: OutlinedButton.icon(
                  key: const ValueKey('attendance-device-monitor'),
                  onPressed: _openAttendanceDeviceMonitor,
                  icon: const Icon(Icons.monitor_heart_outlined),
                  label: Text(
                    _attendanceText(
                      context,
                      'ملخص مراقبة الأجهزة',
                      'Device monitoring summary',
                      'Résumé de suivi des appareils',
                    ),
                  ),
                ),
              ),
            ),
          if (_devices.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                _attendanceText(
                  context,
                  'ما في أجهزة مسجلة بعد.',
                  'No devices registered yet.',
                  'Aucun appareil enregistré.',
                ),
              ),
            )
          else
            ..._devices.where(_deviceCanRead).map((device) {
              final id = device['id'] as String;
              final mappings = _deviceMappings[id];
              final target = [
                device['host'],
                device['port'],
              ].where((part) => part != null && '$part'.isNotEmpty).join(':');
              final branch = _branches
                  .where((value) => value.id == device['branch_id'])
                  .firstOrNull;
              final subtitle = [
                '${device['manufacturer']} ${device['model']}'.trim(),
                if (target.isNotEmpty) target,
                if (branch != null) branch.code,
                _deviceConnectionStatusLabel(
                  device['connection_status'] as String?,
                ),
              ].where((part) => part.isNotEmpty).join(' · ');
              return ExpansionTile(
                key: ValueKey('attendance-device-$id'),
                leading: Icon(
                  device['archived'] == true
                      ? Icons.inventory_2_outlined
                      : Icons.fingerprint,
                ),
                title: Text('${device['name']}'),
                subtitle: Text(subtitle),
                onExpansionChanged: (expanded) {
                  if (expanded) {
                    _loadDeviceMappings(id);
                    _loadDeviceLogs(id);
                  }
                },
                children: [
                  Builder(
                    builder: (context) {
                      final rawSyncAt = device['last_sync_at'];
                      final timestamp = rawSyncAt is String
                          ? DateTime.parse(rawSyncAt).toLocal()
                          : null;
                      final lastSyncLabel = timestamp == null
                          ? _attendanceText(
                              context,
                              'ما اكتمل استيراد أو مزامنة ناجحة بعد.',
                              'No successful import or sync yet.',
                              'Aucune importation ou synchronisation réussie pour le moment.',
                            )
                          : '${MaterialLocalizations.of(context).formatMediumDate(timestamp)} · ${MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(timestamp))}';
                      return ListTile(
                        key: ValueKey('attendance-device-last-sync-$id'),
                        dense: true,
                        leading: const Icon(Icons.sync),
                        title: Text(
                          _attendanceText(
                            context,
                            'آخر مزامنة أو استيراد',
                            'Last sync or file import',
                            'Dernière synchronisation ou importation',
                          ),
                        ),
                        subtitle: Text(lastSyncLabel),
                      );
                    },
                  ),
                  if (_loadingMappingsFor == id)
                    const Padding(
                      padding: EdgeInsets.all(14),
                      child: LinearProgressIndicator(),
                    )
                  else if (mappings == null)
                    const SizedBox.shrink()
                  else if (mappings.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        _attendanceText(
                          context,
                          'لا توجد رموز موظفين مربوطة بهذا الجهاز.',
                          'No employee codes are mapped to this device.',
                          'Aucun code employé associé à cet appareil.',
                        ),
                      ),
                    )
                  else
                    ...mappings.map(
                      (mapping) => ListTile(
                        dense: true,
                        leading: const Icon(Icons.link),
                        title: Text('${mapping['employee_no']}'),
                        subtitle: Text(
                          _attendanceText(
                            context,
                            'رمز الجهاز: ${mapping['external_user_code']}',
                            'Device user code: ${mapping['external_user_code']}',
                            'Code utilisateur : ${mapping['external_user_code']}',
                          ),
                        ),
                      ),
                    ),
                  if (_loadingDeviceLogsFor == id)
                    const Padding(
                      padding: EdgeInsets.all(14),
                      child: LinearProgressIndicator(),
                    )
                  else if (_deviceLogs[id]?.isEmpty == true)
                    Padding(
                      padding: const EdgeInsetsDirectional.fromSTEB(
                        16,
                        4,
                        16,
                        8,
                      ),
                      child: Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: Text(
                          _attendanceText(
                            context,
                            'ما في نشاط مسجل لهذا الجهاز.',
                            'No device activity is logged.',
                            'Aucune activité n’est enregistrée pour cet appareil.',
                          ),
                        ),
                      ),
                    )
                  else if (_deviceLogs[id] case final logs?)
                    ...logs.map((log) {
                      final createdAt = DateTime.parse(
                        log['created_at'] as String,
                      ).toLocal();
                      final date = MaterialLocalizations.of(
                        context,
                      ).formatMediumDate(createdAt);
                      final time = MaterialLocalizations.of(
                        context,
                      ).formatTimeOfDay(TimeOfDay.fromDateTime(createdAt));
                      final title = switch (log['operation']) {
                        'manual_import' => _attendanceText(
                          context,
                          'استيراد ملف يدوي',
                          'Manual file import',
                          'Importation manuelle',
                        ),
                        'test_connection' => _attendanceText(
                          context,
                          'اختبار اتصال TCP',
                          'TCP connection test',
                          'Test de connexion TCP',
                        ),
                        _ => '${log['operation']}',
                      };
                      final isConnectionTest =
                          log['operation'] == 'test_connection';
                      final details = isConnectionTest
                          ? '${_deviceConnectionTestMessage(log['message_code'])} · $date $time'
                          : _attendanceText(
                              context,
                              'سجلات ${log['records_seen']} · مستوردة ${log['records_imported']} · مكررة ${log['records_duplicates']} · غير معيّنة ${log['records_unmapped']} · $date $time',
                              'Seen ${log['records_seen']} · imported ${log['records_imported']} · duplicates ${log['records_duplicates']} · unmapped ${log['records_unmapped']} · $date $time',
                              'Vues ${log['records_seen']} · importées ${log['records_imported']} · doublons ${log['records_duplicates']} · non associées ${log['records_unmapped']} · $date $time',
                            );
                      return ListTile(
                        key: ValueKey('attendance-device-log-${log['id']}'),
                        dense: true,
                        leading: const Icon(Icons.history),
                        title: Text(
                          '$title · ${_deviceLogOutcomeLabel(log['outcome'] as String)}',
                        ),
                        subtitle: Text(details),
                      );
                    })
                  else if (_deviceLogs[id] == null)
                    const SizedBox.shrink(),
                  if (_deviceCanManage(device) && device['archived'] != true)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            key: ValueKey('attendance-device-settings-$id'),
                            onPressed: _working
                                ? null
                                : () => _editDeviceCommunication(device),
                            icon: const Icon(Icons.settings_ethernet),
                            label: Text(
                              _attendanceText(
                                context,
                                'إعدادات الاتصال',
                                'Communication settings',
                                'Paramètres de connexion',
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            key: ValueKey('attendance-device-test-$id'),
                            onPressed:
                                _working ||
                                    device['host'] == null ||
                                    device['port'] == null
                                ? null
                                : () => _testDeviceConnection(device),
                            icon: const Icon(Icons.network_check),
                            label: Text(
                              _attendanceText(
                                context,
                                'اختبار TCP',
                                'Test TCP',
                                'Tester TCP',
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            key: ValueKey('attendance-device-import-$id'),
                            onPressed: _working
                                ? null
                                : () => _importFile(deviceId: id),
                            icon: const Icon(Icons.file_upload_outlined),
                            label: Text(
                              _attendanceText(
                                context,
                                'استيراد ملف الجهاز',
                                'Import device file',
                                'Importer un fichier appareil',
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            key: ValueKey('attendance-device-map-$id'),
                            onPressed: _working || _employees.isEmpty
                                ? null
                                : () => _mapDeviceEmployee(id),
                            icon: const Icon(Icons.person_add_alt_1),
                            label: Text(
                              _attendanceText(
                                context,
                                'ربط رمز بموظف',
                                'Map code to employee',
                                'Associer à un employé',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            }),
        ],
      ),
    ),
  );

  String _holidayApplicabilityLabel(Object? value) => switch (value) {
    'applicable' => _attendanceText(
      context,
      'منطبقة',
      'Applicable',
      'Applicable',
    ),
    'not_applicable' => _attendanceText(
      context,
      'غير منطبقة',
      'Not applicable',
      'Non applicable',
    ),
    _ => _attendanceText(context, 'غير محسومة', 'Unresolved', 'Non résolue'),
  };

  String _holidayApplicabilitySourceLabel(Object? value) => switch (value) {
    'company' => _attendanceText(
      context,
      'قرار الشركة',
      'Company baseline',
      'Décision de l’entreprise',
    ),
    'branch' => _attendanceText(
      context,
      'قاعدة الفرع',
      'Branch rule',
      'Règle de la succursale',
    ),
    'employee' => _attendanceText(
      context,
      'قاعدة الموظف',
      'Employee rule',
      'Règle de l’employé',
    ),
    'combined' => _attendanceText(
      context,
      'قواعد الفرع ونوع التوظيف مجتمعة',
      'Combined branch and employment-type rules',
      'Règles combinées de succursale et de type d’emploi',
    ),
    _ => _attendanceText(
      context,
      'مصدر القرار',
      'Decision source',
      'Source de la décision',
    ),
  };

  String _holidayHistoryKindLabel(Object? value) => switch (value) {
    'company_review' => _attendanceText(
      context,
      'مراجعة الشركة',
      'Company review',
      'Révision de l’entreprise',
    ),
    'branch_rule' => _attendanceText(
      context,
      'قاعدة الفرع',
      'Branch rule',
      'Règle de la succursale',
    ),
    'employee_rule' => _attendanceText(
      context,
      'قاعدة الموظف',
      'Employee rule',
      'Règle de l’employé',
    ),
    'employee_group_rule' => _attendanceText(
      context,
      'قاعدة مجموعة الموظفين',
      'Employee group rule',
      'Règle du groupe de salariés',
    ),
    'employment_type_rule' => _attendanceText(
      context,
      'قاعدة نوع التوظيف',
      'Employment type rule',
      'Règle du type d’emploi',
    ),
    _ => _attendanceText(
      context,
      'سجل الانطباق',
      'Applicability history',
      'Historique d’applicabilité',
    ),
  };

  String _employeeGroupNameOrId(String id) => _employeeGroups
      .where((group) => group.id == id)
      .firstOrNull
      ?.name(Localizations.localeOf(context).languageCode) ?? id;

  List<Map<String, dynamic>> _employeeGroupCloseMemberships(Object? value) =>
      value is List
      ? [
          for (final item in value)
            if (item is Map && item['employee_group_id'] is String)
              Map<String, dynamic>.from(item),
        ]
      : const [];

  Widget _holidayHistoryExpansion(
    Map<String, dynamic> holiday,
    List<Map<String, dynamic>> history,
  ) => ExpansionTile(
    key: ValueKey('attendance-holiday-history-${holiday['id']}'),
    title: Text(
      _attendanceText(
        context,
        'سجل القواعد (${history.length})',
        'Rule history (${history.length})',
        'Historique des règles (${history.length})',
      ),
    ),
    children: [
      for (final membership in _employeeGroupCloseMemberships(
        holiday['employee_group_memberships_at_close'],
      ))
        ListTile(
          key: ValueKey(
            'attendance-holiday-group-close-${holiday['id']}-${membership['employee_group_id']}',
          ),
          dense: true,
          leading: const Icon(Icons.groups_outlined),
          title: Text(
            '${_attendanceText(context, 'مجموعة الإغلاق', 'Group at close', 'Groupe à la clôture')}: ${_employeeGroupNameOrId(membership['employee_group_id'] as String)}',
          ),
          subtitle: Text(
            [
              '${_attendanceText(context, 'معرّف المجموعة المحفوظ', 'Stored group ID', 'Identifiant du groupe enregistré')}: ${membership['employee_group_id']}',
              if (membership['assignment_id'] is String)
                '${_attendanceText(context, 'حدث العضوية المحفوظ', 'Stored membership event', 'Événement d’adhésion enregistré')}: ${membership['assignment_id']}',
              if (membership['effective_from'] is String)
                '${_attendanceText(context, 'عضوية سارية من', 'Membership effective from', 'Adhésion en vigueur depuis')} ${membership['effective_from']}',
            ].join(' · '),
          ),
        ),
      for (final entry in history)
        ListTile(
          dense: true,
          leading: const Icon(Icons.history),
          title: Text(
            '${_holidayHistoryKindLabel(entry['kind'])} · ${_holidayApplicabilityLabel(entry['applicability'])}',
          ),
          subtitle: Text(
            [
              if (entry['effective_from'] is String)
                '${_attendanceText(context, 'ساري من', 'Effective from', 'En vigueur le')} ${entry['effective_from']}',
              if (entry['created_at'] is String)
                '${_attendanceText(context, 'سُجّل', 'Recorded', 'Enregistré')} ${entry['created_at']}',
              if (entry['employee_group_name'] is String)
                '${_attendanceText(context, 'المجموعة', 'Group', 'Groupe')}: ${entry['employee_group_name']}',
              if (entry['employee_group_id'] is String)
                '${_attendanceText(context, 'المجموعة', 'Group', 'Groupe')}: ${_employeeGroupNameOrId(entry['employee_group_id'] as String)} · ${entry['employee_group_id']}',
              if (entry['employee_group_code'] is String)
                '${_attendanceText(context, 'رمز المجموعة', 'Group code', 'Code du groupe')}: ${entry['employee_group_code']}',
              if (entry['employment_type_name'] is String)
                '${_attendanceText(context, 'نوع التوظيف', 'Employment type', 'Type d’emploi')}: ${entry['employment_type_name']}',
              if (entry['reason'] is String &&
                  (entry['reason'] as String).trim().isNotEmpty)
                '${_attendanceText(context, 'السبب', 'Reason', 'Motif')}: ${entry['reason']}',
            ].join(' · '),
          ),
        ),
    ],
  );

  Future<void> _selectHolidayContext(String? value) async {
    if (value == null || value == _holidayContext || _working) return;
    setState(() {
      _holidayContext = value;
      _holidayContextTargetId = null;
      _holidays = [];
      _holidayLoadIssue = null;
      _pendingHolidayRuleDraft = null;
      _pendingHolidayRuleDraftKey = null;
      _pendingHolidayRuleOperationId = null;
    });
    await _loadHolidayContext();
  }

  Future<void> _selectHolidayContextTarget(String? value) async {
    if (value == _holidayContextTargetId || _working) return;
    setState(() {
      _holidayContextTargetId = value;
      _holidays = [];
      _holidayLoadIssue = null;
      _pendingHolidayRuleDraft = null;
      _pendingHolidayRuleDraftKey = null;
      _pendingHolidayRuleOperationId = null;
    });
    await _loadHolidayContext();
  }

  Widget _attendanceHolidaysCard() {
    final ruleBranches = _holidayRuleBranches;
    final ruleEmployees = _holidayRuleEmployees;
    final ruleEmploymentTypes = _holidayRuleEmploymentTypes;
    final ruleEmployeeGroups = _holidayRuleEmployeeGroups;
    final contextItems = <DropdownMenuItem<String>>[
      if (_canReadSensitive)
        DropdownMenuItem(
          value: 'company',
          child: Text(_attendanceText(context, 'الشركة', 'Company', 'Entreprise')),
        ),
      if (ruleBranches.isNotEmpty)
        DropdownMenuItem(
          value: 'branch',
          child: Text(_attendanceText(context, 'فرع', 'Branch', 'Succursale')),
        ),
      if (ruleEmployees.isNotEmpty)
        DropdownMenuItem(
          value: 'employee',
          child: Text(_attendanceText(context, 'موظف', 'Employee', 'Employé')),
        ),
      if (ruleEmploymentTypes.isNotEmpty)
        DropdownMenuItem(
          value: 'employment_type',
          child: Text(
            _attendanceText(
              context,
              'نوع التوظيف',
              'Employment type',
              'Type d’emploi',
            ),
          ),
        ),
      if (ruleEmployeeGroups.isNotEmpty)
        DropdownMenuItem(
          value: 'employee_group',
          child: Text(
            _attendanceText(context, 'مجموعة موظفين', 'Employee group', 'Groupe de salariés'),
          ),
        ),
    ];
    final contextValue = contextItems.any(
      (item) => item.value == _holidayContext,
    )
        ? _holidayContext
        : null;
    return Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.event_available_outlined),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  _attendanceText(
                    context,
                    'تقويم العطل ومراجعها',
                    'Holiday calendar and references',
                    'Calendrier des jours fériés et références',
                  ),
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (_holidayContext == 'company' &&
                  _canManage &&
                  _canReadSensitive)
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      key: const ValueKey('attendance-holiday-import'),
                      onPressed: _working ? null : _importPublicHolidayCalendar,
                      icon: const Icon(Icons.upload_file),
                      label: Text(
                        _attendanceText(
                          context,
                          'استيراد تقويم',
                          'Import calendar',
                          'Importer le calendrier',
                        ),
                      ),
                    ),
                    OutlinedButton.icon(
                      key: const ValueKey('attendance-holiday-bundled-2026'),
                      onPressed: _working
                          ? null
                          : () =>
                                _importPublicHolidayCalendar(bundled2026: true),
                      icon: const Icon(Icons.fact_check_outlined),
                      label: Text(
                        _attendanceText(
                          context,
                          'مراجع 2026',
                          '2026 references',
                          'Références 2026',
                        ),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      key: const ValueKey('attendance-holiday-add'),
                      onPressed: _working ? null : _createHoliday,
                      icon: const Icon(Icons.add),
                      label: Text(
                        _attendanceText(
                          context,
                          'إضافة يوم',
                          'Add day',
                          'Ajouter',
                        ),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          DropdownButtonFormField<String>(
            key: const ValueKey('attendance-holiday-context'),
            initialValue: contextValue,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: _attendanceText(
                context,
                'نطاق تقويم العطل',
                'Holiday calendar context',
                'Contexte du calendrier des jours fériés',
              ),
            ),
            items: contextItems,
            onChanged: _working ? null : _selectHolidayContext,
          ),
          if (_holidayContext == 'branch') ...[
            const SizedBox(height: 8),
            KeyedSubtree(
              key: const ValueKey('attendance-holiday-target-branch'),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('attendance-holiday-context-target'),
                initialValue: ruleBranches.any(
                  (branch) => branch.id == _holidayContextTargetId,
                )
                    ? _holidayContextTargetId
                    : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'الفرع',
                    'Branch',
                    'Succursale',
                  ),
                ),
                items: [
                  for (final branch in ruleBranches)
                    DropdownMenuItem(
                      value: branch.id,
                      child: Text(
                        '${branch.code} · ${branch.names[Localizations.localeOf(context).languageCode] ?? branch.names['en'] ?? branch.code}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _working ? null : _selectHolidayContextTarget,
              ),
            ),
          ],
          if (_holidayContext == 'employee') ...[
            const SizedBox(height: 8),
            KeyedSubtree(
              key: const ValueKey('attendance-holiday-target-employee'),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('attendance-holiday-context-target'),
                initialValue: ruleEmployees.any(
                  (employee) => employee.id == _holidayContextTargetId,
                )
                    ? _holidayContextTargetId
                    : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'الموظف',
                    'Employee',
                    'Employé',
                  ),
                ),
                items: [
                  for (final employee in ruleEmployees)
                    DropdownMenuItem(
                      value: employee.id,
                      child: Text(employee.employeeNo),
                    ),
                ],
                onChanged: _working ? null : _selectHolidayContextTarget,
              ),
            ),
          ],
          if (_holidayContext == 'employment_type') ...[
            const SizedBox(height: 8),
            KeyedSubtree(
              key: const ValueKey('attendance-holiday-target-employment-type'),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('attendance-holiday-context-target'),
                initialValue: ruleEmploymentTypes.any(
                  (type) => type.id == _holidayContextTargetId,
                )
                    ? _holidayContextTargetId
                    : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'نوع التوظيف',
                    'Employment type',
                    'Type d’emploi',
                  ),
                ),
                items: [
                  for (final type in ruleEmploymentTypes)
                    DropdownMenuItem(
                      value: type.id,
                      child: Text(
                        type.name(
                          Localizations.localeOf(context).languageCode,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _working ? null : _selectHolidayContextTarget,
              ),
            ),
          ],
          if (_holidayContext == 'employee_group') ...[
            const SizedBox(height: 8),
            KeyedSubtree(
              key: const ValueKey('attendance-holiday-target-employee-group'),
              child: DropdownButtonFormField<String>(
                key: const ValueKey('attendance-holiday-context-target'),
                initialValue: ruleEmployeeGroups.any(
                  (group) => group.id == _holidayContextTargetId,
                )
                    ? _holidayContextTargetId
                    : null,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: _attendanceText(context, 'مجموعة الموظفين', 'Employee group', 'Groupe de salariés'),
                ),
                items: [
                  for (final group in ruleEmployeeGroups)
                    DropdownMenuItem(
                      value: group.id,
                      child: Text(
                        group.name(Localizations.localeOf(context).languageCode),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _working ? null : _selectHolidayContextTarget,
              ),
            ),
          ],
          if (_holidayContext != 'company' && contextValue != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _attendanceText(
                  context,
                  'تغيّر القاعدة الانطباق فقط؛ إعداد الدوام يحدد توقع العمل ولا يغيّر قرار العطلة.',
                  'Scoped rules change applicability only; schedules determine expected work and do not change the holiday decision.',
                  'Les règles ciblées modifient uniquement l’applicabilité ; les horaires déterminent le travail attendu sans modifier la décision sur le jour férié.',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          if (contextValue == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                _attendanceText(
                  context,
                  'اختر نطاقاً متاحاً لعرض تقويم العطل.',
                  'Select an available context to view the holiday calendar.',
                  'Sélectionnez un contexte disponible pour afficher le calendrier.',
                ),
              ),
            ),
          if (_employmentTypesUnavailable &&
              _canManage &&
              _canReadSensitive)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _attendanceText(
                  context,
                  'تعذّر تحميل كتالوج أنواع التوظيف. يبقى تقويم الشركة متاحاً.',
                  'Could not load the employment type catalogue. The company calendar remains available.',
                  'Impossible de charger le catalogue des types d’emploi. Le calendrier de l’entreprise reste disponible.',
                ),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_employeeGroupsUnavailable && _canManage && _canReadSensitive)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _attendanceText(
                  context,
                  'تعذّر تحميل مجموعات الموظفين. يبقى تقويم الشركة متاحاً.',
                  'Could not load employee groups. The company calendar remains available.',
                  'Impossible de charger les groupes de salariés. Le calendrier de l’entreprise reste disponible.',
                ),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          if (_holidayContext != 'company' &&
              contextValue != null &&
              _holidayContextTargetId == null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                _holidayContext == 'branch'
                    ? _attendanceText(
                        context,
                        'اختر فرعاً لعرض قواعده.',
                        'Select a branch to view its rules.',
                        'Sélectionnez une succursale pour afficher ses règles.',
                      )
                    : _holidayContext == 'employee_group'
                    ? _attendanceText(
                        context,
                        'اختر مجموعة موظفين لعرض قواعدها.',
                        'Select an employee group to view its rules.',
                        'Sélectionnez un groupe de salariés pour afficher ses règles.',
                      )
                    : _holidayContext == 'employment_type'
                    ? _attendanceText(
                        context,
                        'اختر نوع التوظيف لعرض قواعده.',
                        'Select an employment type to view its rules.',
                        'Sélectionnez un type d’emploi pour afficher ses règles.',
                      )
                    : _attendanceText(
                        context,
                        'اختر موظفاً لعرض قواعده.',
                        'Select an employee to view their rules.',
                        'Sélectionnez un employé pour afficher ses règles.',
                      ),
              ),
            ),
          if (_holidayLoading) const LinearProgressIndicator(),
          if (_holidayLoadIssue case final issue?)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                _holidayContextIssueText(issue),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 6),
          Text(
            _attendanceText(
              context,
              'يمكن تسجيل يوم للشركة أو مرجع لعطلة عامة. المرجع للمراجعة فقط؛ انطباق العطلة والحقوق يعتمد على سياسة صاحب العمل، ولا تُحسب بدلات تلقائياً.',
              'Record a company day or a public-holiday reference. References are for review only; applicability depends on employer policy, and no pay premium is calculated.',
              'Enregistrez un jour d’entreprise ou une référence publique. Les références servent à la révision ; leur applicabilité dépend de l’employeur et aucune majoration n’est calculée.',
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _attendanceText(
              context,
              'للاستيراد استخدم CSV أو XLSX: التاريخ بصيغة YYYY-MM-DD، اسم بلغة واحدة على الأقل، مرجع المصدر ونطاقه وحالة التاريخ. الحد 100 تاريخ لسنة واحدة.',
              'For import, use CSV or XLSX with YYYY-MM-DD dates, at least one name, a source citation, source scope, and date status. Up to 100 dates from one year.',
              'Pour importer, utilisez CSV ou XLSX avec des dates AAAA-MM-JJ, au moins un nom, une référence de source, son périmètre et le statut de date. Jusqu’à 100 dates pour une année.',
            ),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          if (!_holidayLoading &&
              _holidayLoadIssue == null &&
              _holidays.isEmpty &&
              contextValue != null &&
              (_holidayContext == 'company' ||
                  _holidayContextTargetId != null))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                _holidayContext == 'company'
                    ? _attendanceText(
                        context,
                        'ما في عطل مسجلة.',
                        'No company holidays recorded.',
                        'Aucun jour férié enregistré.',
                      )
                    : _attendanceText(
                        context,
                        'ما في عطلات لهذا النطاق.',
                        'No holidays for this context.',
                        'Aucun jour férié pour ce contexte.',
                      ),
              ),
            )
          else if (_holidays.isNotEmpty)
            ..._holidays.map((holiday) {
              final isPublicReference =
                  holiday['holiday_scope'] == 'public_reference';
              final scoped = _holidayContext != 'company';
              final rawHistory = holiday['applicability_rule_history'];
              final history = rawHistory is List
                  ? rawHistory
                        .whereType<Map>()
                        .map((entry) => Map<String, dynamic>.from(entry))
                        .toList()
                  : <Map<String, dynamic>>[];
              final subtitle = <String>[
                if (isPublicReference) ...[
                  _applicabilityStatusLabel(
                    holiday['applicability_status'] as String?,
                  ),
                  _publicSourceScopeLabel(
                    holiday['public_source_scope'] as String?,
                  ),
                  _publicDateStatusLabel(
                    holiday['public_date_status'] as String?,
                  ),
                ] else ...[
                  _attendanceText(
                    context,
                    'عطلة شركة',
                    'Company holiday',
                    'Jour férié d’entreprise',
                  ),
                  holiday['work_required'] == true
                      ? _attendanceText(
                          context,
                          scoped
                              ? 'أساس الشركة: الدوام مطلوب'
                              : 'الدوام مطلوب',
                          scoped
                              ? 'Company baseline: work required'
                              : 'Work required',
                          scoped
                              ? 'Référence de l’entreprise : travail requis'
                              : 'Travail requis',
                        )
                      : _attendanceText(
                          context,
                          scoped
                              ? 'أساس الشركة: لا دوام مجدول'
                              : 'بلا دوام مجدول',
                          scoped
                              ? 'Company baseline: no work scheduled'
                              : 'No work scheduled',
                          scoped
                              ? 'Référence de l’entreprise : aucun travail prévu'
                              : 'Aucun travail prévu',
                        ),
                ],
                if (isPublicReference &&
                    (holiday['source_reference'] as String? ?? '').isNotEmpty)
                  holiday['source_reference'] as String,
                if (holiday['applicability_review_reason'] is String &&
                    (holiday['applicability_review_reason'] as String)
                        .isNotEmpty)
                  '${_attendanceText(context, 'سبب المراجعة', 'Review reason', 'Motif de révision')}: ${holiday['applicability_review_reason']}',
                if (scoped) ...[
                  _holidayApplicabilityLabel(holiday['applicability_status']),
                  _holidayApplicabilitySourceLabel(
                    holiday['applicability_source'],
                  ),
                  if (holiday['applicability_source'] != 'combined' &&
                      holiday['applicability_effective_from'] is String)
                    '${_attendanceText(context, 'ساري من', 'Effective from', 'En vigueur le')} ${holiday['applicability_effective_from']}',
                ],
              ].join(' · ');
              final companyActions = _holidayContext == 'company' &&
                      _canManage &&
                      _canReadSensitive
                  ? Wrap(
                      spacing: 4,
                      children: [
                        if (isPublicReference)
                          IconButton(
                            key: ValueKey(
                              'attendance-holiday-review-${holiday['id']}',
                            ),
                            tooltip: _attendanceText(
                              context,
                              'مراجعة انطباقها على الشركة',
                              'Review company applicability',
                              'Vérifier l’applicabilité',
                            ),
                            onPressed: _working
                                ? null
                                : () => _reviewHolidayApplicability(holiday),
                            icon: const Icon(Icons.fact_check_outlined),
                          ),
                        IconButton(
                          tooltip: _attendanceText(
                            context,
                            'أرشفة',
                            'Archive',
                            'Archiver',
                          ),
                          onPressed: _working
                              ? null
                              : () => _archiveHoliday(holiday),
                          icon: const Icon(Icons.archive_outlined),
                        ),
                      ],
                    )
                  : null;
              final ruleAction = scoped &&
                      _canManageHolidayRuleContext &&
                      _holidayHasResolvedApplicability(holiday)
                  ? IconButton(
                      key: ValueKey(
                        'attendance-holiday-rule-add-${holiday['id']}',
                      ),
                      tooltip: _attendanceText(
                        context,
                        'إضافة قاعدة انطباق',
                        'Add applicability rule',
                        'Ajouter une règle d’applicabilité',
                      ),
                      onPressed: _working
                          ? null
                          : () => _createHolidayApplicabilityRule(holiday),
                      icon: const Icon(Icons.add_task),
                    )
                  : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ListTile(
                    key: ValueKey('attendance-holiday-${holiday['id']}'),
                    leading: const Icon(Icons.event_outlined),
                    title: Text(
                      '${holiday['holiday_on']} · ${_holidayName(holiday)}',
                    ),
                    subtitle: Text(subtitle),
                    trailing: companyActions == null && ruleAction == null
                        ? null
                        : Wrap(
                            spacing: 4,
                            children: [
                              if (ruleAction != null) ruleAction,
                              if (companyActions != null) companyActions,
                            ],
                          ),
                  ),
                  if (scoped && history.isNotEmpty)
                    _holidayHistoryExpansion(holiday, history),
                ],
              );
            }),
        ],
      ),
    ),
  );
  }

  String _errorText(Object error) =>
      error is HostError && error.reason == ApiFailure.forbidden
      ? _attendanceText(
          context,
          'ما عندك صلاحية لإدارة الحضور.',
          'You do not have permission to manage attendance.',
          'Vous n’avez pas l’autorisation de gérer les présences.',
        )
      : _attendanceText(
          context,
          'تعذّر حفظ حركات الحضور.',
          'Could not save attendance movements.',
          'Impossible d’enregistrer les mouvements.',
        );

  String _correctionErrorText(Object error) =>
      error is HostError && error.reason == ApiFailure.conflict
      ? _attendanceText(
          context,
          'تعارض طلب الحضور مع السجلات الحالية. حدّث البيانات وراجع الطلب قبل إعادة المحاولة؛ الحركة الأصلية لم تتغير.',
          'The attendance request conflicts with current records. Refresh and review the request before retrying; the original movement is unchanged.',
          'La demande de présence est en conflit avec les dossiers actuels. Actualisez et vérifiez la demande avant de réessayer ; le mouvement original reste inchangé.',
        )
      : _errorText(error);

  String _deviceConnectionStatusLabel(String? status) => switch (status) {
    'not_configured' => _attendanceText(
      context,
      'العنوان غير مضبوط',
      'Address not configured',
      'Adresse non configurée',
    ),
    'tcp_reachable' => _attendanceText(
      context,
      'منفذ TCP متاح · البروتوكول غير مختبر',
      'TCP reachable · protocol unverified',
      'TCP accessible · protocole non vérifié',
    ),
    'tcp_unreachable' => _attendanceText(
      context,
      'منفذ TCP غير متاح',
      'TCP unreachable',
      'TCP inaccessible',
    ),
    'test_blocked' => _attendanceText(
      context,
      'اختبار الاتصال محظور للعنوان',
      'Connection test blocked for this address',
      'Test bloqué pour cette adresse',
    ),
    _ => _attendanceText(context, 'غير مختبر', 'Not tested', 'Non testé'),
  };

  String _deviceLogOutcomeLabel(String outcome) => switch (outcome) {
    'success' => _attendanceText(context, 'نجح', 'Success', 'Réussi'),
    'failed' => _attendanceText(context, 'فشل', 'Failed', 'Échec'),
    'unsupported' => _attendanceText(context, 'مرفوض', 'Blocked', 'Bloqué'),
    _ => outcome,
  };

  String _holidayCalendarErrorText(Object error) => error is FormatException
      ? _attendanceText(
          context,
          'ملف التقويم غير صالح. راجع الأعمدة والتواريخ والمصادر، وتأكد من وجود تواريخ صحيحة لسنة واحدة بلا تكرار.',
          'The calendar file is invalid. Check its columns, dates, sources, and that it contains unique valid dates from one year.',
          'Le fichier calendrier est invalide. Vérifiez les colonnes, les dates, les sources et l’unicité des dates pour une seule année.',
        )
      : _errorText(error);

  String _directionLabel(String value) => switch (value) {
    'in' => _attendanceText(context, 'دخول', 'In', 'Entrée'),
    'out' => _attendanceText(context, 'خروج', 'Out', 'Sortie'),
    'break_start' => _attendanceText(
      context,
      'بدء استراحة',
      'Break start',
      'Début de pause',
    ),
    'break_end' => _attendanceText(
      context,
      'نهاية استراحة',
      'Break end',
      'Fin de pause',
    ),
    _ => _attendanceText(context, 'غير معروفة', 'Unknown', 'Inconnue'),
  };

  Widget _branchFilter({
    required String key,
    required String label,
    required String? selected,
    required bool includeAll,
    required ValueChanged<String?>? onChanged,
  }) {
    final branches = _branches
        .where((branch) => _canReadSensitive || branch.canReadAttendance)
        .toList();
    final effectiveValue = selected ?? (includeAll ? 'all' : branches.firstOrNull?.id);
    return SizedBox(
      width: 240,
      child: DropdownButtonFormField<String>(
        key: ValueKey(key),
        initialValue: effectiveValue,
        isExpanded: true,
        decoration: InputDecoration(labelText: label),
        items: [
          if (includeAll)
            DropdownMenuItem(
              value: 'all',
              child: Text(
                _attendanceText(context, 'كل فروع الشركة', 'All branches', 'Toutes les branches'),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          for (final branch in branches)
            DropdownMenuItem(
              value: branch.id,
              child: Text(branch.code, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }

  Widget _companyReportCard() {
    final report = _companyReport;
    final employees = report?['employees'] as List<dynamic>? ?? const [];
    final pageTotals =
        report?['page_totals'] as Map<String, dynamic>? ?? const {};
    final page = report?['page'] as int? ?? _companyReportPage;
    final totalPages = report?['total_pages'] as int? ?? 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _attendanceText(
                context,
                'تقرير الحضور حسب الفرع',
                'Company and branch attendance report',
                'Rapport de présence par société et branche',
              ),
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 6),
            Text(
              _attendanceText(
                context,
                'يعرض أرقام الموظفين ومجاميع الصفحة فقط. اضغط على موظف لفتح التقرير التفصيلي.',
                'Shows employee numbers and page totals. Select an employee to open the detailed report.',
                'Affiche les numéros des employés et les totaux de page. Sélectionnez un employé pour ouvrir le détail.',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (_canReadSensitive ||
                    _branches.any((branch) => branch.canReadAttendance))
                  _branchFilter(
                    key: 'attendance-company-report-branch',
                    label: _attendanceText(context, 'الفرع', 'Branch', 'Branche'),
                    selected: _reportBranchId,
                    includeAll: _canReadSensitive,
                    onChanged: _companyReportLoading
                        ? null
                        : (value) => setState(() {
                            _reportBranchId = value == null || value == 'all'
                                ? null
                                : value;
                            _companyReport = null;
                          }),
                  ),
                FilledButton.icon(
                  onPressed: _companyReportLoading
                      ? null
                      : () => _loadCompanyReport(),
                  icon: _companyReportLoading
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.assessment_outlined),
                  label: Text(
                    _attendanceText(
                      context,
                      'احتساب تقرير الشركة',
                      'Calculate company report',
                      'Calculer le rapport de la société',
                    ),
                  ),
                ),
              ],
            ),
            if (_companyReportError != null) ...[
              const SizedBox(height: 10),
              Text(
                _companyReportError!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ],
            if (report != null) ...[
              const SizedBox(height: 12),
              Text(
                _attendanceText(
                  context,
                  'الموظفون: ${report['total_employees']} · الصفحة $page من $totalPages · عمل الصفحة ${pageTotals['worked_minutes'] ?? 0} دقيقة',
                  'Employees: ${report['total_employees']} · Page $page of $totalPages · Page work: ${pageTotals['worked_minutes'] ?? 0} minutes',
                  'Employés : ${report['total_employees']} · Page $page sur $totalPages · Travail : ${pageTotals['worked_minutes'] ?? 0} minutes',
                ),
              ),
              const SizedBox(height: 8),
              for (var index = 0; index < employees.length; index++) ...[
                if (index > 0) const Divider(height: 1),
                Builder(
                  builder: (context) {
                    final employee = Map<String, dynamic>.from(
                      employees[index] as Map,
                    );
                    final totals =
                        employee['totals'] as Map<String, dynamic>? ?? const {};
                    return ListTile(
                      dense: true,
                      title: Text(
                        '${employee['employee_no']} · ${employee['branch_code'] ?? _attendanceText(context, 'بلا فرع', 'No branch', 'Sans branche')}',
                      ),
                      subtitle: Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Text(
                            _reportField(
                              'عمل',
                              'Worked',
                              'Travaillé',
                              _minutesLabel(
                                totals['worked_minutes'] as int? ?? 0,
                              ),
                            ),
                          ),
                          if (totals['night_work_minutes'] is int)
                            Text(
                              _reportField(
                                'عمل ليلي',
                                'Night work',
                                'Travail de nuit',
                                _minutesLabel(
                                  totals['night_work_minutes'] as int,
                                ),
                              ),
                            ),
                          Text(
                            _reportField(
                              'تأخير',
                              'Late',
                              'Retard',
                              '${totals['late_minutes'] ?? 0} ${_attendanceText(context, 'د', 'min', 'min')}',
                            ),
                          ),
                          Text(
                            _reportField(
                              'عمل للمراجعة',
                              'Work for review',
                              'Travail à réviser',
                              _minutesLabel(
                                totals['overtime_reviewable_minutes'] as int? ??
                                    0,
                              ),
                            ),
                          ),
                          Text(
                            _reportField(
                              'غياب غير مبرر',
                              'Unjustified days',
                              'Absences injustifiées',
                              '${totals['unjustified_absence_days'] ?? 0}',
                            ),
                          ),
                        ],
                      ),
                      trailing: const Icon(Icons.open_in_new),
                      onTap: () {
                        final employeeId = employee['employee_id'] as String;
                        final record = _employees
                            .where((item) => item.id == employeeId)
                            .firstOrNull;
                        if (record == null || !_employeeCanRead(record)) return;
                        _reportEmployeeId = employeeId;
                        _report = null;
                        _loadReport();
                      },
                    );
                  },
                ),
              ],
              const SizedBox(height: 8),
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _companyReportLoading || page <= 1
                        ? null
                        : () => _loadCompanyReport(page: page - 1),
                    icon: const Icon(Icons.chevron_left),
                    label: Text(
                      _attendanceText(
                        context,
                        'السابق',
                        'Previous',
                        'Précédent',
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _companyReportLoading || page >= totalPages
                        ? null
                        : () => _loadCompanyReport(page: page + 1),
                    icon: const Icon(Icons.chevron_right),
                    label: Text(
                      _attendanceText(context, 'التالي', 'Next', 'Suivant'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _attendanceQueueStatus(String label, {bool loading = false}) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          if (loading) ...[
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(child: Text(label)),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    ref.listen(sessionProvider, (previous, next) {
      if (previous != next) _load();
    });
    final strings = _attendanceText(
      context,
      'الحضور والانصراف',
      'Attendance',
      'Présences',
    );
    final duplicates = _events
        .where((event) => event['duplicate'] == true)
        .length;
    final unmapped = _unmapped.length;
    final reportDays = _report?['days'] as List<dynamic>? ?? const [];
    final reportTotals =
        _report?['totals'] as Map<String, dynamic>? ?? const {};
    final selectedReportEmployee =
        _employees.any((employee) => employee.id == _reportEmployeeId)
        ? _reportEmployeeId
        : null;
    final selectedReportRecord = _employees
        .where((employee) => employee.id == selectedReportEmployee)
        .firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: Text(strings),
        actions: [
          IconButton(
            onPressed: _loading || _working ? null : _load,
            tooltip: _attendanceText(context, 'تحديث', 'Refresh', 'Actualiser'),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          padding: EdgeInsets.all(constraints.maxWidth > 900 ? 28 : 16),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    _attendanceText(
                      context,
                      'سجل الحركات الأصلي وتقارير الفترة',
                      'Original movement log and period view',
                      'Journal original et période',
                    ),
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  if (_loading) ...[
                    const SizedBox(height: 10),
                    const LinearProgressIndicator(),
                    const SizedBox(height: 6),
                    Text(
                      AppLocalizations.of(context)!.attendanceInitialLoading,
                    ),
                  ],
                  const SizedBox(height: 6),
                  Text(
                    _attendanceText(
                      context,
                      'الحركات الأصلية لا تتغير بعد تسجيلها. التصحيح والموافقات يضافان كسجلات مستقلة.',
                      'Original movements are never changed after recording. Corrections and approvals are separate records.',
                      'Les mouvements originaux restent inchangés. Les corrections et validations sont enregistrées séparément.',
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (_canShowHolidayCalendar) ...[
                    _attendanceHolidaysCard(),
                    const SizedBox(height: 12),
                  ],
                  if (_canReadSensitive) ...[
                    _attendanceNightWindowCard(),
                    const SizedBox(height: 12),
                  ],
                  if (_canReadAnyAttendance) _attendanceDevicesCard(),
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SizedBox(
                        width: 170,
                        child: TextField(
                          controller: _from,
                          decoration: InputDecoration(
                            labelText: _attendanceText(
                              context,
                              'من تاريخ',
                              'From date',
                              'Du',
                            ),
                          ),
                          keyboardType: TextInputType.datetime,
                        ),
                      ),
                      SizedBox(
                        width: 170,
                        child: TextField(
                          controller: _to,
                          decoration: InputDecoration(
                            labelText: _attendanceText(
                              context,
                              'إلى تاريخ',
                              'To date',
                              'Au',
                            ),
                          ),
                          keyboardType: TextInputType.datetime,
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: _loading || _working ? null : _load,
                        icon: const Icon(Icons.search),
                        label: Text(
                          _attendanceText(
                            context,
                            'عرض الفترة',
                            'Show period',
                            'Afficher',
                          ),
                        ),
                      ),
                      if (_canManageAnyAttendance)
                        OutlinedButton.icon(
                          onPressed: _working ||
                                  !_employees.any(_employeeCanManage)
                              ? null
                              : _manualPunch,
                          icon: const Icon(Icons.add_circle_outline),
                          label: Text(
                            _attendanceText(
                              context,
                              'تسجيل حركة',
                              'Record movement',
                              'Enregistrer un mouvement',
                            ),
                          ),
                        ),
                      if (_canManage && _canReadSensitive)
                        OutlinedButton.icon(
                          onPressed: _working ? null : _importFile,
                          icon: const Icon(Icons.upload_file),
                          label: Text(
                            _attendanceText(
                              context,
                              'استيراد CSV / Excel',
                              'Import CSV / Excel',
                              'Importer CSV / Excel',
                            ),
                          ),
                        ),
                      if (_canManage && _canReadSensitive)
                        OutlinedButton.icon(
                          onPressed: _working ? null : _createPeriod,
                          icon: const Icon(Icons.lock_clock_outlined),
                          label: Text(
                            _attendanceText(
                              context,
                              'إنشاء فترة حضور',
                              'Create attendance period',
                              'Créer une période',
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  if (!_loading && _error == null && _canReadAnyAttendance)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              _attendanceText(
                                context,
                                'ملخص يومي وشهري حسب جدول الدوام',
                                'Daily and monthly schedule summary',
                                'Résumé quotidien et mensuel selon l’horaire',
                              ),
                              style: Theme.of(context).textTheme.titleLarge,
                            ),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 12,
                              runSpacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SizedBox(
                                  width: 280,
                                  child: DropdownButtonFormField<String>(
                                    key: const ValueKey(
                                      'attendance-report-employee',
                                    ),
                                    initialValue: selectedReportEmployee,
                                    decoration: InputDecoration(
                                      labelText: _attendanceText(
                                        context,
                                        'الموظف',
                                        'Employee',
                                        'Employé',
                                      ),
                                    ),
                                    items: [
                                      for (final employee in _employees.where(
                                        _employeeCanRead,
                                      ))
                                        DropdownMenuItem(
                                          value: employee.id,
                                          child: Text(employee.employeeNo),
                                        ),
                                    ],
                                    onChanged: _reportLoading
                                        ? null
                                        : (value) {
                                            setState(() {
                                              _reportEmployeeId = value;
                                              _report = null;
                                              _events = [];
                                              _punchesRequestGeneration++;
                                              _eventsHasMore = false;
                                              _eventsNextOffset = null;
                                              _eventsPageLoading = false;
                                              _eventsPageError = null;
                                              _overtimeRequests = [];
                                              _reportError = null;
                                            });
                                            if (!_canReadSensitive) _load();
                                          },
                                  ),
                                ),
                                FilledButton.icon(
                                  onPressed:
                                      _reportLoading ||
                                          selectedReportEmployee == null
                                      ? null
                                      : _loadReport,
                                  icon: _reportLoading
                                      ? const SizedBox.square(
                                          dimension: 18,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(Icons.calculate_outlined),
                                  label: Text(
                                    _attendanceText(
                                      context,
                                      'احتساب التقرير',
                                      'Calculate report',
                                      'Calculer le rapport',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (_reportError != null) ...[
                              const SizedBox(height: 10),
                              Text(
                                _reportError!,
                                style: TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                ),
                              ),
                            ],
                            if (_report != null) ...[
                              const SizedBox(height: 16),
                              Text(
                                '${_report!['employee_no']} · ${_report!['from']} — ${_report!['to']} · ${_attendanceText(context, 'التوقيت المحلي لبيروت', 'Beirut local time', 'Heure locale de Beyrouth')}',
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 12,
                                runSpacing: 12,
                                children: [
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'ساعات العمل',
                                      'Worked',
                                      'Travaillé',
                                    ),
                                    value: _minutesLabel(
                                      reportTotals['worked_minutes'] as int? ??
                                          0,
                                    ),
                                    icon: Icons.schedule_outlined,
                                  ),
                                  if ((reportTotals['rounding_days'] as int? ??
                                          0) >
                                      0) ...[
                                    _AttendanceMetric(
                                      label: _attendanceText(
                                        context,
                                        'العمل الفعلي قبل التقريب',
                                        'Raw worked',
                                        'Travail réel',
                                      ),
                                      value: _minutesLabel(
                                        reportTotals['worked_minutes_raw']
                                                as int? ??
                                            0,
                                      ),
                                      icon: Icons.punch_clock_outlined,
                                    ),
                                    _AttendanceMetric(
                                      label: _attendanceText(
                                        context,
                                        'تعديل التقريب',
                                        'Rounding adjustment',
                                        'Ajustement d’arrondi',
                                      ),
                                      value: _signedMinutesLabel(
                                        reportTotals['rounding_delta_minutes']
                                                as int? ??
                                            0,
                                      ),
                                      icon: Icons.tune_outlined,
                                    ),
                                  ],
                                  if ((reportTotals['overtime_below_minimum_days']
                                              as int? ??
                                          0) >
                                      0)
                                    _AttendanceMetric(
                                      label: AppLocalizations.of(
                                        context,
                                      )!.dailyOvertimeBelowMinimum,
                                      value:
                                          '${_minutesLabel(reportTotals['overtime_below_minimum_minutes'] as int? ?? 0)} · '
                                          '${AppLocalizations.of(context)!.dailyOvertimeBelowMinimumDays(reportTotals['overtime_below_minimum_days'] as int)}',
                                      icon: Icons.hourglass_bottom_outlined,
                                    ),
                                  if (reportTotals['has_weighted_overtime'] ==
                                      true)
                                    _AttendanceMetric(
                                      label: AppLocalizations.of(
                                        context,
                                      )!.overtimeWeightedReviewable,
                                      value: _weightedOvertimeLabel(
                                        reportTotals['weighted_overtime_reviewable_minutes']
                                            as String,
                                      ),
                                      icon: Icons.more_time_outlined,
                                    ),
                                  if ((reportTotals['required_work_days']
                                              as int? ??
                                          0) >
                                      0) ...[
                                    _AttendanceMetric(
                                      label: _attendanceText(
                                        context,
                                        'العمل المطلوب',
                                        'Required work',
                                        'Travail requis',
                                      ),
                                      value: _minutesLabel(
                                        reportTotals['required_work_minutes']
                                                as int? ??
                                            0,
                                      ),
                                      icon: Icons.flag_outlined,
                                    ),
                                    _AttendanceMetric(
                                      label: _attendanceText(
                                        context,
                                        'الفرق عن المطلوب',
                                        'Difference from target',
                                        'Écart par rapport à la cible',
                                      ),
                                      value: _signedMinutesLabel(
                                        reportTotals['work_variance_minutes']
                                                as int? ??
                                            0,
                                      ),
                                      icon: Icons.compare_arrows_outlined,
                                    ),
                                  ],
                                  if (reportTotals['night_work_minutes'] is int)
                                    _AttendanceMetric(
                                      label: _attendanceText(
                                        context,
                                        'عمل ضمن النافذة الليلية',
                                        'Work in night window',
                                        'Travail dans la plage de nuit',
                                      ),
                                      value: _minutesLabel(
                                        reportTotals['night_work_minutes']
                                            as int,
                                      ),
                                      icon: Icons.nightlight_outlined,
                                    ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'استراحات مدفوعة',
                                      'Paid breaks',
                                      'Pauses payées',
                                    ),
                                    value: _minutesLabel(
                                      reportTotals['paid_break_minutes']
                                              as int? ??
                                          0,
                                    ),
                                    icon: Icons.free_breakfast_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'استراحات غير مدفوعة',
                                      'Unpaid breaks',
                                      'Pauses non payées',
                                    ),
                                    value: _minutesLabel(
                                      reportTotals['unpaid_break_minutes']
                                              as int? ??
                                          0,
                                    ),
                                    icon: Icons.coffee_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'تأخير بالدقائق',
                                      'Late',
                                      'Retard',
                                    ),
                                    value:
                                        '${reportTotals['late_minutes'] ?? 0}',
                                    icon: Icons.alarm_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'خروج مبكر بالدقائق',
                                      'Early departure',
                                      'Départ anticipé',
                                    ),
                                    value:
                                        '${reportTotals['left_early_minutes'] ?? 0}',
                                    icon: Icons.exit_to_app_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'عمل قابل للمراجعة',
                                      'Work time for review',
                                      'Temps de travail à réviser',
                                    ),
                                    value: _minutesLabel(
                                      reportTotals['overtime_reviewable_minutes']
                                              as int? ??
                                          (reportTotals['overtime_before_minutes']
                                                      as int? ??
                                                  0) +
                                              (reportTotals['overtime_after_minutes']
                                                      as int? ??
                                                  0),
                                    ),
                                    icon: Icons.more_time_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'عمل في يوم الراحة',
                                      'Work on weekly rest days',
                                      'Travail les jours de repos',
                                    ),
                                    value: _minutesLabel(
                                      reportTotals['day_off_work_minutes']
                                              as int? ??
                                          0,
                                    ),
                                    icon: Icons.weekend_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'عمل في عطل الشركة',
                                      'Work on company holidays',
                                      'Travail les jours fériés internes',
                                    ),
                                    value: _minutesLabel(
                                      reportTotals['company_holiday_work_minutes']
                                              as int? ??
                                          0,
                                    ),
                                    icon: Icons.event_busy_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'عمل في مراجع العطل العامة للمراجعة فقط',
                                      'Public-reference holiday work · review only',
                                      'Travail sur référence publique · révision seulement',
                                    ),
                                    value: _minutesLabel(
                                      reportTotals['public_reference_holiday_work_minutes']
                                              as int? ??
                                          0,
                                    ),
                                    icon: Icons.policy_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'بصمات ناقصة',
                                      'Missing punches',
                                      'Pointages manquants',
                                    ),
                                    value:
                                        '${reportTotals['missing_punches'] ?? 0}',
                                    icon: Icons.warning_amber_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'غياب مبرر',
                                      'Justified absence days',
                                      'Absences justifiées',
                                    ),
                                    value:
                                        '${reportTotals['justified_absence_days'] ?? 0}',
                                    icon: Icons.event_available_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'غياب غير مبرر',
                                      'Unjustified absence days',
                                      'Absences non justifiées',
                                    ),
                                    value:
                                        '${reportTotals['unjustified_absence_days'] ?? 0}',
                                    icon: Icons.event_busy_outlined,
                                  ),
                                  _AttendanceMetric(
                                    label: _attendanceText(
                                      context,
                                      'مكررة',
                                      'Duplicates',
                                      'Doublons',
                                    ),
                                    value:
                                        '${reportTotals['duplicate_count'] ?? 0}',
                                    icon: Icons.content_copy_outlined,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Card(
                                margin: EdgeInsets.zero,
                                color: Theme.of(
                                  context,
                                ).colorScheme.surfaceContainerLow,
                                child: Column(
                                  children: [
                                    for (
                                      var index = 0;
                                      index < reportDays.length;
                                      index++
                                    ) ...[
                                      if (index > 0) const Divider(height: 1),
                                      Builder(
                                        builder: (context) {
                                          final day =
                                              reportDays[index]
                                                  as Map<String, dynamic>;
                                          final start =
                                              day['start_time'] as String?;
                                          final end =
                                              day['end_time'] as String?;
                                          final rotationWeek =
                                              day['rotation_week'] as int?;
                                          final rotationCycleWeeks =
                                              day['rotation_cycle_weeks']
                                                  as int?;
                                          final rotationLabel =
                                              rotationWeek == null ||
                                                  rotationCycleWeeks == null
                                              ? ''
                                              : _attendanceText(
                                                  context,
                                                  ' · أسبوع الدورة $rotationWeek من $rotationCycleWeeks',
                                                  ' · Cycle week $rotationWeek of $rotationCycleWeeks',
                                                  ' · Semaine $rotationWeek sur $rotationCycleWeeks',
                                                );
                                          final scheduleSegments =
                                              day['schedule_segments'];
                                          final segmentRange =
                                              scheduleSegments is List
                                              ? scheduleSegments
                                                    .whereType<Map>()
                                                    .map((segment) {
                                                      final segmentStart =
                                                          segment['start_time']
                                                              as String? ??
                                                          '';
                                                      final segmentEnd =
                                                          segment['end_time']
                                                              as String? ??
                                                          '';
                                                      final nextDay =
                                                          segment['ends_next_day'] ==
                                                              true
                                                          ? ' +1'
                                                          : '';
                                                      return '$segmentStart–$segmentEnd$nextDay';
                                                    })
                                                    .join(' · ')
                                              : '';
                                          final schedule =
                                              start == null || end == null
                                              ? _reportStatusLabel(
                                                  day['status'] as String,
                                                )
                                              : '${day['schedule_name'] ?? ''} · ${segmentRange.isEmpty ? '$start–$end${day['ends_next_day'] == true ? ' +1' : ''}' : segmentRange}';
                                          final scheduleWithRotation =
                                              '$schedule$rotationLabel';
                                          final firstIn =
                                              day['first_in_local'] as String?;
                                          final lastOut =
                                              day['last_out_local'] as String?;
                                          final date = day['date'] as String;
                                          final holidayName = _holidayName({
                                            'name_ar': day['holiday_name_ar'],
                                            'name_en': day['holiday_name_en'],
                                            'name_fr': day['holiday_name_fr'],
                                          });
                                          final overtime = _overtimeRequests
                                              .where(
                                                (request) =>
                                                    request['work_date'] ==
                                                    date,
                                              )
                                              .firstOrNull;
                                          final potential =
                                              day['overtime_reviewable_minutes']
                                                  as int? ??
                                              (day['overtime_before_minutes']
                                                          as int? ??
                                                      0) +
                                                  (day['overtime_after_minutes']
                                                          as int? ??
                                                      0);
                                          final dayOffMinutes =
                                              day['day_off_work_minutes']
                                                  as int? ??
                                              0;
                                          final holidayWorkMinutes =
                                              day['company_holiday_work_minutes']
                                                  as int? ??
                                              0;
                                          final publicReferenceHolidayMinutes =
                                              day['public_reference_holiday_work_minutes']
                                                  as int? ??
                                              0;
                                          final canRequest =
                                              selectedReportRecord != null &&
                                              _employeeCanManage(selectedReportRecord) &&
                                              potential > 0 &&
                                              (day['status'] == 'scheduled' ||
                                                  day['status'] ==
                                                      'holiday_workday' ||
                                                  day['status'] == 'day_off' ||
                                                  day['status'] == 'holiday') &&
                                              (overtime == null ||
                                                  overtime['status'] ==
                                                      'rejected');
                                          return Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.stretch,
                                            children: [
                                              ListTile(
                                                title: Text(
                                                  '$date · ${_reportStatusLabel(day['status'] as String)}',
                                                ),
                                                subtitle: Wrap(
                                                  spacing: 14,
                                                  runSpacing: 4,
                                                  children: [
                                                    Text(scheduleWithRotation),
                                                    if (day['schedule_override_kind'] ==
                                                        'work')
                                                      Text(
                                                        AppLocalizations.of(
                                                          context,
                                                        )!.oneDayWorkApplied,
                                                      ),
                                                    if (day['schedule_override_kind'] ==
                                                        'rest')
                                                      Text(
                                                        AppLocalizations.of(
                                                          context,
                                                        )!.oneDayRestApplied,
                                                      ),
                                                    if (day['night_work_minutes']
                                                        is int)
                                                      Text(
                                                        _reportField(
                                                          'عمل ليلي',
                                                          'Night work',
                                                          'Travail de nuit',
                                                          _minutesLabel(
                                                            day['night_work_minutes']
                                                                as int,
                                                          ),
                                                        ),
                                                      ),
                                                    if (holidayName.isNotEmpty)
                                                      Text(
                                                        _reportField(
                                                          'عطلة',
                                                          'Holiday',
                                                          'Jour férié',
                                                          holidayName,
                                                        ),
                                                      ),
                                                    if (day['holiday_public_reference_present'] ==
                                                        true)
                                                      Text(
                                                        _reportField(
                                                          'مرجع عطلة عامة · للمراجعة فقط',
                                                          'Public-holiday reference · review only',
                                                          'Référence publique · révision seulement',
                                                          '${day['holiday_source_reference'] ?? ''}',
                                                        ),
                                                      ),
                                                    if (dayOffMinutes > 0 ||
                                                        holidayWorkMinutes > 0)
                                                      Text(
                                                        _reportField(
                                                          'عمل في يوم راحة أو عطلة للمراجعة',
                                                          'Rest day or holiday work for review',
                                                          'Travail de repos ou de jour férié à réviser',
                                                          _minutesLabel(
                                                            dayOffMinutes > 0
                                                                ? dayOffMinutes
                                                                : holidayWorkMinutes,
                                                          ),
                                                        ),
                                                      ),
                                                    if (publicReferenceHolidayMinutes >
                                                        0)
                                                      Text(
                                                        _reportField(
                                                          'عمل على مرجع عطلة عامة للمراجعة فقط',
                                                          'Public-reference holiday work · review only',
                                                          'Travail sur référence publique · révision seulement',
                                                          _minutesLabel(
                                                            publicReferenceHolidayMinutes,
                                                          ),
                                                        ),
                                                      ),
                                                    if (day['leave_type'] !=
                                                        null)
                                                      Text(
                                                        _reportField(
                                                          'إجازة معتمدة',
                                                          'Approved leave',
                                                          'Congé approuvé',
                                                          '${day['leave_type']}',
                                                        ),
                                                      ),
                                                    Text(
                                                      _reportField(
                                                        'الاستراحة',
                                                        'Breaks',
                                                        'Pauses',
                                                        '${_minutesLabel((day['paid_break_minutes'] as int? ?? 0) + (day['unpaid_break_minutes'] as int? ?? 0))} · ${day['break_policy'] == 'paid' ? _attendanceText(context, 'مدفوعة', 'paid', 'payée') : _attendanceText(context, 'غير مدفوعة', 'unpaid', 'non payée')}',
                                                      ),
                                                    ),
                                                    if (day['scheduled_breaks']
                                                            is List &&
                                                        (day['scheduled_breaks']
                                                                as List)
                                                            .isNotEmpty)
                                                      Text(
                                                        _reportField(
                                                          'الاستراحات المجدولة',
                                                          'Scheduled breaks',
                                                          'Pauses planifiées',
                                                          (day['scheduled_breaks']
                                                                  as List)
                                                              .whereType<Map>()
                                                              .map((
                                                                scheduledBreak,
                                                              ) {
                                                                final offset =
                                                                    scheduledBreak['start_after_minutes']
                                                                        as int? ??
                                                                    0;
                                                                final duration =
                                                                    scheduledBreak['duration_minutes']
                                                                        as int? ??
                                                                    0;
                                                                return _attendanceText(
                                                                  context,
                                                                  'بعد $offset د · $duration د',
                                                                  'After $offset min · $duration min',
                                                                  'Après $offset min · $duration min',
                                                                );
                                                              })
                                                              .join(' · '),
                                                        ),
                                                      ),
                                                    if (day['required_work_minutes']
                                                        is int)
                                                      Text(
                                                        _reportField(
                                                          'العمل المطلوب',
                                                          'Required work',
                                                          'Travail requis',
                                                          _minutesLabel(
                                                            day['required_work_minutes']
                                                                as int,
                                                          ),
                                                        ),
                                                      ),
                                                    if (day['work_variance_minutes']
                                                        is int)
                                                      Text(
                                                        _reportField(
                                                          'الفرق عن المطلوب',
                                                          'Difference from target',
                                                          'Écart par rapport à la cible',
                                                          _signedMinutesLabel(
                                                            day['work_variance_minutes']
                                                                as int,
                                                          ),
                                                        ),
                                                      ),
                                                    if ((day['before_shift_grace_minutes']
                                                                    as int? ??
                                                                0) >
                                                            0 ||
                                                        (day['after_shift_grace_minutes']
                                                                    as int? ??
                                                                0) >
                                                            0)
                                                      Text(
                                                        _reportField(
                                                          'سماحية قبل/بعد الدوام',
                                                          'Before/after shift grace',
                                                          'Tolérance avant/après',
                                                          '${day['before_shift_grace_minutes'] ?? 0} / ${day['after_shift_grace_minutes'] ?? 0} ${_attendanceText(context, 'د', 'min', 'min')}',
                                                        ),
                                                      ),
                                                    if ((day['overtime_before_minutes']
                                                                    as int? ??
                                                                0) >
                                                            0 ||
                                                        (day['overtime_after_minutes']
                                                                    as int? ??
                                                                0) >
                                                            0)
                                                      Text(
                                                        _reportField(
                                                          'عمل فعلي قبل/بعد وقت الدوام',
                                                          'Actual work before/after shift',
                                                          'Travail réel avant/après le service',
                                                          '${_minutesLabel(day['overtime_before_minutes'] as int? ?? 0)} / ${_minutesLabel(day['overtime_after_minutes'] as int? ?? 0)}',
                                                        ),
                                                      ),
                                                    if ((day['reviewable_overtime_before_minutes']
                                                                    as int? ??
                                                                0) >
                                                            0 ||
                                                        (day['reviewable_overtime_after_minutes']
                                                                    as int? ??
                                                                0) >
                                                            0)
                                                      Text(
                                                        _reportField(
                                                          'المتبقي للمراجعة بعد السماحية',
                                                          'Outside shift after grace',
                                                          'Hors horaire après tolérance',
                                                          '${_minutesLabel(day['reviewable_overtime_before_minutes'] as int? ?? 0)} / ${_minutesLabel(day['reviewable_overtime_after_minutes'] as int? ?? 0)}',
                                                        ),
                                                      ),
                                                    ..._overtimeDetails(day),
                                                    Text(
                                                      _reportField(
                                                        'عمل',
                                                        'Worked',
                                                        'Travaillé',
                                                        _minutesLabel(
                                                          day['worked_minutes']
                                                                  as int? ??
                                                              0,
                                                        ),
                                                      ),
                                                    ),
                                                    if ((day['rounding_interval_minutes']
                                                                as int? ??
                                                            0) >
                                                        0) ...[
                                                      Text(
                                                        _reportField(
                                                          'سياسة التقريب',
                                                          'Rounding policy',
                                                          'Politique d’arrondi',
                                                          '${day['rounding_interval_minutes']} ${_attendanceText(context, 'دقيقة', 'min', 'min')} · ${_roundingModeLabel(day['rounding_mode'])}',
                                                        ),
                                                      ),
                                                      Text(
                                                        _reportField(
                                                          'العمل الفعلي قبل التقريب',
                                                          'Raw worked',
                                                          'Travail réel',
                                                          _minutesLabel(
                                                            day['worked_minutes_raw']
                                                                    as int? ??
                                                                0,
                                                          ),
                                                        ),
                                                      ),
                                                      Text(
                                                        _reportField(
                                                          'تعديل التقريب',
                                                          'Rounding adjustment',
                                                          'Ajustement d’arrondi',
                                                          _signedMinutesLabel(
                                                            day['rounding_delta_minutes']
                                                                    as int? ??
                                                                0,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                    Text(
                                                      _reportField(
                                                        'تأخير',
                                                        'Late',
                                                        'Retard',
                                                        '${day['late_minutes'] ?? 0} ${_attendanceText(context, 'د', 'min', 'min')}',
                                                      ),
                                                    ),
                                                    Text(
                                                      _reportField(
                                                        'مبكر',
                                                        'Early',
                                                        'Anticipé',
                                                        '${day['left_early_minutes'] ?? 0} ${_attendanceText(context, 'د', 'min', 'min')}',
                                                      ),
                                                    ),
                                                    Text(
                                                      _reportField(
                                                        'ناقص',
                                                        'Missing',
                                                        'Manquant',
                                                        '${day['missing_punches'] ?? 0}',
                                                      ),
                                                    ),
                                                    if (firstIn != null)
                                                      Text(
                                                        '${_attendanceText(context, 'دخول', 'In', 'Entrée')} $firstIn',
                                                      ),
                                                    if (lastOut != null)
                                                      Text(
                                                        '${_attendanceText(context, 'خروج', 'Out', 'Sortie')} $lastOut',
                                                      ),
                                                  ],
                                                ),
                                              ),
                                              if (overtime != null)
                                                Padding(
                                                  padding:
                                                      const EdgeInsetsDirectional.fromSTEB(
                                                        16,
                                                        0,
                                                        16,
                                                        8,
                                                      ),
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        '${_overtimeStatusLabel(overtime['status'] as String)} · ${_attendanceText(context, 'مطلوب', 'Requested', 'Demandé')} ${overtime['requested_minutes']} ${_attendanceText(context, 'د', 'min', 'min')} · ${_attendanceText(context, 'المتاح حسب التقرير', 'Report shows', 'Rapport')} ${overtime['potential_minutes']} ${_attendanceText(context, 'د', 'min', 'min')}',
                                                      ),
                                                      const SizedBox(height: 4),
                                                      Text(
                                                        '${overtime['reason']}${overtime['decision_reason'] == null ? '' : '\n${_attendanceText(context, 'سبب القرار', 'Decision reason', 'Motif de décision')}: ${overtime['decision_reason']}'}',
                                                      ),
                                                      if (overtime['status'] ==
                                                          'approved')
                                                        Text(
                                                          '${_attendanceText(context, 'المعتمد', 'Approved', 'Approuvé')}: ${overtime['approved_minutes']} ${_attendanceText(context, 'د', 'min', 'min')}',
                                                        ),
                                                      ..._weightedOvertimeRequestDetails(
                                                        overtime,
                                                      ),
                                                      if (overtime['can_decide'] ==
                                                              true &&
                                                          _overtimeCanManage(overtime))
                                                        Align(
                                                          alignment:
                                                              AlignmentDirectional
                                                                  .centerStart,
                                                          child: TextButton.icon(
                                                            onPressed: _working
                                                                ? null
                                                                : () =>
                                                                      _decideOvertime(
                                                                        overtime,
                                                                      ),
                                                            icon: const Icon(
                                                              Icons
                                                                  .fact_check_outlined,
                                                            ),
                                                            label: Text(
                                                              _attendanceText(
                                                                context,
                                                                'مراجعة الطلب',
                                                                'Review request',
                                                                'Examiner la demande',
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              if (canRequest)
                                                Align(
                                                  alignment:
                                                      AlignmentDirectional
                                                          .centerStart,
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsetsDirectional.only(
                                                          start: 16,
                                                          bottom: 8,
                                                        ),
                                                    child: OutlinedButton.icon(
                                                      onPressed: _working
                                                          ? null
                                                          : () =>
                                                                _requestOvertime(
                                                                  day,
                                                                ),
                                                      icon: const Icon(
                                                        Icons
                                                            .more_time_outlined,
                                                      ),
                                                      label: Text(
                                                        _attendanceText(
                                                          context,
                                                          'طلب اعتماد الإضافي',
                                                          'Request hours review',
                                                          'Demander l’approbation',
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                            ],
                                          );
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  if (!_loading && _error == null && _canReadAnyAttendance)
                    _companyReportCard(),
                  if (_working) const LinearProgressIndicator(),
                  if (_error != null)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(_error!),
                      ),
                    ),
                  if (_error == null && !_canReadAnyAttendance && !_loading)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          _attendanceText(
                            context,
                            'لا تتوفر صلاحية عرض الحضور.',
                            'Attendance view is not permitted.',
                            'L’accès aux présences n’est pas autorisé.',
                          ),
                        ),
                      ),
                    ),
                  if (!_loading && _error == null && _canReadAnyAttendance) ...[
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _AttendanceMetric(
                          label: _attendanceText(
                            context,
                            'الحركات المحمّلة',
                            'Loaded movements',
                            'Mouvements chargés',
                          ),
                          value: '${_events.length}',
                          icon: Icons.punch_clock_outlined,
                        ),
                        _AttendanceMetric(
                          label: _attendanceText(
                            context,
                            'المكررة ضمن المحمّل',
                            'Duplicates in loaded rows',
                            'Doublons dans les lignes chargées',
                          ),
                          value: '$duplicates',
                          icon: Icons.content_copy_outlined,
                        ),
                        _AttendanceMetric(
                          label: _attendanceText(
                            context,
                            'غير المعيّنة المحمّلة',
                            'Loaded unmapped rows',
                            'Lignes non associées chargées',
                          ),
                          value: '$unmapped',
                          icon: Icons.person_search_outlined,
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (_canReadSensitive ||
                        _branches.any((branch) => branch.canReadAttendance))
                      _branchFilter(
                        key: 'attendance-unmapped-branch',
                        label: _attendanceText(
                          context,
                          'فرع الحركات غير المعيّنة',
                          'Unmapped queue branch',
                          'Branche des mouvements non associés',
                        ),
                        selected: _unmappedBranchId,
                        includeAll: _canReadSensitive,
                        onChanged: (value) {
                          setState(() {
                            _unmappedBranchId = value == null || value == 'all'
                                ? null
                                : value;
                            _unmapped = [];
                            _unmappedLoading = true;
                            _unmappedLoaded = false;
                            _unmappedPage = 1;
                            _unmappedTotal = 0;
                            _unmappedTotalPages = 0;
                          });
                          _loadUnmapped();
                        },
                      ),
                    if (_unmappedLoading && _unmapped.isEmpty)
                      _attendanceQueueStatus(
                        AppLocalizations.of(context)!.attendanceQueueLoading,
                        loading: true,
                      ),
                    if (!_unmappedLoading &&
                        _unmappedLoaded &&
                        _unmapped.isEmpty)
                      _attendanceQueueStatus(
                        AppLocalizations.of(context)!.unmappedQueueEmpty,
                      ),
                    if (_unmappedLoading && _unmapped.isNotEmpty)
                      const LinearProgressIndicator(),
                    if (_unmapped.isNotEmpty) ...[
                      Text(
                        _attendanceText(
                          context,
                          'حركات تنتظر ربطها بموظف',
                          'Movements awaiting employee assignment',
                          'Mouvements à associer à un employé',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (
                              var index = 0;
                              index < _unmapped.length;
                              index++
                            ) ...[
                              if (index > 0) const Divider(height: 1),
                              _UnmappedAttendanceTile(
                                event: _unmapped[index],
                                direction: _directionLabel(
                                  _unmapped[index]['direction'] as String,
                                ),
                                assignLabel: _attendanceText(
                                  context,
                                  'اختيار موظف',
                                  'Assign employee',
                                  'Associer un employé',
                                ),
                                onAssign: _unmapped[index]['can_assign'] == true &&
                                        _eventCanManage(_unmapped[index])
                                    ? () =>
                                          _assignUnmappedEvent(_unmapped[index])
                                    : null,
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (_unmappedTotalPages > 1)
                        Wrap(
                          spacing: 8,
                          children: [
                            Text(
                              AppLocalizations.of(
                                context,
                              )!.attendanceQueuePage(
                                _unmappedTotal,
                                _unmappedPage,
                                _unmappedTotalPages,
                              ),
                            ),
                            OutlinedButton(
                              onPressed:
                                  _unmappedLoading || _unmappedPage <= 1
                                  ? null
                                  : () => _loadUnmapped(page: _unmappedPage - 1),
                              child: Text(
                                AppLocalizations.of(
                                  context,
                                )!.attendancePreviousPage,
                              ),
                            ),
                            OutlinedButton(
                              onPressed: _unmappedLoading ||
                                      _unmappedPage >= _unmappedTotalPages
                                  ? null
                                  : () => _loadUnmapped(page: _unmappedPage + 1),
                              child: Text(
                                AppLocalizations.of(
                                  context,
                                )!.attendanceNextPage,
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 18),
                    ],
                    if (_canReadSensitive ||
                        _branches.any((branch) => branch.canReadAttendance))
                      _branchFilter(
                        key: 'attendance-corrections-branch',
                        label: _attendanceText(
                          context,
                          'فرع طلبات التصحيح',
                          'Correction queue branch',
                          'Branche des demandes de correction',
                        ),
                        selected: _correctionsBranchId,
                        includeAll: _canReadSensitive,
                        onChanged: (value) {
                          setState(() {
                            _correctionsBranchId = value == null || value == 'all'
                                ? null
                                : value;
                            _corrections = [];
                            _correctionsLoading = true;
                            _correctionsLoaded = false;
                            _correctionsPage = 1;
                            _correctionsTotal = 0;
                            _correctionsTotalPages = 0;
                          });
                          _loadCorrections();
                        },
                      ),
                    if (_correctionsLoading && _corrections.isEmpty)
                      _attendanceQueueStatus(
                        AppLocalizations.of(context)!.attendanceQueueLoading,
                        loading: true,
                      ),
                    if (!_correctionsLoading &&
                        _correctionsLoaded &&
                        _corrections.isEmpty)
                      _attendanceQueueStatus(
                        AppLocalizations.of(context)!.correctionQueueEmpty,
                      ),
                    if (_correctionsLoading && _corrections.isNotEmpty)
                      const LinearProgressIndicator(),
                    if (_corrections.isNotEmpty) ...[
                      Text(
                        _attendanceText(
                          context,
                          'طلبات التصحيح',
                          'Correction requests',
                          'Demandes de correction',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (
                              var index = 0;
                              index < _corrections.length;
                              index++
                            ) ...[
                              if (index > 0) const Divider(height: 1),
                              _AttendanceCorrectionTile(
                                correction: _corrections[index],
                                directionLabel: _directionLabel,
                                statusLabel: _correctionStatusLabel(
                                  _corrections[index]['status'] as String,
                                ),
                                approveLabel: _attendanceText(
                                  context,
                                  'اعتماد',
                                  'Approve',
                                  'Approuver',
                                ),
                                rejectLabel: _attendanceText(
                                  context,
                                  'رفض',
                                  'Reject',
                                  'Rejeter',
                                ),
                                unknownEmployee: _attendanceText(
                                  context,
                                  'موظف غير معيّن',
                                  'Unmapped employee',
                                  'Employé non associé',
                                ),
                                onApprove:
                                    _corrections[index]['can_decide'] == true
                                    ? () => _decideCorrection(
                                        _corrections[index],
                                        'approved',
                                      )
                                    : null,
                                onReject:
                                    _corrections[index]['can_decide'] == true
                                    ? () => _decideCorrection(
                                        _corrections[index],
                                        'rejected',
                                      )
                                    : null,
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (_correctionsTotalPages > 1)
                        Wrap(
                          spacing: 8,
                          children: [
                            Text(
                              AppLocalizations.of(
                                context,
                              )!.attendanceQueuePage(
                                _correctionsTotal,
                                _correctionsPage,
                                _correctionsTotalPages,
                              ),
                            ),
                            OutlinedButton(
                              onPressed:
                                  _correctionsLoading || _correctionsPage <= 1
                                  ? null
                                  : () => _loadCorrections(page: _correctionsPage - 1),
                              child: Text(
                                AppLocalizations.of(
                                  context,
                                )!.attendancePreviousPage,
                              ),
                            ),
                            OutlinedButton(
                              onPressed: _correctionsLoading ||
                                      _correctionsPage >= _correctionsTotalPages
                                  ? null
                                  : () => _loadCorrections(page: _correctionsPage + 1),
                              child: Text(
                                AppLocalizations.of(
                                  context,
                                )!.attendanceNextPage,
                              ),
                            ),
                          ],
                        ),
                      const SizedBox(height: 18),
                    ],
                    if (_canReadSensitive && (_periods.isNotEmpty || _canManage)) ...[
                      Text(
                        _attendanceText(
                          context,
                          'فترات الحضور',
                          'Attendance periods',
                          'Périodes de présence',
                        ),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: _periods.isEmpty
                            ? Padding(
                                padding: const EdgeInsets.all(16),
                                child: Text(
                                  _attendanceText(
                                    context,
                                    'ما في فترات منشأة بعد.',
                                    'No periods have been created yet.',
                                    'Aucune période créée pour le moment.',
                                  ),
                                ),
                              )
                            : Column(
                                children: [
                                  for (
                                    var index = 0;
                                    index < _periods.length;
                                    index++
                                  ) ...[
                                    if (index > 0) const Divider(height: 1),
                                    _AttendancePeriodTile(
                                      period: _periods[index],
                                      statusLabel: _periodStatusLabel(
                                        _periods[index]['status'] as String,
                                      ),
                                      actionLabels: {
                                        for (final event in _periodActions(
                                          _periods[index],
                                        ))
                                          event: _periodEventLabel(event),
                                      },
                                      onAction: (event) =>
                                          _changePeriod(_periods[index], event),
                                    ),
                                  ],
                                ],
                              ),
                      ),
                      const SizedBox(height: 18),
                    ],
                    if (_eventsPageError != null && _events.isEmpty)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(22),
                          child: Text(_eventsPageError!),
                        ),
                      )
                    else if (_events.isEmpty)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(22),
                          child: Text(
                            _attendanceText(
                              context,
                              'ما في حركات ضمن الفترة المحددة.',
                              'No movements in the selected period.',
                              'Aucun mouvement pour la période sélectionnée.',
                            ),
                          ),
                        ),
                      )
                    else
                      Card(
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            for (
                              var index = 0;
                              index < _events.length;
                              index++
                            ) ...[
                              if (index > 0) const Divider(height: 1),
                              _AttendanceEventTile(
                                event: _events[index],
                                direction: _directionLabel(
                                  _events[index]['direction'] as String,
                                ),
                                unknownEmployee: _attendanceText(
                                  context,
                                  'موظف غير معيّن',
                                  'Unmapped employee',
                                  'Employé non associé',
                                ),
                                duplicate: _attendanceText(
                                  context,
                                  'مكررة',
                                  'Duplicate',
                                  'Doublon',
                                ),
                                corrected: _attendanceText(
                                  context,
                                  'مصححة بموافقة',
                                  'Corrected with approval',
                                  'Corrigée et approuvée',
                                ),
                                assignedLabel: _attendanceText(
                                  context,
                                  'تم ربطها',
                                  'Assigned',
                                  'Associée',
                                ),
                                correctLabel: _attendanceText(
                                  context,
                                  'طلب تصحيح',
                                  'Request correction',
                                  'Demander une correction',
                                ),
                                onCorrect: _eventCanManage(_events[index])
                                    ? () => _correctEvent(_events[index])
                                    : null,
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (_eventsPageError != null && _events.isNotEmpty)
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(_eventsPageError!),
                        ),
                      ),
                    if (_eventsHasMore &&
                        _eventsNextOffset != null &&
                        _eventsNextOffset! <= _attendancePunchMaxOffset)
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: _eventsPageLoading || _loading || _working
                              ? null
                              : _loadMorePunchEvents,
                          icon: _eventsPageLoading
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Icon(
                                  _eventsPageError == null
                                      ? Icons.expand_more
                                      : Icons.refresh,
                                ),
                          label: Text(
                            _eventsPageLoading
                                ? _attendanceText(
                                    context,
                                    'جارٍ تحميل المزيد',
                                    'Loading more',
                                    'Chargement en cours',
                                  )
                                : _eventsPageError == null
                                ? _attendanceText(
                                    context,
                                    'تحميل المزيد',
                                    'Load more',
                                    'Charger plus',
                                  )
                                : _attendanceText(
                                    context,
                                    'إعادة المحاولة',
                                    'Retry',
                                    'Réessayer',
                                  ),
                          ),
                        ),
                      ),
                    if (_eventsHasMore &&
                        _eventsNextOffset != null &&
                        _eventsNextOffset! > _attendancePunchMaxOffset)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(top: 8),
                        child: Text(
                          _attendanceText(
                            context,
                            'بلغ سجل الحركات حد التصفح. ضيّق الفترة لعرض سجلات أقدم.',
                            'This history reached the paging limit. Narrow the date range to view earlier records.',
                            'Cette période a atteint la limite de navigation. Réduisez la période pour consulter des archives plus anciennes.',
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _AttendanceMetric extends StatelessWidget {
  const _AttendanceMetric({
    required this.label,
    required this.value,
    required this.icon,
  });
  final String label, value;
  final IconData icon;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 210,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Icon(icon),
            const SizedBox(width: 12),
            Expanded(child: Text(label)),
            Text(value, style: Theme.of(context).textTheme.titleLarge),
          ],
        ),
      ),
    ),
  );
}

class _UnmappedAttendanceTile extends StatelessWidget {
  const _UnmappedAttendanceTile({
    required this.event,
    required this.direction,
    required this.assignLabel,
    required this.onAssign,
  });

  final Map<String, dynamic> event;
  final String direction, assignLabel;
  final VoidCallback? onAssign;

  @override
  Widget build(BuildContext context) {
    final at = DateTime.parse(event['occurred_at'] as String).toLocal();
    final date = MaterialLocalizations.of(context).formatMediumDate(at);
    final time = MaterialLocalizations.of(
      context,
    ).formatTimeOfDay(TimeOfDay.fromDateTime(at));
    final code = event['employee_code'] as String? ?? '?';
    final source = (event['source'] as String).toUpperCase();
    return ListTile(
      leading: const CircleAvatar(child: Icon(Icons.person_search_outlined)),
      title: Text('$code · $direction'),
      subtitle: Text('$date · $time · $source'),
      trailing: onAssign == null
          ? null
          : IconButton(
              tooltip: assignLabel,
              onPressed: onAssign,
              icon: const Icon(Icons.person_add_alt_1_outlined),
            ),
    );
  }
}

final class _AssignmentValue {
  const _AssignmentValue({required this.employeeId, required this.reason});
  final String employeeId, reason;
}

class _AttendanceAssignmentDialog extends StatefulWidget {
  const _AttendanceAssignmentDialog({
    required this.employees,
    required this.event,
  });

  final List<EmployeeRecord> employees;
  final Map<String, dynamic> event;

  @override
  State<_AttendanceAssignmentDialog> createState() =>
      _AttendanceAssignmentDialogState();
}

class _AttendanceAssignmentDialogState
    extends State<_AttendanceAssignmentDialog> {
  late final TextEditingController _reason;
  String? _employeeId;

  @override
  void initState() {
    super.initState();
    _reason = TextEditingController();
    _employeeId = widget.employees.firstOrNull?.id;
  }

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final at = DateTime.parse(widget.event['occurred_at'] as String).toLocal();
    final code = widget.event['employee_code'] as String? ?? '?';
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'ربط حركة بموظف',
          'Assign movement to employee',
          'Associer le mouvement à un employé',
        ),
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('$code · ${_dateOnly(at)} · ${widget.event['source']}'),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                key: const ValueKey('attendance-assignment-employee'),
                initialValue: _employeeId,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'الموظف',
                    'Employee',
                    'Employé',
                  ),
                ),
                items: [
                  for (final employee in widget.employees)
                    DropdownMenuItem(
                      value: employee.id,
                      child: Text(employee.employeeNo),
                    ),
                ],
                onChanged: (value) => setState(() => _employeeId = value),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _reason,
                maxLength: 500,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'سبب الربط *',
                    'Assignment reason *',
                    'Motif de l’association *',
                  ),
                ),
                onChanged: (_) => setState(() {}),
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
          onPressed: _employeeId == null || _reason.text.trim().isEmpty
              ? null
              : () => Navigator.pop(
                  context,
                  _AssignmentValue(
                    employeeId: _employeeId!,
                    reason: _reason.text.trim(),
                  ),
                ),
          child: Text(
            _attendanceText(context, 'تأكيد الربط', 'Assign', 'Associer'),
          ),
        ),
      ],
    );
  }
}

class _AttendanceEventTile extends StatelessWidget {
  const _AttendanceEventTile({
    required this.event,
    required this.direction,
    required this.unknownEmployee,
    required this.duplicate,
    required this.corrected,
    required this.assignedLabel,
    required this.correctLabel,
    this.onCorrect,
  });
  final Map<String, dynamic> event;
  final String direction,
      unknownEmployee,
      duplicate,
      corrected,
      assignedLabel,
      correctLabel;
  final VoidCallback? onCorrect;
  @override
  Widget build(BuildContext context) {
    final at = DateTime.parse(event['occurred_at'] as String).toLocal();
    final employee =
        event['employee_no'] as String? ??
        event['employee_code'] as String? ??
        unknownEmployee;
    final time = MaterialLocalizations.of(context).formatMediumDate(at);
    final clock = MaterialLocalizations.of(
      context,
    ).formatTimeOfDay(TimeOfDay.fromDateTime(at));
    final source = event['source'] as String;
    return ListTile(
      leading: CircleAvatar(
        child: Icon(
          event['duplicate'] == true ? Icons.content_copy : Icons.schedule,
        ),
      ),
      title: Text('$employee · $direction'),
      subtitle: Text('$time · $clock · ${source.toUpperCase()}'),
      trailing: Wrap(
        spacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (event['corrected'] == true) Chip(label: Text(corrected)),
          if (event['assigned'] == true) Chip(label: Text(assignedLabel)),
          if (event['duplicate'] == true) Chip(label: Text(duplicate)),
          if (onCorrect != null)
            IconButton(
              tooltip: correctLabel,
              onPressed: onCorrect,
              icon: const Icon(Icons.edit_note_outlined),
            ),
        ],
      ),
    );
  }
}

class _AttendanceCorrectionTile extends StatelessWidget {
  const _AttendanceCorrectionTile({
    required this.correction,
    required this.directionLabel,
    required this.statusLabel,
    required this.approveLabel,
    required this.rejectLabel,
    required this.unknownEmployee,
    required this.onApprove,
    required this.onReject,
  });
  final Map<String, dynamic> correction;
  final String statusLabel, approveLabel, rejectLabel, unknownEmployee;
  final String Function(String) directionLabel;
  final VoidCallback? onApprove, onReject;

  @override
  Widget build(BuildContext context) {
    final employee = correction['employee_no'] as String? ?? unknownEmployee;
    final from = DateTime.parse(correction['previous_at'] as String).toLocal();
    final to = DateTime.parse(correction['proposed_at'] as String).toLocal();
    final changed =
        '${_dateOnly(from)} ${TimeOfDay.fromDateTime(from).format(context)} ${directionLabel(correction['previous_direction'] as String)} '
        '→ ${_dateOnly(to)} ${TimeOfDay.fromDateTime(to).format(context)} ${directionLabel(correction['proposed_direction'] as String)}';
    return ListTile(
      leading: const CircleAvatar(child: Icon(Icons.edit_note_outlined)),
      title: Text('$employee · $statusLabel'),
      subtitle: Text('$changed\n${correction['reason']}'),
      isThreeLine: true,
      trailing: correction['can_decide'] == true &&
              (onApprove != null || onReject != null)
          ? Wrap(
              children: [
                if (onApprove != null)
                  IconButton(
                    tooltip: approveLabel,
                    onPressed: onApprove,
                    icon: const Icon(Icons.check_circle_outline),
                  ),
                if (onReject != null)
                  IconButton(
                    tooltip: rejectLabel,
                    onPressed: onReject,
                    icon: const Icon(Icons.cancel_outlined),
                  ),
              ],
            )
          : Chip(label: Text(statusLabel)),
    );
  }
}

class _AttendancePeriodTile extends StatelessWidget {
  const _AttendancePeriodTile({
    required this.period,
    required this.statusLabel,
    required this.actionLabels,
    required this.onAction,
  });
  final Map<String, dynamic> period;
  final String statusLabel;
  final Map<String, String> actionLabels;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const CircleAvatar(child: Icon(Icons.calendar_month_outlined)),
    title: Text('${period['starts_on']} — ${period['ends_on']}'),
    subtitle: Text(statusLabel),
    trailing: actionLabels.isEmpty
        ? Chip(label: Text(statusLabel))
        : Wrap(
            spacing: 6,
            children: [
              for (final entry in actionLabels.entries)
                OutlinedButton(
                  onPressed: () => onAction(entry.key),
                  child: Text(entry.value),
                ),
            ],
          ),
  );
}

class _AttendanceReasonDialog extends StatefulWidget {
  const _AttendanceReasonDialog({required this.title, this.required = true});
  final String title;
  final bool required;
  @override
  State<_AttendanceReasonDialog> createState() =>
      _AttendanceReasonDialogState();
}

class _AttendanceReasonDialogState extends State<_AttendanceReasonDialog> {
  final _reason = TextEditingController();
  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _reason,
      onChanged: (_) => setState(() {}),
      maxLength: 1000,
      minLines: 2,
      maxLines: 5,
      decoration: InputDecoration(
        labelText: _attendanceText(
          context,
          'السبب أو الملاحظة',
          'Reason or note',
          'Motif ou note',
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(_attendanceText(context, 'إلغاء', 'Cancel', 'Annuler')),
      ),
      FilledButton(
        onPressed: widget.required && _reason.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _reason.text.trim()),
        child: Text(_attendanceText(context, 'تأكيد', 'Confirm', 'Confirmer')),
      ),
    ],
  );
}

class _CorrectionValue {
  const _CorrectionValue({
    required this.proposedAt,
    required this.direction,
    required this.reason,
  });
  final String proposedAt, direction, reason;
}

class _AttendanceCorrectionDialog extends StatefulWidget {
  const _AttendanceCorrectionDialog({
    required this.event,
    required this.directionLabels,
  });
  final Map<String, dynamic> event;
  final Map<String, String> directionLabels;
  @override
  State<_AttendanceCorrectionDialog> createState() =>
      _AttendanceCorrectionDialogState();
}

class _AttendanceCorrectionDialogState
    extends State<_AttendanceCorrectionDialog> {
  late final TextEditingController _at;
  final _reason = TextEditingController();
  late String _direction;
  @override
  void initState() {
    super.initState();
    _at = TextEditingController(
      text: _localTimestamp(
        DateTime.parse(widget.event['occurred_at'] as String).toLocal(),
      ),
    );
    _direction = widget.event['direction'] as String;
  }

  @override
  void dispose() {
    _at.dispose();
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final timestampValid =
        RegExp(
          r'^\d{4}-\d{2}-\d{2}T.+(?:Z|[+-]\d{2}:\d{2})$',
        ).hasMatch(_at.text.trim()) &&
        DateTime.tryParse(_at.text.trim()) != null;
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'طلب تصحيح منفصل',
          'Request a separate correction',
          'Demander une correction séparée',
        ),
      ),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _attendanceText(
                context,
                'الحركة الأصلية ستبقى محفوظة. غيّر القيمة المقترحة واكتب السبب.',
                'The original movement will be preserved. Enter the proposed value and reason.',
                'Le mouvement original sera conservé. Saisissez la valeur proposée et le motif.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('attendance-correction-timestamp'),
              controller: _at,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'التاريخ والوقت مع المنطقة الزمنية',
                  'Timestamp with UTC offset',
                  'Horodatage avec décalage UTC',
                ),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const ValueKey('attendance-correction-direction'),
              initialValue: _direction,
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'نوع الحركة',
                  'Movement type',
                  'Type de mouvement',
                ),
              ),
              items: [
                for (final key in [
                  'in',
                  'out',
                  'break_start',
                  'break_end',
                  'unknown',
                ])
                  DropdownMenuItem(
                    value: key,
                    child: Text(widget.directionLabels[key] ?? key),
                  ),
              ],
              onChanged: (value) =>
                  setState(() => _direction = value ?? 'unknown'),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('attendance-correction-reason'),
              controller: _reason,
              onChanged: (_) => setState(() {}),
              maxLength: 1000,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'سبب التصحيح',
                  'Correction reason',
                  'Motif de correction',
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
        FilledButton(
          key: const ValueKey('attendance-correction-submit'),
          onPressed: timestampValid && _reason.text.trim().isNotEmpty
              ? () => Navigator.pop(
                  context,
                  _CorrectionValue(
                    proposedAt: DateTime.parse(
                      _at.text.trim(),
                    ).toUtc().toIso8601String(),
                    direction: _direction,
                    reason: _reason.text.trim(),
                  ),
                )
              : null,
          child: Text(
            _attendanceText(
              context,
              'إرسال للمراجعة',
              'Submit for review',
              'Soumettre pour examen',
            ),
          ),
        ),
      ],
    );
  }
}

class _PeriodValue {
  const _PeriodValue(this.startsOn, this.endsOn);
  final String startsOn, endsOn;
}

class _AttendancePeriodDialog extends StatefulWidget {
  const _AttendancePeriodDialog({required this.startsOn, required this.endsOn});
  final String startsOn, endsOn;
  @override
  State<_AttendancePeriodDialog> createState() =>
      _AttendancePeriodDialogState();
}

class _AttendancePeriodDialogState extends State<_AttendancePeriodDialog> {
  late final TextEditingController _starts;
  late final TextEditingController _ends;
  @override
  void initState() {
    super.initState();
    _starts = TextEditingController(text: widget.startsOn);
    _ends = TextEditingController(text: widget.endsOn);
  }

  @override
  void dispose() {
    _starts.dispose();
    _ends.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final valid =
        DateTime.tryParse(_starts.text)?.toIso8601String().substring(0, 10) ==
            _starts.text &&
        DateTime.tryParse(_ends.text)?.toIso8601String().substring(0, 10) ==
            _ends.text &&
        _starts.text.compareTo(_ends.text) <= 0;
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'إنشاء فترة حضور',
          'Create attendance period',
          'Créer une période',
        ),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _starts,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'من YYYY-MM-DD',
                  'From YYYY-MM-DD',
                  'Du AAAA-MM-JJ',
                ),
              ),
            ),
            TextField(
              controller: _ends,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'إلى YYYY-MM-DD',
                  'To YYYY-MM-DD',
                  'Au AAAA-MM-JJ',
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
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(
                  context,
                  _PeriodValue(_starts.text.trim(), _ends.text.trim()),
                )
              : null,
          child: Text(_attendanceText(context, 'إنشاء', 'Create', 'Créer')),
        ),
      ],
    );
  }
}

class _ManualPunchValue {
  const _ManualPunchValue({
    required this.employee,
    required this.at,
    required this.direction,
    required this.reason,
  });
  final EmployeeRecord employee;
  final DateTime at;
  final String direction, reason;
}

class _ManualPunchDialog extends StatefulWidget {
  const _ManualPunchDialog({required this.employees});
  final List<EmployeeRecord> employees;
  @override
  State<_ManualPunchDialog> createState() => _ManualPunchDialogState();
}

class _ManualPunchDialogState extends State<_ManualPunchDialog> {
  EmployeeRecord? _employee;
  final _reason = TextEditingController();
  DateTime _at = DateTime.now();
  String _direction = 'in';

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _attendanceText(
        context,
        'تسجيل حركة حضور',
        'Record attendance movement',
        'Enregistrer un mouvement',
      ),
    ),
    content: SizedBox(
      width: 440,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<EmployeeRecord>(
            initialValue: _employee,
            decoration: InputDecoration(
              labelText: _attendanceText(
                context,
                'الموظف',
                'Employee',
                'Employé',
              ),
            ),
            items: [
              for (final employee in widget.employees)
                DropdownMenuItem(
                  value: employee,
                  child: Text(
                    '${employee.employeeNo} · ${employee.personal?['name_ar'] ?? ''}',
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _employee = value),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _direction,
            decoration: InputDecoration(
              labelText: _attendanceText(
                context,
                'نوع الحركة',
                'Movement type',
                'Type de mouvement',
              ),
            ),
            items: [
              for (final entry in {
                'in': 'دخول',
                'out': 'خروج',
                'break_start': 'بدء استراحة',
                'break_end': 'نهاية استراحة',
              }.entries)
                DropdownMenuItem(
                  value: entry.key,
                  child: Text(
                    _attendanceText(
                      context,
                      entry.value,
                      {
                        'in': 'In',
                        'out': 'Out',
                        'break_start': 'Break start',
                        'break_end': 'Break end',
                      }[entry.key]!,
                      {
                        'in': 'Entrée',
                        'out': 'Sortie',
                        'break_start': 'Début de pause',
                        'break_end': 'Fin de pause',
                      }[entry.key]!,
                    ),
                  ),
                ),
            ],
            onChanged: (value) => setState(() => _direction = value ?? 'in'),
          ),
          const SizedBox(height: 12),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(_localTimestamp(_at)),
            trailing: IconButton(
              icon: const Icon(Icons.edit_calendar_outlined),
              onPressed: _pickDate,
            ),
          ),
          TextField(
            controller: _reason,
            onChanged: (_) => setState(() {}),
            maxLength: 500,
            decoration: InputDecoration(
              labelText: _attendanceText(context, 'السبب', 'Reason', 'Motif'),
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
      FilledButton(
        onPressed: _employee == null || _reason.text.trim().isEmpty
            ? null
            : () => Navigator.pop(
                context,
                _ManualPunchValue(
                  employee: _employee!,
                  at: _at,
                  direction: _direction,
                  reason: _reason.text.trim(),
                ),
              ),
        child: Text(_attendanceText(context, 'تسجيل', 'Record', 'Enregistrer')),
      ),
    ],
  );

  Future<void> _pickDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _at,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (date == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_at),
    );
    if (time == null || !mounted) return;
    setState(
      () => _at = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      ),
    );
  }
}

class _OvertimeRequestValue {
  const _OvertimeRequestValue(this.minutes, this.reason);
  final int minutes;
  final String reason;
}

class _OvertimeRequestDialog extends StatefulWidget {
  const _OvertimeRequestDialog({required this.maximum});
  final int maximum;

  @override
  State<_OvertimeRequestDialog> createState() => _OvertimeRequestDialogState();
}

class _OvertimeRequestDialogState extends State<_OvertimeRequestDialog> {
  late final TextEditingController _minutes;
  final _reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    _minutes = TextEditingController(text: '${widget.maximum}');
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
    final valid =
        minutes != null &&
        minutes > 0 &&
        minutes <= widget.maximum &&
        _reason.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'إرسال ساعات العمل للمراجعة',
          'Submit work hours for review',
          'Envoyer les heures de travail pour révision',
        ),
      ),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _attendanceText(
                context,
                'الأعلى وفق تقرير الحضور: ${widget.maximum} دقيقة. هذا طلب مراجعة ولا يغيّر الراتب تلقائياً.',
                'The attendance report shows up to ${widget.maximum} minutes. This submits a review request and does not change payroll.',
                'Le rapport indique jusqu’à ${widget.maximum} minutes. Cette demande sera examinée et ne modifie pas automatiquement la paie.',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('overtime-request-minutes'),
              controller: _minutes,
              onChanged: (_) => setState(() {}),
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'الدقائق المطلوبة',
                  'Minutes requested',
                  'Minutes demandées',
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('overtime-request-reason'),
              controller: _reason,
              onChanged: (_) => setState(() {}),
              maxLength: 1000,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'سبب الطلب',
                  'Request reason',
                  'Motif de la demande',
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
        FilledButton(
          key: const ValueKey('overtime-request-submit'),
          onPressed: valid
              ? () => Navigator.pop(
                  context,
                  _OvertimeRequestValue(minutes, _reason.text.trim()),
                )
              : null,
          child: Text(_attendanceText(context, 'إرسال', 'Submit', 'Envoyer')),
        ),
      ],
    );
  }
}

class _AttendanceNightWindowDraft {
  const _AttendanceNightWindowDraft({
    required this.effectiveFrom,
    required this.startTime,
    required this.endTime,
  });
  final String effectiveFrom, startTime, endTime;
}

class _AttendanceNightWindowDialog extends StatefulWidget {
  const _AttendanceNightWindowDialog();

  @override
  State<_AttendanceNightWindowDialog> createState() =>
      _AttendanceNightWindowDialogState();
}

class _AttendanceNightWindowDialogState
    extends State<_AttendanceNightWindowDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _effectiveFrom = TextEditingController(
    text: _dateOnly(DateTime.now()),
  );
  final _startTime = TextEditingController(text: '22:00');
  final _endTime = TextEditingController(text: '06:00');

  @override
  void dispose() {
    _effectiveFrom.dispose();
    _startTime.dispose();
    _endTime.dispose();
    super.dispose();
  }

  Future<void> _pickEffectiveDate() async {
    final initial = DateTime.tryParse(_effectiveFrom.text) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) {
      setState(() => _effectiveFrom.text = _dateOnly(picked));
    }
  }

  String? _validTime(String? value) {
    final text = value?.trim() ?? '';
    return RegExp(r'^(?:[01]\d|2[0-3]):[0-5]\d$').hasMatch(text)
        ? null
        : _attendanceText(
            context,
            'أدخل الوقت بصيغة HH:MM.',
            'Enter a valid HH:MM time.',
            'Saisissez une heure valide au format HH:MM.',
          );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _attendanceText(
        context,
        'إعداد نافذة العمل الليلي',
        'Configure night-work window',
        'Configurer la plage de nuit',
      ),
    ),
    content: SizedBox(
      width: 420,
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              key: const ValueKey('attendance-night-window-effective'),
              controller: _effectiveFrom,
              validator: (value) {
                final date = value?.trim() ?? '';
                final parsed = DateTime.tryParse(date);
                return !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
                        parsed == null ||
                        _dateOnly(parsed) != date
                    ? _attendanceText(
                        context,
                        'أدخل تاريخاً صحيحاً YYYY-MM-DD.',
                        'Enter a valid YYYY-MM-DD date.',
                        'Saisissez une date valide AAAA-MM-JJ.',
                      )
                    : null;
              },
              decoration: InputDecoration(
                labelText: _attendanceText(
                  context,
                  'ساري من',
                  'Effective from',
                  'En vigueur le',
                ),
                suffixIcon: IconButton(
                  onPressed: _pickEffectiveDate,
                  icon: const Icon(Icons.calendar_month),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TextFormField(
                    key: const ValueKey('attendance-night-window-start'),
                    controller: _startTime,
                    validator: _validTime,
                    decoration: InputDecoration(
                      labelText: _attendanceText(
                        context,
                        'من HH:MM',
                        'Start HH:MM',
                        'Début HH:MM',
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextFormField(
                    key: const ValueKey('attendance-night-window-end'),
                    controller: _endTime,
                    validator: (value) {
                      final invalid = _validTime(value);
                      if (invalid != null) return invalid;
                      return value?.trim() == _startTime.text.trim()
                          ? _attendanceText(
                              context,
                              'يجب أن يختلف وقت النهاية عن البداية.',
                              'End time must differ from start time.',
                              'L’heure de fin doit différer de l’heure de début.',
                            )
                          : null;
                    },
                    decoration: InputDecoration(
                      labelText: _attendanceText(
                        context,
                        'إلى HH:MM',
                        'End HH:MM',
                        'Fin HH:MM',
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              _attendanceText(
                context,
                'إذا كانت النهاية أبكر من البداية، تمتد النافذة إلى اليوم التالي. الإعداد لا يحدد بدل ساعات أو حكماً قانونياً.',
                'If the end is earlier than the start, the window continues into the next day. This setting does not define a pay rate or legal rule.',
                'Si la fin est antérieure au début, la plage se poursuit le lendemain. Ce réglage ne définit aucun taux ni règle légale.',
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
        key: const ValueKey('attendance-night-window-save'),
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          Navigator.pop(
            context,
            _AttendanceNightWindowDraft(
              effectiveFrom: _effectiveFrom.text.trim(),
              startTime: _startTime.text.trim(),
              endTime: _endTime.text.trim(),
            ),
          );
        },
        child: Text(_attendanceText(context, 'حفظ', 'Save', 'Enregistrer')),
      ),
    ],
  );
}

class _AttendanceHolidayDraft {
  const _AttendanceHolidayDraft({
    required this.date,
    required this.nameAr,
    required this.nameEn,
    required this.nameFr,
    required this.workRequired,
    required this.holidayScope,
    required this.sourceReference,
    required this.publicSourceScope,
    required this.publicDateStatus,
  });
  final String date, nameAr, nameEn, nameFr;
  final bool workRequired;
  final String holidayScope,
      sourceReference,
      publicSourceScope,
      publicDateStatus;
}

class _AttendanceHolidayDialog extends StatefulWidget {
  const _AttendanceHolidayDialog();

  @override
  State<_AttendanceHolidayDialog> createState() =>
      _AttendanceHolidayDialogState();
}

class _AttendanceHolidayDialogState extends State<_AttendanceHolidayDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _date = TextEditingController(
    text: _dateOnly(DateTime.now()),
  );
  final _nameAr = TextEditingController();
  final _nameEn = TextEditingController();
  final _nameFr = TextEditingController();
  final _sourceReference = TextEditingController();
  var _workRequired = false;
  var _holidayScope = 'company';
  var _publicSourceScope = 'other_official_source';
  var _publicDateStatus = 'unverified';

  @override
  void dispose() {
    _date.dispose();
    _nameAr.dispose();
    _nameEn.dispose();
    _nameFr.dispose();
    _sourceReference.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final initial = DateTime.tryParse(_date.text) ?? DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) setState(() => _date.text = _dateOnly(picked));
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(
      _attendanceText(
        context,
        'إضافة يوم أو مرجع عطلة',
        'Add holiday or reference',
        'Ajouter un jour ou une référence',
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
              DropdownButtonFormField<String>(
                key: const ValueKey('attendance-holiday-scope'),
                initialValue: _holidayScope,
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'نوع التسجيل',
                    'Record type',
                    'Type d’enregistrement',
                  ),
                ),
                items: [
                  DropdownMenuItem(
                    value: 'company',
                    child: Text(
                      _attendanceText(
                        context,
                        'عطلة خاصة بالشركة',
                        'Company holiday',
                        'Jour férié d’entreprise',
                      ),
                    ),
                  ),
                  DropdownMenuItem(
                    value: 'public_reference',
                    child: Text(
                      _attendanceText(
                        context,
                        'مرجع لعطلة عامة',
                        'Public-holiday reference',
                        'Référence de jour férié public',
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() {
                  _holidayScope = value ?? 'company';
                  if (_holidayScope == 'public_reference') {
                    _workRequired = false;
                  }
                }),
              ),
              const SizedBox(height: 10),
              TextFormField(
                key: const ValueKey('attendance-holiday-date'),
                controller: _date,
                validator: (value) {
                  final date = value?.trim() ?? '';
                  final parsed = DateTime.tryParse(date);
                  return !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(date) ||
                          parsed == null ||
                          _dateOnly(parsed) != date
                      ? _attendanceText(
                          context,
                          'أدخل تاريخاً صحيحاً YYYY-MM-DD.',
                          'Enter a valid YYYY-MM-DD date.',
                          'Saisissez une date valide AAAA-MM-JJ.',
                        )
                      : null;
                },
                decoration: InputDecoration(
                  labelText: _attendanceText(
                    context,
                    'التاريخ',
                    'Date',
                    'Date',
                  ),
                  suffixIcon: IconButton(
                    onPressed: _pickDate,
                    icon: const Icon(Icons.calendar_month),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              for (final (controller, key, label) in [
                (_nameAr, 'attendance-holiday-name-ar', 'الاسم بالعربية'),
                (_nameEn, 'attendance-holiday-name-en', 'Name in English'),
                (_nameFr, 'attendance-holiday-name-fr', 'Nom en français'),
              ]) ...[
                TextFormField(
                  key: ValueKey(key),
                  controller: controller,
                  maxLength: 120,
                  decoration: InputDecoration(labelText: label),
                  validator: (_) =>
                      _nameAr.text.trim().isEmpty &&
                          _nameEn.text.trim().isEmpty &&
                          _nameFr.text.trim().isEmpty
                      ? _attendanceText(
                          context,
                          'أدخل اسماً واحداً على الأقل.',
                          'Enter at least one holiday name.',
                          'Saisissez au moins un nom.',
                        )
                      : null,
                ),
                const SizedBox(height: 8),
              ],
              if (_holidayScope == 'public_reference') ...[
                TextFormField(
                  key: const ValueKey('attendance-holiday-source-reference'),
                  controller: _sourceReference,
                  maxLength: 500,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'المصدر الرسمي أو الرابط',
                      'Official source or link',
                      'Source officielle ou lien',
                    ),
                  ),
                  validator: (value) => (value?.trim() ?? '').isEmpty
                      ? _attendanceText(
                          context,
                          'أدخل رابطاً أو مرجعاً للمصدر.',
                          'Enter a source link or reference.',
                          'Saisissez un lien ou une référence source.',
                        )
                      : null,
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  key: const ValueKey('attendance-public-source-scope'),
                  initialValue: _publicSourceScope,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'نطاق المصدر الرسمي',
                      'Official source scope',
                      'Portée de la source officielle',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'decree_15215',
                      child: Text(
                        _attendanceText(
                          context,
                          'المرسوم 15215',
                          'Decree 15215',
                          'Décret 15215',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'prime_minister_memo',
                      child: Text(
                        _attendanceText(
                          context,
                          'مذكرة رئاسة مجلس الوزراء',
                          'Prime Minister’s memo',
                          'Note du Conseil des ministres',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'bdl_banking_calendar',
                      child: Text(
                        _attendanceText(
                          context,
                          'تقويم مصرف لبنان',
                          'BDL banking calendar',
                          'Calendrier bancaire BDL',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'other_official_source',
                      child: Text(
                        _attendanceText(
                          context,
                          'مصدر رسمي آخر',
                          'Other official source',
                          'Autre source officielle',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) => setState(
                    () => _publicSourceScope = value ?? 'other_official_source',
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  key: const ValueKey('attendance-public-date-status'),
                  initialValue: _publicDateStatus,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'حالة التاريخ المنشور',
                      'Published date status',
                      'Statut de la date publiée',
                    ),
                  ),
                  items: [
                    DropdownMenuItem(
                      value: 'confirmed',
                      child: Text(
                        _attendanceText(
                          context,
                          'مؤكد من المصدر',
                          'Confirmed by source',
                          'Confirmée par la source',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'tentative',
                      child: Text(
                        _attendanceText(
                          context,
                          'مؤقت وقابل للتغيير',
                          'Tentative and subject to change',
                          'Provisoire, susceptible de changer',
                        ),
                      ),
                    ),
                    DropdownMenuItem(
                      value: 'unverified',
                      child: Text(
                        _attendanceText(
                          context,
                          'بحاجة إلى تحقق',
                          'Unverified',
                          'À vérifier',
                        ),
                      ),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _publicDateStatus = value ?? 'unverified'),
                ),
                const SizedBox(height: 8),
              ],
              if (_holidayScope == 'company')
                SwitchListTile(
                  key: const ValueKey('attendance-holiday-work-required'),
                  contentPadding: EdgeInsets.zero,
                  value: _workRequired,
                  onChanged: (value) => setState(() => _workRequired = value),
                  title: Text(
                    _attendanceText(
                      context,
                      'الدوام مطلوب بهذا التاريخ',
                      'Work is required on this date',
                      'Le travail est requis à cette date',
                    ),
                  ),
                ),
              Text(
                _attendanceText(
                  context,
                  _holidayScope == 'public_reference'
                      ? 'هذا المرجع للمراجعة فقط. يجب التحقق من انطباق العطلة على الشركة؛ لا تُحسب أي بدلات أو استحقاقات قانونية تلقائياً.'
                      : 'هذا تقويم داخلي للشركة ولا يحدد الاستحقاقات القانونية.',
                  _holidayScope == 'public_reference'
                      ? 'This reference is for review only. Confirm applicability to the employer; no premiums or legal entitlements are calculated automatically.'
                      : 'This is an internal company calendar and does not determine legal entitlements.',
                  _holidayScope == 'public_reference'
                      ? 'Cette référence sert uniquement à la révision. Vérifiez son applicabilité ; aucune majoration ni aucun droit légal n’est calculé automatiquement.'
                      : 'Ce calendrier interne ne détermine aucun droit légal.',
                ),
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
        key: const ValueKey('attendance-holiday-save'),
        onPressed: () {
          if (!_formKey.currentState!.validate()) return;
          Navigator.pop(
            context,
            _AttendanceHolidayDraft(
              date: _date.text.trim(),
              nameAr: _nameAr.text.trim(),
              nameEn: _nameEn.text.trim(),
              nameFr: _nameFr.text.trim(),
              workRequired: _workRequired,
              holidayScope: _holidayScope,
              sourceReference: _sourceReference.text.trim(),
              publicSourceScope: _holidayScope == 'public_reference'
                  ? _publicSourceScope
                  : 'not_applicable',
              publicDateStatus: _holidayScope == 'public_reference'
                  ? _publicDateStatus
                  : 'not_applicable',
            ),
          );
        },
        child: Text(
          _attendanceText(context, 'حفظ العطلة', 'Save holiday', 'Enregistrer'),
        ),
      ),
    ],
  );
}

class _AttendanceHolidayRuleDraft {
  const _AttendanceHolidayRuleDraft({
    required this.effectiveFrom,
    required this.applicability,
    required this.reason,
  });

  final String effectiveFrom;
  final String applicability;
  final String reason;
}

class _AttendanceHolidayRuleDialog extends StatefulWidget {
  const _AttendanceHolidayRuleDialog({
    required this.holiday,
    this.initial,
  });

  final Map<String, dynamic> holiday;
  final _AttendanceHolidayRuleDraft? initial;

  @override
  State<_AttendanceHolidayRuleDialog> createState() =>
      _AttendanceHolidayRuleDialogState();
}

class _AttendanceHolidayRuleDialogState
    extends State<_AttendanceHolidayRuleDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _effectiveFrom;
  late final TextEditingController _reason;
  late String _applicability;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    final holidayOn = widget.holiday['holiday_on'];
    _effectiveFrom = TextEditingController(
      text: initial?.effectiveFrom ??
          (holidayOn is String ? holidayOn : ''),
    );
    _reason = TextEditingController(text: initial?.reason ?? '');
    final baseline = widget.holiday['applicability_status'];
    _applicability = initial?.applicability ??
        (baseline == 'applicable' || baseline == 'not_applicable'
            ? baseline as String
            : 'not_applicable');
  }

  @override
  void dispose() {
    _effectiveFrom.dispose();
    _reason.dispose();
    super.dispose();
  }

  bool _isStrictDate(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parts = value.split('-').map((part) => int.tryParse(part)).toList();
    if (parts.any((part) => part == null)) return false;
    final year = parts[0]!;
    final month = parts[1]!;
    final day = parts[2]!;
    if (year < 1) return false;
    final parsed = DateTime(year, month, day);
    return parsed.year == year && parsed.month == month && parsed.day == day;
  }

  bool _isAllowedEffectiveDate(String value) {
    final holidayOn = widget.holiday['holiday_on'];
    return _isStrictDate(value) &&
        holidayOn is String &&
        _isStrictDate(holidayOn) &&
        value.compareTo(holidayOn) <= 0;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        _attendanceText(
          context,
          'قاعدة انطباق محددة النطاق',
          'Scoped applicability rule',
          'Règle d’applicabilité ciblée',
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
                Text(
                  '${widget.holiday['holiday_on']} · ${_attendanceHolidayName(context, widget.holiday)}',
                ),
                const SizedBox(height: 12),
                Text(
                  _attendanceText(
                    context,
                    'تغيّر هذه القاعدة الانطباق لهذا الفرع أو الموظف فقط. إعداد الدوام يحدد توقع العمل. لا تُحسب بدلات أو حقوق قانونية.',
                    'This rule changes applicability only for this branch or employee. Schedules determine expected work. No legal rights or premiums are calculated.',
                    'Cette règle modifie uniquement l’applicabilité pour cette succursale ou cet employé. Les horaires déterminent le travail attendu. Aucun droit ni supplément légal n’est calculé.',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey(
                    'attendance-holiday-rule-effective-from',
                  ),
                  controller: _effectiveFrom,
                  keyboardType: TextInputType.datetime,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'ساري من (YYYY-MM-DD)',
                      'Effective from (YYYY-MM-DD)',
                      'En vigueur le (AAAA-MM-JJ)',
                    ),
                  ),
                  validator: (value) {
                    final effectiveFrom = value?.trim() ?? '';
                    if (!_isStrictDate(effectiveFrom)) {
                      return _attendanceText(
                        context,
                        'أدخل تاريخاً صحيحاً بصيغة YYYY-MM-DD.',
                        'Enter a real date in YYYY-MM-DD format.',
                        'Saisissez une date réelle au format AAAA-MM-JJ.',
                      );
                    }
                    if (!_isAllowedEffectiveDate(effectiveFrom)) {
                      return _attendanceText(
                        context,
                        'لا يمكن أن يكون تاريخ سريان القاعدة بعد تاريخ العطلة.',
                        'The rule effective date cannot be later than the holiday date.',
                        'La date d’effet de la règle ne peut pas être postérieure au jour férié.',
                      );
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  key: const ValueKey(
                    'attendance-holiday-rule-applicability',
                  ),
                  initialValue: _applicability,
                  decoration: InputDecoration(
                    labelText: _attendanceText(
                      context,
                      'الانطباق',
                      'Applicability',
                      'Applicabilité',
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
