import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../data/host_client.dart';
import '../data/host_settings.dart';
import '../data/preferences.dart';
import '../data/windows_file_dialog.dart';

final preferencesProvider = Provider<Preferences>(
  (ref) => throw StateError('Preferences must be provided'),
);

final employeeDocumentFilesProvider = Provider<EmployeeDocumentFiles>(
  (ref) => const WindowsEmployeeDocumentFiles(),
);

final accountingExportFilesProvider = Provider<AccountingExportFiles>(
  (ref) => const WindowsAccountingExportFiles(),
);

final employeePrintFilesProvider = Provider<EmployeePrintFiles>(
  (ref) => const WindowsEmployeePrintFiles(),
);

final employeeProfilePhotoFilesProvider = Provider<EmployeeProfilePhotoFiles>(
  (ref) => const WindowsEmployeeProfilePhotoFiles(),
);

final employeeWorkbookFilesProvider = Provider<EmployeeWorkbookFiles>(
  (ref) => const WindowsEmployeeWorkbookFiles(),
);

final attendanceImportFilesProvider = Provider<AttendanceImportFiles>(
  (ref) => const WindowsAttendanceImportFiles(),
);

final hostProvider = Provider<HostClient>((ref) {
  final client = http.Client();
  ref.onDispose(client.close);
  final settings = HostSettings.read();
  return HostClient(
    settings.uri,
    client,
    allowLoopbackHttp: settings.allowLoopbackHttp,
  );
});

final appearanceProvider =
    NotifierProvider<AppearanceController, ({Locale locale, ThemeMode theme})>(
      AppearanceController.new,
    );

class AppearanceController
    extends Notifier<({Locale locale, ThemeMode theme})> {
  Future<void> _pending = Future.value();

  @override
  ({Locale locale, ThemeMode theme}) build() =>
      throw StateError('Initial appearance must be provided');

  @protected
  ({Locale locale, ThemeMode theme}) get current => state;

  void setLocale(Locale locale) {
    state = (locale: locale, theme: state.theme);
    _persist('locale', locale.languageCode);
  }

  void setTheme(ThemeMode theme) {
    state = (locale: state.locale, theme: theme);
    _persist('theme', theme.name);
  }

  void _persist(String key, String value) {
    final preferences = ref.read(preferencesProvider);
    _pending = _pending.then((_) => preferences.write(key, value)).catchError((
      Object error,
    ) {
      debugPrint(
        'Could not save presentation preference: ${error.runtimeType}',
      );
    });
    unawaited(_pending);
  }
}

class SavedAppearance extends AppearanceController {
  SavedAppearance(this.initial);
  final ({Locale locale, ThemeMode theme}) initial;
  @override
  ({Locale locale, ThemeMode theme}) build() => initial;
}

final sessionProvider = NotifierProvider<SessionController, String?>(
  SessionController.new,
);

class SessionController extends Notifier<String?> {
  @override
  String? build() => null;

  Future<void> signIn(String username, String password) async {
    state = await ref.read(hostProvider).signIn(username, password);
  }

  Future<void> signOut() async {
    final token = state;
    if (token == null) return;
    try {
      await ref.read(hostProvider).signOut(token);
    } on HostError catch (error) {
      if (error.reason != ApiFailure.unauthorized) rethrow;
    }
    if (state == token) state = null;
  }

  void expire(String token) {
    if (state == token) state = null;
  }
}

final companiesProvider = FutureProvider.autoDispose<CompanyDirectoryResult>((
  ref,
) async {
  final token = ref.watch(sessionProvider);
  if (token == null) return (items: <Company>[], canCreate: false);
  return ref.watch(hostProvider).companyDirectory(token);
});

final employeesProvider = FutureProvider.autoDispose
    .family<EmployeeDirectoryResult, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      return ref.watch(hostProvider).employees(token, companyId);
    });

final dashboardProvider = FutureProvider.autoDispose
    .family<CompanyDashboard, String>((ref, companyId) async {
      final token = ref.watch(sessionProvider);
      if (token == null) throw const HostError(ApiFailure.unauthorized);
      return ref.watch(hostProvider).dashboard(token, companyId);
    });
