import 'dart:async';

import 'package:calllogs/activity_bridge.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

const _ink = Color(0xFF173B2D);
const _muted = Color(0xFF65746B);
const _brand = Color(0xFF187A3F);
const _canvas = Color(0xFFF5F8F5);
const _line = Color(0xFFE3EBE4);

void main() {
  runApp(const CompanyConnectApp());
}

class CompanyConnectApp extends StatelessWidget {
  const CompanyConnectApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Sunset',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: _canvas,
        colorScheme: ColorScheme.fromSeed(
          seedColor: _brand,
          surface: Colors.white,
        ),
        navigationBarTheme: const NavigationBarThemeData(
          backgroundColor: Colors.white,
          indicatorColor: Color(0xFFE5F3E9),
          elevation: 0,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: _brand,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
            ),
          ),
        ),
        textTheme: const TextTheme(
          headlineSmall: TextStyle(
            color: _ink,
            fontSize: 24,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.5,
          ),
          titleLarge: TextStyle(
            color: _ink,
            fontSize: 18,
            fontWeight: FontWeight.w700,
          ),
          titleMedium: TextStyle(
            color: _ink,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          bodyMedium: TextStyle(color: _muted, fontSize: 14, height: 1.45),
          labelLarge: TextStyle(fontWeight: FontWeight.w600),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 15,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _line),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _line),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(14),
            borderSide: const BorderSide(color: _brand, width: 1.5),
          ),
        ),
      ),
      home: const AppShell(),
    );
  }
}

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> with WidgetsBindingObserver {
  int _selectedIndex = 0;
  bool _showingPermissionReminder = false;
  bool _showingSimSetupReminder = false;
  bool _automaticPermissionAttempted = false;
  bool _launchInitialized = false;

  static const _titles = ['Overview', 'Call history', 'App usage', 'Device'];
  static const _pages = [
    HomeDashboard(),
    CallHistoryScreen(),
    AppUsageScreen(),
    DeviceScreen(),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initializeConnection());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshAndContinueSetup());
    }
  }

  Future<void> _initializeConnection() async {
    await ActivityBridge.instance.refresh();
    if ((ActivityBridge.instance.status.value['simNumber'] as String? ?? '')
        .isNotEmpty) {
      await ActivityBridge.instance.ping();
    }
    if (!mounted) return;
    _launchInitialized = true;
    await _continueLaunchSetup();
  }

  Future<void> _refreshAndContinueSetup() async {
    await ActivityBridge.instance.refresh();
    if (_launchInitialized && mounted) {
      await _continueLaunchSetup();
    }
  }

  Future<void> _continueLaunchSetup() async {
    final status = ActivityBridge.instance.status.value;
    final callPermissionMissing = status['callLogPermission'] == false;
    final usagePermissionMissing = status['usageAccessPermission'] == false;
    if (callPermissionMissing || usagePermissionMissing) {
      if (!_automaticPermissionAttempted) {
        _automaticPermissionAttempted = true;
        await _enableRequiredPermissions(context);
        final updatedStatus = ActivityBridge.instance.status.value;
        if (updatedStatus['callLogPermission'] == true &&
            updatedStatus['usageAccessPermission'] == true) {
          await _showSimSetupReminderIfNeeded();
        }
      } else {
        await _showPermissionReminderIfNeeded();
      }
      return;
    }
    if (status['callLogPermission'] == true &&
        status['usageAccessPermission'] == true) {
      await _showSimSetupReminderIfNeeded();
    }
  }

  Future<void> _showPermissionReminderIfNeeded() async {
    final status = ActivityBridge.instance.status.value;
    final callPermissionMissing = status['callLogPermission'] == false;
    final usagePermissionMissing = status['usageAccessPermission'] == false;
    if ((!callPermissionMissing && !usagePermissionMissing) ||
        _showingPermissionReminder ||
        !mounted) {
      return;
    }

    _showingPermissionReminder = true;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Permissions needed'),
        content: const Text(
          'Activity sync needs Call Log and Usage Access permissions. '
          'Android may require Settings to enable them. If Android blocks '
          'Call Log as a restricted permission, open Sunset app info, tap '
          'the three-dot menu, and allow restricted settings before retrying.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('Not now'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              unawaited(_enableRequiredPermissions(context));
            },
            child: const Text('Set up permissions'),
          ),
        ],
      ),
    );
    _showingPermissionReminder = false;
  }

  Future<void> _showSimSetupReminderIfNeeded() async {
    final status = ActivityBridge.instance.status.value;
    final simNumber = status['simNumber'] as String? ?? '';
    final selectedSubscriptionId = status['selectedSubscriptionId'] as int?;
    if ((simNumber.isNotEmpty && selectedSubscriptionId != null) ||
        _showingSimSetupReminder ||
        !mounted) {
      return;
    }

    _showingSimSetupReminder = true;
    final openSettings = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Finish company SIM setup'),
        content: const Text(
          'Save the company phone number and choose the SIM slot used for work calls. This helps keep calls from other SIMs out of company reports.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Later'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Set up SIM'),
          ),
        ],
      ),
    );
    _showingSimSetupReminder = false;
    if (openSettings == true && mounted) {
      _openPage('Settings');
    }
  }

  void _openPage(String title) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => DetailScreen(title: title)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: _canvas,
        scrolledUnderElevation: 0,
        titleSpacing: 20,
        title: Row(
          children: [
            Image.asset(
              'assets/sunsetlogo.png',
              width: 48,
              height: 42,
              fit: BoxFit.contain,
              semanticLabel: 'Sunset logo',
            ),
            const SizedBox(width: 11),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _titles[_selectedIndex],
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'SUNSET COMPANY DEVICE',
                  style: TextStyle(
                    color: _muted,
                    fontSize: 9,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Employee profile',
            onPressed: () => _openPage('Employee profile'),
            icon: const Icon(Icons.account_circle_outlined, color: _ink),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: IndexedStack(index: _selectedIndex, children: _pages),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedIndex,
        onDestinationSelected: (index) {
          setState(() => _selectedIndex = index);
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.grid_view_outlined),
            selectedIcon: Icon(Icons.grid_view_rounded),
            label: 'Home',
          ),
          NavigationDestination(
            icon: Icon(Icons.call_outlined),
            selectedIcon: Icon(Icons.call),
            label: 'Calls',
          ),
          NavigationDestination(
            icon: Icon(Icons.bar_chart_outlined),
            selectedIcon: Icon(Icons.bar_chart),
            label: 'Usage',
          ),
          NavigationDestination(
            icon: Icon(Icons.smartphone_outlined),
            selectedIcon: Icon(Icons.smartphone),
            label: 'Device',
          ),
        ],
      ),
    );
  }
}

