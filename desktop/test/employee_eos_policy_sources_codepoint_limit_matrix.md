# F41 EOS source text Unicode code-point limits

Base: `batch/B010@2b11f1cf5de39b482dc40c6f9d5627ebd4b64845`.
Backend contract: `EmployeeEosPolicySourcesRequest._text` limits source title,
jurisdiction reference, and public source reference by Unicode rune count
(300/240/1024 respectively). Flutter's visible `maxLength` counts grapheme
clusters and alone can admit too many runes.

The form now validates rune counts for all three required text fields before
append. `employee_eos_policy_sources_codepoint_limit_widget_test.dart` supplies
301 two-code-point grapheme clusters to the 300-rune title field and asserts
AR/EN/FR localized blocking with no POST. No policy or legal calculation is
introduced. Tests/checks/build/analyze/format: **NOT RUN**.
