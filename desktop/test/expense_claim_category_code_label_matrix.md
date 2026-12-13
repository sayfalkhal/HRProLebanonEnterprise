# F42 expense category code field localization

Base: `batch/B010@5e9bb1d18759f884a7f138c4897ba7ff02fda7b4`.
Source: `desktop/lib/presentation/expense_claim_workflow.dart` category editor.
Coverage: `expense_claim_category_code_label_widget_test.dart` opens the existing
category editor under AR/EN/FR and asserts the code field label is localized
(`الرمز`, `Code`, `Code`). Existing category payload and workflow are untouched.
Tests/checks/build/analyze/format: **NOT RUN**.