class HomeDashboard extends StatelessWidget {
  const HomeDashboard({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: ActivityBridge.instance.status,
      builder: (context, status, _) {
        final simNumber = status['simNumber'] as String? ?? '';
        final matched = status['matched'];
        final employeeName = status['employeeName'] as String?;
        final selectedSubscriptionId = status['selectedSubscriptionId'] as int?;
        final lastError = status['lastError'] as String? ?? '';
        final syncWarning = status['lastSyncWarning'] as String? ?? '';
        final simVerificationFailed =
            '$lastError $syncWarning'.contains(
              'company SIM could not be verified',
            ) ||
            '$lastError $syncWarning'.contains(
              'could not be linked to an active company SIM',
            ) ||
            '$lastError $syncWarning'.contains(
              'No recent call records matched the selected company SIM slot',
            );
        final lastSuccess = status['lastSuccess'] as String? ?? '';
        final usageAccess = status['usageAccessPermission'];

        final simSubtitle = simNumber.isEmpty
            ? 'Company number not set'
            : simVerificationFailed
            ? 'Employee linked; Android could not verify SIM calls'
            : matched == true
            ? 'Linked to ${employeeName ?? 'employee'}'
                  '${selectedSubscriptionId == null ? '' : ' · SIM slot selected'}'
            : matched == false
            ? 'Number not linked to an employee'
            : 'Checking employee link';
        final simStatus = simNumber.isEmpty
            ? 'Setup needed'
            : simVerificationFailed
            ? 'Not verified'
            : matched == true
            ? 'Connected'
            : matched == false
            ? 'Not linked'
            : 'Checking';
        final usageSubtitle = usageAccess == true
            ? 'Permission enabled'
            : usageAccess == false
            ? 'Enable Usage Access in Android Settings'
            : 'Permission status not checked';
        final usageStatus = usageAccess == true
            ? 'Enabled'
            : usageAccess == false
            ? 'Setup needed'
            : 'Checking';
        final syncStatus = lastSuccess.isEmpty
            ? 'Not synced'
            : lastError.isNotEmpty || syncWarning.isNotEmpty
            ? 'Needs attention'
            : 'Synced';
        final syncSubtitle = lastError.isNotEmpty || syncWarning.isNotEmpty
            ? lastError.isNotEmpty
                  ? lastError
                  : syncWarning
            : lastSuccess.isNotEmpty
            ? 'Last successful sync: $lastSuccess'
            : 'No successful sync yet';

        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
          children: [
            Text(
              'Your work device, at a glance',
              style: Theme.of(context).textTheme.headlineSmall,
            ),
            const SizedBox(height: 6),
            Text(
              'Activity sync starts after you save the company SIM number and enable the required Android permissions.',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 22),
            _SetupBanner(onTap: () => _push(context, 'Settings')),
            const SizedBox(height: 20),
            const _SectionHeading(title: 'Today'),
            const SizedBox(height: 12),
            Row(
              children: const [
                Expanded(
                  child: _MetricCard(
                    icon: Icons.call_outlined,
                    label: 'Calls',
                    value: '--',
                    detail: 'Visible to admins only',
                    tint: Color(0xFFFFEFED),
                    iconColor: Color(0xFFD84C43),
                  ),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: _MetricCard(
                    icon: Icons.timelapse_outlined,
                    label: 'App usage',
                    value: '--',
                    detail: 'Visible to admins only',
                    tint: Color(0xFFEAF6F2),
                    iconColor: Color(0xFF187743),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            const _SectionHeading(title: 'Device readiness'),
            const SizedBox(height: 12),
            _StatusTile(
              icon: Icons.sim_card_outlined,
              title: 'Company SIM',
              subtitle: simSubtitle,
              status: simStatus,
              onTap: () => _push(context, 'SIM information'),
            ),
            const SizedBox(height: 10),
            _StatusTile(
              icon: Icons.insights_outlined,
              title: 'Usage Access',
              subtitle: usageSubtitle,
              status: usageStatus,
              onTap: () => _push(context, 'Permission status'),
            ),
            const SizedBox(height: 10),
            _StatusTile(
              icon: Icons.sync_outlined,
              title: 'Synchronization',
              subtitle: syncSubtitle,
              status: syncStatus,
              onTap: () => _push(context, 'Synchronization status'),
            ),
            const SizedBox(height: 22),
            const _PrivacyNote(),
          ],
        );
      },
    );
  }
}

class CallHistoryScreen extends StatelessWidget {
  const CallHistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: ActivityBridge.instance.status,
      builder: (context, status, _) {
        final simNumber = status['simNumber'] as String? ?? '';
        final rows = <(String, String)>[
          (
            'Call Log permission',
            status['callLogPermission'] == true ? 'Enabled' : 'Needs setup',
          ),
          ('Company SIM number', simNumber.isEmpty ? 'Not set' : simNumber),
          (
            'Company SIM slot',
            status['selectedSubscriptionId'] == null
                ? 'Not selected'
                : 'Selected',
          ),
          ('Calls waiting to sync', '${status['pendingCalls'] ?? 0}'),
          ('Calls accepted by server', '${status['syncedCalls'] ?? 0}'),
          ('Last call sync', _statusTime(status['lastCallSyncAt'])),
        ];
        return ListView(
          key: const ValueKey('call-tab-list'),
          padding: const EdgeInsets.all(20),
          children: [
            const _InfoPanel(
              icon: Icons.call_outlined,
              title: 'Call reports are admin-only',
              description: 'This employee app does not show call numbers or call history. Your administrator can view verified company-SIM calls in the dashboard.',
            ),
            const SizedBox(height: 16),
            _InfoRows(rows: rows),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _push(context, 'Settings'),
              icon: const Icon(Icons.settings_outlined),
              label: const Text('Check company SIM setup'),
            ),
            OutlinedButton.icon(
              onPressed: () => _push(context, 'Synchronization status'),
              icon: const Icon(Icons.sync),
              label: const Text('View sync status'),
            ),
          ],
        );
      },
    );
  }
}

