import 'dart:io';

import 'package:test/test.dart';

void main() {
  test(
    'formula evaluation source has no dynamic or external execution hooks',
    () {
      final paths = [
        Platform.script.resolve(
          '../lib/src/application/payroll_formula_engine.dart',
        ),
        Platform.script.resolve('../lib/src/application/payroll_calculator.dart'),
      ];
      final source = paths
          .map((uri) => File.fromUri(uri).readAsStringSync())
          .join('\n');

      expect(source, isNot(contains('dart:mirrors')));
      expect(source, isNot(contains('dart:io')));
      expect(source, isNot(matches(RegExp(r'\beval\s*\('))));
      expect(source, isNot(matches(RegExp(r'\bProcess(?:\s*\(|\s*\.)'))));
      expect(source, isNot(matches(RegExp(r'\bFunction\s*\('))));
      expect(
        source,
        isNot(matches(RegExp(r'\b(?:File|Directory|Socket|HttpClient)\s*\('))),
      );
    },
  );
}
