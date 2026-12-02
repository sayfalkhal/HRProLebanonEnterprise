import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/application/providers.dart';
import 'package:hrpro_desktop/data/preferences.dart';
import 'package:hrpro_desktop/main.dart';

void main() {
  for (final (language, direction, heading) in [
    ('ar', TextDirection.rtl, 'سجّل الدخول إلى مساحة العمل'),
    ('en', TextDirection.ltr, 'Sign in to your workspace'),
    ('fr', TextDirection.ltr, 'Connectez-vous à votre espace'),
  ]) {
    for (final size in [const Size(512, 384), const Size(1366, 768)]) {
      testWidgets('renders $language at $size with $direction', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              appearanceProvider.overrideWith(
                () => SavedAppearance((
                  locale: Locale(language),
                  theme: ThemeMode.light,
                )),
              ),
            ],
            child: const HrProApp(),
          ),
        );
        await tester.pumpAndSettle();
        final title = find.text(heading);
        expect(title, findsOneWidget);
        expect(Directionality.of(tester.element(title)), direction);
        expect(tester.takeException(), isNull);
      });
    }
  }

  test('persists and updates non-sensitive preferences with SQLite', () async {
    final db = Preferences(NativeDatabase.memory());
    addTearDown(db.close);
    expect(await db.read('locale'), isNull);
    await db.write('locale', 'ar');
    await db.write('locale', 'fr');
    expect(await db.read('locale'), 'fr');
  });
}
