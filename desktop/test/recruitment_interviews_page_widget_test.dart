import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/presentation/recruitment_interviews_page.dart';

const _company = Company(
  'f1100000-0000-4000-a000-000000000001',
  'F11-TEST',
  {
    'ar': 'شركة اختبار',
    'en': 'F11 test company',
    'fr': 'Société test F11',
  },
);

Future<void> _mount(WidgetTester tester) async {
  await tester.pumpWidget(
    const MaterialApp(
      home: RecruitmentInterviewsPage(company: _company),
    ),
  );
}

void main() {
  testWidgets('shows the interview scheduling fields and consumed-invitation link', (
    tester,
  ) async {
    await _mount(tester);

    expect(find.text('Schedule an interview'), findsOneWidget);
    expect(find.text('Recruitment request'), findsOneWidget);
    expect(find.text('Consumed invitation'), findsOneWidget);
    expect(find.text('Starts'), findsOneWidget);
    expect(find.text('Ends'), findsOneWidget);
    expect(
      find.textContaining('links to a recruitment request and a consumed invitation'),
      findsOneWidget,
    );
    expect(find.text('Save schedule'), findsOneWidget);
  });

  testWidgets('shows a numeric integer score with the inclusive 0–100 range', (
    tester,
  ) async {
    await _mount(tester);

    final scoreField = tester.widget<TextFormField>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextFormField &&
            widget.decoration.labelText == 'Integer score (0–100)',
      ),
    );

    expect(scoreField.keyboardType, TextInputType.number);
    expect(scoreField.decoration.hintText, 'From 0 to 100');
    expect(scoreField.enabled, isFalse);
  });

  testWidgets('keeps confidential evaluator notes private and candidate writes gated', (
    tester,
  ) async {
    await _mount(tester);

    expect(find.text('Confidential notes'), findsOneWidget);
    expect(
      find.textContaining('Reading requires explicit notes.read permission'),
      findsOneWidget,
    );
    expect(
      find.textContaining('does not aggregate, rank, apply a pass threshold'),
      findsOneWidget,
    );

    expect(find.text('Privacy gate closed'), findsOneWidget);
    expect(
      find.textContaining(
        'does not load interview records or candidate data, and scheduling and evaluation are disabled',
      ),
      findsOneWidget,
    );

    final fields = tester.widgetList<TextFormField>(find.byType(TextFormField));
    expect(fields, hasLength(7));
    expect(fields.every((field) => field.enabled == false), isTrue);

    final saveSchedule = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Save schedule'),
        matching: find.byType(FilledButton),
      ),
    );
    final saveDraft = tester.widget<FilledButton>(
      find.ancestor(
        of: find.text('Save draft'),
        matching: find.byType(FilledButton),
      ),
    );
    final submit = tester.widget<OutlinedButton>(
      find.ancestor(
        of: find.text('Submit assessment'),
        matching: find.byType(OutlinedButton),
      ),
    );
    expect(saveSchedule.onPressed, isNull);
    expect(saveDraft.onPressed, isNull);
    expect(submit.onPressed, isNull);

    expect(find.text('Candidate name'), findsNothing);
    expect(find.text('Email'), findsNothing);
    expect(find.text('Phone'), findsNothing);
  });
}
