# F43 employee travel request list retry coverage

Base: `batch/B010@f7008ef4159f4182046d902c41630af81d2aeb87`.
AR/EN/FR source-widget cases in `employee_travel_requests_read_retry_widget_test.dart`
make the initial scoped request-list GET unavailable, assert its localized error
and retry action, and then recover to a localized draft row on a successful GET.
Both requests retain the employee-only query; no branch selector or new route is
introduced. Tests/checks/build/analyze/format: **NOT RUN**.
