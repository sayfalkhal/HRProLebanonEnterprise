import 'dart:convert';

import 'package:hrpro_backend/src/security/field_cipher.dart';
import 'package:test/test.dart';

void main() {
  const fields = {'name_ar': 'اسم موظف اصطناعي', 'phone': '+961 70 000000'};
  final cipher = FieldCipher(List<int>.generate(32, (index) => index));

  test(
    'encrypts employee fields and restores them with matching context',
    () async {
      final encrypted = await cipher.encrypt(
        fields,
        company: '10000000-0000-4000-a000-000000000001',
        employee: '20000000-0000-4000-a000-000000000002',
      );
      expect(
        utf8.decode(encrypted, allowMalformed: true),
        isNot(contains(fields['name_ar'])),
      );
      expect(
        await cipher.decrypt(
          encrypted,
          company: '10000000-0000-4000-a000-000000000001',
          employee: '20000000-0000-4000-a000-000000000002',
        ),
        fields,
      );
    },
  );

  test('rejects encrypted data moved to another company or employee', () async {
    final encrypted = await cipher.encrypt(
      fields,
      company: '10000000-0000-4000-a000-000000000001',
      employee: '20000000-0000-4000-a000-000000000002',
    );
    await expectLater(
      cipher.decrypt(
        encrypted,
        company: '10000000-0000-4000-a000-000000000099',
        employee: '20000000-0000-4000-a000-000000000002',
      ),
      throwsA(anything),
    );
    await expectLater(
      cipher.decrypt(
        encrypted,
        company: '10000000-0000-4000-a000-000000000001',
        employee: '20000000-0000-4000-a000-000000000099',
      ),
      throwsA(anything),
    );
  });

  test('rejects tampered ciphertext and unsupported key length', () async {
    final encrypted = await cipher.encrypt(
      fields,
      company: '10000000-0000-4000-a000-000000000001',
      employee: '20000000-0000-4000-a000-000000000002',
    );
    encrypted[32] ^= 1;
    await expectLater(
      cipher.decrypt(
        encrypted,
        company: '10000000-0000-4000-a000-000000000001',
        employee: '20000000-0000-4000-a000-000000000002',
      ),
      throwsA(anything),
    );
    expect(() => FieldCipher(List<int>.filled(31, 0)), throwsArgumentError);
  });
}
