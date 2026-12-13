import 'package:hrpro_backend/src/security/passwords.dart';
import 'package:test/test.dart';

void main() {
  final passwords = Passwords();

  test(
    'hashes are salted and verification rejects a mismatched password',
    () async {
      const password = 'synthetic password for unit test';
      final first = await passwords.hash(password);
      final second = await passwords.hash(password);
      expect(first, isNot(second));
      expect(first, isNot(contains(password)));
      expect(await passwords.verify(password, first), isTrue);
      expect(
        await passwords.verify('different synthetic password', first),
        isFalse,
      );
      expect(await passwords.verify(password, 'malformed'), isFalse);
    },
  );

  test('rejects passwords outside length limits', () async {
    await expectLater(passwords.hash('too short'), throwsArgumentError);
    await expectLater(passwords.hash('x' * 257), throwsArgumentError);
  });
}