class AppUsageScreen extends StatelessWidget {
  const AppUsageScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: ActivityBridge.instance.status,
      builder: (context, status, _) {
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const _InfoPanel(
              icon: Icons.bar_chart_outlined,
              title: 'Usage reports are admin-only',
              description: 'App names and usage durations are sent securely to the company dashboard. They are not displayed in this employee app.',
            ),
            const SizedBox(height: 16),
            const _UsagePermissionCard(),
            const SizedBox(height: 12),
            _InfoRows(
              rows: [
                ('Last usage sync', _statusTime(status['lastUsageSyncAt'])),
                ('Overall sync', _statusTime(status['lastSuccess'])),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _push(context, 'Permission status'),
              icon: const Icon(Icons.security_outlined),
              label: const Text('Check Usage Access'),
            ),
            OutlinedButton.icon(
              onPressed: () => _push(context, 'Synchronization status'),
              icon: const Icon(Icons.sync),
              label: const Text('View sync status'),
            ),
          ],
        );
      },
    );
  }
}

class DeviceScreen extends StatelessWidget {
  const DeviceScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: _line),
          ),
          child: const Column(
            children: [
              CircleAvatar(
                radius: 28,
                backgroundColor: Color(0xFFE5F3E9),
                child: Icon(Icons.smartphone, color: _brand, size: 28),
              ),
              SizedBox(height: 12),
              Text(
                'Company phone setup',
                style: TextStyle(
                  color: _ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                ),
              ),
              SizedBox(height: 5),
              Text(
                'Save the company SIM number and grant the required permissions to start synchronization.',
                textAlign: TextAlign.center,
                style: TextStyle(color: _muted, height: 1.45),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _MenuTile(
          icon: Icons.sim_card_outlined,
          title: 'SIM information',
          subtitle: 'Company SIM verification',
          onTap: () => _push(context, 'SIM information'),
        ),
        _MenuTile(
          icon: Icons.security_outlined,
          title: 'Permission status',
          subtitle: 'Usage Access and collection permissions',
          onTap: () => _push(context, 'Permission status'),
        ),
        _MenuTile(
          icon: Icons.sync_outlined,
          title: 'Synchronization status',
          subtitle: 'Pending and completed records',
          onTap: () => _push(context, 'Synchronization status'),
        ),
        _MenuTile(
          icon: Icons.settings_outlined,
          title: 'Settings',
          subtitle: 'Privacy information and app preferences',
          onTap: () => _push(context, 'Settings'),
        ),
      ],
    );
  }
}

