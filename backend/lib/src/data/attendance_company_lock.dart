import 'package:postgres/postgres.dart';

Future<void> lockAttendanceCompany(Session tx, String company) async {
  await tx.execute(
    Sql.named('''
      SELECT pg_advisory_xact_lock(hashtextextended(CAST(@company AS text),0))
    '''),
    parameters: {'company': company},
  );
}
