import 'f44_goal_client.dart';
import 'host_client.dart';

/// Builds goal selectors from the existing authorized employee, organization,
/// and branch directory reads. No new directory endpoint is introduced.
class F44AuthorizedDirectoryReferences implements F44GoalReferenceSource {
  F44AuthorizedDirectoryReferences({
    required this.host,
    required this.token,
    required this.company,
  });

  final HostClient host;
  final String token;
  final Company company;

  Future<EmployeeDirectoryResult>? _directoryFuture;

  Future<EmployeeDirectoryResult> _directory({bool refresh = false}) async {
    if (refresh) _directoryFuture = null;
    final cached = _directoryFuture;
    if (cached != null) return cached;
    final future = host.employees(token, company.id);
    _directoryFuture = future;
    try {
      return await future;
    } catch (_) {
      _directoryFuture = null;
      rethrow;
    }
  }

  @override
  Future<List<F44GoalScope>> scopes() async {
    EmployeeDirectoryResult directory;
    try {
      directory = await _directory();
    } catch (_) {
      // The employee directory is company-level. Branch goal access can be
      // narrower, so use the independently authorized branch directory when
      // the company employee-list gate is unavailable.
      try {
        final branchDirectory = await host.listBranches(token, company.id);
        return [
          for (final branch in branchDirectory.items)
            if (!branch.archived)
              F44GoalScope(
                type: F44GoalScopeType.branch,
                id: branch.id,
                label: branch.code,
                names: branch.names,
              ),
        ];
      } catch (_) {
        return const [];
      }
    }
    final scopes = <F44GoalScope>[];
    if (directory.canReadSensitive) {
      scopes.add(
        F44GoalScope(
          type: F44GoalScopeType.company,
          id: null,
          label: company.name('en'),
          names: company.names,
        ),
      );
    }
    for (final employee in directory.items.where(
      (employee) => employee.status == 'active' && employee.canReadSensitive,
    )) {
      scopes.add(
        F44GoalScope(
          type: F44GoalScopeType.employee,
          id: employee.id,
          label: employee.employeeNo,
        ),
      );
    }
    for (final branch in directory.branches.where((branch) {
      final caps = directory.branchCapabilities[branch.id];
      return !branch.archived && caps?.canReadSensitive == true;
    })) {
      scopes.add(
        F44GoalScope(
          type: F44GoalScopeType.branch,
          id: branch.id,
          label: branch.code,
          names: branch.names,
        ),
      );
    }
    for (final unit in directory.organizationUnits.where((unit) {
      if (unit.kind != 'team' || unit.archived) return false;
      if (unit.branchId == null) return directory.canReadSensitive;
      return directory.branchCapabilities[unit.branchId]?.canReadSensitive ==
          true;
    })) {
      scopes.add(
        F44GoalScope(
          type: F44GoalScopeType.team,
          id: unit.id,
          label: unit.code,
          names: unit.names,
        ),
      );
    }
    return scopes;
  }

  @override
  Future<F44GoalChoices> choices(
    F44GoalScopeType scopeType, {
    String? targetId,
  }) async {
    // Goal owner and participant choices must reflect current employee
    // status, especially when a goal form remains open while a person is
    // suspended or terminated.
    final directory = await _directory(refresh: true);
    final people = [
      for (final employee in directory.items.where(
        (employee) => employee.status == 'active' && employee.canReadSensitive,
      ))
        F44GoalChoice(
          id: employee.id,
          label: employee.employeeNo,
        ),
    ];
    final targets = switch (scopeType) {
      F44GoalScopeType.employee => [
        for (final employee in directory.items.where(
          (employee) => employee.status == 'active' && employee.canReadSensitive,
        ))
          F44GoalChoice(id: employee.id, label: employee.employeeNo),
      ],
      F44GoalScopeType.team => [
        for (final unit in directory.organizationUnits.where((unit) {
          if (unit.kind != 'team' || unit.archived) return false;
          if (unit.branchId == null) return directory.canReadSensitive;
          return directory.branchCapabilities[unit.branchId]?.canReadSensitive ==
              true;
        }))
          F44GoalChoice(id: unit.id, label: unit.code, names: unit.names),
      ],
      F44GoalScopeType.branch => [
        for (final branch in directory.branches.where(
          (branch) =>
              !branch.archived &&
              directory.branchCapabilities[branch.id]?.canReadSensitive ==
                  true,
        ))
          F44GoalChoice(id: branch.id, label: branch.code, names: branch.names),
      ],
      F44GoalScopeType.company => const <F44GoalChoice>[],
    };
    final filteredPeople = scopeType == F44GoalScopeType.employee &&
            targetId != null
        ? people.where((person) => person.id != targetId).toList()
        : people;
    return F44GoalChoices(targets: targets, people: filteredPeople);
  }

  @override
  Future<Map<String, String>> employeeLabels() async {
    final directory = await _directory();
    return {
      for (final employee in directory.items)
        if (employee.canReadSensitive) employee.id: employee.employeeNo,
    };
  }
}

abstract interface class F44GoalReferenceSource {
  Future<List<F44GoalScope>> scopes();

  Future<F44GoalChoices> choices(
    F44GoalScopeType scopeType, {
    String? targetId,
  });

  Future<Map<String, String>> employeeLabels();
}