class DetailScreen extends StatelessWidget {
  const DetailScreen({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final isLogin = title == 'Employee sign in';
    final description = switch (title) {
      'SIM information' => 'The API matches this number to the employee record. For call uploads, Android must also identify the active subscription and call phone-account ID; calls that cannot be verified are skipped.',
      'Permission status' => 'Call-log access requires Android runtime permission. Usage Access must be enabled manually in Android Settings. Permission changes are reported with the next API request.',
      'Synchronization status' => 'View the locally queued call records, last attempt, last successful sync, and the most recent API or collection error.',
      'Employee profile' => 'No employee is signed in. Your profile and registered devices will appear here after authentication is connected.',
      'Settings' => 'Company monitoring disclosure: when enabled by your organization, this app is intended to report verified company-SIM call records and app usage statistics from this company device. It does not collect message content, passwords, browsing history, screenshots, or recordings.',
      _ => 'Sign in is not connected because the company authentication API has not been provided. No account information is sent from this screen.',
    };

    return Scaffold(
      backgroundColor: _canvas,
      appBar: AppBar(
        title: Text(title),
        backgroundColor: _canvas,
        scrolledUnderElevation: 0,
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (isLogin)
            const _LoginForm()
          else if (title == 'Settings')
            const _SettingsForm()
          else if (title == 'Synchronization status')
            const _SyncStatusPanel()
          else ...[
            _InfoPanel(
              icon: _detailIcon(title),
              title: _detailStatus(title),
              description: description,
            ),
            const SizedBox(height: 16),
            if (title == 'Permission status')
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilledButton.icon(
                    onPressed: () => _enableRequiredPermissions(context),
                    icon: const Icon(Icons.checklist),
                    label: const Text('Set up permissions'),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Tap once to allow call access, then turn on Usage Access in the screen that opens and return here.',
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<Map<String, dynamic>>(
                    valueListenable: ActivityBridge.instance.status,
                    builder: (context, status, _) => Text(
                      'Call log: ${status['callLogPermission'] == true ? 'Enabled' : 'Not enabled'} · '
                      'Usage Access: ${status['usageAccessPermission'] == true ? 'Enabled' : 'Not enabled'}',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            if (title == 'SIM information')
              ValueListenableBuilder<Map<String, dynamic>>(
                valueListenable: ActivityBridge.instance.status,
                builder: (context, status, _) {
                  final simNumber = status['simNumber'] as String?;
                  final matched = status['matched'];
                  return _InfoRows(
                    rows: [
                      (
                        'Company number',
                        simNumber == null || simNumber.isEmpty
                            ? 'Not set'
                            : simNumber,
                      ),
                      (
                        'Employee match',
                        matched == true
                            ? status['employeeName'] as String? ?? 'Matched'
                            : matched == false
                            ? 'Not linked'
                            : 'Not checked',
                      ),
                      (
                        'Call-log permission',
                        status['callLogPermission'] == true
                            ? 'Enabled'
                            : 'Not enabled',
                      ),
                    ],
                  );
                },
              ),
            if (title == 'Employee profile')
              FilledButton(
                onPressed: () => _push(context, 'Employee sign in'),
                child: const Text('Sign in'),
              ),
          ],
        ],
      ),
    );
  }
}

class _LoginForm extends StatefulWidget {
  const _LoginForm();

  @override
  State<_LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<_LoginForm> {
  final _employeeController = TextEditingController();
  final _passwordController = TextEditingController();

  @override
  void dispose() {
    _employeeController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _InfoPanel(
          icon: Icons.lock_outline,
          title: 'Secure employee access',
          description: 'Authentication is not active yet. Your credentials will not be sent until the company backend is connected.',
        ),
        const SizedBox(height: 22),
        TextField(
          controller: _employeeController,
          autofillHints: const [AutofillHints.username],
          decoration: const InputDecoration(
            labelText: 'Employee ID or work email',
            prefixIcon: Icon(Icons.person_outline),
          ),
        ),
        const SizedBox(height: 14),
        TextField(
          controller: _passwordController,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: const InputDecoration(
            labelText: 'Password',
            prefixIcon: Icon(Icons.lock_outline),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () => _showNotConfigured(context, 'Employee sign in'),
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 15),
          ),
          child: const Text('Sign in'),
        ),
        const SizedBox(height: 16),
        const _PrivacyNote(),
      ],
    );
  }
}

class _SettingsForm extends StatefulWidget {
  const _SettingsForm();

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  final _simController = TextEditingController();
  List<Map<String, dynamic>> _availableSims = [];
  int? _selectedSubscriptionId;
  bool _saving = false;
  bool _loadingSims = false;
  bool _savingSimSelection = false;
  String? _message;
  String? _simSelectionMessage;

