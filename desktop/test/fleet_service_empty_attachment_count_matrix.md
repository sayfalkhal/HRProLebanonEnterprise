# Fleet service empty-attachment source coverage

Contract baseline: B010 `d52d5dc05e061820f7d229381340e526e6e1675e`.

| Scenario | Arabic | English | French | Expected result |
| --- | --- | --- | --- | --- |
| Service row has `attachment_refs: []` | Service tab localized | Service tab localized | Service tab localized | Suppress the attachment-count label in all three locales. |

Source coverage is in `fleet_service_empty_attachment_count_widget_test.dart`, case `empty service attachments do not render a count in AR EN FR`. Tests/checks were not run.
