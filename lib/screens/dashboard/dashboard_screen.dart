import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:apna_hisaab/core/widgets/app_bottom_sheet.dart';
import 'package:apna_hisaab/models/category_model.dart';
import 'package:apna_hisaab/providers/category_provider.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';
import 'package:apna_hisaab/providers/staff_provider.dart';
import 'package:apna_hisaab/providers/transaction_provider.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/models/transaction_model.dart';
import 'package:apna_hisaab/models/item_model.dart';
import 'package:apna_hisaab/models/cart_item.dart';
import 'package:apna_hisaab/providers/item_provider.dart';
import 'package:apna_hisaab/providers/purchase_reminder_provider.dart';
import 'package:apna_hisaab/providers/sync_provider.dart';
import 'package:apna_hisaab/screens/daily_entry/entry_screen.dart';
import 'package:apna_hisaab/screens/daily_entry/cart_details_screen.dart';
import 'package:apna_hisaab/screens/purchase_reminders/purchase_reminder_screen.dart';
import 'package:apna_hisaab/screens/staff/staff_screen.dart';
import 'package:apna_hisaab/screens/profile/profile_screen.dart';
import 'package:apna_hisaab/screens/admin/admin_panel_screen.dart';
import 'package:apna_hisaab/screens/dashboard/widgets/transaction_detail_sheet.dart';

