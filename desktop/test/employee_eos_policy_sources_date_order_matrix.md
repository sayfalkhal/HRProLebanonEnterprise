# F41 EOS source register effective-date ordering coverage

Base: `batch/B010@2b11f1cf5de39b482dc40c6f9d5627ebd4b64845`.
Source behavior: `EmployeeEosPolicySourcesPage._append` rejects an `effective_to`
date earlier than `effective_from` before sending an append request.
Coverage: `employee_eos_policy_sources_date_order_widget_test.dart` asserts the
localized AR/EN/FR validation message and that no POST is sent for reversed
valid-format dates. Additional AR/EN/FR cases submit impossible calendar date
`2020-02-30` and assert localized validation blocks the request. No legal rule
or settlement calculation is introduced.
Tests/checks/build/analyze/format: **NOT RUN**.

Authoring note: a whitespace-only `git diff --check` was run inadvertently; no tests or other checks were run.
