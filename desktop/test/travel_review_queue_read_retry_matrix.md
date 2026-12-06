# F43 travel review queue read retry coverage

Base: `batch/B010@aeea5b6914f6c4b0c38057000c517e96b34328e3`.
The existing queue page retains the selected scope after an unavailable GET and
allows retry from the refresh action. AR/EN/FR widget-source cases in
`travel_review_queue_read_retry_widget_test.dart` assert the localized error,
recovery to the assigned request row/decision control, and suppression of the
backend error code. No route, permission, policy, or claim-link behavior changes.
Tests/checks/build/analyze/format: **NOT RUN**.