import '../../core/sync/central_sync_engine.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  String _activeFilter = 'Completed';
  final Set<int> _selectedIds = {};
  final Map<int, GlobalKey> _itemKeys = {};

  bool _isDialogShowing = false;
  int? _expandedOrderId;
  String _pendingSearchQuery = "";

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkLowStock();
    });
  }

  /// Dynamic Shift Name based on current hour
  String _getDynamicShiftName() {
    final hour = DateTime.now().hour;
    if (hour >= 6 && hour < 12) {
      return "Morning Shift";
    } else if (hour >= 12 && hour < 16) {
      return "Lunch Shift";
    } else if (hour >= 16 && hour < 21) {
      return "Evening Shift";
    } else {
      return "Night Shift";
    }
  }

  /// Dynamic Daily Bill Numbering: e.g. Day 15, 1st order -> #1501, 23rd order -> #1523
  String getFormattedBillNumber(TransactionModel tx, List<TransactionModel> allTxs) {
    if (tx.id == null) return "${tx.date.day}01";

    final sameDayTxs = allTxs.where((t) {
      return t.date.year == tx.date.year &&
          t.date.month == tx.date.month &&
          t.date.day == tx.date.day;
    }).toList();

    sameDayTxs.sort((a, b) {
      final dateComp = a.date.compareTo(b.date);
      if (dateComp != 0) return dateComp;
      return (a.id ?? 0).compareTo(b.id ?? 0);
    });

    int index = sameDayTxs.indexWhere((t) => t.id == tx.id);
    int sequence = index != -1 ? (index + 1) : 1;

    final String dayStr = tx.date.day.toString();
    final String seqStr = sequence < 10 ? '0$sequence' : '$sequence';

    return '$dayStr$seqStr';
  }

  void _checkLowStock() {
    if (!mounted || _isDialogShowing) return;

    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
    final itemsToAlert = itemProvider.pendingAlertItems;

    if (itemsToAlert.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isDialogShowing) {
          _showLowStockPopup(itemsToAlert);
        }
      });
    }
  }

  void _showLowStockPopup(List<ItemModel> items) {
    if (_isDialogShowing) return;
    _isDialogShowing = true;

    final profile = Provider.of<ProfileProvider>(context, listen: false);
    final itemProvider = Provider.of<ItemProvider>(context, listen: false);

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: 'Low Stock Warning',
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'The following inventory items have reached critical levels:',
            style: TextStyle(
              color: profile.secondaryTextColor,
              fontSize: 13,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 16),
          ...items.map((item) {
            CategoryModel? cat;
            try {
              cat = itemProvider.categories.firstWhere(
                (c) => c.name == item.category,
              );
            } catch (_) {}

            bool isCat = cat != null && cat.useCategoryStock == 1;
            String title = isCat ? cat.name : item.name;
            double currentVal = isCat ? cat.stockQty : item.currentStock;
            double limit = isCat ? cat.lowStockLimit : item.minStock;

            final bool isReadymade = item.itemType == 'readymade';
            final Color alertColor =
                isReadymade ? Colors.blue : Colors.orange.shade800;

            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: alertColor.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      isCat
                          ? Icons.category_outlined
                          : (isReadymade
                              ? Icons.shopping_bag_outlined
                              : Icons.inventory_2_outlined),
                      color: alertColor,
                      size: 16,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: profile.textColor,
                            fontSize: 14,
                          ),
                        ),
                        Text(
                          'Available: ${currentVal.toStringAsFixed(0)} (Min: ${limit.toStringAsFixed(0)})',
                          style: const TextStyle(
                              color: Colors.grey, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(context);
              _isDialogShowing = false;
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text('UNDERSTOOD',
                style: TextStyle(
                    fontWeight: FontWeight.bold, color: Colors.white)),
          ),
        ],
      ),
    );
  }

  void _bulkDelete() async {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    final confirmed = await AppBottomSheet.showAction(
      context: context,
      profile: profile,
      title: 'Bulk Delete Transactions',
      message:
          'Are you sure you want to delete ${_selectedIds.length} selected items?',
      confirmLabel: 'DELETE ALL',
      isDestructive: true,
    );

    if (confirmed == true && mounted) {
      final txProvider =
          Provider.of<TransactionProvider>(context, listen: false);
      final itemProvider = Provider.of<ItemProvider>(context, listen: false);

      for (int id in _selectedIds) {
        await txProvider.softDeleteTransaction(id, itemProvider);
      }
      setState(() {
        _selectedIds.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final txProvider = Provider.of<TransactionProvider>(context);
    final profileProvider = Provider.of<ProfileProvider>(context);
    final itemProvider = Provider.of<ItemProvider>(context);
    final staffProvider = Provider.of<StaffProvider>(context);
    final reminderProvider = Provider.of<PurchaseReminderProvider>(context);
    final syncProvider = Provider.of<SyncProvider>(context);
    final catProvider = Provider.of<CategoryProvider>(context);
    final staffAuth = Provider.of<StaffAuthProvider>(context);

    final isSelectionMode = _selectedIds.isNotEmpty;
    final themeColor = profileProvider.themeColor;
    final bool showAmount = profileProvider.showAmount;

    // Combine all master transactions for global bill numbering
    final allMasterTxs = [...txProvider.transactions, ...txProvider.pendingTransactions];

    // Financial & Stats Calculations
    final double todaySales = txProvider.todaySales;
    final double todayCash = txProvider.getCashSalesForRange(null);
    final double todayUpi = txProvider.getUpiSalesForRange(null);
    final double todayCredit = txProvider.getCreditSalesForRange(null);
    final double salesGrowth = txProvider.salesGrowth;

    final todayCompletedTransactions = txProvider.transactions
        .where((tx) => (tx.type == 'sale' || tx.type == 'income') && _isToday(tx.date))
        .toList();
    final todayCompletedCount = todayCompletedTransactions.length;

    final todayPurchaseCount = txProvider.transactions
        .where((tx) => (tx.type == 'purchase' || tx.type == 'expense') && tx.category != 'Salary' && _isToday(tx.date))
        .length;
    final todaySalaryCount = txProvider.transactions
        .where((tx) => tx.category == 'Salary' && _isToday(tx.date))
        .length;

    final double avgBill = todayCompletedCount > 0 ? (todaySales / todayCompletedCount) : 0;
    final double estProfit = txProvider.profitToday;

    final lowStockItemsCount = itemProvider.pendingAlertItems.length;
    final pendingRemindersCount = reminderProvider.reminders.where((r) => r.status == 'pending').length;
    final totalStaffCount = staffProvider.staffList.length;

    // DYNAMIC SALES TREND BUCKETS (Lunch | Afternoon | Evening | Night)
    double lunchSales = 0.0;
    double afternoonSales = 0.0;
    double eveningSales = 0.0;
    double nightSales = 0.0;

    for (var tx in todayCompletedTransactions) {
      final hour = tx.date.hour;
      if (hour >= 11 && hour < 15) {
        lunchSales += tx.amount;
      } else if (hour >= 15 && hour < 18) {
        afternoonSales += tx.amount;
      } else if (hour >= 18 && hour < 21) {
        eveningSales += tx.amount;
      } else {
        nightSales += tx.amount;
      }
    }

    // Dynamic Peak Hour Detection with Day / Night shift label
    String peakHourText = "Night Peak: 6 PM - 9 PM";
    double maxBucketSales = math.max(lunchSales, math.max(afternoonSales, math.max(eveningSales, nightSales)));
    if (maxBucketSales > 0) {
      if (maxBucketSales == eveningSales) {
        peakHourText = "Night Peak: 6 PM - 9 PM";
      } else if (maxBucketSales == lunchSales) {
        peakHourText = "Day Peak: 12 PM - 2 PM";
      } else if (maxBucketSales == afternoonSales) {
        peakHourText = "Day Peak: 3 PM - 5 PM";
      } else if (maxBucketSales == nightSales) {
        peakHourText = "Night Peak: 9 PM - 11 PM";
      }
    }

    // Filter Transactions for Recent Activity List
    List<TransactionModel> filteredTransactions;
    if (_activeFilter == 'Pending') {
      filteredTransactions = txProvider.pendingTransactions;
    } else {
      filteredTransactions = txProvider.transactions.where((tx) {
        bool matchType = false;
        if (_activeFilter == 'Completed') {
          matchType = (tx.type == 'sale' || tx.type == 'income');
        } else if (_activeFilter == 'Purchase') {
          matchType = (tx.type == 'purchase' || tx.type == 'expense') && tx.category != 'Salary';
        } else if (_activeFilter == 'Salary') {
          matchType = tx.category == 'Salary';
        }
        if (!matchType) return false;
        return _isToday(tx.date);
      }).toList();
    }

    return PopScope(
      canPop: _selectedIds.isEmpty,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _selectedIds.isNotEmpty) {
          setState(() => _selectedIds.clear());
        }
      },
      child: Scaffold(
        backgroundColor: profileProvider.scaffoldColor,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // FIXED PINNED TOP HEADER & LOCATION BAR (STABLE, DOES NOT SCROLL AWAY)
              _buildTopHeader(profileProvider, catProvider, staffAuth, themeColor),
              _buildLocationAndLicenseBar(profileProvider),

              // Fixed Top Selection Mode Banner
              if (isSelectionMode)
                Container(
                  margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.red.shade700,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.red.withValues(alpha: 0.3),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => setState(() => _selectedIds.clear()),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '${_selectedIds.length} SELECTED',
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 15,
                              color: Colors.white,
                            ),
                          ),
                        ],
                      ),
                      Row(
                        children: [
                          TextButton.icon(
                            onPressed: () {
                              setState(() {
                                final visibleIds = filteredTransactions
                                    .map((t) => t.id!)
                                    .whereType<int>()
                                    .toSet();
                                final areAllSelected = visibleIds.isNotEmpty &&
                                    visibleIds.every((id) => _selectedIds.contains(id));

                                if (areAllSelected) {
                                  _selectedIds.clear();
                                } else {
                                  _selectedIds.addAll(visibleIds);
                                }
                              });
                            },
                            icon: const Icon(Icons.select_all_rounded, color: Colors.white, size: 16),
                            label: Text(
                              filteredTransactions.isNotEmpty &&
                                      filteredTransactions
                                          .map((t) => t.id!)
                                          .every((id) => _selectedIds.contains(id))
                                  ? 'DESELECT ALL'
                                  : 'SELECT ALL',
                              style: const TextStyle(
                                  color: Colors.white, fontWeight: FontWeight.bold, fontSize: 11),
                            ),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              backgroundColor: Colors.white.withValues(alpha: 0.2),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                          const SizedBox(width: 6),

                          IconButton(
                            icon: const Icon(Icons.delete_sweep_rounded, size: 24, color: Colors.white),
                            onPressed: _bulkDelete,
                            tooltip: 'Delete Selected',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

            // Main Scrollable Dashboard Content
            Expanded(
              child: RefreshIndicator(
                onRefresh: () async {
                  try {
                    debugPrint("🔄 PULL-TO-REFRESH: Triggered on Dashboard...");
                    final catProvider = Provider.of<CategoryProvider>(context, listen: false);

                    // 1. Outbox Queue Flush (Push local pending operations)
                    CentralSyncEngine.instance.processOutboxQueue();

                    // 2. High-speed Delta Pull from Cloud Firestore into local SQLite
                    try {
                      await syncProvider.syncCloudToLocalSilently(context: context).timeout(const Duration(seconds: 3));
                    } catch (_) {}

                    // 3. Re-fetch all local providers from SQLite to update state
                    await Future.wait([
                      txProvider.fetchTransactions(),
                      itemProvider.fetchItems(),
                      staffProvider.fetchStaff(),
                      reminderProvider.fetchReminders(),
                      catProvider.fetchCategories(),
                    ]);

                    // 4. Force UI State Re-render
                    if (mounted) {
                      setState(() {});
                    }
                  } catch (e) {
                    debugPrint("Pull-to-refresh error: $e");
                  }
                },
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  slivers: [

              // Dynamic Date & Shift Bar
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                  child: Text(
                    "Today • ${_getDynamicShiftName()} • Live",
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: profileProvider.textColor,
                    ),
                  ),
                ),
              ),

              // ✨ 2. Hero Total Sales Card
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          themeColor,
                          themeColor.withValues(alpha: 0.85),
                        ],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                      ),
                      borderRadius: BorderRadius.circular(22),
                      boxShadow: [
                        BoxShadow(
                          color: themeColor.withValues(alpha: 0.3),
                          blurRadius: 16,
                          offset: const Offset(0, 8),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Row(
                              children: const [
                                Icon(Icons.auto_awesome, color: Colors.white70, size: 16),
                                SizedBox(width: 6),
                                Text(
                                  "TODAY'S TOTAL SALES",
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white70,
                                    letterSpacing: 1.2,
                                  ),
                                ),
                              ],
                            ),
                            IconButton(
                              constraints: const BoxConstraints(),
                              padding: EdgeInsets.zero,
                              icon: Icon(
                                !showAmount ? Icons.visibility_off : Icons.visibility,
                                color: Colors.white70,
                                size: 18,
                              ),
                              onPressed: () => profileProvider.toggleAmountVisibility(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),

                        Row(
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          children: [
                            Text(
                              !showAmount
                                  ? '₹ • • • • •'
                                  : '₹${NumberFormat('#,##,###').format(todaySales)}',
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w900,
                                color: Colors.white,
                                letterSpacing: -0.5,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.25),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                '${salesGrowth >= 0 ? "+" : ""}${salesGrowth.toStringAsFixed(1)}% vs yesterday',
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        Row(
                          children: [
                            Text(
                              '$todayCompletedCount Orders',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const Text('   •   ', style: TextStyle(color: Colors.white54)),
                            Text(
                              !showAmount ? '**** Avg Bill' : '₹${avgBill.toStringAsFixed(0)} Avg Bill',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            const Text('   •   ', style: TextStyle(color: Colors.white54)),
                            Text(
                              !showAmount ? '**** Est. Profit' : '₹${estProfit.toStringAsFixed(0)} Est. Profit',
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ],
                        ),
                        const Divider(height: 24, color: Colors.white24),

                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _buildPaymentMethodPill(
                              icon: Icons.payments_rounded,
                              label: 'Cash',
                              amount: !showAmount ? '****' : '₹${NumberFormat('#,##,###').format(todayCash)}',
                            ),
                            _buildPaymentMethodPill(
                              icon: Icons.qr_code_2_rounded,
                              label: 'UPI',
                              amount: !showAmount ? '****' : '₹${NumberFormat('#,##,###').format(todayUpi)}',
                            ),
                            _buildPaymentMethodPill(
                              icon: Icons.credit_card_rounded,
                              label: 'Credit',
                              amount: !showAmount ? '****' : '₹${NumberFormat('#,##,###').format(todayCredit)}',
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 16)),

              // 3. Primary Quick Action Cards
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
                  child: Column(
                    children: [
                      GestureDetector(
                        onTap: () {
                          if (profileProvider.isLicenseExpired) {
                            _showLicenseExpiredDialog(context, profileProvider);
                            return;
                          }
                          if (Provider.of<StaffAuthProvider>(context, listen: false).hasPermission('can_sale')) {
                            Navigator.push(
                              context,
                              MaterialPageRoute(builder: (c) => const EntryScreen(initialType: 'sale')),
                            );
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Sale permission required')),
                            );
                          }
                        },
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.orange.shade700,
                                Colors.deepOrange.shade600,
                              ],
                            ),
                            borderRadius: BorderRadius.circular(18),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.orange.withValues(alpha: 0.3),
                                blurRadius: 12,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.25),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(Icons.add, color: Colors.white, size: 24),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: const [
                                    Text(
                                      'NEW ORDER / QUICK BILL',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Tap to start taking orders',
                                      style: TextStyle(fontSize: 11, color: Colors.white70),
                                    ),
                                  ],
                                ),
                              ),
                              const Text('🍔🌯🥤\n🍟🥟', textAlign: TextAlign.center, style: TextStyle(fontSize: 16)),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),

                      GestureDetector(
                        onTap: () {
                          if (profileProvider.isLicenseExpired) {
                            _showLicenseExpiredDialog(context, profileProvider);
                            return;
                          }
                          Navigator.push(
                            context,
                            MaterialPageRoute(builder: (c) => const EntryScreen(initialType: 'purchase')),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            color: profileProvider.cardColor,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: themeColor.withValues(alpha: 0.3)),
                          ),
                          child: Row(
                            children: [
                              Icon(Icons.add, color: themeColor, size: 20),
                              const SizedBox(width: 10),
                              Text(
                                '+ Purchase Entry (Add Stock)',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: themeColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // BANNER: Pending Orders Banner
              if (txProvider.pendingTransactions.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: _buildPendingOrderBanner(context, txProvider, profileProvider, allMasterTxs),
                  ),
                ),

              // 5. Crucial Cart Alerts Row
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Crucial Cart Alerts',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w900,
                          color: profileProvider.textColor,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: GestureDetector(
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (c) => const PurchaseReminderScreen()),
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                decoration: BoxDecoration(
                                  color: profileProvider.cardColor,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: profileProvider.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: Colors.orange.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(Icons.assignment_outlined, color: Colors.orange, size: 18),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${lowStockItemsCount + pendingRemindersCount} Items to Buy',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: profileProvider.textColor,
                                            ),
                                          ),
                                          const Text(
                                            'Low stock & reminders',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 10, color: Colors.grey),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),

                          Expanded(
                            child: GestureDetector(
                              onTap: () {
                                Navigator.push(
                                  context,
                                  MaterialPageRoute(builder: (c) => const StaffScreen()),
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                decoration: BoxDecoration(
                                  color: profileProvider.cardColor,
                                  borderRadius: BorderRadius.circular(16),
                                  border: Border.all(color: profileProvider.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                                ),
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: themeColor.withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Icon(Icons.people_outline_rounded, color: themeColor, size: 18),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '$totalStaffCount Staff Active',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                              color: profileProvider.textColor,
                                            ),
                                          ),
                                          const Text(
                                            'Attendance',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 10, color: Colors.grey),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),

              // 6. FULLY DYNAMIC SALES TREND & PEAK HOURS CHART
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: profileProvider.cardColor,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: profileProvider.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                    ),
                    child: Column(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                'Sales Trend',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900,
                                  color: profileProvider.textColor,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.orange.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                peakHourText,
                                style: const TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.orange,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 20),

                        // Dynamic Smooth Bezier Curve Chart Painter
                        SizedBox(
                          height: 90,
                          width: double.infinity,
                          child: CustomPaint(
                            painter: _SalesTrendChartPainter(
                              values: [lunchSales, afternoonSales, eveningSales, nightSales],
                              themeColor: themeColor,
                              isDarkMode: profileProvider.isDarkMode,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),

                        // DYNAMIC REAL TIME SLOT LABELS BELOW CHART
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '11AM - 3PM',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: maxBucketSales > 0 && maxBucketSales == lunchSales ? FontWeight.bold : FontWeight.normal,
                                color: maxBucketSales > 0 && maxBucketSales == lunchSales ? profileProvider.textColor : profileProvider.secondaryTextColor,
                              ),
                            ),
                            Text(
                              '3PM - 6PM',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: maxBucketSales > 0 && maxBucketSales == afternoonSales ? FontWeight.bold : FontWeight.normal,
                                color: maxBucketSales > 0 && maxBucketSales == afternoonSales ? profileProvider.textColor : profileProvider.secondaryTextColor,
                              ),
                            ),
                            Text(
                              '6PM - 9PM',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: maxBucketSales > 0 && maxBucketSales == eveningSales ? FontWeight.bold : FontWeight.normal,
                                color: maxBucketSales > 0 && maxBucketSales == eveningSales ? profileProvider.textColor : profileProvider.secondaryTextColor,
                              ),
                            ),
                            Text(
                              '9PM - 12AM',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: maxBucketSales > 0 && maxBucketSales == nightSales ? FontWeight.bold : FontWeight.normal,
                                color: maxBucketSales > 0 && maxBucketSales == nightSales ? profileProvider.textColor : profileProvider.secondaryTextColor,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),

              // 7. Recent Activity List with DYNAMIC FILTER CHIPS
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Recent Activity',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: profileProvider.textColor,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              physics: const BouncingScrollPhysics(),
                              child: Row(
                                children: [
                                  if (todayCompletedCount > 0 || _activeFilter == 'Completed') ...[
                                    _filterChip('Completed', todayCompletedCount),
                                    const SizedBox(width: 8),
                                  ],
                                  if (txProvider.pendingTransactions.isNotEmpty || _activeFilter == 'Pending') ...[
                                    _filterChip('Pending', txProvider.pendingTransactions.length),
                                    const SizedBox(width: 8),
                                  ],
                                  if (todayPurchaseCount > 0 || _activeFilter == 'Purchase') ...[
                                    _filterChip('Purchase', todayPurchaseCount),
                                    const SizedBox(width: 8),
                                  ],
                                  if (todaySalaryCount > 0 || _activeFilter == 'Salary') ...[
                                    _filterChip('Salary', todaySalaryCount),
                                    const SizedBox(width: 8),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                  ),
                ),
              ),

              if (filteredTransactions.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(24.0),
                    child: Center(
                      child: Text(
                        'No transactions recorded for this category today',
                        style: TextStyle(color: Colors.grey, fontSize: 13),
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate((context, index) {
                      final tx = filteredTransactions[index];
                      final isSelected = _selectedIds.contains(tx.id);
                      _itemKeys[tx.id!] ??= GlobalKey();

                      return _buildTransactionCard(context, tx, isSelected, profileProvider, txProvider, itemProvider, allMasterTxs);
                    }, childCount: filteredTransactions.length),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 80)),
            ],
          ),
        ),
      ),
    ],
  ),
),
),
);
  }

  // Pending Orders Sheet
  void _showPendingOrdersSheet(
    BuildContext context,
    TransactionProvider txProvider,
    ProfileProvider profile,
    List<TransactionModel> allMasterTxs,
  ) {
    final itemProvider = Provider.of<ItemProvider>(context, listen: false);

    AppBottomSheet.show(
      context: context,
      profile: profile,
      showHandle: true,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          final pendingList = txProvider.pendingTransactions.where((tx) {
            if (_pendingSearchQuery.isEmpty) return true;
            final query = _pendingSearchQuery.toLowerCase();
            final matchesId = tx.id.toString().contains(query);
            final matchesItems = tx.itemSnapshots.any((i) => i.name.toLowerCase().contains(query));
            return matchesId || matchesItems;
          }).toList();

          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      "PENDING ORDERS",
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: profile.textColor,
                        letterSpacing: 0.5,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.orange,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        "${txProvider.pendingTransactions.length} Orders",
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 11,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                Container(
                  decoration: BoxDecoration(
                    color: profile.isDarkMode ? Colors.white10 : const Color(0xFFF2F4F8),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: TextField(
                    onChanged: (val) => setSheetState(() => _pendingSearchQuery = val),
                    style: TextStyle(fontSize: 13, color: profile.textColor),
                    decoration: InputDecoration(
                      hintText: "Search order or item...",
                      hintStyle: TextStyle(fontSize: 12, color: profile.secondaryTextColor),
                      prefixIcon: Icon(Icons.search, size: 18, color: profile.secondaryTextColor),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                if (pendingList.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Center(
                      child: Text(
                        _pendingSearchQuery.isNotEmpty
                            ? "No pending orders found matching '$_pendingSearchQuery'"
                            : "No pending active orders",
                        style: TextStyle(color: profile.secondaryTextColor, fontSize: 13),
                      ),
                    ),
                  )
                else
                  ...pendingList.map((txItem) {
                    final isExpanded = _expandedOrderId == txItem.id ||
                        (_expandedOrderId == null && txItem == pendingList.first);
                    final snapshots = txItem.itemSnapshots;
                    final firstItemName = snapshots.isNotEmpty ? snapshots.first.name : "Order";
                    final formattedBillNum = getFormattedBillNumber(txItem, allMasterTxs);

                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: profile.cardColor,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: profile.isDarkMode ? Colors.white10 : const Color(0xFFE4E8F0),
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
                        children: [
                          InkWell(
                            onTap: () {
                              setSheetState(() {
                                if (_expandedOrderId == txItem.id) {
                                  _expandedOrderId = null;
                                } else {
                                  _expandedOrderId = txItem.id;
                                }
                              });
                            },
                            borderRadius: BorderRadius.circular(18),
                            child: Padding(
                              padding: const EdgeInsets.all(14.0),
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: Colors.orange.withValues(alpha: 0.15),
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(Icons.timer_outlined, color: Colors.orange, size: 20),
                                  ),
                                  const SizedBox(width: 12),

                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          "Order #$formattedBillNum • $firstItemName",
                                          style: TextStyle(
                                            fontWeight: FontWeight.w900,
                                            fontSize: 14,
                                            color: profile.textColor,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          "${DateFormat('hh:mm a').format(txItem.date)} • ${txItem.customerContact.isNotEmpty ? txItem.customerContact : 'Dine-in'}",
                                          style: TextStyle(fontSize: 11, color: profile.secondaryTextColor),
                                        ),
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Colors.orange.withValues(alpha: 0.12),
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            "Pending • ${txItem.customerContact.isNotEmpty ? 'Takeaway' : 'Dine-in'}",
                                            style: const TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.orange,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        "₹${txItem.amount.toStringAsFixed(0)}",
                                        style: const TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.orange,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Icon(
                                        isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                                        color: profile.secondaryTextColor,
                                        size: 20,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),

                          if (isExpanded) ...[
                            const Divider(height: 1),
                            Padding(
                              padding: const EdgeInsets.all(14.0),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ...snapshots.asMap().entries.map((entry) {
                                    final itemIndex = entry.key;
                                    final snapshot = entry.value;

                                    return Padding(
                                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                                      child: Row(
                                        children: [
                                          Checkbox(
                                            value: snapshot.checked,
                                            activeColor: Colors.orange,
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                            onChanged: (val) async {
                                              final updatedList = List<TransactionItemSnapshot>.from(snapshots);
                                              updatedList[itemIndex] = snapshot.copyWith(checked: val ?? false);
                                              await txProvider.updateTransactionSnapshots(txItem.id, updatedList);
                                              setSheetState(() {});
                                            },
                                          ),
                                          const SizedBox(width: 2),

                                          Expanded(
                                            child: Text(
                                              "${snapshot.name} (${snapshot.variant} x ${snapshot.qty.toStringAsFixed(0)})",
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                                decoration: snapshot.checked ? TextDecoration.lineThrough : TextDecoration.none,
                                                color: snapshot.checked ? Colors.grey : profile.textColor,
                                              ),
                                            ),
                                          ),

                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: profile.isDarkMode ? Colors.white12 : Colors.grey.shade100,
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                InkWell(
                                                  onTap: () async {
                                                    if (snapshot.qty > 1) {
                                                      final updatedList = List<TransactionItemSnapshot>.from(snapshots);
                                                      updatedList[itemIndex] = snapshot.copyWith(qty: snapshot.qty - 1);
                                                      await txProvider.updateTransactionSnapshots(txItem.id, updatedList);
                                                      setSheetState(() {});
                                                    }
                                                  },
                                                  child: const Padding(
                                                    padding: EdgeInsets.all(2.0),
                                                    child: Icon(Icons.remove, size: 14),
                                                  ),
                                                ),
                                                Padding(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6.0),
                                                  child: Text(
                                                    snapshot.qty.toStringAsFixed(1),
                                                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: profile.textColor),
                                                  ),
                                                ),
                                                InkWell(
                                                  onTap: () async {
                                                    final updatedList = List<TransactionItemSnapshot>.from(snapshots);
                                                    updatedList[itemIndex] = snapshot.copyWith(qty: snapshot.qty + 1);
                                                    await txProvider.updateTransactionSnapshots(txItem.id, updatedList);
                                                    setSheetState(() {});
                                                  },
                                                  child: const Padding(
                                                    padding: EdgeInsets.all(2.0),
                                                    child: Icon(Icons.add, size: 14),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  }),

                                  const Divider(height: 20),

                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      const Text(
                                        "SUBTOTAL",
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.grey,
                                        ),
                                      ),
                                      Text(
                                        "₹${txItem.amount.toStringAsFixed(0)}",
                                        style: TextStyle(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w900,
                                          color: profile.textColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 16),

                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton.icon(
                                          onPressed: () {
                                            Navigator.pop(context);
                                            Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (c) => EntryScreen(transaction: txItem),
                                              ),
                                            );
                                          },
                                          icon: const Icon(Icons.add_shopping_cart_rounded, size: 16),
                                          label: const Text("Add More", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(vertical: 12),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),

                                      Expanded(
                                        child: ElevatedButton.icon(
                                          onPressed: () {
                                            Navigator.pop(context);
                                            final cartItems = _convertSnapshotsToCart(txItem.itemSnapshots);
                                            Navigator.push(
                                              context,
                                              MaterialPageRoute(
                                                builder: (c) => CartDetailsScreen(
                                                  cart: cartItems,
                                                  type: txItem.type,
                                                  selectedCategory: txItem.category.isNotEmpty ? txItem.category : 'All',
                                                  selectedDate: txItem.date,
                                                  existingTransaction: txItem,
                                                ),
                                              ),
                                            );
                                          },
                                          icon: const Icon(Icons.receipt_long_rounded, size: 16),
                                          label: const Text("COMPLETE BILL", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: Colors.orange,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(vertical: 12),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),

                                      IconButton(
                                        onPressed: () async {
                                          await txProvider.softDeleteTransaction(txItem.id!, itemProvider);
                                          setSheetState(() {});
                                        },
                                        icon: const Icon(Icons.delete_outline, color: Colors.red),
                                        style: IconButton.styleFrom(
                                          backgroundColor: Colors.red.withValues(alpha: 0.1),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  }),
              ],
            ),
          );
        },
      ),
    );
  }

  List<CartItem> _convertSnapshotsToCart(List<TransactionItemSnapshot> snapshots) {
    return snapshots.map((s) {
      return CartItem(
        item: ItemModel(
          id: s.id,
          name: s.name,
          category: s.category,
          unit: s.unit.isNotEmpty ? s.unit : 'pcs',
          minStock: 0,
          currentStock: 0,
          price: s.price,
          halfPrice: s.halfPrice,
          purchasePrice: s.purchasePrice,
          transportCost: s.transportCost,
          itemType: s.itemType,
        ),
        quantity: s.qty,
        price: s.price,
        variant: s.variant,
        unit: s.unit.isNotEmpty ? s.unit : 'pcs',
        extraPieces: s.extraQty,
        extraPrice: s.extraPrice,
        servingMethod: s.servingMethod,
        tableNumber: s.tableNumber,
      );
    }).toList();
  }

  // Unified Real-Time Notifications Sheet (Staff Alerts, Low Stock, Purchase Reminders & Delayed Orders >15 mins)
  void _showUnifiedNotificationsSheet(
    BuildContext context,
    TransactionProvider txProvider,
    ItemProvider itemProvider,
    PurchaseReminderProvider reminderProvider,
    StaffProvider staffProvider,
    ProfileProvider profile,
  ) {
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Real-Time System Notifications",
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          final delayedPendingTxs = txProvider.pendingTransactions.where((tx) {
            return tx.date.isBefore(DateTime.now().subtract(const Duration(minutes: 15)));
          }).toList();

          final lowStockItems = itemProvider.pendingAlertItems;
          final pendingReminders = reminderProvider.reminders.where((r) {
            final now = DateTime.now();
            final isDueTodayOrPast = r.dueDate.isBefore(DateTime(now.year, now.month, now.day, 23, 59, 59));
            return r.status == 'pending' && isDueTodayOrPast;
          }).toList();
          
          final hasAnyAlert = delayedPendingTxs.isNotEmpty || lowStockItems.isNotEmpty || pendingReminders.isNotEmpty;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // DELAYED PENDING ORDERS (> 15 MINS) - EXPANDABLE INLINE (TOP ORDER EXPANDED BY DEFAULT)
              if (delayedPendingTxs.isNotEmpty) ...[
                Text(
                  "DELAYED PENDING ORDERS (> 15 MINS)",
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.orange.shade800, letterSpacing: 1),
                ),
                const SizedBox(height: 6),
                ...delayedPendingTxs.map((txItem) {
                  final minsAgo = DateTime.now().difference(txItem.date).inMinutes;
                  final isExpanded = _expandedOrderId == txItem.id || (delayedPendingTxs.isNotEmpty && txItem == delayedPendingTxs.first);
                  final snapshots = txItem.itemSnapshots;
                  final firstItemName = snapshots.isNotEmpty ? snapshots.first.name : "Order";
                  final formattedBillNum = getFormattedBillNumber(txItem, txProvider.transactions);

                  return Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: profile.cardColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: Colors.orange.withValues(alpha: 0.3)),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.03),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      children: [
                        InkWell(
                          onTap: () {
                            setSheetState(() {
                              if (_expandedOrderId == txItem.id) {
                                _expandedOrderId = null;
                              } else {
                                _expandedOrderId = txItem.id;
                              }
                            });
                          },
                          borderRadius: BorderRadius.circular(16),
                          child: Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(8),
                                  decoration: BoxDecoration(
                                    color: Colors.orange.withValues(alpha: 0.15),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.timer_outlined, color: Colors.orange, size: 18),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        "Order #$formattedBillNum • $firstItemName (Delay $minsAgo mins)",
                                        style: TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 13,
                                          color: profile.textColor,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        "${DateFormat('hh:mm a').format(txItem.date)} • ${txItem.customerContact.isNotEmpty ? txItem.customerContact : 'Dine-in'}",
                                        style: TextStyle(fontSize: 11, color: profile.secondaryTextColor),
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      "₹${txItem.amount.toStringAsFixed(0)}",
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.orange,
                                      ),
                                    ),
                                    Icon(
                                      isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                                      color: profile.secondaryTextColor,
                                      size: 18,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (isExpanded) ...[
                          const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ...snapshots.asMap().entries.map((entry) {
                                  final itemIndex = entry.key;
                                  final snapshot = entry.value;

                                  return Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 2.0),
                                    child: Row(
                                      children: [
                                        Checkbox(
                                          value: snapshot.checked,
                                          activeColor: Colors.orange,
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                          onChanged: (val) async {
                                            final updatedList = List<TransactionItemSnapshot>.from(snapshots);
                                            updatedList[itemIndex] = snapshot.copyWith(checked: val ?? false);
                                            await txProvider.updateTransactionSnapshots(txItem.id, updatedList);
                                            setSheetState(() {});
                                          },
                                        ),
                                        Expanded(
                                          child: Text(
                                            "${snapshot.name} (${snapshot.variant} x ${snapshot.qty.toStringAsFixed(0)})",
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold,
                                              decoration: snapshot.checked ? TextDecoration.lineThrough : TextDecoration.none,
                                              color: snapshot.checked ? Colors.grey : profile.textColor,
                                            ),
                                          ),
                                        ),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: profile.isDarkMode ? Colors.white12 : Colors.grey.shade100,
                                            borderRadius: BorderRadius.circular(8),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              InkWell(
                                                onTap: () async {
                                                  if (snapshot.qty > 1) {
                                                    final updatedList = List<TransactionItemSnapshot>.from(snapshots);
                                                    updatedList[itemIndex] = snapshot.copyWith(qty: snapshot.qty - 1);
                                                    await txProvider.updateTransactionSnapshots(txItem.id, updatedList);
                                                    setSheetState(() {});
                                                  }
                                                },
                                                child: const Icon(Icons.remove, size: 14),
                                              ),
                                              Padding(
                                                padding: const EdgeInsets.symmetric(horizontal: 4.0),
                                                child: Text(
                                                  snapshot.qty.toStringAsFixed(1),
                                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11, color: profile.textColor),
                                                ),
                                              ),
                                              InkWell(
                                                onTap: () async {
                                                  final updatedList = List<TransactionItemSnapshot>.from(snapshots);
                                                  updatedList[itemIndex] = snapshot.copyWith(qty: snapshot.qty + 1);
                                                  await txProvider.updateTransactionSnapshots(txItem.id, updatedList);
                                                  setSheetState(() {});
                                                },
                                                child: const Icon(Icons.add, size: 14),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                }),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: OutlinedButton.icon(
                                        onPressed: () {
                                          Navigator.pop(context);
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (c) => EntryScreen(transaction: txItem),
                                            ),
                                          );
                                        },
                                        icon: const Icon(Icons.add_shopping_cart_rounded, size: 14),
                                        label: const Text("Add More", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 10)),
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: ElevatedButton.icon(
                                        onPressed: () {
                                          Navigator.pop(context);
                                          final cartItems = _convertSnapshotsToCart(txItem.itemSnapshots);
                                          Navigator.push(
                                            context,
                                            MaterialPageRoute(
                                              builder: (c) => CartDetailsScreen(
                                                cart: cartItems,
                                                type: txItem.type,
                                                selectedCategory: txItem.category.isNotEmpty ? txItem.category : 'All',
                                                selectedDate: txItem.date,
                                                existingTransaction: txItem,
                                              ),
                                            ),
                                          );
                                        },
                                        icon: const Icon(Icons.receipt_long_rounded, size: 14),
                                        label: const Text("COMPLETE BILL", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 10)),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.orange,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(vertical: 8),
                                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    IconButton(
                                      onPressed: () async {
                                        await txProvider.softDeleteTransaction(txItem.id!, itemProvider);
                                        setSheetState(() {});
                                      },
                                      icon: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                      style: IconButton.styleFrom(
                                        backgroundColor: Colors.red.withValues(alpha: 0.1),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 14),
              ],

              // LOW STOCK WARNINGS
              if (lowStockItems.isNotEmpty) ...[
                Text(
                  "CRITICAL LOW STOCK WARNINGS",
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.red.shade700, letterSpacing: 1),
                ),
                const SizedBox(height: 6),
                ...lowStockItems.take(5).map((item) {
                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: Colors.red.withValues(alpha: 0.1),
                      child: const Icon(Icons.inventory_2_outlined, color: Colors.red, size: 16),
                    ),
                    title: Text("${item.name} is Low in Stock", style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor, fontSize: 13)),
                    subtitle: Text("Available: ${item.currentStock.toStringAsFixed(0)} (Min: ${item.minStock.toStringAsFixed(0)})", style: TextStyle(fontSize: 11, color: profile.secondaryTextColor)),
                    trailing: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(color: Colors.red.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                      child: const Text("BUY NOW", style: TextStyle(color: Colors.red, fontSize: 10, fontWeight: FontWeight.bold)),
                    ),
                    onTap: () {
                      Navigator.pop(context);
                      Navigator.push(context, MaterialPageRoute(builder: (c) => const PurchaseReminderScreen()));
                    },
                  );
                }),
                const SizedBox(height: 14),
              ],

              // PURCHASE REMINDERS INLINE ACTIONS
              if (pendingReminders.isNotEmpty) ...[
                Text(
                  "PENDING VENDOR PURCHASE CHECKLIST",
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: profile.themeColor, letterSpacing: 1),
                ),
                const SizedBox(height: 6),
                ...pendingReminders.take(5).map((rem) {
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: profile.themeColor.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: profile.themeColor.withValues(alpha: 0.15)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 14,
                              backgroundColor: profile.themeColor.withValues(alpha: 0.12),
                              child: Icon(Icons.playlist_add_check_rounded, color: profile.themeColor, size: 16),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(rem.itemName, style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor, fontSize: 13)),
                                  Text("Category: ${rem.category} • Qty: ${rem.quantity.toStringAsFixed(0)}", style: TextStyle(fontSize: 11, color: profile.secondaryTextColor)),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            // MARK BOUGHT BUTTON: Opens Purchase Entry Screen pre-loaded with item name and quantity!
                            TextButton.icon(
                              onPressed: () async {
                                Navigator.pop(context);
                                rem.status = 'bought';
                                await reminderProvider.updateReminder(rem);
                                await reminderProvider.fetchReminders();
                                if (context.mounted) {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (c) => EntryScreen(
                                        initialType: 'purchase',
                                        initialCategory: rem.category,
                                        initialItemName: rem.itemName,
                                        initialQty: rem.quantity,
                                      ),
                                    ),
                                  );
                                }
                              },
                              icon: const Icon(Icons.check_circle_outline, size: 14, color: Colors.green),
                              label: const Text("MARK BOUGHT", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.green)),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                backgroundColor: Colors.green.withValues(alpha: 0.1),
                              ),
                            ),
                            const SizedBox(width: 6),

                            // SKIP BUTTON: Shifts due date to NEXT DAY
                            TextButton.icon(
                              onPressed: () async {
                                rem.dueDate = DateTime.now().add(const Duration(days: 1));
                                rem.status = 'pending';
                                await reminderProvider.updateReminder(rem);
                                await reminderProvider.fetchReminders();
                                setSheetState(() {});
                              },
                              icon: const Icon(Icons.close_rounded, size: 14, color: Colors.orange),
                              label: const Text("SKIP", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.orange)),
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                backgroundColor: Colors.orange.withValues(alpha: 0.1),
                              ),
                            ),
                            const SizedBox(width: 6),

                            // TRASH BUTTON: Deletes permanently from SQLite & Firestore
                            IconButton(
                              constraints: const BoxConstraints(),
                              padding: const EdgeInsets.all(4),
                              onPressed: () async {
                                if (rem.id != null) {
                                  await reminderProvider.softDeleteReminder(rem.id!);
                                  await reminderProvider.deleteReminder(rem.id!);
                                  await reminderProvider.fetchReminders();
                                  setSheetState(() {});
                                }
                              },
                              icon: const Icon(Icons.delete_outline, size: 16, color: Colors.red),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                }),
                const SizedBox(height: 14),
              ],

              // EMPTY STATE
              if (!hasAnyAlert) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 24.0),
                  child: Center(
                    child: Column(
                      children: [
                        Icon(Icons.notifications_off_outlined, size: 48, color: profile.secondaryTextColor.withValues(alpha: 0.4)),
                        const SizedBox(height: 12),
                        Text(
                          "No real-time system alerts at the moment",
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: profile.secondaryTextColor),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          "Delayed pending orders (>15 mins), low stock warnings, and vendor purchase reminders will appear here.",
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 11, color: profile.secondaryTextColor.withValues(alpha: 0.7)),
                        ),
                      ],
                    ),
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
          );
        },
      ),
    );
  }

  Widget _buildPendingOrderBanner(
    BuildContext context,
    TransactionProvider tx,
    ProfileProvider profile,
    List<TransactionModel> allMasterTxs,
  ) {
    return GestureDetector(
      onTap: () => _showPendingOrdersSheet(context, tx, profile, allMasterTxs),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.orange.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.orange.withValues(alpha: 0.2)),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.orange,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(
                Icons.timer_outlined,
                color: Colors.white,
                size: 20,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${tx.pendingTransactions.length} Pending Orders',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 16,
                      color: Colors.orange,
                    ),
                  ),
                  const Text(
                    'Tap to view and complete bills',
                    style: TextStyle(fontSize: 12, color: Colors.orange),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.arrow_forward_ios_rounded,
              size: 16,
              color: Colors.orange,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentMethodPill({
    required IconData icon,
    required String label,
    required String amount,
  }) {
    return Row(
      children: [
        Icon(icon, color: Colors.white70, size: 14),
        const SizedBox(width: 4),
        Text(
          '$label: ',
          style: const TextStyle(fontSize: 11, color: Colors.white70),
        ),
        Text(
          amount,
          style: const TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
      ],
    );
  }

  Widget _filterChip(String label, int count) {
    final profileProvider = Provider.of<ProfileProvider>(context, listen: false);
    final isSelected = _activeFilter == label;
    final themeColor = profileProvider.themeColor;

    return ChoiceChip(
      label: Text('$label ($count)'),
      selected: isSelected,
      selectedColor: themeColor,
      backgroundColor: profileProvider.cardColor,
      labelStyle: TextStyle(
        color: isSelected ? Colors.white : profileProvider.textColor,
        fontSize: 12,
        fontWeight: FontWeight.bold,
      ),
      onSelected: (val) {
        if (val) setState(() => _activeFilter = label);
      },
    );
  }

  Widget _buildTransactionCard(
    BuildContext context,
    TransactionModel tx,
    bool isSelected,
    ProfileProvider profile,
    TransactionProvider txProvider,
    ItemProvider itemProvider,
    List<TransactionModel> allMasterTxs,
  ) {
    final isIncome = tx.type == 'sale' || tx.type == 'income';
    final isPending = tx.status == 'pending';
    final formattedBillNum = getFormattedBillNumber(tx, allMasterTxs);

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: isSelected ? profile.themeColor.withValues(alpha: 0.15) : profile.cardColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isSelected
              ? profile.themeColor
              : (profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
        ),
      ),
      child: ListTile(
        onLongPress: () {
          setState(() {
            if (isSelected) {
              _selectedIds.remove(tx.id);
            } else {
              _selectedIds.add(tx.id!);
            }
          });
        },
        onTap: () {
          if (_selectedIds.isNotEmpty) {
            setState(() {
              if (isSelected) {
                _selectedIds.remove(tx.id);
              } else {
                _selectedIds.add(tx.id!);
              }
            });
          } else {
            _showTransactionDetailSheet(context, tx);
          }
        },
        leading: CircleAvatar(
          backgroundColor: (isIncome ? Colors.green : Colors.red).withValues(alpha: 0.12),
          child: Icon(
            isIncome ? Icons.arrow_downward_rounded : Icons.arrow_upward_rounded,
            color: isIncome ? Colors.green : Colors.red,
            size: 20,
          ),
        ),
        title: Text(
          '#$formattedBillNum • ${tx.category.isNotEmpty ? tx.category : (isIncome ? 'Sale' : 'Purchase')}',
          style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor),
        ),
        subtitle: Text(
          DateFormat('hh:mm a').format(tx.date),
          style: TextStyle(fontSize: 11, color: profile.secondaryTextColor),
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              '${isIncome ? "+" : "-"} ₹${tx.amount.toStringAsFixed(0)}',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 15,
                color: isIncome ? Colors.green : Colors.red,
              ),
            ),
            if (isPending)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.orange.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Text('Pending', style: TextStyle(fontSize: 9, color: Colors.orange, fontWeight: FontWeight.bold)),
              ),
          ],
        ),
      ),
    );
  }

  void _showTransactionDetailSheet(
    BuildContext context,
    TransactionModel tx,
  ) {
    final profile = Provider.of<ProfileProvider>(context, listen: false);

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: 'Order Details #${tx.id}',
      child: TransactionDetailSheet(
        tx: tx,
      ),
    );
  }

  Widget _buildDynamicUserAvatar(ProfileProvider profile, StaffAuthProvider staffAuth) {
    // 1. Staff Member Photo if Staff is logged in
    if (staffAuth.isStaffLoggedIn &&
        staffAuth.currentStaff?.imagePath != null &&
        File(staffAuth.currentStaff!.imagePath!).existsSync()) {
      return Image.file(File(staffAuth.currentStaff!.imagePath!), fit: BoxFit.cover);
    }

    // 2. Store Owner / Business Custom Photo
    if (profile.logoPath.isNotEmpty && File(profile.logoPath).existsSync()) {
      return Image.file(File(profile.logoPath), fit: BoxFit.cover);
    }

    // 3. Default Initials Circle Avatar
    final name = profile.ownerName.isNotEmpty ? profile.ownerName : profile.businessName;
    return _buildInitialsAvatar(profile, name);
  }

  Widget _buildInitialsAvatar(ProfileProvider profile, String name) {
    String initials = "AH";
    if (name.isNotEmpty) {
      final parts = name.trim().split(' ');
      if (parts.length >= 2 && parts[0].isNotEmpty && parts[1].isNotEmpty) {
        initials = '${parts[0][0]}${parts[1][0]}'.toUpperCase();
      } else if (parts.isNotEmpty && parts[0].isNotEmpty) {
        initials = name.substring(0, math.min(2, name.length)).toUpperCase();
      }
    }

    return Container(
      color: profile.themeColor.withValues(alpha: 0.2),
      child: Center(
        child: Text(
          initials,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w900,
            color: profile.themeColor,
          ),
        ),
      ),
    );
  }

  void _showCloudBackupRestoreSheet(
    BuildContext context,
    SyncProvider sync,
    ProfileProvider profile,
  ) {
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "CLOUD BACKUP & RESTORE",
      child: StatefulBuilder(
        builder: (ctx, setSheetState) {
          final bool isAutoSyncEnabled = profile.syncMode != 'offline';

          return Consumer<SyncProvider>(
            builder: (context, syncProvider, child) {
              final bool isSyncing = syncProvider.isSyncing;
              final double progress = syncProvider.syncProgress;
              final String statusText = syncProvider.syncStatus;

              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 1. AUTO CLOUD SYNC TOGGLE CARD
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: profile.themeColor.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: profile.themeColor.withValues(alpha: 0.2)),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "Auto Cloud Sync",
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: profile.textColor,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              isAutoSyncEnabled ? "Enabled (Every 5 mins)" : "Disabled (Offline Mode)",
                              style: TextStyle(
                                fontSize: 12,
                                color: isAutoSyncEnabled ? Colors.green.shade700 : profile.secondaryTextColor,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        Switch(
                          value: isAutoSyncEnabled,
                          activeColor: profile.themeColor,
                          onChanged: isSyncing
                              ? null
                              : (val) async {
                                  await profile.updateSyncMode(val ? 'auto' : 'offline');
                                  setSheetState(() {});
                                },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 2. LIVE PROGRESS BAR WITH PERCENTAGE & STATUS
                  if (isSyncing) ...[
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: profile.themeColor.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: profile.themeColor.withValues(alpha: 0.3)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                "Synchronizing with Cloud...",
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: profile.textColor),
                              ),
                              Text(
                                "${(progress * 100).toStringAsFixed(0)}%",
                                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: profile.themeColor),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: progress > 0 ? progress : null,
                              minHeight: 8,
                              backgroundColor: profile.themeColor.withValues(alpha: 0.15),
                              valueColor: AlwaysStoppedAnimation<Color>(profile.themeColor),
                            ),
                          ),
                          if (statusText.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              statusText,
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: profile.secondaryTextColor),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // 3. DATA PROTECTION & STORAGE DETAILS
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4.0),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Icon(Icons.shield_outlined, size: 18, color: profile.themeColor),
                            const SizedBox(width: 10),
                            Text(
                              "Data Protection",
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: profile.textColor),
                            ),
                            const Spacer(),
                            Text(
                              "Securely synced with cloud",
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: profile.secondaryTextColor),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Icon(Icons.storage_rounded, size: 18, color: profile.themeColor),
                            const SizedBox(width: 10),
                            Text(
                              "Storage",
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: profile.textColor),
                            ),
                            const Spacer(),
                            Text(
                              "Backup includes all transactions",
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: profile.secondaryTextColor),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),

                  // 4. ACTION BUTTONS: SYNC NOW & RESTORE (DOES NOT AUTO-CLOSE POPUP)
                  Row(
                    children: [
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: isSyncing
                              ? null
                              : () async {
                                  final txProvider = Provider.of<TransactionProvider>(context, listen: false);
                                  final itemProvider = Provider.of<ItemProvider>(context, listen: false);
                                  final staffProvider = Provider.of<StaffProvider>(context, listen: false);
                                  final reminderProvider = Provider.of<PurchaseReminderProvider>(context, listen: false);

                                  try {
                                    CentralSyncEngine.instance.processOutboxQueue();
                                    CentralSyncEngine.instance.restartSubscriptions(isOwnerOrAdmin: true);
                                    await syncProvider.manualSyncToCloud(context);

                                    await Future.wait([
                                      txProvider.fetchTransactions(),
                                      itemProvider.fetchItems(),
                                      staffProvider.fetchStaff(),
                                      reminderProvider.fetchReminders(),
                                    ]);

                                    if (mounted) setState(() {});
                                  } catch (e) {
                                    debugPrint("Sync Now Error: $e");
                                  }
                                },
                          icon: isSyncing
                              ? SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.cloud_upload_rounded, size: 18),
                          label: Text(
                            isSyncing ? "SYNCING..." : "SYNC NOW",
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 0.5),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: profile.themeColor,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),

                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: isSyncing
                              ? null
                              : () async {
                                  final confirmed = await AppBottomSheet.showAction(
                                    context: context,
                                    profile: profile,
                                    title: "Restore Cloud Data?",
                                    message: "This will download all sales, stock, and staff data from Cloud Firestore into your local database.",
                                    confirmLabel: "RESTORE NOW",
                                    icon: Icons.cloud_download_rounded,
                                  );
                                  if (confirmed == true && mounted) {
                                    final txProvider = Provider.of<TransactionProvider>(context, listen: false);
                                    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
                                    final staffProvider = Provider.of<StaffProvider>(context, listen: false);
                                    final reminderProvider = Provider.of<PurchaseReminderProvider>(context, listen: false);

                                    final success = await syncProvider.fullRestoreFromServer(context);
                                    if (success && mounted) {
                                      CentralSyncEngine.instance.restartSubscriptions(isOwnerOrAdmin: true);
                                      await Future.wait([
                                        txProvider.fetchTransactions(),
                                        itemProvider.fetchItems(),
                                        staffProvider.fetchStaff(),
                                        reminderProvider.fetchReminders(),
                                      ]);
                                      if (mounted) setState(() {});
                                    }
                                  }
                                },
                          icon: const Icon(Icons.cloud_download_rounded, size: 18, color: Colors.teal),
                          label: const Text("RESTORE", style: TextStyle(fontWeight: FontWeight.w900, fontSize: 12, color: Colors.teal, letterSpacing: 0.5)),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            side: const BorderSide(color: Colors.teal, width: 1.5),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              );
            },
          );
        },
      ),
    );
  }

  void _showLicenseExpiredDialog(BuildContext context, ProfileProvider profile) {
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Store License Expired",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.red.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.lock_clock_outlined, color: Colors.red, size: 44),
          ),
          const SizedBox(height: 16),
          Text(
            "Your Store License Key Has Expired",
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: profile.textColor,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "Creating new sales, bills, and purchase stock entries is currently blocked. Please renew your subscription license key or contact support to reactivate your store.",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: profile.secondaryTextColor,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          ElevatedButton.icon(
            onPressed: () async {
              Navigator.pop(context);
              final uri = Uri.parse("https://wa.me/919992256959");
              if (await canLaunchUrl(uri)) await launchUrl(uri);
            },
            icon: const Icon(Icons.support_agent_rounded, color: Colors.white),
            label: const Text("CONTACT SUPPORT TO RENEW", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.red.shade700,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopHeader(
    ProfileProvider profileProvider,
    CategoryProvider catProvider,
    StaffAuthProvider staffAuth,
    Color themeColor,
  ) {
    final reminderProvider = Provider.of<PurchaseReminderProvider>(context, listen: false);
    final txProvider = Provider.of<TransactionProvider>(context, listen: false);
    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
    final staffProvider = Provider.of<StaffProvider>(context, listen: false);
    final syncProvider = Provider.of<SyncProvider>(context, listen: false);

    final int lowStockItemsCount = itemProvider.pendingAlertItems.length;
    final int pendingRemindersCount = reminderProvider.reminders.where((r) => r.status == 'pending').length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: themeColor.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(22),
                    child: (profileProvider.logoPath.isNotEmpty && File(profileProvider.logoPath).existsSync())
                        ? Image.file(File(profileProvider.logoPath), fit: BoxFit.cover)
                        : Image.asset(
                            'assets/app_image/foodcart.png',
                            fit: BoxFit.contain,
                            errorBuilder: (_, __, ___) => Icon(Icons.storefront_rounded, color: themeColor, size: 24),
                          ),
                  ),
                ),
                const SizedBox(width: 10),

                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Apna Hisaab',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 17,
                                fontWeight: FontWeight.w900,
                                color: profileProvider.textColor,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                          if (profileProvider.isSysAdmin) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.purple.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Icon(Icons.admin_panel_settings, size: 16, color: Colors.purple),
                            ),
                          ],
                        ],
                      ),
                      Text(
                        profileProvider.businessName.isNotEmpty ? profileProvider.businessName : 'My Business',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: profileProvider.secondaryTextColor),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),

          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildCloudSyncIconButton(syncProvider, profileProvider),
              const SizedBox(width: 4),

              Stack(
                children: [
                  IconButton(
                    icon: Icon(Icons.notifications_none_rounded, size: 24, color: profileProvider.textColor),
                    onPressed: () => _showUnifiedNotificationsSheet(
                      context,
                      txProvider,
                      itemProvider,
                      reminderProvider,
                      staffProvider,
                      profileProvider,
                    ),
                  ),
                  if (lowStockItemsCount > 0 ||
                      pendingRemindersCount > 0 ||
                      txProvider.pendingTransactions.any((t) => t.date.isBefore(DateTime.now().subtract(const Duration(minutes: 15)))))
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

              if (profileProvider.isSysAdmin || profileProvider.adminRole != 'user') ...[
                IconButton(
                  icon: const Icon(Icons.admin_panel_settings_rounded, size: 22, color: Colors.purple),
                  tooltip: 'Admin Console',
                  onPressed: () {
                    Navigator.push(context, MaterialPageRoute(builder: (c) => const AdminPanelScreen()));
                  },
                ),
                const SizedBox(width: 2),
              ],

              InkWell(
                onTap: () {
                  Navigator.push(context, MaterialPageRoute(builder: (c) => const ProfileScreen()));
                },
                borderRadius: BorderRadius.circular(18),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: themeColor.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                    border: Border.all(color: themeColor.withValues(alpha: 0.3), width: 1.5),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(17),
                    child: _buildDynamicUserAvatar(profileProvider, Provider.of<StaffAuthProvider>(context, listen: false)),
                  ),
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
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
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

  Widget _buildCloudSyncIconButton(SyncProvider sync, ProfileProvider profile) {
    return InkWell(
      onTap: () => _showCloudBackupRestoreSheet(context, sync, profile),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: profile.cardColor,
          shape: BoxShape.circle,
          border: Border.all(
            color: sync.isSyncing ? profile.themeColor : profile.secondaryTextColor.withValues(alpha: 0.15),
          ),
        ),
        child: sync.isSyncing
            ? SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation<Color>(profile.themeColor),
                ),
              )
            : Icon(
                Icons.cloud_done_rounded,
                size: 18,
                color: Colors.green.shade600,
              ),
      ),
    );
  }

  bool _isToday(DateTime date) {
    final now = DateTime.now();
    return date.year == now.year && date.month == now.month && date.day == now.day;
  }
}