  @override
  void initState() {
    super.initState();
    _simController.text =
        ActivityBridge.instance.status.value['simNumber'] as String? ?? '';
    unawaited(_loadSavedSim());
  }

  Future<void> _loadSavedSim() async {
    await ActivityBridge.instance.refresh();
    if (mounted && _simController.text.isEmpty) {
      _simController.text =
          ActivityBridge.instance.status.value['simNumber'] as String? ?? '';
    }
    final status = ActivityBridge.instance.status.value;
    _selectedSubscriptionId = status['selectedSubscriptionId'] as int?;
    if (status['callLogPermission'] == true) {
      await _loadActiveSims();
    } else if (mounted) {
      setState(() {
        _simSelectionMessage =
            'Grant Call Log and Phone permissions to list active SIM slots.';
      });
    }
  }

  Future<void> _loadActiveSims() async {
    setState(() {
      _loadingSims = true;
      _simSelectionMessage = null;
    });
    try {
      final options = await ActivityBridge.instance.activeSims();
      if (!mounted) return;
      final status = ActivityBridge.instance.status.value;
      final savedSelection = status['selectedSubscriptionId'] as int?;
      setState(() {
        _availableSims = options;
        _selectedSubscriptionId =
            options.any((sim) => sim['subscriptionId'] == savedSelection)
            ? savedSelection
            : null;
        if (options.isEmpty) {
          _simSelectionMessage =
              'No active SIM slots were found on this phone.';
        }
      });
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _simSelectionMessage =
              error.message ?? 'Could not read the active SIM slots.';
        });
      }
    } finally {
      if (mounted) setState(() => _loadingSims = false);
    }
  }

  Future<void> _saveCompanySimSlot() async {
    final subscriptionId = _selectedSubscriptionId;
    if (subscriptionId == null) return;
    setState(() {
      _savingSimSelection = true;
      _simSelectionMessage = null;
    });
    try {
      await ActivityBridge.instance.selectCompanySimSlot(subscriptionId);
      if (mounted) {
        setState(() {
          _simSelectionMessage =
              'SIM slot saved. Only calls assigned to this slot can sync.';
        });
      }
    } on PlatformException catch (error) {
      if (mounted) {
        setState(() {
          _simSelectionMessage =
              error.message ?? 'Could not save this SIM slot.';
        });
      }
    } finally {
      if (mounted) setState(() => _savingSimSelection = false);
    }
  }

  String _simLabel(Map<String, dynamic> sim) {
    final slotIndex = sim['slotIndex'] as int? ?? -1;
    final carrierName = (sim['carrierName'] as String? ?? '').trim();
    final slot = slotIndex < 0 ? 'SIM slot' : 'SIM ${slotIndex + 1}';
    return carrierName.isEmpty ? slot : '$slot · $carrierName';
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _message = null;
    });
    try {
      final result = await ActivityBridge.instance.saveSim(_simController.text);
      setState(() {
        _selectedSubscriptionId = result['selectedSubscriptionId'] as int?;
        _message =
            result['connectionMessage'] as String? ??
            'SIM saved. Connection checked.';
      });
    } on PlatformException catch (error) {
      setState(() => _message = error.message ?? error.code);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _simController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _InfoPanel(
          icon: Icons.sim_card_outlined,
          title: 'Company SIM number',
          description: 'Enter the company SIM number once. Sunset will save it on this device and check which employee it is linked to.',
        ),
        const SizedBox(height: 18),
        TextField(
          key: const ValueKey('company-sim-number'),
          controller: _simController,
          onChanged: (_) => setState(() {}),
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Company SIM number',
            hintText: 'e.g. 01711000001',
            prefixIcon: Icon(Icons.phone_android_outlined),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Checking…' : 'Save and check connection'),
        ),
        if (_message != null) ...[
          const SizedBox(height: 12),
          Text(
            _message!,
            style: TextStyle(
              color: _message!.startsWith('Connected as')
                  ? const Color(0xFF187A3F)
                  : _muted,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        const SizedBox(height: 22),
        const _InfoPanel(
          icon: Icons.sim_card_outlined,
          title: 'Company SIM slot',
          description: 'If Android cannot read the SIM phone number, select the slot that contains the company SIM. Calls from other SIM slots will not be sent. Confirm the slot with your company before saving.',
        ),
        const SizedBox(height: 14),
        if (_availableSims.isNotEmpty)
          DropdownButtonFormField<int>(
            key: const ValueKey('company-sim-slot'),
            initialValue:
                _availableSims.any(
                  (sim) => sim['subscriptionId'] == _selectedSubscriptionId,
                )
                ? _selectedSubscriptionId
                : null,
            decoration: const InputDecoration(labelText: 'Company SIM slot'),
            items: _availableSims
                .map(
                  (sim) => DropdownMenuItem<int>(
                    value: sim['subscriptionId'] as int,
                    child: Text(_simLabel(sim)),
                  ),
                )
                .toList(),
            onChanged: _savingSimSelection
                ? null
                : (value) => setState(() => _selectedSubscriptionId = value),
          )
        else
          Text(
            _simSelectionMessage ??
                'Grant Phone permission, then load the active SIM slots.',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _loadingSims ? null : _loadActiveSims,
          icon: const Icon(Icons.refresh),
          label: Text(_loadingSims ? 'Loading SIM slots…' : 'Refresh SIM list'),
        ),
        FilledButton(
          onPressed:
              _savingSimSelection ||
                  _selectedSubscriptionId == null ||
                  _simController.text.trim().isEmpty
              ? null
              : _saveCompanySimSlot,
          child: Text(
            _savingSimSelection
                ? 'Saving SIM slot…'
                : 'Use selected SIM for calls',
          ),
        ),
        if (_simSelectionMessage != null && _availableSims.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            _simSelectionMessage!,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ],
        const SizedBox(height: 16),
        const _PrivacyNote(),
      ],
    );
  }
}

