import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:calllogs/main.dart';

void main() {
  const activityChannel = MethodChannel('com.sunset.call_activity');

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, null);
  });

  testWidgets('dashboard makes unconfigured tracking status explicit', (
    tester,
  ) async {
    await tester.pumpWidget(const CompanyConnectApp());

    expect(find.text('Your work device, at a glance'), findsOneWidget);
    expect(find.text('Add your company SIM number'), findsOneWidget);
    expect(find.text('Visible to admins only'), findsNWidgets(2));
  });

  testWidgets('dashboard reflects linked SIM and call verification warning', (
    tester,
  ) async {
    final status = {
      'simNumber': '01711000001',
      'matched': true,
      'employeeName': 'Asad',
      'selectedSubscriptionId': 23,
      'connectionMessage': 'Connected as Asad',
      'callLogPermission': true,
      'usageAccessPermission': true,
      'lastSuccess': '2026-12-15T14:07:58+06:00',
      'lastError': '',
      'lastSyncWarning': '1009 call record(s) were not uploaded because the company SIM could not be verified.',
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, (call) async {
          if (call.method == 'getStatus' || call.method == 'ping') {
            return status;
          }
          return null;
        });

    await tester.pumpWidget(const CompanyConnectApp());
    await tester.pumpAndSettle();

    expect(
      find.text('Employee linked; Android could not verify SIM calls'),
      findsOneWidget,
    );
    expect(find.text('Not verified'), findsOneWidget);
    expect(find.text('Setup needed'), findsNothing);
    expect(find.textContaining('1009 call record(s)'), findsOneWidget);
  });

  testWidgets('call tab explains reports are admin-only', (tester) async {
    await tester.pumpWidget(const CompanyConnectApp());

    await tester.tap(find.text('Calls').last);
    await tester.pumpAndSettle();

    expect(find.text('Call reports are admin-only'), findsOneWidget);
    await tester.drag(
      find.byKey(const ValueKey('call-tab-list')),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    expect(find.text('Check company SIM setup'), findsOneWidget);
    expect(find.text('No call records yet'), findsNothing);
  });

  testWidgets('usage tab explains reports are admin-only', (tester) async {
    await tester.pumpWidget(const CompanyConnectApp());

    await tester.tap(find.text('Usage').last);
    await tester.pumpAndSettle();

    expect(find.text('Usage reports are admin-only'), findsOneWidget);
    expect(find.text('Check Usage Access'), findsOneWidget);
    expect(find.text('No usage data'), findsNothing);
  });

  testWidgets('settings saves the company SIM and shows ping result', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, (call) async {
          if (call.method == 'getStatus') {
            return {'simNumber': ''};
          }
          if (call.method == 'saveSim') {
            return {
              'simNumber': '01711000001',
              'connectionMessage': 'Connected as Employee',
            };
          }
          return null;
        });

    await tester.pumpWidget(const CompanyConnectApp());
    await tester.tap(find.text('Device').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('company-sim-number')),
      '01711000001',
    );
    await tester.tap(find.text('Save and check connection'));
    await tester.pumpAndSettle();

    expect(find.text('Connected as Employee'), findsOneWidget);
  });

  testWidgets('settings can select an active company SIM slot', (tester) async {
    var selectedSubscriptionId = 23;
    var savedSubscriptionId = 0;
    final initialStatus = {
      'simNumber': '01711000001',
      'matched': true,
      'employeeName': 'Employee',
      'connectionMessage': 'Connected as Employee',
      'callLogPermission': true,
      'usageAccessPermission': true,
      'selectedSubscriptionId': null,
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, (call) async {
          if (call.method == 'getStatus' || call.method == 'ping') {
            return initialStatus;
          }
          if (call.method == 'getActiveSims') {
            return [
              {
                'subscriptionId': 23,
                'slotIndex': 0,
                'carrierName': 'Grameenphone',
                'selected': false,
              },
              {
                'subscriptionId': 24,
                'slotIndex': 1,
                'carrierName': 'Robi',
                'selected': false,
              },
            ];
          }
          if (call.method == 'selectCompanySim') {
            selectedSubscriptionId = call.arguments['subscriptionId'] as int;
            savedSubscriptionId = selectedSubscriptionId;
            return {
              ...initialStatus,
              'selectedSubscriptionId': selectedSubscriptionId,
            };
          }
          return null;
        });

    await tester.pumpWidget(const CompanyConnectApp());
    await tester.pumpAndSettle();
    if (find.text('Finish company SIM setup').evaluate().isNotEmpty) {
      await tester.tap(find.text('Later'));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Device').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.byKey(const ValueKey('company-sim-slot')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('company-sim-slot')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SIM 1 · Grameenphone').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use selected SIM for calls'));
    await tester.pumpAndSettle();

    expect(savedSubscriptionId, 23);
    expect(
      find.text('SIM slot saved. Only calls assigned to this slot can sync.'),
      findsOneWidget,
    );
  });

  testWidgets('saved company SIM is pinged when the app opens', (tester) async {
    var pingCount = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, (call) async {
          if (call.method == 'getStatus') {
            return {'simNumber': '01711000001'};
          }
          if (call.method == 'ping') {
            pingCount++;
            return {
              'simNumber': '01711000001',
              'connectionMessage': 'Connected as Employee',
            };
          }
          return null;
        });

    await tester.pumpWidget(const CompanyConnectApp());
    await tester.pumpAndSettle();

    expect(pingCount, 1);
    expect(find.text('Connected as Employee'), findsOneWidget);
  });

  testWidgets('app opening starts the missing-permission flow', (tester) async {
    var callPermissionRequests = 0;
    var usageSettingsOpened = 0;
    var callPermissionGranted = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, (call) async {
          if (call.method == 'getStatus') {
            return {
              'callLogPermission': callPermissionGranted,
              'usageAccessPermission': false,
            };
          }
          if (call.method == 'requestCallPermission') {
            callPermissionRequests++;
            callPermissionGranted = true;
            return true;
          }
          if (call.method == 'openUsageSettings') {
            usageSettingsOpened++;
            return null;
          }
          return null;
        });

    await tester.pumpWidget(const CompanyConnectApp());
    await tester.pumpAndSettle();

    expect(callPermissionRequests, 1);
    expect(usageSettingsOpened, 1);
  });

  testWidgets('app prompts to choose company SIM after permissions are ready', (
    tester,
  ) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, (call) async {
          if (call.method == 'getStatus') {
            return {
              'callLogPermission': true,
              'usageAccessPermission': true,
              'simNumber': '',
              'selectedSubscriptionId': null,
            };
          }
          return null;
        });

    await tester.pumpWidget(const CompanyConnectApp());
    await tester.pumpAndSettle();
    expect(find.text('Finish company SIM setup'), findsOneWidget);
    expect(find.text('Set up SIM'), findsOneWidget);
  });

  testWidgets('denied startup call permission opens app settings', (
    tester,
  ) async {
    var appSettingsOpened = 0;
    var usageSettingsOpened = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(activityChannel, (call) async {
          if (call.method == 'getStatus') {
            return {'callLogPermission': false, 'usageAccessPermission': false};
          }
          if (call.method == 'requestCallPermission') return false;
          if (call.method == 'openAppSettings') {
            appSettingsOpened++;
            return null;
          }
          if (call.method == 'openUsageSettings') {
            usageSettingsOpened++;
            return null;
          }
          return null;
        });

    await tester.pumpWidget(const CompanyConnectApp());
    await tester.pumpAndSettle();

    expect(appSettingsOpened, 1);
    expect(usageSettingsOpened, 0);
    expect(
      find.textContaining('Enable Call Log and Phone permissions'),
      findsOneWidget,
    );
  });
}
