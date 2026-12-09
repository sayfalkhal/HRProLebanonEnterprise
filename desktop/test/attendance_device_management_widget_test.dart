import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hrpro_desktop/presentation/attendance_device_management.dart';

void main() {
  testWidgets('shows untested device state and keeps schedule local', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AttendanceDeviceManagement(
          canReadSensitive: true,
          canManage: true,
          devices: [
            AttendanceDeviceRecord(
              id: 'synthetic-device-1',
              name: 'Synthetic lobby reader',
              manufacturer: 'generic',
              connectionStatus: 'not_tested',
              automaticSync: false,
            ),
          ],
        ),
      ),
    );

    expect(find.text('Synthetic lobby reader'), findsOneWidget);
    expect(find.text('Not tested'), findsOneWidget);
    expect(
      find.text(
        'Preview only. This view does not contact a real device or run synchronization.',
      ),
      findsOneWidget,
    );
    expect(find.text('Test connection'), findsNothing);
    expect(find.text('Start sync'), findsNothing);

    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    expect(find.text('Edits remain a draft until saved; saving never starts a sync.'),
        findsNWidgets(3));
    expect(find.text('Last test succeeded'), findsNothing);
  });

  testWidgets('renders failure alert without showing details from a device', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AttendanceDeviceManagement(
          canReadSensitive: true,
          canManage: false,
          devices: [
            AttendanceDeviceRecord(
              id: 'synthetic-device-2',
              name: 'Synthetic loading dock reader',
              manufacturer: 'generic',
              connectionStatus: 'tcp_unreachable',
              logs: [
                AttendanceDeviceLogEntry(
                  operation: 'test_connection',
                  outcome: 'failed',
                  errorCode: 'tcp_connection_failed',
                ),
              ],
            ),
          ],
        ),
      ),
    );

    expect(find.text('Last TCP test: unreachable'), findsOneWidget);
    expect(find.text('Alert: the latest recorded operation failed (tcp_connection_failed)'), findsOneWidget);
    expect(find.byKey(const ValueKey('attendance-device-alert-synthetic-device-2')), findsOneWidget);
    expect(find.textContaining('password'), findsNothing);
  });

  testWidgets('maps blocked status and sanitizes untrusted log codes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AttendanceDeviceManagement(
          canReadSensitive: true,
          canManage: false,
          devices: [
            AttendanceDeviceRecord(
              id: 'synthetic-blocked-device',
              name: 'Synthetic blocked reader',
              manufacturer: 'generic',
              connectionStatus: 'test_blocked',
            ),
            AttendanceDeviceRecord(
              id: 'synthetic-reachable-device',
              name: 'Synthetic reachable reader',
              manufacturer: 'generic',
              connectionStatus: 'tcp_reachable',
              logs: [
                AttendanceDeviceLogEntry(
                  operation: 'test_connection',
                  outcome: 'failed',
                  errorCode: 'raw detail with spaces',
                ),
              ],
            ),
          ],
        ),
      ),
    );

    expect(find.text('Connection test blocked'), findsOneWidget);
    expect(
      find.text('Alert: connection test blocked; no device call was made'),
      findsOneWidget,
    );
    expect(find.text('Last TCP test: reachable'), findsOneWidget);
    expect(find.text('Alert: the latest recorded operation failed'), findsOneWidget);
    expect(find.text('raw detail with spaces'), findsNothing);
  });

  testWidgets('maps unknown log values without displaying raw log details', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AttendanceDeviceManagement(
          canReadSensitive: true,
          canManage: false,
          devices: [
            AttendanceDeviceRecord(
              id: 'synthetic-unknown-log-device',
              name: 'Synthetic reader',
              manufacturer: 'generic',
              connectionStatus: 'not_tested',
              logs: [
                AttendanceDeviceLogEntry(
                  operation: 'raw password detail',
                  outcome: 'private stack trace',
                  errorCode: 'unsafe error details',
                ),
              ],
            ),
          ],
        ),
      ),
    );

    expect(find.text('Unknown operation · Unknown outcome'), findsOneWidget);
    expect(find.textContaining('raw password detail'), findsNothing);
    expect(find.textContaining('private stack trace'), findsNothing);
    expect(find.textContaining('unsafe error details'), findsNothing);
  });

  testWidgets('hides device details without sensitive-read access', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AttendanceDeviceManagement(
          canReadSensitive: false,
          canManage: true,
          devices: [
            AttendanceDeviceRecord(
              id: 'synthetic-private-device',
              name: 'Private device name',
              manufacturer: 'generic',
              connectionStatus: 'not_tested',
            ),
          ],
        ),
      ),
    );

    expect(find.text('You do not have permission to view device information.'), findsOneWidget);
    expect(find.text('Private device name'), findsNothing);
  });

  testWidgets('honors device-scoped management access', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AttendanceDeviceManagement(
          canReadSensitive: true,
          canManage: true,
          devices: [
            AttendanceDeviceRecord(
              id: 'synthetic-scoped-device',
              name: 'Scoped reader',
              manufacturer: 'generic',
              connectionStatus: 'not_tested',
              canManage: false,
            ),
          ],
        ),
      ),
    );

    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
        isNull);
    expect(
      tester.widget<TextField>(
        find.byKey(const ValueKey('attendance-device-interval-draft-synthetic-scoped-device')),
      ).enabled,
      isFalse,
    );
  });

  testWidgets('shows sync configuration separately from disabled execution', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: AttendanceDeviceManagement(
          canReadSensitive: true,
          canManage: false,
          devices: [
            AttendanceDeviceRecord(
              id: 'synthetic-leased-run-device',
              name: 'Synthetic scheduled reader',
              manufacturer: 'generic',
              connectionStatus: 'not_tested',
              automaticSync: true,
              syncExecutionEnabled: false,
              syncSettingsLoaded: true,
              syncRuns: [
                AttendanceDeviceSyncRunEntry(
                  status: 'leased',
                  scheduledAt: DateTime.utc(2025, 1, 1),
                  attemptCount: 1,
                ),
              ],
            ),
          ],
        ),
      ),
    );

    expect(
      find.text('Configured automatic-sync setting: Enabled'),
      findsOneWidget,
    );
    expect(find.text('Scheduled execution: Disabled'), findsOneWidget);
    expect(find.text('Sync run · Unknown status'), findsOneWidget);
    expect(find.textContaining('In progress'), findsNothing);
  });
}
