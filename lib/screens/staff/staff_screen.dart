import 'dart:io';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:apna_hisaab/providers/staff_provider.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/services/export_service.dart';
import 'package:apna_hisaab/core/widgets/app_bottom_sheet.dart';
import 'package:qr_flutter/qr_flutter.dart';

class StaffScreen extends StatefulWidget {
  const StaffScreen({super.key});

  @override
  State<StaffScreen> createState() => _StaffScreenState();
}

class _StaffScreenState extends State<StaffScreen> {
  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();

  bool _showDeleted = false;
  String _searchQuery = "";
  String _selectedRoleFilter = "All Roles";
  String _selectedStatusFilter = "All"; // "All", "Present Today", "On Leave Today"
  String _selectedSort = "Name (A-Z)"; // "Name (A-Z)", "Salary (High-Low)", "Payable (High-Low)"

  Map<int, double> _todayLeavesMap = {}; // staffId -> leave type (0: present, 0.5: half, 1.0: leave)
  bool _isLeavesLoaded = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadTodayLeaves();
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadTodayLeaves() async {
    final staffProvider = Provider.of<StaffProvider>(context, listen: false);
    final Map<int, double> map = {};
    final now = DateTime.now();

    for (var s in staffProvider.staffList) {
      if (s.id != null) {
        final leaves = await staffProvider.getStaffLeaves(s.id!);
        final todayLeave = leaves.firstWhere(
          (l) => isSameDay(l.date, now),
          orElse: () => StaffLeaveModel(staffId: -1, date: now, type: 0),
        );
        map[s.id!] = todayLeave.type;
      }
    }

    if (mounted) {
      setState(() {
        _todayLeavesMap = map;
        _isLeavesLoaded = true;
      });
    }
  }

  Color _getRoleColor(String role, Color themeColor) {
    switch (role.toLowerCase()) {
      case 'manager':
      case 'head cook':
        return Colors.indigo.shade700;
      case 'chef':
      case 'cook':
        return Colors.orange.shade700;
      case 'waiter':
      case 'counter / pos':
        return Colors.blue.shade700;
      case 'helper / prep':
      case 'helper':
        return Colors.teal.shade700;
      default:
        return themeColor;
    }
  }

  String _getInitials(String name) {
    final parts = name.trim().split(' ');
    if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    if (name.isNotEmpty) {
      return name.substring(0, math.min(2, name.length)).toUpperCase();
    }
    return 'ST';
  }

