# F41 EOS source register read retry coverage

Base: `batch/B010@d52d5dc05e061820f7d229381340e526e6e1675e`.
`EmployeeEosPolicySourcesPage` exposes a localized retry after a source-list
read failure. `employee_eos_policy_sources_read_retry_widget_test.dart` covers
an unavailable first GET followed by a successful refresh in AR/EN/FR, asserting
the localized error/retry state clears and the source card appears without
showing the backend error code. Tests/checks/build/analyze/format: **NOT RUN**.
