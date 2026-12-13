import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/data/host_client.dart';
import 'package:hrpro_desktop/presentation/employee_salary_increase.dart';

void main() {
  test('salary increase percent converts exactly to basis points', () {
    expect(salaryIncreaseBasisPoints('5'), 500);
    expect(salaryIncreaseBasisPoints('0.01'), 1);
    expect(salaryIncreaseBasisPoints('12.34'), 1234);
    expect(salaryIncreaseBasisPoints('1000'), 100000);
    expect(salaryIncreaseBasisPoints('0'), isNull);
    expect(salaryIncreaseBasisPoints('1000.01'), isNull);
    expect(salaryIncreaseBasisPoints('1.234'), isNull);
    expect(salaryIncreaseBasisPoints('-5'), isNull);
  });

  testWidgets('confirms an increase with effective date and percentage', (
    tester,
  ) async {
    SalaryIncreaseInput? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                result = await showDialog<SalaryIncreaseInput>(
                  context: context,
                  builder: (_) => EmployeeSalaryIncreaseDialog(
                    employees: [
                      const EmployeeRecord(
                        id: 'employee-id',
                        employeeNo: 'E-1',
                        status: 'active',
                        hireDate: '2020-01-01',
                        version: 1,
                      ),
                    ],
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('salary-increase-percent')),
      '7.25',
    );
    await tester.tap(find.byKey(const ValueKey('salary-increase-confirm')));
    await tester.pumpAndSettle();
    expect(result?.basisPoints, 725);
    expect(result?.effectiveFrom, matches(RegExp(r'^\d{4}-\d{2}-\d{2}$')));
  });
}
