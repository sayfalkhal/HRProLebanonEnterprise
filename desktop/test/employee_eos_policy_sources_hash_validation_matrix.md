# F41 EOS source register SHA-256 validation coverage

Base: `batch/B010@d52d5dc05e061820f7d229381340e526e6e1675e`.
Contract: `EmployeeEosPolicySourcesRequest._digest` accepts null or exactly 64
hexadecimal characters; the form mirrors this validation in `_hashValue`.
Coverage: `employee_eos_policy_sources_hash_validation_widget_test.dart` asserts
AR/EN/FR localized validation for a 63-character digest and confirms no append
POST is sent. This does not verify source contents or infer policy rules.
Tests/checks/build/analyze/format: **NOT RUN**.
