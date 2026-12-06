# F43 approval step revision provenance matrix

- Product source base: `batch/B010@65c76a734683c113ae7ed7d6257339ad427c1c4b`
- Surface: manager-only travel request detail approval-step list.
- Coverage: `travel_request_read_widget_test.dart` supplies approval steps from revisions 1 and 2, both numbered step 1; AR/EN/FR assertions verify that each rendered step retains its own revision label, decision, and pending state.
- Behavior: displays the DTO's `revision` value alongside `stepNumber`; no decisions or revision relationships are inferred.
- Route, permission, and data contracts are unchanged.
- Tests/checks: NOT RUN (per instruction).