class _SyncStatusPanel extends StatefulWidget {
  const _SyncStatusPanel();

  @override
  State<_SyncStatusPanel> createState() => _SyncStatusPanelState();
}

class _SyncStatusPanelState extends State<_SyncStatusPanel> {
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    unawaited(ActivityBridge.instance.refresh());
  }

  Future<void> _syncNow() async {
    setState(() => _syncing = true);
    try {
      await ActivityBridge.instance.syncNow();
    } on PlatformException {
      // The error is exposed in the status notifier and displayed below.
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  String _display(Object? value) =>
      value == null || value.toString().isEmpty ? 'Never' : value.toString();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: ActivityBridge.instance.status,
      builder: (context, status, _) {
        final rows = <(String, String)>[
          ('Connection', _display(status['connectionMessage'])),
          ('Pending calls', '${status['pendingCalls'] ?? 0}'),
          ('Synced calls', '${status['syncedCalls'] ?? 0}'),
          ('Rejected calls', '${status['rejectedCalls'] ?? 0}'),
          ('Last successful sync', _display(status['lastSuccess'])),
          ('Last attempted sync', _display(status['lastAttempt'])),
        ];
        final lastError = status['lastError'] as String?;
        final syncWarning = status['lastSyncWarning'] as String?;
        final error = lastError?.isNotEmpty == true ? lastError : syncWarning;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _InfoRows(rows: rows),
            if (error != null && error.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                error,
                style: const TextStyle(color: Color(0xFF9A3D35), fontSize: 13),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _syncing ? null : _syncNow,
              icon: const Icon(Icons.sync),
              label: Text(_syncing ? 'Synchronizing…' : 'Sync now'),
            ),
          ],
        );
      },
    );
  }
}

