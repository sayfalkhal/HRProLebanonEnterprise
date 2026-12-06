# F43 travel review queue read retry coverage

Base: `batch/B010@9cae6135fc413d27d5ca42ae8a821303ceb70dfb`.
The existing queue page retains the selected scope after an unavailable GET and
allows retry from the refresh action. AR/EN/FR widget-source cases in
`travel_review_queue_read_retry_widget_test.dart` assert the localized error,
recovery to the assigned request row/decision control, and suppression of the
backend error code. No route, permission, policy, or claim-link behavior changes.
Tests/checks/build/analyze/format: **NOT RUN**.
