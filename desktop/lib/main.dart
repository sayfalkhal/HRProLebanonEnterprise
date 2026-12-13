import 'dart:ui' show PlatformDispatcher;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'application/providers.dart';
import 'data/preferences.dart';
import 'l10n/generated/app_localizations.dart';
import 'presentation/workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  var database = Preferences.open();
  String? language;
  String? theme;
  try {
    language = await database.read('locale');
    theme = await database.read('theme');
  } catch (error) {
    debugPrint('Presentation preferences unavailable: ${error.runtimeType}');
    try {
      await database.close();
    } catch (_) {}
    database = Preferences(NativeDatabase.memory());
  }
  final locale = AppLocalizations.supportedLocales.firstWhere(
    (candidate) =>
        candidate.languageCode ==
        (language ?? PlatformDispatcher.instance.locale.languageCode),
    orElse: () => const Locale('ar'),
  );
  final mode = ThemeMode.values.firstWhere(
    (value) => value.name == theme,
    orElse: () => ThemeMode.system,
  );
  runApp(
    ProviderScope(
      overrides: [
        preferencesProvider.overrideWithValue(database),
        appearanceProvider.overrideWith(
          () => SavedAppearance((locale: locale, theme: mode)),
        ),
      ],
      child: const HrProApp(),
    ),
  );
}

class HrProApp extends ConsumerWidget {
  const HrProApp({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(appearanceProvider);
    return MaterialApp(
      onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: settings.theme,
      locale: settings.locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Workspace(),
    );
  }

  ThemeData _theme(Brightness brightness) {
    final colors = ColorScheme.fromSeed(
      seedColor: const Color(0xff087962),
      brightness: brightness,
    );
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(12));
    return ThemeData(
      colorScheme: colors,
      scaffoldBackgroundColor: colors.surfaceContainerLow,
      appBarTheme: AppBarTheme(
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
      ),
      inputDecorationTheme: InputDecorationTheme(
        border: border,
        filled: true,
        fillColor: colors.surfaceContainerLowest,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: colors.surfaceContainerLowest,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
      ),
    );
  }
}
