# F41 EOS source register effective-date ordering coverage

Base: `batch/B010@5e9bb1d18759f884a7f138c4897ba7ff02fda7b4`.
Source behavior: `EmployeeEosPolicySourcesPage._append` rejects an `effective_to`
date earlier than `effective_from` before sending an append request.
Coverage: `employee_eos_policy_sources_date_order_widget_test.dart` asserts the
localized AR/EN/FR validation message and that no POST is sent for reversed
valid-format dates. No legal rule or settlement calculation is introduced.
Tests/checks/build/analyze/format: **NOT RUN**.
