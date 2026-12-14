import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:apna_hisaab/models/activity_log_model.dart';
import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/providers/staff_provider.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';
import 'package:apna_hisaab/services/export_service.dart';
import 'package:apna_hisaab/services/firebase_service.dart';

import '../../core/widgets/app_bottom_sheet.dart';

class ActivityLogScreen extends StatefulWidget {
  const ActivityLogScreen({super.key});

  @override
  State<ActivityLogScreen> createState() => _ActivityLogScreenState();
}

class _ActivityLogScreenState extends State<ActivityLogScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // Filter States
  String _dateFilter = 'all'; // all, today, yesterday, this_week, this_month, custom
  DateTime? _customStartDate;
  DateTime? _customEndDate;
  String _selectedStaffId = 'ALL';
  String _selectedCategory = 'ALL';
  String _selectedActionType = 'ALL';
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = "";

  // Pagination States
  final List<ActivityLogModel> _logs = [];
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = true;
  static const int _pageSize = 40;
  int _currentOffset = 0;
  final ScrollController _scrollController = ScrollController();

  // Summary State for Staff Reports
  String _reportPeriod = 'today'; // today, this_week, this_month, all
  String _reportStaffId = 'ALL';
  List<ActivityLogModel> _reportLogs = [];
  bool _isReportLoading = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _scrollController.addListener(_onScroll);
    _loadLogs(reset: true);
    _loadReportLogs();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >=
            _scrollController.position.maxScrollExtent - 200 &&
        !_isLoadingMore &&
        _hasMore &&
        !_isLoading) {
      _loadLogs(reset: false);
    }
  }

  (DateTime?, DateTime?) _getDateRangeForFilter(String filter) {
    final now = DateTime.now();
    final startOfToday = DateTime(now.year, now.month, now.day);
    final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59);

    switch (filter) {
      case 'today':
        return (startOfToday, endOfToday);
      case 'yesterday':
        final y = now.subtract(const Duration(days: 1));
        return (DateTime(y.year, y.month, y.day), DateTime(y.year, y.month, y.day, 23, 59, 59));
      case 'this_week':
        final daysFromMonday = now.weekday - 1;
        final monday = startOfToday.subtract(Duration(days: daysFromMonday));
        return (monday, endOfToday);
      case 'this_month':
        final firstOfMonth = DateTime(now.year, now.month, 1);
        return (firstOfMonth, endOfToday);
      case 'custom':
        if (_customStartDate != null && _customEndDate != null) {
          final s = DateTime(_customStartDate!.year, _customStartDate!.month, _customStartDate!.day);
          final e = DateTime(_customEndDate!.year, _customEndDate!.month, _customEndDate!.day, 23, 59, 59);
          return (s, e);
        }
        return (null, null);
      case 'all':
      default:
        return (null, null);
    }
  }

  Future<void> _loadLogs({bool reset = false}) async {
    if (reset) {
      setState(() {
        _isLoading = true;
        _currentOffset = 0;
        _logs.clear();
        _hasMore = true;
      });
    } else {
      setState(() {
        _isLoadingMore = true;
      });
    }

    final (start, end) = _getDateRangeForFilter(_dateFilter);

    try {
      // 1. Fetch from Cloud Firestore
      final profile = Provider.of<ProfileProvider>(context, listen: false);
      String key = FirebaseService.activeLicenseKey;
      if (key == 'NONE' || key.isEmpty) {
        key = profile.licenseKey;
      }

      List<ActivityLogModel> cloudLogs = [];
      if (key.isNotEmpty && key != 'NONE') {
        try {
          Query query;
          if (key.startsWith('USR_')) {
            query = FirebaseFirestore.instance.collection('users').doc(key.substring(4)).collection('activity_logs');
          } else {
            query = FirebaseFirestore.instance.collection('licenses').doc(key).collection('activity_logs');
          }

          final snap = await query.orderBy('timestamp', descending: true).limit(100).get();
          for (var doc in snap.docs) {
            final data = doc.data() as Map<String, dynamic>;
            cloudLogs.add(ActivityLogModel.fromFirestore(data, doc.id));
          }
        } catch (cloudErr) {
          debugPrint("Cloud logs fetch error: $cloudErr");
        }
      }

      // 2. Fetch from local SQLite
      final localFetched = await DatabaseHelper.instance.getActivityLogs(
        limit: _pageSize,
        offset: reset ? 0 : _currentOffset,
        staffId: _selectedStaffId == 'ALL' ? null : _selectedStaffId,
        category: _selectedCategory == 'ALL' ? null : _selectedCategory,
        actionType: _selectedActionType == 'ALL' ? null : _selectedActionType,
        startDate: start,
        endDate: end,
        searchQuery: _searchQuery.isEmpty ? null : _searchQuery,
      );

      // Merge both lists, deduplicating by ID
      final Map<String, ActivityLogModel> map = {};
      for (var l in localFetched) {
        if (l.id.isNotEmpty) map[l.id] = l;
      }
      for (var c in cloudLogs) {
        if (c.id.isNotEmpty) map[c.id] = c;
      }

      final combined = map.values.toList()
        ..sort((a, b) => b.timestamp.compareTo(a.timestamp));

      if (mounted) {
        setState(() {
          if (reset) {
            _logs.clear();
          }
          _logs.clear();
          _logs.addAll(combined);
          _currentOffset += combined.length;
          _hasMore = false;
          _isLoading = false;
          _isLoadingMore = false;
        });
      }
    } catch (e) {
      debugPrint("Error loading activity logs: $e");
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isLoadingMore = false;
        });
      }
    }
  }

  Future<void> _loadReportLogs() async {
    setState(() {
      _isReportLoading = true;
    });

    final (start, end) = _getDateRangeForFilter(_reportPeriod);

    try {
      final logs = await DatabaseHelper.instance.getActivityLogs(
        limit: 1000,
        offset: 0,
        staffId: _reportStaffId == 'ALL' ? null : _reportStaffId,
        startDate: start,
        endDate: end,
      );

      if (mounted) {
        setState(() {
          _reportLogs = logs;
          _isReportLoading = false;
        });
      }
    } catch (e) {
      debugPrint("Error loading report logs: $e");
      if (mounted) {
        setState(() {
          _isReportLoading = false;
        });
      }
    }
  }

  Future<void> _exportPdfReport(ProfileProvider profile) async {
    if (_logs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No activity logs to export with current filters.')),
      );
      return;
    }

    String dateRangeText = "All Time";
    final (start, end) = _getDateRangeForFilter(_dateFilter);
    if (start != null && end != null) {
      dateRangeText = "${DateFormat('dd MMM yyyy').format(start)} - ${DateFormat('dd MMM yyyy').format(end)}";
    }

    String? staffName;
    if (_selectedStaffId != 'ALL') {
      staffName = _selectedStaffId;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Generating Owner Audit Trail PDF...')),
    );

    await ExportService().exportActivityLogsPdf(
      logs: _logs,
      businessName: profile.businessName.isNotEmpty ? profile.businessName : 'APNA HISAAB STORE',
      dateRangeText: dateRangeText,
      filterStaffName: staffName,
      filterCategory: _selectedCategory == 'ALL' ? null : _selectedCategory,
    );
  }

  void _showFilterModal(ProfileProvider profile, StaffProvider staffProvider) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (modalCtx, setModalState) {
          return Container(
            constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
            decoration: BoxDecoration(
              color: profile.cardColor,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Center(
                    child: Container(
                      width: 48,
                      height: 5,
                      decoration: BoxDecoration(
                        color: Colors.grey.withValues(alpha: 0.3),
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        "Advanced Filters",
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: profile.textColor),
                      ),
                      TextButton(
                        onPressed: () {
                          setModalState(() {
                            _dateFilter = 'all';
                            _customStartDate = null;
                            _customEndDate = null;
                            _selectedStaffId = 'ALL';
                            _selectedCategory = 'ALL';
                            _selectedActionType = 'ALL';
                          });
                        },
                        child: const Text("Reset All"),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 1. DATE RANGE FILTER
                  Text("Date Range", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: profile.secondaryTextColor)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildFilterChip('All Time', 'all', _dateFilter, (val) => setModalState(() => _dateFilter = val), profile),
                      _buildFilterChip('Today', 'today', _dateFilter, (val) => setModalState(() => _dateFilter = val), profile),
                      _buildFilterChip('Yesterday', 'yesterday', _dateFilter, (val) => setModalState(() => _dateFilter = val), profile),
                      _buildFilterChip('This Week', 'this_week', _dateFilter, (val) => setModalState(() => _dateFilter = val), profile),
                      _buildFilterChip('This Month', 'this_month', _dateFilter, (val) => setModalState(() => _dateFilter = val), profile),
                      _buildFilterChip('Custom Range', 'custom', _dateFilter, (val) async {
                        setModalState(() => _dateFilter = val);
                        final picked = await showDateRangePicker(
                          context: context,
                          firstDate: DateTime(2020),
                          lastDate: DateTime.now().add(const Duration(days: 1)),
                          initialDateRange: _customStartDate != null && _customEndDate != null
                              ? DateTimeRange(start: _customStartDate!, end: _customEndDate!)
                              : null,
                        );
                        if (picked != null) {
                          setModalState(() {
                            _customStartDate = picked.start;
                            _customEndDate = picked.end;
                          });
                        }
                      }, profile),
                    ],
                  ),
                  if (_dateFilter == 'custom' && _customStartDate != null && _customEndDate != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: profile.themeColor.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        "Range: ${DateFormat('dd MMM yyyy').format(_customStartDate!)} - ${DateFormat('dd MMM yyyy').format(_customEndDate!)}",
                        style: TextStyle(color: profile.themeColor, fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                    ),
                  ],

                  const SizedBox(height: 20),

                  // 2. STAFF FILTER
                  Text("Staff / Actor", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: profile.secondaryTextColor)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildFilterChip('All Staff', 'ALL', _selectedStaffId, (val) => setModalState(() => _selectedStaffId = val), profile),
                      _buildFilterChip('Owner Only', 'OWNER', _selectedStaffId, (val) => setModalState(() => _selectedStaffId = val), profile),
                      ...staffProvider.allStaff.map((s) => _buildFilterChip(
                        s.name,
                        s.staffCode.isNotEmpty ? s.staffCode : s.name,
                        _selectedStaffId,
                        (val) => setModalState(() => _selectedStaffId = val),
                        profile,
                      )),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // 3. CATEGORY FILTER
                  Text("Activity Category", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: profile.secondaryTextColor)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildFilterChip('All Categories', 'ALL', _selectedCategory, (val) => setModalState(() => _selectedCategory = val), profile),
                      _buildFilterChip('Sales', 'sales', _selectedCategory, (val) => setModalState(() => _selectedCategory = val), profile),
                      _buildFilterChip('Purchases', 'purchases', _selectedCategory, (val) => setModalState(() => _selectedCategory = val), profile),
                      _buildFilterChip('Stock Changes', 'stock', _selectedCategory, (val) => setModalState(() => _selectedCategory = val), profile),
                      _buildFilterChip('Items & Menu', 'items', _selectedCategory, (val) => setModalState(() => _selectedCategory = val), profile),
                      _buildFilterChip('Staff Roster', 'staff', _selectedCategory, (val) => setModalState(() => _selectedCategory = val), profile),
                      _buildFilterChip('System & Security', 'system', _selectedCategory, (val) => setModalState(() => _selectedCategory = val), profile),
                    ],
                  ),

                  const SizedBox(height: 20),

                  // 4. ACTION TYPE FILTER
                  Text("Action Type", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: profile.secondaryTextColor)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _buildFilterChip('All Actions', 'ALL', _selectedActionType, (val) => setModalState(() => _selectedActionType = val), profile),
                      _buildFilterChip('Create (+)', 'CREATE', _selectedActionType, (val) => setModalState(() => _selectedActionType = val), profile),
                      _buildFilterChip('Update / Edit', 'UPDATE', _selectedActionType, (val) => setModalState(() => _selectedActionType = val), profile),
                      _buildFilterChip('Delete (x)', 'DELETE', _selectedActionType, (val) => setModalState(() => _selectedActionType = val), profile),
                      _buildFilterChip('Restore / Cancel', 'RESTORE', _selectedActionType, (val) => setModalState(() => _selectedActionType = val), profile),
                    ],
                  ),

                  const SizedBox(height: 28),

                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _loadLogs(reset: true);
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: profile.themeColor,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                      ),
                      child: const Text("Apply Filters", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15)),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFilterChip(String label, String value, String currentValue, Function(String) onSelect, ProfileProvider profile) {
    final isSelected = currentValue == value;
    return GestureDetector(
      onTap: () => onSelect(value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? profile.themeColor : (profile.isDarkMode ? Colors.white10 : Colors.grey.shade100),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? profile.themeColor : (profile.isDarkMode ? Colors.white12 : Colors.grey.shade300),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected ? Colors.white : profile.textColor,
          ),
        ),
      ),
    );
  }

  void _showDetailBottomSheet(ActivityLogModel log, ProfileProvider profile) {
    final formattedTime = DateFormat('dd MMMM yyyy, hh:mm:ss a').format(log.timestamp);
    final badgeColor = _getActionColor(log.actionType);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        decoration: BoxDecoration(
          color: profile.cardColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Container(
                  width: 48,
                  height: 5,
                  decoration: BoxDecoration(
                    color: Colors.grey.withValues(alpha: 0.3),
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const SizedBox(height: 16),

              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: badgeColor.withValues(alpha: 0.15), shape: BoxShape.circle),
                    child: Icon(_getActionIcon(log.actionType), color: badgeColor, size: 28),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          log.title,
                          style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: profile.textColor),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: badgeColor.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            log.actionType,
                            style: TextStyle(color: badgeColor, fontSize: 10, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 20),
              Divider(color: profile.isDarkMode ? Colors.white12 : Colors.grey.shade200),
              const SizedBox(height: 14),

              // Key Details Grid
              _buildDetailRow(Icons.person_rounded, "Staff / Actor", "${log.staffName} (${log.actorRole})", profile),
              _buildDetailRow(Icons.badge_rounded, "Staff ID / Code", log.staffId, profile),
              if (log.actorUid.isNotEmpty)
                _buildDetailRow(Icons.fingerprint_rounded, "Actor UID", log.actorUid, profile),
              _buildDetailRow(Icons.access_time_rounded, "Date & Time", formattedTime, profile),
              _buildDetailRow(Icons.devices_rounded, "Device Name", log.deviceName, profile),
              if (log.targetId != null && log.targetId!.isNotEmpty)
                _buildDetailRow(Icons.tag_rounded, "Target Reference ID", "#${log.targetId}", profile),
              if (log.amount != null)
                _buildDetailRow(Icons.currency_rupee_rounded, "Amount", "₹${log.amount!.toStringAsFixed(2)}", profile, isBoldValue: true),
              if (log.paymentMode != null && log.paymentMode!.isNotEmpty)
                _buildDetailRow(Icons.payment_rounded, "Payment Method", log.paymentMode!, profile),
              if (log.reason != null && log.reason!.isNotEmpty)
                _buildDetailRow(Icons.help_outline_rounded, "Action Reason", log.reason!, profile),
              if (log.result != null && log.result!.isNotEmpty)
                _buildDetailRow(Icons.check_circle_outline_rounded, "Action Result", log.result!.toUpperCase(), profile),

              if (log.description.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text("Description / Details", style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: profile.secondaryTextColor)),
                const SizedBox(height: 4),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: profile.isDarkMode ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade50,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                  ),
                  child: Text(log.description, style: TextStyle(fontSize: 13, color: profile.textColor)),
                ),
              ],

              // Before / After Values for Edits
              if (log.oldValues != null || log.newValues != null) ...[
                const SizedBox(height: 16),
                Text("Changes Comparison (Audit Diff)", style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: profile.textColor)),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.red.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.red.withValues(alpha: 0.2)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text("BEFORE (Old Values)", style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 11)),
                            const SizedBox(height: 6),
                            if (log.oldValues != null)
                              ...log.oldValues!.entries.map((e) => Text("${e.key}: ${e.value}", style: const TextStyle(fontSize: 11))),
                            if (log.oldValues == null)
                              const Text("No previous data", style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.green.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.green.withValues(alpha: 0.2)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text("AFTER (New Values)", style: TextStyle(color: Colors.green, fontWeight: FontWeight.bold, fontSize: 11)),
                            const SizedBox(height: 6),
                            if (log.newValues != null)
                              ...log.newValues!.entries.map((e) => Text("${e.key}: ${e.value}", style: const TextStyle(fontSize: 11))),
                            if (log.newValues == null)
                              const Text("Deleted / Removed", style: TextStyle(fontSize: 11, fontStyle: FontStyle.italic)),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],

              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text("Close"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailRow(IconData icon, String title, String value, ProfileProvider profile, {bool isBoldValue = false}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: profile.secondaryTextColor),
          const SizedBox(width: 8),
          SizedBox(
            width: 120,
            child: Text(title, style: TextStyle(fontSize: 12, color: profile.secondaryTextColor)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isBoldValue ? FontWeight.bold : FontWeight.w500,
                color: profile.textColor,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Color _getActionColor(String actionType) {
    final act = actionType.toUpperCase();
    if (act.contains('CREATE')) return Colors.green;
    if (act.contains('UPDATE') || act.contains('EDIT')) return Colors.orange;
    if (act.contains('DELETE')) return Colors.red;
    if (act.contains('STOCK')) return Colors.blue;
    if (act.contains('CANCEL')) return Colors.deepOrange;
    if (act.contains('RESTORE')) return Colors.purple;
    return Colors.teal;
  }

  IconData _getActionIcon(String actionType) {
    final act = actionType.toUpperCase();
    if (act.contains('CREATE') && act.contains('SALE')) return Icons.add_shopping_cart_rounded;
    if (act.contains('CREATE')) return Icons.add_circle_outline_rounded;
    if (act.contains('UPDATE')) return Icons.edit_note_rounded;
    if (act.contains('DELETE')) return Icons.delete_outline_rounded;
    if (act.contains('STOCK')) return Icons.inventory_2_outlined;
    if (act.contains('CANCEL')) return Icons.cancel_outlined;
    if (act.contains('RESTORE')) return Icons.restore_rounded;
    if (act.contains('STAFF')) return Icons.badge_outlined;
    return Icons.receipt_long_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context);
    final staffProvider = Provider.of<StaffProvider>(context);
    final staffAuth = Provider.of<StaffAuthProvider>(context);
    final themeColor = profile.themeColor;

    // STEP 2: Strict Owner-only History Access Enforcement
    if (staffAuth.isStaffLoggedIn) {
      return Scaffold(
        backgroundColor: profile.scaffoldColor,
        appBar: AppBar(
          title: const Text('STORE AUDIT HISTORY', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Colors.white)),
          backgroundColor: Colors.red.shade800,
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(32.0),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.gpp_bad_rounded, size: 80, color: Colors.red.shade400),
                const SizedBox(height: 20),
                Text("Access Denied", style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: profile.textColor)),
                const SizedBox(height: 12),
                Text(
                  "Store activity history and audit logs are strictly restricted to the canonical business Owner.\n\nStaff members are not authorized to view activity logs, regardless of permissions.",
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: profile.secondaryTextColor, height: 1.5),
                ),
                const SizedBox(height: 28),
                ElevatedButton.icon(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
                  label: const Text("Return to Profile", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(backgroundColor: profile.themeColor, padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12)),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: profile.scaffoldColor,
      appBar: AppBar(
        title: const Text(
          'ACTIVITY AUDIT',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 15, letterSpacing: 1, color: Colors.white),
        ),
        flexibleSpace: Container(
          decoration: BoxDecoration(gradient: LinearGradient(colors: [themeColor.withValues(alpha: 0.85), themeColor])),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.filter_list_rounded, color: Colors.white),
            tooltip: "Filters",
            onPressed: () => _showFilterModal(profile, staffProvider),
          ),
          IconButton(
            icon: const Icon(Icons.picture_as_pdf_rounded, color: Colors.white),
            tooltip: "Export PDF",
            onPressed: () => _exportPdfReport(profile),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          indicatorColor: Colors.white,
          indicatorWeight: 3,
          labelColor: Colors.white,
          unselectedLabelColor: Colors.white70,
          labelStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          tabs: const [
            Tab(text: "AUDIT TIMELINE", icon: Icon(Icons.timeline_rounded, size: 20)),
            Tab(text: "STAFF REPORTS", icon: Icon(Icons.insights_rounded, size: 20)),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          // TAB 1: AUDIT TIMELINE
          _buildAuditTimelineTab(profile, staffProvider),

          // TAB 2: STAFF REPORTS & SUMMARIES
          _buildStaffReportsTab(profile, staffProvider),
        ],
      ),
    );
  }

  Widget _buildAuditTimelineTab(ProfileProvider profile, StaffProvider staffProvider) {
    return Column(
      children: [
        // Search & Quick Filter Bar
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          color: profile.cardColor,
          child: Column(
            children: [
              TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: "Search staff, items, ref IDs, reasons...",
                  hintStyle: TextStyle(fontSize: 13, color: profile.secondaryTextColor),
                  prefixIcon: Icon(Icons.search_rounded, size: 20, color: profile.themeColor),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = "");
                            _loadLogs(reset: true);
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: profile.isDarkMode ? Colors.white.withValues(alpha: 0.05) : Colors.grey.shade100,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
                onSubmitted: (val) {
                  setState(() => _searchQuery = val.trim());
                  _loadLogs(reset: true);
                },
              ),
              const SizedBox(height: 8),

              // Active filter chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildActiveBadge(
                      "Date: ${_dateFilter.replaceAll('_', ' ').toUpperCase()}",
                      profile,
                      onTap: () => _showFilterModal(profile, staffProvider),
                    ),
                    if (_selectedStaffId != 'ALL')
                      _buildActiveBadge(
                        "Staff: $_selectedStaffId",
                        profile,
                        onTap: () => _showFilterModal(profile, staffProvider),
                      ),
                    if (_selectedCategory != 'ALL')
                      _buildActiveBadge(
                        "Cat: ${_selectedCategory.toUpperCase()}",
                        profile,
                        onTap: () => _showFilterModal(profile, staffProvider),
                      ),
                    if (_selectedActionType != 'ALL')
                      _buildActiveBadge(
                        "Action: $_selectedActionType",
                        profile,
                        onTap: () => _showFilterModal(profile, staffProvider),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Timeline List
        Expanded(
          child: _isLoading
              ? const Center(child: CircularProgressIndicator())
              : _logs.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.history_edu_rounded, size: 64, color: profile.secondaryTextColor.withValues(alpha: 0.3)),
                          const SizedBox(height: 16),
                          Text("No audit records found", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: profile.textColor)),
                          const SizedBox(height: 6),
                          Text("Try adjusting date or staff filters", style: TextStyle(color: profile.secondaryTextColor, fontSize: 12)),
                        ],
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () => _loadLogs(reset: true),
                      child: ListView.builder(
                        controller: _scrollController,
                        padding: const EdgeInsets.all(16),
                        itemCount: _logs.length + (_hasMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index == _logs.length) {
                            return const Padding(
                              padding: EdgeInsets.symmetric(vertical: 20),
                              child: Center(child: CircularProgressIndicator()),
                            );
                          }

                          final log = _logs[index];
                          final badgeColor = _getActionColor(log.actionType);

                          // Check date grouping header
                          bool showHeader = false;
                          final currDateStr = DateFormat('EEEE, dd MMMM yyyy').format(log.timestamp);
                          if (index == 0) {
                            showHeader = true;
                          } else {
                            final prevDateStr = DateFormat('EEEE, dd MMMM yyyy').format(_logs[index - 1].timestamp);
                            if (currDateStr != prevDateStr) {
                              showHeader = true;
                            }
                          }

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (showHeader) ...[
                                Padding(
                                  padding: const EdgeInsets.only(top: 8, bottom: 10, left: 4),
                                  child: Row(
                                    children: [
                                      Container(width: 4, height: 14, color: profile.themeColor),
                                      const SizedBox(width: 8),
                                      Text(
                                        _getFriendlyDateHeader(log.timestamp),
                                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: profile.secondaryTextColor),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              InkWell(
                                onTap: () => _showDetailBottomSheet(log, profile),
                                borderRadius: BorderRadius.circular(16),
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: profile.cardColor,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(
                                      color: profile.isDarkMode ? Colors.white12 : Colors.grey.shade200,
                                    ),
                                    boxShadow: [
                                      BoxShadow(color: Colors.black.withValues(alpha: 0.02), blurRadius: 8, offset: const Offset(0, 3)),
                                    ],
                                  ),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(9),
                                        decoration: BoxDecoration(color: badgeColor.withValues(alpha: 0.12), shape: BoxShape.circle),
                                        child: Icon(_getActionIcon(log.actionType), color: badgeColor, size: 20),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                              children: [
                                                Expanded(
                                                  child: Text(
                                                    log.title,
                                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: profile.textColor),
                                                  ),
                                                ),
                                                Text(
                                                  DateFormat('hh:mm a').format(log.timestamp),
                                                  style: TextStyle(fontSize: 10, color: profile.secondaryTextColor, fontWeight: FontWeight.bold),
                                                ),
                                              ],
                                            ),
                                            if (log.description.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                log.description,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(fontSize: 11, color: profile.secondaryTextColor),
                                              ),
                                            ],
                                            const SizedBox(height: 8),
                                            Row(
                                              children: [
                                                Icon(Icons.person_outline_rounded, size: 12, color: profile.secondaryTextColor),
                                                const SizedBox(width: 4),
                                                Text(
                                                  log.staffName,
                                                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: profile.themeColor),
                                                ),
                                                if (log.amount != null) ...[
                                                  const SizedBox(width: 10),
                                                  Icon(Icons.currency_rupee_rounded, size: 12, color: Colors.green),
                                                  Text(
                                                    log.amount!.toStringAsFixed(0),
                                                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.green),
                                                  ),
                                                ],
                                                const Spacer(),
                                                Icon(Icons.phone_iphone_rounded, size: 11, color: profile.secondaryTextColor),
                                                const SizedBox(width: 3),
                                                Text(
                                                  log.deviceName,
                                                  style: TextStyle(fontSize: 9, color: profile.secondaryTextColor),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
        ),
      ],
    );
  }

  String _getFriendlyDateHeader(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final dtDay = DateTime(dt.year, dt.month, dt.day);

    if (dtDay == today) {
      return "Today — ${DateFormat('dd MMM yyyy').format(dt)}";
    } else if (dtDay == today.subtract(const Duration(days: 1))) {
      return "Yesterday — ${DateFormat('dd MMM yyyy').format(dt)}";
    }
    return DateFormat('EEEE — dd MMMM yyyy').format(dt);
  }

  Widget _buildActiveBadge(String text, ProfileProvider profile, {VoidCallback? onTap}) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: profile.themeColor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: profile.themeColor.withValues(alpha: 0.2)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(text, style: TextStyle(fontSize: 10, color: profile.themeColor, fontWeight: FontWeight.bold)),
            if (onTap != null) ...[
              const SizedBox(width: 4),
              Icon(Icons.edit_calendar_rounded, size: 12, color: profile.themeColor),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStaffReportsTab(ProfileProvider profile, StaffProvider staffProvider) {
    // Calculate Report Metrics
    int salesCount = 0;
    double salesValue = 0.0;
    int purchasesCount = 0;
    double purchasesValue = 0.0;
    int stockChanges = 0;
    int editsCount = 0;
    int deletionsCount = 0;

    for (var log in _reportLogs) {
      final act = log.actionType.toUpperCase();
      if (act.contains('SALE')) {
        if (act.contains('CREATE')) {
          salesCount++;
          if (log.amount != null) salesValue += log.amount!;
        } else if (act.contains('UPDATE') || act.contains('EDIT')) {
          editsCount++;
        } else if (act.contains('DELETE') || act.contains('CANCEL')) {
          deletionsCount++;
        }
      } else if (act.contains('PURCHASE') || act.contains('EXPENSE')) {
        if (act.contains('CREATE')) {
          purchasesCount++;
          if (log.amount != null) purchasesValue += log.amount!;
        } else if (act.contains('UPDATE') || act.contains('EDIT')) {
          editsCount++;
        } else if (act.contains('DELETE') || act.contains('CANCEL')) {
          deletionsCount++;
        }
      } else if (act.contains('STOCK')) {
        stockChanges++;
      } else if (act.contains('UPDATE') || act.contains('EDIT')) {
        editsCount++;
      } else if (act.contains('DELETE') || act.contains('CANCEL')) {
        deletionsCount++;
      }
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Period Selector Bar
          Row(
            children: [
              _buildReportPeriodButton("Daily (Today)", "today", profile),
              const SizedBox(width: 8),
              _buildReportPeriodButton("This Week", "this_week", profile),
              const SizedBox(width: 8),
              _buildReportPeriodButton("This Month", "this_month", profile),
            ],
          ),
          const SizedBox(height: 12),

          // Staff Selector Dropdown
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
            decoration: BoxDecoration(
              color: profile.cardColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: profile.isDarkMode ? Colors.white12 : Colors.grey.shade300),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<String>(
                value: _reportStaffId,
                isExpanded: true,
                dropdownColor: profile.cardColor,
                items: [
                  DropdownMenuItem(value: 'ALL', child: Text("All Staff & Owner", style: TextStyle(color: profile.textColor, fontSize: 13, fontWeight: FontWeight.bold))),
                  DropdownMenuItem(value: 'OWNER', child: Text("Owner Only", style: TextStyle(color: profile.textColor, fontSize: 13))),
                  ...staffProvider.allStaff.map((s) => DropdownMenuItem(
                    value: s.staffCode.isNotEmpty ? s.staffCode : s.name,
                    child: Text("${s.name} (${s.role})", style: TextStyle(color: profile.textColor, fontSize: 13)),
                  )),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _reportStaffId = val);
                    _loadReportLogs();
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 16),

          if (_isReportLoading)
            const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()))
          else ...[
            // KPI Summary Cards
            Row(
              children: [
                Expanded(
                  child: _buildMetricCard(
                    "Sales Revenue (Gross)",
                    "₹${salesValue.toStringAsFixed(0)}",
                    "$salesCount transactions",
                    Colors.green,
                    Icons.point_of_sale_rounded,
                    profile,
                    onTap: () => _showMetricDetailSheet(
                      "Sales Revenue Details",
                      _reportLogs.where((l) => l.actionType.toUpperCase().contains('SALE') && l.actionType.toUpperCase().contains('CREATE')).toList(),
                      Colors.green,
                      profile,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildMetricCard(
                    "Purchases Total",
                    "₹${purchasesValue.toStringAsFixed(0)}",
                    "$purchasesCount transactions",
                    Colors.orange,
                    Icons.shopping_bag_outlined,
                    profile,
                    onTap: () => _showMetricDetailSheet(
                      "Purchases Details",
                      _reportLogs.where((l) => l.actionType.toUpperCase().contains('PURCHASE') && l.actionType.toUpperCase().contains('CREATE')).toList(),
                      Colors.orange,
                      profile,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _buildMetricCard(
                    "Stock Adjustments",
                    "$stockChanges",
                    "Inventory updates",
                    Colors.blue,
                    Icons.inventory_2_outlined,
                    profile,
                    onTap: () => _showMetricDetailSheet(
                      "Stock Adjustments & Inventory Updates",
                      _reportLogs.where((l) => l.actionType.toUpperCase().contains('STOCK') || l.actionType.toUpperCase().contains('ITEM')).toList(),
                      Colors.blue,
                      profile,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _buildMetricCard(
                    "Edits & Deletes",
                    "$editsCount / $deletionsCount",
                    "Audited modifications",
                    Colors.red,
                    Icons.edit_note_rounded,
                    profile,
                    onTap: () => _showMetricDetailSheet(
                      "Edits, Deletions & Cancellations",
                      _reportLogs.where((l) => l.actionType.toUpperCase().contains('UPDATE') || l.actionType.toUpperCase().contains('EDIT') || l.actionType.toUpperCase().contains('DELETE') || l.actionType.toUpperCase().contains('CANCEL')).toList(),
                      Colors.red,
                      profile,
                    ),
                  ),
                ),
              ],
            ),

            const SizedBox(height: 24),
            Text("Recent Staff Actions", style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: profile.textColor)),
            const SizedBox(height: 10),

            if (_reportLogs.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Center(
                  child: Text("No activities recorded for this period.", style: TextStyle(color: profile.secondaryTextColor)),
                ),
              )
            else
              ..._reportLogs.take(15).map((log) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: profile.cardColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 16,
                      backgroundColor: _getActionColor(log.actionType).withValues(alpha: 0.15),
                      child: Icon(_getActionIcon(log.actionType), color: _getActionColor(log.actionType), size: 16),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(log.title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: profile.textColor)),
                          Text("${log.staffName} • ${DateFormat('dd MMM, hh:mm a').format(log.timestamp)}",
                              style: TextStyle(fontSize: 10, color: profile.secondaryTextColor)),
                        ],
                      ),
                    ),
                    if (log.amount != null)
                      Text("₹${log.amount!.toStringAsFixed(0)}", style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.green)),
                  ],
                ),
              )),
          ],
        ],
      ),
    );
  }

  Widget _buildReportPeriodButton(String label, String period, ProfileProvider profile) {
    final isSel = _reportPeriod == period;
    return Expanded(
      child: GestureDetector(
        onTap: () {
          setState(() => _reportPeriod = period);
          _loadReportLogs();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSel ? profile.themeColor : profile.cardColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: isSel ? profile.themeColor : (profile.isDarkMode ? Colors.white12 : Colors.grey.shade300)),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
              color: isSel ? Colors.white : profile.textColor,
            ),
          ),
        ),
      ),
    );
  }

  void _showMetricDetailSheet(String categoryTitle, List<ActivityLogModel> logs, Color color, ProfileProvider profile) {
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: categoryTitle,
      child: SizedBox(
        height: 450,
        child: logs.isEmpty
            ? Center(child: Text("No records found for this category.", style: TextStyle(color: profile.secondaryTextColor)))
            : ListView.builder(
                itemCount: logs.length,
                itemBuilder: (context, index) {
                  final log = logs[index];
                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: profile.scaffoldColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: color.withValues(alpha: 0.2)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(log.title, style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: profile.textColor)),
                            ),
                            if (log.amount != null)
                              Text("₹${log.amount!.toStringAsFixed(0)}", style: TextStyle(fontWeight: FontWeight.w900, color: color, fontSize: 13)),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(log.description, style: TextStyle(fontSize: 11, color: profile.secondaryTextColor)),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text("Staff: ${log.staffName}", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: profile.themeColor)),
                            Text(DateFormat('dd MMM yyyy, hh:mm a').format(log.timestamp), style: TextStyle(fontSize: 10, color: profile.secondaryTextColor)),
                          ],
                        ),
                        if (log.oldValues != null || log.newValues != null) ...[
                          const Divider(height: 12),
                          if (log.oldValues != null)
                            Text("Old: ${log.oldValues}", style: const TextStyle(fontSize: 10, color: Colors.red)),
                          if (log.newValues != null)
                            Text("New: ${log.newValues}", style: const TextStyle(fontSize: 10, color: Colors.green)),
                        ],
                      ],
                    ),
                  );
                },
              ),
      ),
    );
  }

  Widget _buildMetricCard(String title, String mainValue, String subtitle, Color color, IconData icon, ProfileProvider profile, {VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: profile.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withValues(alpha: 0.3)),
          boxShadow: [BoxShadow(color: color.withValues(alpha: 0.03), blurRadius: 10, offset: const Offset(0, 4))],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(title, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: profile.secondaryTextColor)),
                Icon(icon, size: 18, color: color),
              ],
            ),
            const SizedBox(height: 8),
            Text(mainValue, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: color)),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(fontSize: 10, color: profile.secondaryTextColor)),
          ],
        ),
      ),
    );
  }
}
