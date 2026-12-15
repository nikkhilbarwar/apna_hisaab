import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apna_hisaab/core/app_root.dart';
import 'package:apna_hisaab/core/widgets/app_bottom_sheet.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/providers/staff_provider.dart';
import 'package:apna_hisaab/providers/transaction_provider.dart';
import 'package:apna_hisaab/providers/sync_provider.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';
import 'package:apna_hisaab/services/export_service.dart';
import 'package:apna_hisaab/screens/dashboard/dashboard_screen.dart';
import 'package:apna_hisaab/screens/stock/stock_screen.dart';
import 'package:apna_hisaab/screens/reports/reports_screen.dart';
import 'package:apna_hisaab/screens/staff/staff_screen.dart';
import 'package:apna_hisaab/screens/admin/admin_panel_screen.dart';
import 'package:apna_hisaab/screens/auth/login_screen.dart';

class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 4, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _checkAdminStatus();
    _checkAutoBackup();
    _checkRestoreNag();
    _checkAccess(); // Added Security Check
  }

  Future<void> _checkAccess() async {
    final staffAuth = Provider.of<StaffAuthProvider>(context, listen: false);
    final staffProvider = Provider.of<StaffProvider>(context, listen: false);
    
    if (staffAuth.isStaffLoggedIn && staffAuth.currentStaff != null) {
      // Reload the staff list to get the latest status
      await staffProvider.fetchStaff();
      final latestStaff = staffProvider.allStaff.firstWhere(
        (s) => s.id == staffAuth.currentStaff!.id,
        orElse: () => staffAuth.currentStaff!,
      );

      if (!latestStaff.isLoginEnabled) {
        if (mounted) {
          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (ctx) => const Center(
              child: Card(
                child: Padding(
                  padding: EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircularProgressIndicator(),
                      SizedBox(height: 16),
                      Text("Session Expired", style: TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                ),
              ),
            ),
          );
        }

        await staffAuth.logoutStaff();
        
        await Future.delayed(const Duration(milliseconds: 500));
        
        if (mounted) {
          Navigator.of(context).pushAndRemoveUntil(
            MaterialPageRoute(builder: (context) => const LoginScreen()),
            (route) => false,
          );
        }
      }
    }
  }

  Future<void> _checkRestoreNag() async {
    final prefs = await SharedPreferences.getInstance();
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final uid = user.uid;
    final nagKey = 'restore_nag_shown_$uid';
    bool alreadyShown = prefs.getBool(nagKey) ?? false;

    if (alreadyShown) return;

    // Give it a small delay so screen finishes loading
    Future.delayed(const Duration(seconds: 2), () {
      if (!mounted) return;
      _showRestoreNagDialog();
    });

    await prefs.setBool(nagKey, true);
  }

  void _showRestoreNagDialog() {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    final syncProvider = Provider.of<SyncProvider>(context, listen: false);

    AppBottomSheet.show(
      context: context,
      profile: profile,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            height: 120,
            width: double.infinity,
            decoration: BoxDecoration(
              color: profile.themeColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Center(
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Icon(
                    Icons.cloud_download_rounded,
                    size: 60,
                    color: profile.themeColor,
                  ),
                  Positioned(
                    bottom: 10,
                    child: Text(
                      "RESTORE RECOMMENDATION",
                      style: TextStyle(
                        color: profile.themeColor,
                        fontWeight: FontWeight.bold,
                        fontSize: 10,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text(
            "Restore Your Data",
            style: TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 20,
              color: profile.textColor,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            "We recommend performing a one-time 'Full Restore' to ensure all your previous items, transactions, and settings are correctly synced to this device.",
            textAlign: TextAlign.center,
            style: TextStyle(
              color: profile.secondaryTextColor,
              fontSize: 14,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _showSyncStatus(
                context,
                Provider.of<TransactionProvider>(
                  context,
                  listen: false,
                ),
                profile,
              );
              _showFullRestoreConfirm(context, syncProvider, profile);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 54),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              elevation: 0,
            ),
            child: const Text(
              "RESTORE FROM CLOUD",
              style: TextStyle(
                fontWeight: FontWeight.bold,
                letterSpacing: 1,
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              "I'LL DO IT LATER",
              style: TextStyle(
                color: profile.secondaryTextColor,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _checkAdminStatus() async {
    // Admin status check can be implemented via provider logic
  }

  Future<void> _checkAutoBackup() async {
    final prefs = await SharedPreferences.getInstance();
    bool hasCheckedBackup = prefs.getBool('auto_backup_checked') ?? false;
    if (hasCheckedBackup) return;

    final exportService = ExportService();
    final backupFile = await exportService.getAutoBackupFile();

    if (backupFile != null && mounted) {
      final profile = Provider.of<ProfileProvider>(context, listen: false);
      
      final bool? shouldRestore = await AppBottomSheet.showAction(
        context: context,
        profile: profile,
        title: "Backup Found!",
        message: "An automatic backup was found on this device. Would you like to restore your data?",
        confirmLabel: "RESTORE NOW",
        cancelLabel: "IGNORE",
        icon: Icons.backup_rounded,
      );

      if (mounted) {
        if (shouldRestore == true) {
          bool success = await exportService.restoreFromBackup(backupFile);
          await prefs.setBool('auto_backup_checked', true);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  success ? 'Data Restored Successfully!' : 'Restore Failed!',
                ),
                backgroundColor: success ? Colors.green : Colors.red,
              ),
            );
            if (success) {
              RestartWidget.restartApp(context);
            }
          }
        } else if (shouldRestore == false) {
          await prefs.setBool('auto_backup_checked', true);
        }
      }
    } else {
      await prefs.setBool('auto_backup_checked', true);
    }
  }

  void _showSyncStatus(
    BuildContext context,
    TransactionProvider txProvider,
    ProfileProvider profile,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Consumer<SyncProvider>(
        builder: (context, syncProvider, _) => Container(
          decoration: BoxDecoration(
            color: profile.cardColor,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
          ),
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 24),
                decoration: BoxDecoration(
                  color: Colors.grey.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Row(
                children: [
                  Icon(
                    Icons.cloud_sync_rounded,
                    color: profile.themeColor,
                    size: 28,
                  ),
                  const SizedBox(width: 16),
                  Text(
                    'CLOUD BACKUP & RESTORE',
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                      color: profile.textColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              // Cloud Sync Toggle
              Container(
                decoration: BoxDecoration(
                  color: profile.scaffoldColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: profile.isDarkMode
                        ? Colors.white10
                        : Colors.grey.shade200,
                  ),
                ),
                child: SwitchListTile(
                  title: const Text(
                    'Auto Cloud Sync',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                  subtitle: Text(
                    profile.isCloudSyncEnabled
                        ? 'Enabled (Every 5 mins)'
                        : 'Disabled',
                    style: const TextStyle(fontSize: 11),
                  ),
                  value: profile.isCloudSyncEnabled,
                  activeColor: profile.themeColor,
                  onChanged: (val) => profile.toggleCloudSync(val),
                ),
              ),
              const SizedBox(height: 24),

              if (syncProvider.isSyncing) ...[
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: profile.themeColor.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: profile.themeColor.withValues(alpha: 0.1),
                    ),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              syncProvider.syncStatus,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: profile.textColor,
                                fontSize: 13,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Text(
                            '${(syncProvider.syncProgress * 100).toInt()}%',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: profile.themeColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: LinearProgressIndicator(
                          value: syncProvider.syncProgress,
                          minHeight: 10,
                          color: profile.themeColor,
                          backgroundColor: profile.themeColor.withValues(
                            alpha: 0.1,
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextButton.icon(
                        onPressed: () => syncProvider.resetSync(),
                        icon: const Icon(Icons.refresh_rounded, size: 16),
                        label: const Text(
                          "RESET SYNC",
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.red,
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
              ] else ...[
                _syncInfoRow(
                  'Data Protection',
                  'Securely synced with cloud',
                  profile,
                  icon: Icons.security_rounded,
                  color: Colors.blue,
                ),
                const Divider(height: 32),
                _syncInfoRow(
                  'Storage',
                  'Backup includes all transactions',
                  profile,
                  icon: Icons.storage_rounded,
                  color: Colors.green,
                ),
                const SizedBox(height: 32),
              ],

              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: syncProvider.isSyncing
                          ? null
                          : () async {
                              bool success = await syncProvider
                                  .manualSyncToCloud(context);
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      success
                                          ? 'Sync Successful!'
                                          : 'Sync Failed!',
                                    ),
                                    backgroundColor: success
                                        ? Colors.green
                                        : Colors.red,
                                  ),
                                );
                              }
                            },
                      icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                      label: const Text(
                        'SYNC NOW',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 12,
                        ),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: profile.themeColor,
                        minimumSize: const Size(0, 56),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: syncProvider.isSyncing
                          ? null
                          : () => _showFullRestoreConfirm(
                              context,
                              syncProvider,
                              profile,
                            ),
                      icon: const Icon(Icons.cloud_download_outlined, size: 18),
                      label: const Text(
                        'RESTORE',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 12,
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 56),
                        side: BorderSide(color: Colors.red.shade300),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    );
  }

  void _showFullRestoreConfirm(
    BuildContext context,
    SyncProvider syncProvider,
    ProfileProvider profile,
  ) async {
    final bool? confirm = await AppBottomSheet.showAction(
      context: context,
      profile: profile,
      title: 'Full Restore Data?',
      message: 'This will replace ALL local data with Cloud data. Current unsynced changes might be lost.',
      confirmLabel: 'RESTORE',
      confirmColor: Colors.red,
      icon: Icons.cloud_download_rounded,
      isDestructive: true,
    );

    if (confirm == true && context.mounted) {
      bool success = await syncProvider.fullRestoreFromServer(context);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              success ? 'Restore Successful!' : 'Restore Failed!',
            ),
            backgroundColor: success ? Colors.green : Colors.red,
          ),
        );
      }
    }
  }

  Widget _syncInfoRow(
    String label,
    String value,
    ProfileProvider profile, {
    IconData? icon,
    Color? color,
  }) {
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 12),
        ],
        Text(
          label,
          style: TextStyle(
            color: profile.secondaryTextColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        const Spacer(),
        Text(
          value,
          style: TextStyle(
            color: profile.textColor,
            fontWeight: FontWeight.w900,
            fontSize: 13,
          ),
        ),
      ],
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context);
    final txProvider = Provider.of<TransactionProvider>(context);
    final syncProvider = Provider.of<SyncProvider>(context);
    final staffAuth = Provider.of<StaffAuthProvider>(context);
    final themeColor = profile.themeColor;
    final user = FirebaseAuth.instance.currentUser;
    final screenWidth = MediaQuery.of(context).size.width;
    final isTablet = screenWidth >= 600;

    final Color appBarContentColor =
        ThemeData.estimateBrightnessForColor(themeColor) == Brightness.dark
        ? Colors.white
        : Colors.black;

    final bool globalSyncing = txProvider.isSyncing || syncProvider.isSyncing;

    // Admin List (In emails ko kabhi login nahi maangega)
    const adminEmails = [
      "nikkhilbarwar@gmail.com",
      "anitamishra1714@gmail.com",
      "missadvocate06@gmail.com",
          ];

    bool isUserAdmin =
        (user?.email != null && adminEmails.contains(user!.email!.toLowerCase()));

    // Common AppBar Actions
    List<Widget> appBarActions = [
      if (isUserAdmin)
        StreamBuilder<QuerySnapshot>(
          stream: FirebaseFirestore.instance
              .collection('support_tickets')
              .where('status', isNotEqualTo: 'deleted')
              .where('status', isEqualTo: 'open')
              .snapshots(),
          builder: (context, snapshot) {
            int openTickets = snapshot.hasData ? snapshot.data!.docs.length : 0;
            return IconButton(
              icon: Badge.count(
                count: openTickets,
                isLabelVisible: openTickets > 0,
                child: Icon(
                  Icons.shield_rounded,
                  color: appBarContentColor == Colors.black
                      ? Colors.deepOrange
                      : Colors.orangeAccent,
                  size: 26,
                ),
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const AdminPanelScreen(),
                ),
              ),
              tooltip: "Admin Panel",
            );
          },
        ),
      Stack(
        alignment: Alignment.center,
        children: [
          IconButton(
            icon: Icon(
              globalSyncing
                  ? Icons.cloud_sync_rounded
                  : Icons.cloud_done_rounded,
              color: globalSyncing
                  ? appBarContentColor.withValues(alpha: 0.5)
                  : Colors.greenAccent,
              size: 26,
            ),
            onPressed: () => _showSyncStatus(context, txProvider, profile),
            tooltip: "Sync Status",
          ),
          if (globalSyncing)
            SizedBox(
              width: 32,
              height: 32,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: appBarContentColor.withValues(alpha: 0.8),
                backgroundColor: appBarContentColor.withValues(alpha: 0.1),
              ),
            ),
        ],
      ),
    ];

    Widget body = TabBarView(
      controller: _tabController,
      physics: isTablet ? const NeverScrollableScrollPhysics() : null,
      children: [
        const DashboardScreen(),
        if (staffAuth.hasPermission('can_stock'))
          const StockScreen()
        else
          _PermissionDeniedPlaceholder(
            permission: 'View Stock',
            themeColor: themeColor,
          ),
        if (staffAuth.hasPermission('can_reports'))
          const ReportsScreen()
        else
          _PermissionDeniedPlaceholder(
            permission: 'View Reports',
            themeColor: themeColor,
          ),
        if (staffAuth.hasPermission('can_manage_staff'))
          const StaffScreen()
        else
          _PermissionDeniedPlaceholder(
            permission: 'Manage Staff',
            themeColor: themeColor,
          ),
      ],
    );

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (bool didPop, dynamic result) {
        if (didPop) return;
        if (_tabController.index != 0) {
          _tabController.animateTo(0);
        } else {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: profile.scaffoldColor,
        body: isTablet
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: _tabController.index,
                    onDestinationSelected: (index) =>
                        _tabController.animateTo(index),
                    labelType: NavigationRailLabelType.all,
                    backgroundColor: profile.cardColor,
                    selectedIconTheme: IconThemeData(color: themeColor),
                    destinations: [
                      NavigationRailDestination(
                        icon: const Icon(Icons.dashboard_outlined),
                        selectedIcon: const Icon(Icons.dashboard_rounded),
                        label: const Text('Dashboard'),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(Icons.inventory_2_outlined),
                        selectedIcon: const Icon(Icons.inventory_2_rounded),
                        label: const Text('Stock'),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(Icons.analytics_outlined),
                        selectedIcon: const Icon(Icons.analytics_rounded),
                        label: const Text('Reports'),
                      ),
                      NavigationRailDestination(
                        icon: const Icon(Icons.people_outline),
                        selectedIcon: const Icon(Icons.people_rounded),
                        label: const Text('Staff'),
                      ),
                    ],
                  ),
                  Expanded(child: body),
                ],
              )
            : body,
        bottomNavigationBar: isTablet
            ? null
            : Container(
                decoration: BoxDecoration(
                  color: profile.cardColor,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.06),
                      blurRadius: 16,
                      offset: const Offset(0, -4),
                    ),
                  ],
                ),
                child: SafeArea(
                  top: false,
                  child: Container(
                    height: 62,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: TabBar(
                      controller: _tabController,
                      indicatorColor: Colors.transparent,
                      dividerColor: Colors.transparent,
                      labelColor: themeColor,
                      unselectedLabelColor: profile.secondaryTextColor,
                      labelPadding: EdgeInsets.zero,
                      tabs: [
                        _buildBottomTab(
                          icon: Icons.home_outlined,
                          selectedIcon: Icons.home_rounded,
                          label: "Dashboard",
                          isSelected: _tabController.index == 0,
                          themeColor: themeColor,
                        ),
                        _buildBottomTab(
                          icon: Icons.inventory_2_outlined,
                          selectedIcon: Icons.inventory_2_rounded,
                          label: "Stock",
                          isSelected: _tabController.index == 1,
                          themeColor: themeColor,
                        ),
                        _buildBottomTab(
                          icon: Icons.bar_chart_rounded,
                          selectedIcon: Icons.analytics_rounded,
                          label: "Reports",
                          isSelected: _tabController.index == 2,
                          themeColor: themeColor,
                        ),
                        _buildBottomTab(
                          icon: Icons.people_outline_rounded,
                          selectedIcon: Icons.people_rounded,
                          label: "Staff",
                          isSelected: _tabController.index == 3,
                          themeColor: themeColor,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  Widget _buildBottomTab({
    required IconData icon,
    required IconData selectedIcon,
    required String label,
    required bool isSelected,
    required Color themeColor,
  }) {
    return Tab(
      height: 52,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            isSelected ? selectedIcon : icon,
            size: 20,
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
            ),
          ),
          if (isSelected) ...[
            const SizedBox(height: 2),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: themeColor,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PermissionDeniedPlaceholder extends StatelessWidget {
  final String permission;
  final Color themeColor;

  const _PermissionDeniedPlaceholder({
    required this.permission,
    required this.themeColor,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.lock_person_rounded, size: 80, color: themeColor.withValues(alpha: 0.3)),
            const SizedBox(height: 24),
            Text(
              "Access Denied",
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                color: themeColor,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              "You do not have permission to $permission. Please contact your manager/owner for access.",
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey, fontSize: 14),
            ),
          ],
        ),
      ),
    );
  }
}
