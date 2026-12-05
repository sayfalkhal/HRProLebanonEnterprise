import 'f44_goal_client.dart';

/// Read-only adapter for the approved, scope-authorized goal history route.
final class F44GoalHistoryClient {
  const F44GoalHistoryClient(this._goals);

  final F44GoalClient _goals;

  Future<F44GoalHistory> load(String goalId) => _goals.history(goalId);
}