class _SetupBanner extends StatelessWidget {
  const _SetupBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: _ink,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: const Icon(Icons.person_add_alt_1, color: Colors.white),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: ValueListenableBuilder<Map<String, dynamic>>(
                  valueListenable: ActivityBridge.instance.status,
                  builder: (context, status, _) {
                    final hasSim =
                        (status['simNumber'] as String? ?? '').isNotEmpty;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          status['connectionMessage'] as String? ??
                              (hasSim
                                  ? 'Checking company connection…'
                                  : 'Add your company SIM number'),
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          (status['lastError'] as String?)?.isNotEmpty == true
                              ? status['lastError'] as String
                              : (status['lastSyncWarning'] as String?)
                                        ?.isNotEmpty ==
                                    true
                              ? status['lastSyncWarning'] as String
                              : 'Tap to open connection settings',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFFD4DCEC),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const Icon(
                Icons.arrow_forward_ios,
                color: Colors.white,
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MetricCard extends StatelessWidget {
  const _MetricCard({
    required this.icon,
    required this.label,
    required this.value,
    required this.detail,
    required this.tint,
    required this.iconColor,
  });

  final IconData icon;
  final String label;
  final String value;
  final String detail;
  final Color tint;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(17),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: tint,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: iconColor, size: 18),
              ),
              const Spacer(),
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            value,
            style: const TextStyle(
              color: _ink,
              fontSize: 25,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(detail, style: const TextStyle(color: _muted, fontSize: 11)),
        ],
      ),
    );
  }
}

class _StatusTile extends StatelessWidget {
  const _StatusTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.status,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String status;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(15),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: _line),
          ),
          child: Row(
            children: [
              Icon(icon, color: _muted, size: 21),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(color: _muted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    status,
                    style: const TextStyle(
                      color: Color(0xFF996A14),
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Icon(Icons.chevron_right, color: _muted, size: 18),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(title, style: Theme.of(context).textTheme.titleMedium);
  }
}

class _PrivacyNote extends StatelessWidget {
  const _PrivacyNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF3F8),
        borderRadius: BorderRadius.circular(14),
      ),
      child: const Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.verified_user_outlined, color: _muted, size: 19),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Activity reporting is limited to company-device usage and verified company SIM calls. Private content is not collected.',
              style: TextStyle(color: _muted, fontSize: 12, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}

