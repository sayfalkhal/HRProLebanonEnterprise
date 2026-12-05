import 'dart:io';

import 'package:test/test.dart';

String _authSection(String source) {
  const start = 'public static bool ReauthenticateSameAdministrator(';
  const end = 'private static bool IsBuiltinAdministrator(';
  final startAt = source.indexOf(start);
  expect(startAt, greaterThanOrEqualTo(0), reason: 'missing reauthentication method');
  final endAt = source.indexOf(end, startAt + start.length);
  expect(endAt, greaterThan(startAt), reason: 'missing method boundary');
  return source.substring(startAt, endAt);
}

void main() {
  final common = File('../deploy/host/HostBackup.Common.ps1').readAsStringSync();
  final auth = _authSection(common);

  group('T07 #290 credential prompt locale and local-domain source invariants (NOT RUN)', () {
    test('prompt selects Arabic, French, or English using current UI culture', () {
      expect(auth, contains('CultureInfo.CurrentUICulture.TwoLetterISOLanguageName'));
      final arabic = auth.indexOf('if (language == "ar")');
      final french = auth.indexOf('else if (language == "fr")');
      final english = auth.indexOf('else\n            {\n                string action = isBackup ? "create the host backup"');
      expect(arabic, isNonNegative);
      expect(french, greaterThan(arabic));
      expect(english, greaterThan(french));
      expect(auth, contains('مصادقة مسؤول مضيف HR Pro'));
      expect(auth, contains('إنشاء النسخة الاحتياطية'));
      expect(auth, contains('استعادة المضيف'));
      expect(auth, contains('Authentification administrateur de l’hôte HR Pro'));
      expect(auth, contains('créer la sauvegarde hôte'));
      expect(auth, contains('restaurer l’hôte'));
      expect(auth, contains('HR Pro host administrator authentication'));
      expect(auth, contains('create the host backup'));
      expect(auth, contains('restore the host'));

      expect(
        auth,
        contains('string action = isBackup ? "إنشاء النسخة الاحتياطية" : "استعادة المضيف";'),
      );
      expect(
        auth,
        contains('string action = isBackup ? "créer la sauvegarde hôte" : "restaurer l’hôte";'),
      );
      expect(
        auth,
        contains('string action = isBackup ? "create the host backup" : "restore the host";'),
      );
    });

    test('empty credential domain selects local SAM while explicit domain is preserved', () {
      final localDomain = auth.indexOf(
        'IntPtr logonDomain = Marshal.ReadInt16(domain) == 0 ? IntPtr.Zero : domain;',
      );
      final logon = auth.indexOf(
        'LogonUserW(user, logonDomain, password, LOGON32_LOGON_INTERACTIVE,',
      );
      expect(localDomain, isNonNegative);
      expect(logon, greaterThan(localDomain));
      expect(auth, contains('String.Equals(operation, "backup", StringComparison.Ordinal)'));
      expect(auth, contains('String.Equals(operation, "restore", StringComparison.Ordinal)'));
      expect(auth, contains('if (String.IsNullOrWhiteSpace(expectedSid) || (!isBackup && !isRestore)'));
    });
  });
}