  // Dynamic Bell Notification Sheet (Real-Time Events & Future Leave Alerts)
  void _showStaffNotificationsSheet(
    BuildContext context,
    List<StaffModel> staffList,
    ProfileProvider profile,
  ) async {
    final staffProvider = Provider.of<StaffProvider>(context, listen: false);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    final List<Map<String, dynamic>> upcomingLeaves = [];
    final onLeaveStaffToday = staffList.where((s) => (_todayLeavesMap[s.id] ?? 0.0) == 1.0).toList();
    final halfDayStaffToday = staffList.where((s) => (_todayLeavesMap[s.id] ?? 0.0) == 0.5).toList();

    // Query future leaves for all staff
    for (var s in staffList) {
      if (s.id != null) {
        final leaves = await staffProvider.getStaffLeaves(s.id!);
        for (var l in leaves) {
          final lDate = DateTime(l.date.year, l.date.month, l.date.day);
          if (lDate.isAfter(today)) {
            upcomingLeaves.add({
              'staffName': s.name,
              'role': s.role,
              'date': l.date,
              'type': l.type,
            });
          }
        }
      }
    }

    // Sort upcoming leaves by date (earliest first)
    upcomingLeaves.sort((a, b) => (a['date'] as DateTime).compareTo(b['date'] as DateTime));

    if (!context.mounted) return;

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Real-Time Staff Alerts & Future Leaves",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // TODAY'S LEAVES ALERTS
          if (onLeaveStaffToday.isNotEmpty || halfDayStaffToday.isNotEmpty) ...[
            Text("TODAY'S ATTENDANCE ALERTS",
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: profile.secondaryTextColor, letterSpacing: 1)),
            const SizedBox(height: 6),
            ...onLeaveStaffToday.map((s) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: Colors.red.withValues(alpha: 0.1),
                      child: const Icon(Icons.event_busy_rounded, color: Colors.red, size: 18)),
                  title: Text("${s.name} is On Leave Today", style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor)),
                  subtitle: Text("Full Day Leave • ${s.role}", style: TextStyle(color: profile.secondaryTextColor, fontSize: 11)),
                  trailing: const Text("Today", style: TextStyle(fontSize: 11, color: Colors.red, fontWeight: FontWeight.bold)),
                )),
            ...halfDayStaffToday.map((s) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                      radius: 16,
                      backgroundColor: Colors.orange.withValues(alpha: 0.1),
                      child: const Icon(Icons.event_available_rounded, color: Colors.orange, size: 18)),
                  title: Text("${s.name} is on Half Day Today", style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor)),
                  subtitle: Text("Half Day Leave • ${s.role}", style: TextStyle(color: profile.secondaryTextColor, fontSize: 11)),
                  trailing: const Text("Today", style: TextStyle(fontSize: 11, color: Colors.orange, fontWeight: FontWeight.bold)),
                )),
            const SizedBox(height: 16),
          ],

          // UPCOMING FUTURE LEAVES ALERTS
          if (upcomingLeaves.isNotEmpty) ...[
            Text("UPCOMING SCHEDULED LEAVES",
                style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: profile.secondaryTextColor, letterSpacing: 1)),
            const SizedBox(height: 6),
            ...upcomingLeaves.map((l) {
              final String typeStr = l['type'] == 1.0 ? "Full Day Leave" : "Half Day Leave";
              final Color badgeColor = l['type'] == 1.0 ? Colors.red : Colors.orange;
              final String formattedDate = DateFormat('EEE, MMM dd, yyyy').format(l['date'] as DateTime);

              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  radius: 16,
                  backgroundColor: badgeColor.withValues(alpha: 0.1),
                  child: Icon(Icons.event_note_rounded, color: badgeColor, size: 18),
                ),
                title: Text(
                  "${l['staffName']} scheduled $typeStr",
                  style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor, fontSize: 13),
                ),
                subtitle: Text(
                  "Scheduled for $formattedDate • ${l['role']}",
                  style: TextStyle(color: profile.secondaryTextColor, fontSize: 11),
                ),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(color: badgeColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                  child: Text(
                    DateFormat('MMM dd').format(l['date'] as DateTime),
                    style: TextStyle(color: badgeColor, fontSize: 10, fontWeight: FontWeight.bold),
                  ),
                ),
              );
            }),
            const SizedBox(height: 12),
          ],

          // EMPTY STATE
          if (onLeaveStaffToday.isEmpty && halfDayStaffToday.isEmpty && upcomingLeaves.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 24.0),
              child: Column(
                children: [
                  Icon(Icons.notifications_none_rounded, size: 48, color: profile.secondaryTextColor.withValues(alpha: 0.4)),
                  const SizedBox(height: 12),
                  Text(
                    "No active or upcoming staff leave alerts",
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: profile.secondaryTextColor,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "When staff members schedule future leaves on the calendar, real-time alerts will appear here.",
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: profile.secondaryTextColor.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 16),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text("CLOSE", style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showStaffLoginQrSheet(
    BuildContext context,
    StaffModel staff,
    ProfileProvider profile,
  ) {
    // 1. Business Initials
    String initials = "AH";
    final bName = profile.businessName.trim();
    if (bName.isNotEmpty) {
      final parts = bName.split(' ');
      if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
        initials = '${parts[0][0]}${parts[1][0]}'.toUpperCase();
      } else if (parts.isNotEmpty && parts[0].isNotEmpty) {
        initials = bName.substring(0, math.min(2, bName.length)).toUpperCase();
      }
    }

    final int numSuffix = 100 + (staff.id ?? 1);
    final String staffCode = staff.staffCode.isNotEmpty
        ? staff.staffCode
        : "$initials-$numSuffix";

    // 2. Last 4 digits of License Key + Last 2 digits of staff code
    String licKey = profile.licenseKey.trim().replaceAll(RegExp(r'[^0-9A-Za-z]'), '');
    String licLast4 = licKey.length >= 4 ? licKey.substring(licKey.length - 4) : "1234";
    String codeLast2 = numSuffix.toString().substring(numSuffix.toString().length - 2);
    final String loginPin = staff.loginPin.isNotEmpty
        ? staff.loginPin
        : "$licLast4$codeLast2";

    final String qrPayload =
        'APNA_HISAAB_STAFF_QR:${profile.licenseKey}:$staffCode:${staff.id}';

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "${staff.name}'s Credentials",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: profile.themeColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              "${staff.role.toUpperCase()} • $staffCode",
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: profile.themeColor,
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Display Staff QR Code
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(24),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: QrImageView(
              data: qrPayload,
              version: QrVersions.auto,
              size: 180.0,
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 16),

          // READ-ONLY CREDENTIALS ROW (STAFF CODE & LOGIN PIN)
          Row(
            children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: profile.scaffoldColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.badge_outlined, size: 18, color: profile.themeColor),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Staff Code", style: TextStyle(fontSize: 10, color: profile.secondaryTextColor, fontWeight: FontWeight.bold)),
                            Text(staffCode, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: profile.textColor)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: profile.scaffoldColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.pin_outlined, size: 18, color: Colors.orange),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text("Login PIN", style: TextStyle(fontSize: 10, color: profile.secondaryTextColor, fontWeight: FontWeight.bold)),
                            Text(loginPin, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: profile.textColor)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          Text(
            "Scan QR code or use the Staff Code & PIN above to log in on the staff device.",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: profile.secondaryTextColor,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 20),

          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: const Text(
              "DONE",
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void _showStaffPermissionsSheet(
    BuildContext context,
    StaffModel staff,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    bool loginEnabled = staff.isLoginEnabled;
    final codeController = TextEditingController(
      text: staff.staffCode.isNotEmpty ? staff.staffCode : 'STF_${staff.id}',
    );
    final pinController = TextEditingController(text: staff.loginPin);

    Map<String, dynamic> perms = {};
    try {
      perms = Map<String, dynamic>.from(
        jsonDecode(
          staff.permissions.isNotEmpty
              ? staff.permissions
              : '{"can_sale":true,"can_give_discount":false,"can_edit_price":false,"can_delete_order":false,"can_stock":false,"can_manage_items":false,"can_reports":false,"can_manage_staff":false}',
        ),
      );
    } catch (_) {
      perms = {
        'can_sale': true,
        'can_give_discount': false,
        'can_edit_price': false,
        'can_delete_order': false,
        'can_stock': false,
        'can_manage_items': false,
        'can_reports': false,
        'can_manage_staff': false,
      };
    }

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Manage ${staff.name}'s Access",
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Header Staff Pill
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: profile.themeColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.badge_outlined,
                          color: profile.themeColor, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        "${staff.name} (${staff.role})",
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: profile.textColor,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Master Login Access Switch
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: profile.cardColor,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: profile.themeColor.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.vpn_key_outlined,
                              color: profile.themeColor, size: 20),
                          const SizedBox(width: 10),
                          const Text(
                            "Enable Staff Login Access",
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      Switch.adaptive(
                        value: loginEnabled,
                        activeThumbColor: profile.themeColor,
                        onChanged: (val) {
                          setSheetState(() => loginEnabled = val);
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                if (loginEnabled) ...[
                  // PERMISSION GROUPS
                  const Text(
                    "POS & BILLING PERMISSIONS",
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _permissionToggle(
                    "Can create Sales & Orders",
                    perms['can_sale'] ?? false,
                    (v) => setSheetState(() => perms['can_sale'] = v),
                    profile.themeColor,
                  ),
                  _permissionToggle(
                    "Can apply Discounts",
                    perms['can_give_discount'] ?? false,
                    (v) => setSheetState(() => perms['can_give_discount'] = v),
                    profile.themeColor,
                  ),
                  _permissionToggle(
                    "Can edit Item Prices",
                    perms['can_edit_price'] ?? false,
                    (v) => setSheetState(() => perms['can_edit_price'] = v),
                    profile.themeColor,
                  ),
                  _permissionToggle(
                    "Can delete Orders",
                    perms['can_delete_order'] ?? false,
                    (v) => setSheetState(() => perms['can_delete_order'] = v),
                    profile.themeColor,
                  ),
                  const SizedBox(height: 14),

                  const Text(
                    "INVENTORY PERMISSIONS",
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _permissionToggle(
                    "Can view Stock",
                    perms['can_stock'] ?? false,
                    (v) => setSheetState(() => perms['can_stock'] = v),
                    profile.themeColor,
                  ),
                  _permissionToggle(
                    "Can add/edit Menu Items",
                    perms['can_manage_items'] ?? false,
                    (v) => setSheetState(() => perms['can_manage_items'] = v),
                    profile.themeColor,
                  ),
                  const SizedBox(height: 14),

                  const Text(
                    "REPORTS & MANAGEMENT",
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: Colors.grey,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 6),
                  _permissionToggle(
                    "Can view Business Reports",
                    perms['can_reports'] ?? false,
                    (v) => setSheetState(() => perms['can_reports'] = v),
                    profile.themeColor,
                  ),
                  _permissionToggle(
                    "Can view/manage Staff",
                    perms['can_manage_staff'] ?? false,
                    (v) => setSheetState(() => perms['can_manage_staff'] = v),
                    profile.themeColor,
                  ),
                  const SizedBox(height: 24),
                ],

                // Save Action Button
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed: () async {
                      await staffProvider.updateStaffLoginDetails(
                        staff.id!,
                        loginEnabled,
                        codeController.text.trim(),
                        pinController.text.trim(),
                        jsonEncode(perms),
                      );
                      if (context.mounted) Navigator.pop(context);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: profile.themeColor,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    child: const Text(
                      "SAVE PERMISSIONS",
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  // Shift Management & Shift History Sheet
  void _showShiftManagementSheet(
    BuildContext context,
    StaffModel staff,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    final shiftController = TextEditingController(text: staff.shiftInfo);

    List<Map<String, dynamic>> historyList = [];
    try {
      if (staff.shiftHistory.isNotEmpty) {
        historyList = List<Map<String, dynamic>>.from(jsonDecode(staff.shiftHistory));
      }
    } catch (_) {}

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Manage ${staff.name}'s Shift",
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // Current Shift Active Box
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: profile.themeColor.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: profile.themeColor.withValues(alpha: 0.2),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.schedule_rounded,
                          color: profile.themeColor, size: 24),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            "CURRENT DAILY SHIFT",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: Colors.grey,
                              letterSpacing: 1,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            staff.shiftInfo,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: profile.themeColor,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                const Text(
                  "EDIT SHIFT TIMINGS",
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: Colors.grey,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 10),

                // ADAPTIVE PRESET SHIFT CHIPS (Clean in Dark & Light Theme)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    '8h (9 AM - 5 PM)',
                    '10h (10 AM - 8 PM)',
                    '4h (12 PM - 4 PM)',
                    'Night: 8h (8 PM - 4 AM)',
                  ].map((preset) {
                    final isSelected = shiftController.text == preset;
                    return ActionChip(
                      label: Text(
                        preset,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isSelected ? Colors.white : profile.textColor,
                        ),
                      ),
                      backgroundColor: isSelected
                          ? profile.themeColor
                          : profile.themeColor.withValues(alpha: 0.1),
                      side: BorderSide(
                        color: isSelected
                            ? profile.themeColor
                            : profile.themeColor.withValues(alpha: 0.3),
                      ),
                      onPressed: () {
                        setSheetState(() {
                          shiftController.text = preset;
                        });
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),

                TextField(
                  controller: shiftController,
                  style: TextStyle(color: profile.textColor),
                  decoration: InputDecoration(
                    labelText: "Custom Shift Description",
                    hintText: "e.g. 8h (9 AM - 5 PM)",
                    hintStyle: TextStyle(color: profile.secondaryTextColor.withValues(alpha: 0.5)),
                    prefixIcon: Icon(Icons.edit_calendar_outlined, color: profile.themeColor),
                    filled: true,
                    fillColor: profile.cardColor,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // Update Shift & Log Button
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: () async {
                      final newShift = shiftController.text.trim();
                      if (newShift.isNotEmpty) {
                        final nowStr = DateFormat('MMM dd, yyyy • hh:mm a').format(DateTime.now());
                        historyList.insert(0, {
                          'shift': newShift,
                          'date': nowStr,
                          'updatedBy': 'Store Owner',
                        });

                        staff.shiftInfo = newShift;
                        staff.shiftHistory = jsonEncode(historyList);
                        await staffProvider.updateStaff(staff);

                        if (context.mounted) Navigator.pop(context);
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: profile.themeColor,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      "UPDATE SHIFT & SAVE HISTORY",
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                // Shift Change History Header
                Row(
                  children: const [
                    Icon(Icons.history_rounded, size: 18, color: Colors.grey),
                    SizedBox(width: 6),
                    Text(
                      "SHIFT CHANGE HISTORY",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Colors.grey,
                        letterSpacing: 1,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),

                if (historyList.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        "No past shift changes recorded yet.",
                        style: TextStyle(
                          fontSize: 12,
                          color: profile.secondaryTextColor,
                        ),
                      ),
                    ),
                  )
                else
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: historyList.length,
                    separatorBuilder: (_, __) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final log = historyList[index];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 14,
                          backgroundColor:
                              profile.themeColor.withValues(alpha: 0.1),
                          child: Icon(Icons.access_time_filled_rounded,
                              size: 14, color: profile.themeColor),
                        ),
                        title: Text(
                          log['shift'] ?? 'Unknown Shift',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            color: profile.textColor,
                          ),
                        ),
                        subtitle: Text(
                          "Updated on ${log['date'] ?? ''}",
                          style: const TextStyle(fontSize: 11, color: Colors.grey),
                        ),
                      );
                    },
                  ),
              ],
            ),
          );
        },
      ),
    );
  }

  // Filter & Sort BottomSheet
  void _showStaffFilterSheet(BuildContext context, ProfileProvider profile) {
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Filter & Sort Staff",
      child: StatefulBuilder(
        builder: (ctx, setFilterState) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text("STATUS FILTER",
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 1)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: ["All", "Active Only", "Deleted Only"].map((status) {
                  final isSelected = (_showDeleted && status == "Deleted Only") ||
                      (!_showDeleted && status == "Active Only") ||
                      (status == "All");
                  return ChoiceChip(
                    label: Text(status, style: TextStyle(color: isSelected ? Colors.white : profile.textColor, fontWeight: FontWeight.bold)),
                    selected: isSelected,
                    selectedColor: profile.themeColor,
                    backgroundColor: profile.themeColor.withValues(alpha: 0.1),
                    onSelected: (val) {
                      setFilterState(() {
                        if (status == "Deleted Only") {
                          _showDeleted = true;
                        } else {
                          _showDeleted = false;
                        }
                      });
                      setState(() {});
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),

              const Text("ROLE FILTER",
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 1)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  'All Roles',
                  'Head Cook',
                  'Helper / Prep',
                  'Counter / POS',
                  'Cleaner',
                  'Manager'
                ].map((role) {
                  final isSelected = _selectedRoleFilter == role;
                  return ChoiceChip(
                    label: Text(role, style: TextStyle(color: isSelected ? Colors.white : profile.textColor, fontWeight: FontWeight.bold)),
                    selected: isSelected,
                    selectedColor: profile.themeColor,
                    backgroundColor: profile.themeColor.withValues(alpha: 0.1),
                    onSelected: (val) {
                      setFilterState(() => _selectedRoleFilter = role);
                      setState(() {});
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),

              const Text("SORT BY",
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 1)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  'Name (A-Z)',
                  'Salary (High-Low)',
                  'Payable (High-Low)'
                ].map((sort) {
                  final isSelected = _selectedSort == sort;
                  return ChoiceChip(
                    label: Text(sort, style: TextStyle(color: isSelected ? Colors.white : profile.textColor, fontWeight: FontWeight.bold)),
                    selected: isSelected,
                    selectedColor: profile.themeColor,
                    backgroundColor: profile.themeColor.withValues(alpha: 0.1),
                    onSelected: (val) {
                      setFilterState(() => _selectedSort = sort);
                      setState(() {});
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 24),

              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: profile.themeColor,
                  foregroundColor: Colors.white,
                  minimumSize: const Size(double.infinity, 48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text("APPLY FILTERS", style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  // KPI 1: Total Staff Modal
  void _showTotalStaffDetailsSheet(
    BuildContext context,
    List<StaffModel> staffList,
    ProfileProvider profile,
  ) {
    final rolesMap = <String, int>{};
    for (var s in staffList) {
      rolesMap[s.role] = (rolesMap[s.role] ?? 0) + 1;
    }

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Total Staff Summary",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: profile.themeColor.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text("Active Staff Count", style: TextStyle(fontWeight: FontWeight.bold)),
                Text("${staffList.length} Members", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: profile.themeColor)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const Align(alignment: Alignment.centerLeft, child: Text("STAFF BREAKDOWN BY ROLE", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.grey))),
          const SizedBox(height: 8),
          ...rolesMap.entries.map((e) => ListTile(
                dense: true,
                leading: CircleAvatar(radius: 12, backgroundColor: profile.themeColor.withValues(alpha: 0.1), child: Text("${e.value}", style: TextStyle(fontSize: 11, color: profile.themeColor, fontWeight: FontWeight.bold))),
                title: Text(e.key, style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor)),
                trailing: Text("${(e.value / math.max(1, staffList.length) * 100).toStringAsFixed(0)}%", style: TextStyle(color: profile.secondaryTextColor)),
              )),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(backgroundColor: profile.themeColor, minimumSize: const Size(double.infinity, 48)),
            child: const Text("CLOSE", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // KPI 2: Attendance Summary Sheet
  void _showAttendanceSummarySheet(
    BuildContext context,
    List<StaffModel> staffList,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Today's Attendance Breakdown",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...staffList.map((staff) {
            final leaveType = _todayLeavesMap[staff.id] ?? 0.0;

            String status = "Present Today";
            Color statusColor = Colors.green;
            if (leaveType == 1.0) {
              status = "On Leave";
              statusColor = Colors.red;
            } else if (leaveType == 0.5) {
              status = "Half Day";
              statusColor = Colors.orange;
            }

            return ListTile(
              title: Text(staff.name, style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor)),
              subtitle: Text(staff.role, style: TextStyle(fontSize: 12, color: profile.secondaryTextColor)),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(color: statusColor.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(12)),
                child: Text(status, style: TextStyle(color: statusColor, fontWeight: FontWeight.bold, fontSize: 11)),
              ),
              onTap: () async {
                await staffProvider.toggleLeave(staff.id!, DateTime.now());
                await _loadTodayLeaves();
              },
            );
          }),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(backgroundColor: profile.themeColor, minimumSize: const Size(double.infinity, 48)),
            child: const Text("DONE", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
          ),
        ],
      ),
    );
  }

  // KPI 3: Payroll Summary Sheet
  void _showPayrollSummarySheet(
    BuildContext context,
    List<StaffModel> staffList,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    final double totalNetPayable = staffList.fold(0.0, (sum, s) => sum + staffProvider.calculatePayable(s));

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Pending Salary & Payroll Summary",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16)),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Text("Total Pending Balance", style: TextStyle(fontWeight: FontWeight.bold)),
                Text("₹${NumberFormat('#,##,###').format(totalNetPayable)}", style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.orange)),
              ],
            ),
          ),
          const SizedBox(height: 20),
          ElevatedButton.icon(
            onPressed: () async {
              await ExportService().exportAllStaffReport(
                profile.businessName.isNotEmpty ? profile.businessName : 'Apna Hisaab',
                staffList,
                staffProvider,
                range: DateTimeRange(
                  start: DateTime(DateTime.now().year, DateTime.now().month, 1),
                  end: DateTime.now(),
                ),
              );
            },
            icon: const Icon(Icons.picture_as_pdf_outlined, color: Colors.white),
            label: const Text("EXPORT PAYROLL REPORT (PDF)", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
            style: ElevatedButton.styleFrom(backgroundColor: profile.themeColor, minimumSize: const Size(double.infinity, 50)),
          ),
          const SizedBox(height: 10),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(backgroundColor: Colors.grey.shade300, foregroundColor: Colors.black87, minimumSize: const Size(double.infinity, 48)),
            child: const Text("CLOSE", style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final staffProvider = Provider.of<StaffProvider>(context);
    final profileProvider = Provider.of<ProfileProvider>(context);
    final themeColor = profileProvider.themeColor;

    final allActiveStaff = staffProvider.staffList;

    // Load leaves map on first load if empty
    if (!_isLeavesLoaded && allActiveStaff.isNotEmpty) {
      _loadTodayLeaves();
    }

    // Filtering & Sorting
    var filteredStaff = (_showDeleted ? staffProvider.deletedStaff : allActiveStaff).where((s) {
      final matchesSearch = s.name.toLowerCase().contains(_searchQuery.toLowerCase()) || s.role.toLowerCase().contains(_searchQuery.toLowerCase());
      final matchesRole = _selectedRoleFilter == "All Roles" || s.role.toLowerCase() == _selectedRoleFilter.toLowerCase();
      return matchesSearch && matchesRole;
    }).toList();

    // Sorting Logic
    if (_selectedSort == "Salary (High-Low)") {
      filteredStaff.sort((a, b) => b.monthlySalary.compareTo(a.monthlySalary));
    } else if (_selectedSort == "Payable (High-Low)") {
      filteredStaff.sort((a, b) => staffProvider.calculatePayable(b).compareTo(staffProvider.calculatePayable(a)));
    } else {
      filteredStaff.sort((a, b) => a.name.compareTo(b.name));
    }

    final int totalStaffCount = allActiveStaff.length;
    double totalPendingSalary = 0.0;
    double presentTodayCount = 0.0;

    for (var staff in allActiveStaff) {
      totalPendingSalary += staffProvider.calculatePayable(staff);
      final leaveType = _todayLeavesMap[staff.id] ?? 0.0;
      if (leaveType == 1.0) {
        // Full Leave -> Not present
      } else if (leaveType == 0.5) {
        presentTodayCount += 0.5;
      } else {
        presentTodayCount += 1.0;
      }
    }

    final double attendancePercentage = totalStaffCount > 0 ? (presentTodayCount / totalStaffCount * 100) : 0;
    final bool hasNotifications = _todayLeavesMap.values.any((type) => type > 0);

    return Scaffold(
      backgroundColor: profileProvider.scaffoldColor,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            // FIXED PINNED TOP HEADER & LOCATION BAR
            _buildTopHeader(profileProvider, staffProvider, themeColor, hasNotifications, allActiveStaff),
            _buildLocationAndLicenseBar(profileProvider),

            Expanded(
              child: CustomScrollView(
                controller: _scrollController,
                slivers: [
                  // 2. Search & Filter Bar
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: profileProvider.cardColor,
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 10, offset: const Offset(0, 4))],
                      ),
                      child: TextField(
                        controller: _searchController,
                        onChanged: (val) => setState(() => _searchQuery = val),
                        style: TextStyle(fontSize: 14, color: profileProvider.textColor),
                        decoration: InputDecoration(
                          hintText: 'Search staff by name or role...',
                          hintStyle: TextStyle(fontSize: 13, color: profileProvider.secondaryTextColor.withValues(alpha: 0.6)),
                          prefixIcon: Icon(Icons.search, size: 20, color: profileProvider.secondaryTextColor),
                          suffixIcon: _searchQuery.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.clear, size: 18),
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() => _searchQuery = "");
                                  },
                                )
                              : null,
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    decoration: BoxDecoration(
                      color: profileProvider.cardColor,
                      borderRadius: BorderRadius.circular(16),
                      boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.04), blurRadius: 10, offset: const Offset(0, 4))],
                    ),
                    child: IconButton(
                      icon: Icon(
                        _showDeleted ? Icons.history : Icons.tune_rounded,
                        color: _showDeleted ? Colors.red : profileProvider.textColor,
                        size: 22,
                      ),
                      onPressed: () => _showStaffFilterSheet(context, profileProvider),
                      tooltip: 'Filter & Sort',
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 3. KPI Summary Cards (UNIFORM EQUAL HEIGHT & ALIGNMENT)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Total Staff Card
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _showTotalStaffDetailsSheet(context, allActiveStaff, profileProvider),
                        child: _buildSummaryKpiCard(
                          title: 'Total Staff',
                          value: '$totalStaffCount',
                          icon: Icons.people_alt_outlined,
                          iconColor: themeColor,
                          profile: profileProvider,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),

                    // Present Today Card (DYNAMICALLY UPDATING)
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _showAttendanceSummarySheet(context, allActiveStaff, staffProvider, profileProvider),
                        child: _buildSummaryKpiCard(
                          title: 'Present Today',
                          value: '${presentTodayCount % 1 == 0 ? presentTodayCount.toInt() : presentTodayCount} / $totalStaffCount',
                          badge: '${attendancePercentage.toStringAsFixed(0)}% attendance',
                          badgeColor: Colors.green,
                          profile: profileProvider,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),

                    // Pending Salary Card
                    Expanded(
                      child: GestureDetector(
                        onTap: () => _showPayrollSummarySheet(context, allActiveStaff, staffProvider, profileProvider),
                        child: _buildSummaryKpiCard(
                          title: 'Pending Salary',
                          value: '₹${NumberFormat('#,##,###').format(totalPendingSalary)}',
                          icon: Icons.account_balance_wallet_outlined,
                          iconColor: Colors.orange.shade800,
                          profile: profileProvider,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 4. Section Title Header
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 4.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Active Staff & Calculations (${filteredStaff.length})',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: profileProvider.textColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    "Today's Attendance: ${DateFormat('MMM dd').format(DateTime.now())}",
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: profileProvider.secondaryTextColor),
                  ),
                  const SizedBox(height: 14),
                ],
              ),
            ),
          ),

          // 5. Staff Cards List with Real-Time Attendance Badges
          if (filteredStaff.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.people_outline_rounded, size: 70, color: profileProvider.secondaryTextColor.withValues(alpha: 0.4)),
                    const SizedBox(height: 12),
                    Text(
                      _searchQuery.isNotEmpty ? 'No staff found matching "$_searchQuery"' : 'No staff members added yet',
                      style: TextStyle(color: profileProvider.secondaryTextColor, fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                  ],
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, index) {
                    final staff = filteredStaff[index];
                    final payable = staffProvider.calculatePayable(staff);
                    final leaveType = _todayLeavesMap[staff.id] ?? 0.0;

                    String statusText = "Present";
                    Color badgeBg = const Color(0xFFE8F5E9);
                    Color badgeText = const Color(0xFF2E7D32);

                    if (leaveType == 1.0) {
                      statusText = "On Leave";
                      badgeBg = const Color(0xFFFFEBEE);
                      badgeText = const Color(0xFFC62828);
                    } else if (leaveType == 0.5) {
                      statusText = "Half Day";
                      badgeBg = const Color(0xFFFFF3E0);
                      badgeText = const Color(0xFFE65100);
                    }

                    return Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: profileProvider.cardColor,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: profileProvider.isDarkMode ? Colors.white10 : Colors.grey.shade200, width: 1),
                        boxShadow: [
                          BoxShadow(color: Colors.black.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 4)),
                        ],
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Top Row: Avatar + Name & Role + REAL-TIME ATTENDANCE BADGE
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Initials / Avatar Circle
                                Container(
                                  width: 48,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: themeColor.withValues(alpha: 0.1),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: themeColor.withValues(alpha: 0.2), width: 1.5),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(24),
                                    child: (staff.imagePath != null && File(staff.imagePath!).existsSync())
                                        ? Image.file(File(staff.imagePath!), fit: BoxFit.cover)
                                        : Center(
                                            child: Text(
                                              _getInitials(staff.name),
                                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: themeColor),
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(width: 12),

                                // Staff Name & Role
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        staff.name,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                          color: staff.isDeleted == 1 ? Colors.grey : profileProvider.textColor,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        staff.role,
                                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _getRoleColor(staff.role, themeColor)),
                                      ),
                                    ],
                                  ),
                                ),

                                // REAL-TIME ATTENDANCE BADGE FOR TODAY (Tapping toggles leave in real time)
                                GestureDetector(
                                  onTap: () async {
                                    await staffProvider.toggleLeave(staff.id!, DateTime.now());
                                    await _loadTodayLeaves();
                                  },
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                    decoration: BoxDecoration(color: badgeBg, borderRadius: BorderRadius.circular(16)),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        CircleAvatar(radius: 4, backgroundColor: badgeText),
                                        const SizedBox(width: 6),
                                        Text(statusText, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: badgeText)),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),

                            // Dynamic Shift Info & Monthly Salary
                            Text(
                              'Shift: ${staff.shiftInfo}  •  Monthly: ₹${NumberFormat('#,##,###').format(staff.monthlySalary)}',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: profileProvider.secondaryTextColor),
                            ),
                            const SizedBox(height: 12),

                            // Bottom Financial Summary Box & Action Button
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Salary:', style: TextStyle(fontSize: 11, color: profileProvider.secondaryTextColor)),
                                    Text('₹${NumberFormat('#,##,###').format(staff.monthlySalary)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: profileProvider.textColor)),
                                  ],
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Advance:', style: TextStyle(fontSize: 11, color: profileProvider.secondaryTextColor)),
                                    Text('₹${NumberFormat('#,##,###').format(staff.advance)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: profileProvider.textColor)),
                                  ],
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Net Payable:', style: TextStyle(fontSize: 11, color: profileProvider.secondaryTextColor)),
                                    Text('₹${NumberFormat('#,##,###').format(payable)}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: staff.isDeleted == 1 ? Colors.grey : profileProvider.textColor)),
                                  ],
                                ),

                                // Pay / Details Button
                                OutlinedButton(
                                  onPressed: () => _showStaffActionMenu(context, staff, staffProvider, profileProvider),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: themeColor,
                                    side: BorderSide(color: themeColor.withValues(alpha: 0.5)),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  ),
                                  child: const Text('Pay / Details', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                  childCount: filteredStaff.length,
                ),
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: 80)),
        ],
      ),
    ),
  ],
),
),
);
  }

  Widget _buildTopHeader(
    ProfileProvider profileProvider,
    StaffProvider staffProvider,
    Color themeColor,
    bool hasNotifications,
    List<StaffModel> allActiveStaff,
  ) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 12.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              Icon(Icons.people_outline_rounded, color: themeColor, size: 28),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Apna Hisaab',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: themeColor, letterSpacing: -0.3),
                  ),
                  const SizedBox(height: 1),
                  Text('Staff & Payroll Management', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: profileProvider.secondaryTextColor)),
                ],
              ),
            ],
          ),
          Row(
            children: [
              Stack(
                children: [
                  IconButton(
                    icon: Icon(Icons.notifications_none_rounded, size: 24, color: profileProvider.textColor),
                    onPressed: () => _showStaffNotificationsSheet(context, allActiveStaff, profileProvider),
                  ),
                  if (hasNotifications)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Container(
                        width: 8,
                        height: 8,
                        decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 4),
              ElevatedButton.icon(
                onPressed: () => _showAddEditStaffSheet(context, null),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add Staff', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: themeColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  elevation: 2,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLocationAndLicenseBar(ProfileProvider profile) {
    final String address = profile.address.isNotEmpty ? profile.address : 'Main Street Food Cart';

    String statusText = "Active";
    Color statusColor = Colors.green.shade700;

    if (!profile.isLifetime && profile.expiryDate != null) {
      final daysLeft = profile.expiryDate!.difference(DateTime.now()).inDays;
      if (daysLeft <= 0) {
        statusText = "Expired";
        statusColor = Colors.red;
      } else if (daysLeft <= 10) {
        statusText = "$daysLeft Days Left";
        statusColor = Colors.red.shade700;
      } else if (daysLeft <= 30) {
        statusText = "Expiring Soon";
        statusColor = Colors.orange.shade800;
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2.0),
            child: Icon(Icons.location_on_outlined, size: 14, color: profile.secondaryTextColor),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: RichText(
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              text: TextSpan(
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w500, color: profile.secondaryTextColor),
                children: [
                  TextSpan(text: "$address "),
                  TextSpan(
                    text: "($statusText)",
                    style: TextStyle(fontWeight: FontWeight.bold, color: statusColor),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // KPI Summary Card Widget (Uniform Equal Height Layout)
  Widget _buildSummaryKpiCard({
    required String title,
    required String value,
    IconData? icon,
    Color? iconColor,
    String? badge,
    Color? badgeColor,
    required ProfileProvider profile,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: profile.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: profile.secondaryTextColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w900,
                  color: profile.textColor,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (badge != null)
            Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: (badgeColor ?? Colors.green).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: badgeColor ?? Colors.green,
                  ),
                ),
              ),
            )
          else if (icon != null)
            Align(
              alignment: Alignment.bottomRight,
              child: Icon(icon, size: 18, color: iconColor ?? Colors.grey),
            )
          else
            const SizedBox(height: 18),
        ],
      ),
    );
  }

  // Staff Action Menu Sheet (Exact match to reference design image)
  void _showStaffActionMenu(
    BuildContext context,
    StaffModel staff,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    final staffCode = staff.staffCode.isNotEmpty ? staff.staffCode : 'STF_${staff.id}';

    AppBottomSheet.show(
      context: context,
      profile: profile,
      showHandle: false,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Drag Handle & Close Button Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const SizedBox(width: 32),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              InkWell(
                onTap: () => Navigator.pop(context),
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: profile.isDarkMode
                        ? Colors.white12
                        : Colors.grey.shade200.withValues(alpha: 0.8),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.close_rounded,
                      size: 18,
                      color: profile.isDarkMode ? Colors.white70 : Colors.black54),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Header Profile Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: profile.isDarkMode
                  ? profile.cardColor
                  : const Color(0xFFF6F8FC),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: profile.isDarkMode
                    ? Colors.white10
                    : const Color(0xFFE9ECF5),
              ),
            ),
            child: Row(
              children: [
                // Initials / Avatar Circle
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8EEFC),
                    shape: BoxShape.circle,
                    border: Border.all(
                        color: profile.themeColor.withValues(alpha: 0.2),
                        width: 1.5),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: (staff.imagePath != null &&
                            File(staff.imagePath!).existsSync())
                        ? Image.file(File(staff.imagePath!), fit: BoxFit.cover)
                        : Center(
                            child: Text(
                              _getInitials(staff.name),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: profile.themeColor,
                              ),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),

                // Name & Role + Staff ID
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        staff.name,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: profile.textColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "${staff.role} • Staff ID #$staffCode",
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: profile.secondaryTextColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "Manage staff actions, attendance & payroll calculations",
                        style: TextStyle(
                          fontSize: 11,
                          color: profile.secondaryTextColor
                              .withValues(alpha: 0.8),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // STAFF OPTIONS Title with Accent Bar
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "STAFF OPTIONS",
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                  color: profile.themeColor,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: 24,
                height: 3,
                decoration: BoxDecoration(
                  color: profile.themeColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // 1. Show QR Login Code
          _buildMenuActionCard(
            icon: Icons.qr_code_2_rounded,
            iconColor: const Color(0xFF00BFA5),
            iconBgColor: const Color(0xFFE0F2F1),
            title: "Show QR Login Code",
            subtitle: "Staff scans this QR to log in on mobile",
            onTap: () {
              Navigator.pop(context);
              _showStaffLoginQrSheet(context, staff, profile);
            },
            profile: profile,
          ),

          // 2. Manage Access & Permissions
          _buildMenuActionCard(
            icon: Icons.shield_outlined,
            iconColor: const Color(0xFF1E88E5),
            iconBgColor: const Color(0xFFE3F2FD),
            title: "Manage Access & Permissions",
            subtitle: "Enable/disable features & login switches",
            onTap: () {
              Navigator.pop(context);
              _showStaffPermissionsSheet(context, staff, staffProvider, profile);
            },
            profile: profile,
          ),

          // 3. Manage Working Shift
          _buildMenuActionCard(
            icon: Icons.schedule_rounded,
            iconColor: const Color(0xFF8E24AA),
            iconBgColor: const Color(0xFFF3E5F5),
            title: "Manage Working Shift",
            subtitle: "Set daily work hours & view shift history",
            onTap: () {
              Navigator.pop(context);
              _showShiftManagementSheet(context, staff, staffProvider, profile);
            },
            profile: profile,
          ),

          // 4. Record Advance Salary
          _buildMenuActionCard(
            icon: Icons.account_balance_wallet_outlined,
            iconColor: const Color(0xFFFB8C00),
            iconBgColor: const Color(0xFFFFF3E0),
            title: "Record Advance Salary",
            subtitle: "Log advance payment given to staff",
            onTap: () {
              Navigator.pop(context);
              _showAdvanceDialog(context, staff, staffProvider, profile);
            },
            profile: profile,
          ),

          // 5. Attendance & Leaves
          _buildMenuActionCard(
            icon: Icons.calendar_month_outlined,
            iconColor: const Color(0xFF0288D1),
            iconBgColor: const Color(0xFFE1F5FE),
            title: "Attendance & Leaves",
            subtitle: "View calendar and mark leaves",
            onTap: () {
              Navigator.pop(context);
              _showLeaveCalendarSheet(context, staff);
            },
            profile: profile,
          ),

          // 6. Pay Salary / Settle Net Payable
          _buildMenuActionCard(
            icon: Icons.payments_outlined,
            iconColor: const Color(0xFF43A047),
            iconBgColor: const Color(0xFFE8F5E9),
            title: "Pay Salary / Settle Net Payable",
            subtitle: "Clear month balance and record payment",
            onTap: () {
              Navigator.pop(context);
              _showSettlementDialog(context, staff, staffProvider, profile);
            },
            profile: profile,
          ),

          // 7. Edit Staff Details
          _buildMenuActionCard(
            icon: Icons.edit_outlined,
            iconColor: const Color(0xFF3F51B5),
            iconBgColor: const Color(0xFFE8EAF6),
            title: "Edit Staff Details",
            subtitle: "Name, role, shift, monthly salary & contact",
            onTap: () {
              Navigator.pop(context);
              _showAddEditStaffSheet(context, staff);
            },
            profile: profile,
          ),

          // 8. Remove Staff Member
          _buildMenuActionCard(
            icon: Icons.delete_outline,
            iconColor: const Color(0xFFE53935),
            iconBgColor: const Color(0xFFFFEBEE),
            title: "Remove Staff Member",
            subtitle: "Deactivate or delete staff account",
            onTap: () {
              Navigator.pop(context);
              staffProvider.softDeleteStaff(staff.id!);
            },
            profile: profile,
          ),
        ],
      ),
    );
  }

  // Action Menu Card Helper (Exact match to reference design image)
  Widget _buildMenuActionCard({
    required IconData icon,
    required Color iconColor,
    required Color iconBgColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    required ProfileProvider profile,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: profile.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: profile.isDarkMode ? Colors.white10 : const Color(0xFFECEFF5),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ListTile(
        onTap: onTap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            color: profile.isDarkMode ? iconColor.withValues(alpha: 0.2) : iconBgColor,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: iconColor, size: 22),
        ),
        title: Text(
          title,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 14,
            color: profile.textColor,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(
            fontSize: 11,
            color: profile.secondaryTextColor,
          ),
        ),
        trailing: Icon(
          Icons.chevron_right_rounded,
          color: profile.secondaryTextColor.withValues(alpha: 0.5),
          size: 20,
        ),
      ),
    );
  }

  void _showAdvanceDialog(
    BuildContext context,
    StaffModel staff,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    final amountController = TextEditingController();

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Record & View Advance for ${staff.name}",
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // RECORD NEW ADVANCE FORM
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: profile.themeColor.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: profile.themeColor.withValues(alpha: 0.15),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            "RECORD NEW ADVANCE",
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: profile.secondaryTextColor,
                              letterSpacing: 1,
                            ),
                          ),
                          Text(
                            "Current Advance: ₹${staff.advance.toStringAsFixed(0)}",
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: profile.themeColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: amountController,
                        keyboardType: TextInputType.number,
                        style: TextStyle(color: profile.textColor),
                        decoration: InputDecoration(
                          labelText: "Advance Amount (₹)",
                          floatingLabelBehavior: FloatingLabelBehavior.auto,
                          prefixIcon: Icon(Icons.payments_outlined, color: profile.themeColor),
                          filled: true,
                          fillColor: profile.cardColor,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton(
                        onPressed: () async {
                          final amount = double.tryParse(amountController.text) ?? 0.0;
                          if (amount > 0) {
                            await staffProvider.addAdvance(staff.id!, amount);
                            amountController.clear();
                            setSheetState(() {});
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: profile.themeColor,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(double.infinity, 44),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Text("ADD ADVANCE PAYMENT", style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // ADVANCE SALARY TAKEN HISTORY LIST
                Text(
                  "ADVANCE SALARY TAKEN HISTORY",
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: profile.secondaryTextColor,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 8),

                FutureBuilder<List<StaffAdvanceModel>>(
                  future: staffProvider.getStaffAdvances(staff.id!),
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Center(child: Padding(padding: EdgeInsets.all(16.0), child: CircularProgressIndicator()));
                    }

                    final advances = snapshot.data ?? [];
                    if (advances.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 20),
                        child: Center(
                          child: Text(
                            "No advance salary history recorded for ${staff.name}",
                            style: TextStyle(color: profile.secondaryTextColor, fontSize: 12),
                          ),
                        ),
                      );
                    }

                    return ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: advances.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final adv = advances[index];
                        final isSettled = adv.status.toLowerCase() == 'settled';
                        final formattedDate = DateFormat('MMM dd, yyyy • hh:mm a').format(adv.date);

                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            radius: 16,
                            backgroundColor: isSettled ? Colors.grey.withValues(alpha: 0.1) : Colors.orange.withValues(alpha: 0.1),
                            child: Icon(
                              Icons.account_balance_wallet_outlined,
                              size: 18,
                              color: isSettled ? Colors.grey : Colors.orange,
                            ),
                          ),
                          title: Text(
                            "Advance Payment: ₹${adv.amount.toStringAsFixed(0)}",
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              color: profile.textColor,
                            ),
                          ),
                          subtitle: Text(
                            "$formattedDate • Status: ${adv.status.toUpperCase()}",
                            style: TextStyle(fontSize: 11, color: profile.secondaryTextColor),
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                            onPressed: () async {
                              if (adv.id != null) {
                                await staffProvider.deleteAdvance(adv.id!);
                                setSheetState(() {});
                              }
                            },
                          ),
                        );
                      },
                    );
                  },
                ),
                const SizedBox(height: 16),

                ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.grey.shade300,
                    foregroundColor: Colors.black87,
                    minimumSize: const Size(double.infinity, 44),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text("CLOSE", style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showSettlementDialog(
    BuildContext context,
    StaffModel staff,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    final payable = staffProvider.calculatePayable(staff);

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Settle Salary for ${staff.name}",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "Net Payable Balance: ₹${NumberFormat('#,##,###').format(payable)}",
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: profile.textColor),
          ),
          const SizedBox(height: 12),
          Text(
            "Clicking settle will clear advance records for this month and record salary payment.",
            textAlign: TextAlign.center,
            style: TextStyle(color: profile.secondaryTextColor, fontSize: 13),
          ),
          const SizedBox(height: 24),
          ElevatedButton(
            onPressed: () async {
              await staffProvider.settleMonth(staff.id!, DateTime.now(), payable);
              if (context.mounted) Navigator.pop(context);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.green,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text("CONFIRM SETTLEMENT", style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  void _showAddEditStaffSheet(BuildContext context, StaffModel? staff) {
    final staffProvider = Provider.of<StaffProvider>(context, listen: false);
    final profileProvider = Provider.of<ProfileProvider>(context, listen: false);
    final themeColor = profileProvider.themeColor;

    final nameController = TextEditingController(text: staff?.name);
    final salaryController = TextEditingController(text: staff != null ? staff.monthlySalary.toStringAsFixed(0) : '');
    final advanceController = TextEditingController(text: staff != null ? staff.advance.toStringAsFixed(0) : '');
    final contactController = TextEditingController(text: staff?.contact);
    final shiftController = TextEditingController(text: staff?.shiftInfo ?? '8h (9 AM - 5 PM)');

    String selectedRole = staff?.role ?? 'Head Cook';
    DateTime selectedDate = staff?.joinDate ?? DateTime.now();
    String? currentImagePath = staff?.imagePath;
    bool isLoginEnabled = staff?.isLoginEnabled ?? false;

    Map<String, dynamic> tempPermissions = {};
    try {
      tempPermissions = Map<String, dynamic>.from(
        jsonDecode(
          staff?.permissions ?? '{"can_sale":true,"can_give_discount":false,"can_edit_price":false,"can_delete_order":false,"can_stock":false,"can_manage_items":false,"can_reports":false,"can_manage_staff":false}',
        ),
      );
    } catch (_) {}

    AppBottomSheet.show(
      context: context,
      profile: profileProvider,
      title: staff == null ? 'ADD NEW STAFF' : 'EDIT STAFF DETAILS',
      child: StatefulBuilder(
        builder: (ctx, setStateSheet) => SingleChildScrollView(
          child: Column(
            children: [
              TextField(
                controller: nameController,
                style: TextStyle(color: profileProvider.textColor),
                decoration: InputDecoration(
                  labelText: 'Staff Name',
                  prefixIcon: const Icon(Icons.person_outline),
                  filled: true,
                  fillColor: profileProvider.cardColor,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: selectedRole,
                dropdownColor: profileProvider.cardColor,
                style: TextStyle(color: profileProvider.textColor),
                decoration: InputDecoration(
                  labelText: 'Role',
                  prefixIcon: const Icon(Icons.badge_outlined),
                  filled: true,
                  fillColor: profileProvider.cardColor,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                items: ['Head Cook', 'Helper / Prep', 'Counter / POS', 'Cleaner', 'Manager', 'Staff']
                    .map((role) => DropdownMenuItem(value: role, child: Text(role, style: TextStyle(color: profileProvider.textColor))))
                    .toList(),
                onChanged: (val) {
                  if (val != null) setStateSheet(() => selectedRole = val);
                },
              ),
              const SizedBox(height: 12),

              // Dynamic Shift Selector / Editor Field
              TextField(
                controller: shiftController,
                style: TextStyle(color: profileProvider.textColor),
                decoration: InputDecoration(
                  labelText: 'Work Shift (e.g. 8h (9 AM - 5 PM))',
                  prefixIcon: const Icon(Icons.schedule_outlined),
                  filled: true,
                  fillColor: profileProvider.cardColor,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 12),

              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: salaryController,
                      keyboardType: TextInputType.number,
                      style: TextStyle(color: profileProvider.textColor),
                      decoration: InputDecoration(
                        labelText: 'Monthly Salary (₹)',
                        prefixIcon: const Icon(Icons.payments_outlined),
                        filled: true,
                        fillColor: profileProvider.cardColor,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: advanceController,
                      keyboardType: TextInputType.number,
                      style: TextStyle(color: profileProvider.textColor),
                      decoration: InputDecoration(
                        labelText: 'Initial Advance (₹)',
                        prefixIcon: const Icon(Icons.account_balance_wallet_outlined),
                        filled: true,
                        fillColor: profileProvider.cardColor,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: contactController,
                keyboardType: TextInputType.phone,
                style: TextStyle(color: profileProvider.textColor),
                decoration: InputDecoration(
                  labelText: 'Contact Phone',
                  prefixIcon: const Icon(Icons.phone_outlined),
                  filled: true,
                  fillColor: profileProvider.cardColor,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 20),

              // Login Access Toggle
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: themeColor.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Enable Staff Login Access', style: TextStyle(fontWeight: FontWeight.bold, color: profileProvider.textColor)),
                    Switch.adaptive(
                      value: isLoginEnabled,
                      activeThumbColor: themeColor,
                      onChanged: (val) => setStateSheet(() => isLoginEnabled = val),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),

              ElevatedButton(
                onPressed: () {
                  if (nameController.text.isNotEmpty) {
                    // Auto-generate Staff Code & PIN Formula
                    String initials = "AH";
                    final bName = profileProvider.businessName.trim();
                    if (bName.isNotEmpty) {
                      final parts = bName.split(' ');
                      if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
                        initials = '${parts[0][0]}${parts[1][0]}'.toUpperCase();
                      } else if (parts.isNotEmpty && parts[0].isNotEmpty) {
                        initials = bName.substring(0, math.min(2, bName.length)).toUpperCase();
                      }
                    }

                    final int numSuffix = 100 + (staff?.id ?? (staffProvider.staffList.length + 1));
                    final String autoCode = staff?.staffCode.isNotEmpty == true ? staff!.staffCode : "$initials-$numSuffix";

                    String licKey = profileProvider.licenseKey.trim().replaceAll(RegExp(r'[^0-9A-Za-z]'), '');
                    String licLast4 = licKey.length >= 4 ? licKey.substring(licKey.length - 4) : "1234";
                    String codeLast2 = numSuffix.toString().substring(numSuffix.toString().length - 2);
                    final String autoPin = staff?.loginPin.isNotEmpty == true ? staff!.loginPin : "$licLast4$codeLast2";

                    final newStaff = StaffModel(
                      id: staff?.id,
                      name: nameController.text,
                      role: selectedRole,
                      monthlySalary: double.tryParse(salaryController.text) ?? 0,
                      advance: double.tryParse(advanceController.text) ?? 0,
                      joinDate: selectedDate,
                      contact: contactController.text,
                      totalLeaves: staff?.totalLeaves ?? 0,
                      imagePath: currentImagePath,
                      isDeleted: staff?.isDeleted ?? 0,
                      isLoginEnabled: isLoginEnabled,
                      staffCode: autoCode,
                      loginPin: autoPin,
                      permissions: jsonEncode(tempPermissions),
                      shiftInfo: shiftController.text.trim().isNotEmpty ? shiftController.text.trim() : '8h (9 AM - 5 PM)',
                    );
                    if (staff == null) {
                      staffProvider.addStaff(newStaff);
                    } else {
                      staffProvider.updateStaff(newStaff);
                    }
                    Navigator.pop(ctx);
                  }
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: themeColor,
                  minimumSize: const Size(double.infinity, 50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                child: Text(
                  staff == null ? 'ADD STAFF MEMBER' : 'SAVE CHANGES',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showLeaveCalendarSheet(BuildContext context, StaffModel staff) {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "${staff.name}'s Attendance",
      child: _LeaveCalendarWidget(
        staff: staff,
        profile: profile,
        themeColor: profile.themeColor,
        onAttendanceUpdated: () => _loadTodayLeaves(),
      ),
    );
  }

  Widget _permissionToggle(String label, bool value, Function(bool) onChanged, Color themeColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(fontSize: 12)),
          Transform.scale(
            scale: 0.8,
            child: Switch.adaptive(
              value: value,
              activeThumbColor: themeColor,
              onChanged: onChanged,
            ),
          ),
        ],
      ),
    );
  }
}

class _LeaveCalendarWidget extends StatefulWidget {
  final StaffModel staff;
  final ProfileProvider profile;
  final Color themeColor;
  final VoidCallback? onAttendanceUpdated;

  const _LeaveCalendarWidget({
    required this.staff,
    required this.profile,
    required this.themeColor,
    this.onAttendanceUpdated,
  });

  @override
  State<_LeaveCalendarWidget> createState() => _LeaveCalendarWidgetState();
}

class _LeaveCalendarWidgetState extends State<_LeaveCalendarWidget> {
  DateTime _focusedDay = DateTime.now();
  List<StaffLeaveModel> _leaves = [];

  @override
  void initState() {
    super.initState();
    _loadLeaves();
  }

  Future<void> _loadLeaves() async {
    final provider = Provider.of<StaffProvider>(context, listen: false);
    final leaves = await provider.getStaffLeaves(widget.staff.id!);
    if (mounted) setState(() => _leaves = leaves);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TableCalendar(
          firstDay: widget.staff.joinDate,
          lastDay: DateTime.now().add(const Duration(days: 365)),
          focusedDay: _focusedDay,
          calendarFormat: CalendarFormat.month,
          headerStyle: HeaderStyle(
            formatButtonVisible: false,
            titleCentered: true,
            titleTextStyle: TextStyle(
              fontWeight: FontWeight.bold,
              color: widget.profile.textColor,
            ),
          ),
          calendarStyle: CalendarStyle(
            defaultTextStyle: TextStyle(color: widget.profile.textColor),
            todayDecoration: BoxDecoration(
              color: widget.themeColor.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            todayTextStyle: TextStyle(
              color: widget.themeColor,
              fontWeight: FontWeight.bold,
            ),
          ),
          onPageChanged: (focusedDay) => setState(() => _focusedDay = focusedDay),
          calendarBuilders: CalendarBuilders(
            defaultBuilder: (context, day, focusedDay) => _buildDayCell(day),
            todayBuilder: (context, day, focusedDay) => _buildDayCell(day, isToday: true),
          ),
          onDaySelected: (selectedDay, focusedDay) async {
            final provider = Provider.of<StaffProvider>(context, listen: false);
            await provider.toggleLeave(widget.staff.id!, selectedDay);
            await _loadLeaves();
            widget.onAttendanceUpdated?.call();
          },
        ),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceAround,
          children: [
            _legendItem('Leave', Colors.red),
            _legendItem('Half Day', Colors.orange),
            _legendItem('Present', Colors.grey),
          ],
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _buildDayCell(DateTime day, {bool isToday = false}) {
    final leave = _leaves.firstWhere(
      (l) => isSameDay(l.date, day),
      orElse: () => StaffLeaveModel(staffId: -1, date: day, type: 0),
    );
    Color? bgColor;
    Color textColor = widget.profile.textColor;
    if (leave.type == 1.0) {
      bgColor = Colors.red;
      textColor = Colors.white;
    } else if (leave.type == 0.5) {
      bgColor = Colors.orange;
      textColor = Colors.white;
    } else if (isToday) {
      bgColor = widget.themeColor.withValues(alpha: 0.15);
      textColor = widget.themeColor;
    }

    return Container(
      margin: const EdgeInsets.all(4),
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bgColor, shape: BoxShape.circle),
      child: Text(
        '${day.day}',
        style: TextStyle(
          color: textColor,
          fontWeight: (isToday || leave.type > 0) ? FontWeight.bold : FontWeight.normal,
        ),
      ),
    );
  }

  Widget _legendItem(String label, Color color) {
    return Row(
      children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: widget.profile.secondaryTextColor,
          ),
        ),
      ],
    );
  }
}