class _UsagePermissionCard extends StatelessWidget {
  const _UsagePermissionCard();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Map<String, dynamic>>(
      valueListenable: ActivityBridge.instance.status,
      builder: (context, status, _) {
        final enabled = status['usageAccessPermission'] == true;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: enabled ? const Color(0xFFEAF6F2) : const Color(0xFFFFF8E9),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: enabled
                  ? const Color(0xFFD8EDE3)
                  : const Color(0xFFF4E5C5),
            ),
          ),
          child: Row(
            children: [
              Icon(
                enabled ? Icons.check_circle_outline : Icons.info_outline,
                color: enabled
                    ? const Color(0xFF187743)
                    : const Color(0xFF9A6B18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  enabled
                      ? 'Usage Access is enabled. App usage will be included in the next sync.'
                      : 'Usage Access is not enabled. Allow it in Permission Status to report app usage.',
                  style: TextStyle(
                    color: enabled
                        ? const Color(0xFF226447)
                        : const Color(0xFF77551D),
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _InfoPanel extends StatelessWidget {
  const _InfoPanel({
    required this.icon,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: _brand, size: 25),
          const SizedBox(height: 12),
          Text(title, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 7),
          Text(description),
        ],
      ),
    );
  }
}

class _InfoRows extends StatelessWidget {
  const _InfoRows({required this.rows});

  final List<(String, String)> rows;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _line),
      ),
      child: Column(
        children: [
          for (var index = 0; index < rows.length; index++) ...[
            if (index > 0) const Divider(height: 1, color: _line),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      rows[index].$1,
                      style: const TextStyle(color: _muted),
                    ),
                  ),
                  Text(
                    rows[index].$2,
                    style: const TextStyle(
                      color: _ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MenuTile extends StatelessWidget {
  const _MenuTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      leading: Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: _line),
          borderRadius: BorderRadius.circular(13),
        ),
        child: Icon(icon, color: _brand, size: 21),
      ),
      title: Text(
        title,
        style: const TextStyle(color: _ink, fontWeight: FontWeight.w600),
      ),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right, color: _muted),
      onTap: onTap,
    );
  }
}

void _push(BuildContext context, String title) {
  Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => DetailScreen(title: title)));
}

String _statusTime(Object? value) => value == null || value.toString().isEmpty
    ? 'Not synced yet'
    : value.toString();

IconData _detailIcon(String title) => switch (title) {
  'SIM information' => Icons.sim_card_outlined,
  'Permission status' => Icons.security_outlined,
  'Synchronization status' => Icons.sync_outlined,
  'Employee profile' => Icons.account_circle_outlined,
  'Settings' => Icons.settings_outlined,
  _ => Icons.lock_outline,
};

String _detailStatus(String title) => switch (title) {
  'SIM information' => 'SIM not verified',
  'Permission status' => 'Status not checked',
  'Synchronization status' => 'Not connected',
  'Employee profile' => 'Not signed in',
  'Settings' => 'Privacy & preferences',
  _ => 'Authentication not configured',
};

Future<void> _showNotConfigured(BuildContext context, String feature) async {
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('$feature not configured'),
      content: const Text(
        'This feature needs the company backend or Android native integration, which has not been provided in this project yet.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('OK'),
        ),
      ],
    ),
  );
}

Future<void> _enableRequiredPermissions(BuildContext context) async {
  try {
    final callPermissionGranted = await ActivityBridge.instance
        .requestCallPermission();
    await ActivityBridge.instance.refresh();
    if (!callPermissionGranted ||
        ActivityBridge.instance.status.value['callLogPermission'] != true) {
      await ActivityBridge.instance.openAppSettings();
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enable Call Log and Phone permissions in app settings. If access is restricted, use the three-dot menu to allow restricted settings, then return and try again.',
            ),
          ),
        );
      }
      return;
    }
    final usageAccessGranted =
        ActivityBridge.instance.status.value['usageAccessPermission'] == true;
    if (!usageAccessGranted) {
      await ActivityBridge.instance.openUsageSettings();
    }
  } on PlatformException catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.message ?? 'Could not start permission setup.'),
        ),
      );
    }
  }
}
