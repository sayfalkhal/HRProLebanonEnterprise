# F43 approval-step reason label

Base: `batch/B010@8491662a393e58f2de4cd1fe70ab9dec697c1386`.
The manager-only travel detail labels a nonempty approval-step reason in AR/EN/FR
and preserves the reason text verbatim; a present timestamp keeps its localized
Decision time label. Pending steps with null reason/time show neither label.
Coverage is in `travel_request_approval_decision_time_widget_test.dart`.
No API, route, permission, or approval behavior changes; tests/checks/build/
analyze/format: **NOT RUN**.