// Custom Painter for Dynamic Smooth Bezier Curve Sales Trend & Peak Hours Chart
class _SalesTrendChartPainter extends CustomPainter {
  final List<double> values; // [lunch, afternoon, evening, night]
  final Color themeColor;
  final bool isDarkMode;

  _SalesTrendChartPainter({
    required this.values,
    required this.themeColor,
    required this.isDarkMode,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double maxVal = values.fold(1.0, (max, v) => math.max(max, v));

    final double y0 = size.height - ((values[0] / maxVal) * (size.height * 0.65) + (size.height * 0.15));
    final double y1 = size.height - ((values[1] / maxVal) * (size.height * 0.65) + (size.height * 0.15));
    final double y2 = size.height - ((values[2] / maxVal) * (size.height * 0.65) + (size.height * 0.15));
    final double y3 = size.height - ((values[3] / maxVal) * (size.height * 0.65) + (size.height * 0.15));

    final p0 = Offset(0, y0);
    final p1 = Offset(size.width * 0.33, y1);
    final p2 = Offset(size.width * 0.66, y2);
    final p3 = Offset(size.width, y3);

    final path = Path();
    final fillPath = Path();

    path.moveTo(p0.dx, p0.dy);
    path.cubicTo(
      size.width * 0.15, y0,
      size.width * 0.22, y1,
      p1.dx, p1.dy,
    );
    path.cubicTo(
      size.width * 0.48, y1,
      size.width * 0.55, y2,
      p2.dx, p2.dy,
    );
    path.cubicTo(
      size.width * 0.78, y2,
      size.width * 0.88, y3,
      p3.dx, p3.dy,
    );

    fillPath.addPath(path, Offset.zero);
    fillPath.lineTo(size.width, size.height);
    fillPath.lineTo(0, size.height);
    fillPath.close();

    // Fill Gradient
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          themeColor.withValues(alpha: 0.35),
          themeColor.withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));

    canvas.drawPath(fillPath, fillPaint);

    // Line Paint
    final linePaint = Paint()
      ..color = themeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;

    canvas.drawPath(path, linePaint);

    // Peak Dot Highlight
    int peakIndex = 0;
    double highest = values[0];
    for (int i = 1; i < values.length; i++) {
      if (values[i] > highest) {
        highest = values[i];
        peakIndex = i;
      }
    }

    final peakOffset = [p0, p1, p2, p3][peakIndex];

    final dotOuterPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;
    final dotPaint = Paint()
      ..color = themeColor
      ..style = PaintingStyle.fill;

    canvas.drawCircle(peakOffset, 6.0, dotOuterPaint);
    canvas.drawCircle(peakOffset, 4.0, dotPaint);
  }

  @override
  bool shouldRepaint(covariant _SalesTrendChartPainter oldDelegate) {
    return oldDelegate.values != values || oldDelegate.themeColor != themeColor;
  }
}
