import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import 'package:apna_hisaab/models/category_model.dart';
import 'package:apna_hisaab/models/item_model.dart';
import 'package:apna_hisaab/models/transaction_model.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/providers/item_provider.dart';
import 'package:apna_hisaab/providers/category_provider.dart';
import 'package:apna_hisaab/providers/purchase_reminder_provider.dart';
import 'package:apna_hisaab/models/purchase_reminder_model.dart';
import 'package:apna_hisaab/providers/transaction_provider.dart';
import 'package:apna_hisaab/providers/staff_provider.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';
import 'package:apna_hisaab/core/widgets/app_bottom_sheet.dart';
import 'package:apna_hisaab/core/widgets/app_empty_state.dart';
import 'package:apna_hisaab/screens/items/item_management_screen.dart';
import 'package:apna_hisaab/screens/purchase_reminders/purchase_reminder_screen.dart';
import 'package:apna_hisaab/screens/stock/category_management_screen.dart';

import '../../models/purchase_reminder_model.dart';

class StockScreen extends StatefulWidget {
  final String? initialCategory;
  final bool filterLowStock;

  const StockScreen({
    super.key,
    this.initialCategory,
    this.filterLowStock = false,
  });

  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  String? _selectedCategory;
  String _searchQuery = '';
  String _activeFilter = 'All'; // 'All', 'LowStock', 'Readymade', 'Purchased'
  final TextEditingController _searchController = TextEditingController();
  final Set<String> _expandedCategories = {};

  @override
  void initState() {
    super.initState();
    _selectedCategory = widget.initialCategory;
    if (widget.filterLowStock) {
      _activeFilter = 'LowStock';
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final itemProvider = Provider.of<ItemProvider>(context);
    final catProvider = Provider.of<CategoryProvider>(context);
    final profileProvider = Provider.of<ProfileProvider>(context);
    final reminderProvider = Provider.of<PurchaseReminderProvider>(context);
    final txProvider = Provider.of<TransactionProvider>(context);
    final staffAuth = Provider.of<StaffAuthProvider>(context);
    final themeColor = profileProvider.themeColor;

    return PopScope(
      canPop: _selectedCategory == null && _searchQuery.isEmpty && _activeFilter == 'All',
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        setState(() {
          if (_selectedCategory != null) {
            _selectedCategory = null;
          } else {
            _searchQuery = '';
            _searchController.clear();
            _activeFilter = 'All';
          }
        });
      },
      child: Scaffold(
        backgroundColor: profileProvider.scaffoldColor,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              // FIXED PINNED TOP HEADER & LOCATION BAR
              _buildTopHeader(profileProvider, catProvider, staffAuth, themeColor),
              _buildLocationAndLicenseBar(profileProvider),

              Expanded(
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                  slivers: [

              // 2. TITLE & SUBTITLE SECTION ("Stock & Inventory")
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Stock & Inventory',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          color: profileProvider.textColor,
                          letterSpacing: -0.3,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Track categories, sub-items, ready food & purchases',
                        style: TextStyle(
                          fontSize: 12,
                          color: profileProvider.secondaryTextColor,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // REMINDER BANNER (If pending reminders exist)
              if (reminderProvider.reminders.any((r) => r.status == 'pending'))
                SliverToBoxAdapter(
                  child: _buildReminderBanner(reminderProvider, profileProvider),
                ),

              // 3. TOP 3 KPI SUMMARY CARDS (Total Items, Low Stock, Stock Value)
              SliverToBoxAdapter(
                child: _buildKpiSummaryCards(profileProvider, itemProvider, catProvider),
              ),

              // 4. HORIZONTAL CATEGORY SHORTCUT PILLS
              SliverToBoxAdapter(
                child: _buildCategoryShortcutBar(profileProvider, catProvider, itemProvider),
              ),

              // 5. SEARCH & ACTION BAR (SEARCH INPUT WITH FILTERS BUTTON INSIDE)
              SliverToBoxAdapter(
                child: _buildSearchBar(profileProvider, itemProvider),
              ),

              // 6. CATEGORY ACCORDION LIST OR FILTERED LIST
              SliverToBoxAdapter(
                child: _buildCategoryAccordionList(profileProvider, catProvider, itemProvider, txProvider),
              ),

              const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ],
          ),
        ),
      ],
    ),
  ),
),
);
  }

  // 1. TOP HEADER BAR
  Widget _buildTopHeader(
    ProfileProvider profile,
    CategoryProvider catProvider,
    StaffAuthProvider staffAuth,
    Color themeColor,
  ) {
    final reminderProvider = Provider.of<PurchaseReminderProvider>(context, listen: false);
    final txProvider = Provider.of<TransactionProvider>(context, listen: false);
    final itemProvider = Provider.of<ItemProvider>(context, listen: false);
    final staffProvider = Provider.of<StaffProvider>(context, listen: false);

    final int lowStockItemsCount = itemProvider.pendingAlertItems.length;
    final int pendingRemindersCount = reminderProvider.reminders.where((r) => r.status == 'pending').length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Row(
              children: [
                // Store Logo Avatar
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
                    child: (profile.logoPath.isNotEmpty && File(profile.logoPath).existsSync())
                        ? Image.file(File(profile.logoPath), fit: BoxFit.cover)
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
                                color: profile.textColor,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                          if (profile.isSysAdmin) ...[
                            const SizedBox(width: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.purple.withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text('ADMIN', style: TextStyle(color: Colors.purple, fontSize: 9, fontWeight: FontWeight.bold)),
                            ),
                          ],
                        ],
                      ),
                      Text(
                        profile.businessName.isNotEmpty ? profile.businessName : 'My Business',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: profile.secondaryTextColor),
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
              // Notification Bell (With Red Number Badge when Low Stock > 0)
              Stack(
                children: [
                  IconButton(
                    icon: Icon(Icons.notifications_none_rounded, size: 24, color: profile.textColor),
                    onPressed: () => _showLowStockRestockSheet(context, itemProvider, profile),
                    tooltip: 'Low Stock Restock Alerts',
                  ),
                  if (lowStockItemsCount > 0)
                    Positioned(
                      right: 6,
                      top: 6,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: const BoxDecoration(
                          color: Colors.red,
                          shape: BoxShape.circle,
                        ),
                        child: Text(
                          '$lowStockItemsCount',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 4),

              // + Add New Item Button (Teal Rounded Pill)
              ElevatedButton.icon(
                onPressed: () => _showCategoryPicker(context, catProvider, profile),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add New Item', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: themeColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  elevation: 0,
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

  // REMINDER BANNER
  Widget _buildReminderBanner(PurchaseReminderProvider provider, ProfileProvider profile) {
    final pendingCount = provider.reminders.where((r) => r.status == 'pending').length;
    return GestureDetector(
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (c) => const PurchaseReminderScreen())),
      child: Container(
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(16, 4, 16, 10),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: profile.themeColor.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: profile.themeColor.withValues(alpha: 0.2)),
        ),
        child: Row(
          children: [
            Icon(Icons.shopping_cart_checkout_rounded, color: profile.themeColor, size: 18),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'You have $pendingCount planned purchases',
                style: TextStyle(fontWeight: FontWeight.bold, color: profile.themeColor, fontSize: 12),
              ),
            ),
            Icon(Icons.arrow_forward_ios_rounded, size: 12, color: profile.themeColor),
          ],
        ),
      ),
    );
  }

  // 3. TOP 3 KPI SUMMARY CARDS (Total Items, Low Stock, Stock Investment Value)
  Widget _buildKpiSummaryCards(
    ProfileProvider profile,
    ItemProvider itemProvider,
    CategoryProvider catProvider,
  ) {
    final totalItemsCount = itemProvider.items.length;
    final totalCategoriesCount = catProvider.categories.length;
    final lowStockCount = itemProvider.pendingAlertItems.length;

    double totalStockValue = 0;
    for (var item in itemProvider.items) {
      double rate = item.purchasePrice ?? item.price ?? 0.0;
      totalStockValue += (item.currentStock * rate);
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
      child: Row(
        children: [
          // CARD 1: TOTAL ITEMS
          Expanded(
            child: GestureDetector(
              onTap: () => _showTotalItemsSheet(context, itemProvider, catProvider, profile),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: profile.cardColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                          child: const Icon(Icons.inventory_2_outlined, color: Colors.orange, size: 16),
                        ),
                        const SizedBox(width: 6),
                        const Text('Total Items', style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('$totalItemsCount Items', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: profile.textColor)),
                    Text('$totalCategoriesCount Categories', style: const TextStyle(fontSize: 10, color: Colors.grey)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),

          // CARD 2: LOW STOCK (TAP TO OPEN RESTOCK CHECKLIST & PLAN PURCHASES)
          Expanded(
            child: GestureDetector(
              onTap: () => _showLowStockRestockSheet(context, itemProvider, profile),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: profile.cardColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: lowStockCount > 0 ? Colors.orange.withValues(alpha: 0.4) : (profile.isDarkMode ? Colors.white10 : Colors.grey.shade200)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(8)),
                          child: const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 16),
                        ),
                        const SizedBox(width: 6),
                        const Text('Low Stock', style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('$lowStockCount Items', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: lowStockCount > 0 ? Colors.orange : profile.textColor)),
                    Text(lowStockCount > 0 ? 'Needs Restock ▾' : 'Stock OK', style: TextStyle(fontSize: 10, color: lowStockCount > 0 ? Colors.orange : Colors.grey, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),

          // CARD 3: STOCK VALUE (TAP TO VIEW ITEM INVESTMENT BREAKDOWN)
          Expanded(
            child: GestureDetector(
              onTap: () => _showStockValuationSheet(context, itemProvider, profile, totalStockValue),
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: profile.cardColor,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: BoxDecoration(color: profile.themeColor.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(8)),
                          child: Icon(Icons.attach_money_rounded, color: profile.themeColor, size: 16),
                        ),
                        const SizedBox(width: 4),
                        const Text('Stock Value', style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text('₹${NumberFormat('#,##,###').format(totalStockValue.toInt())}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: profile.textColor)),
                    const Text('Investment ▾', style: TextStyle(fontSize: 10, color: Colors.grey, fontWeight: FontWeight.bold)),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 4. EQUAL STRETCH CATEGORY SHORTCUT PILLS (END-TO-END ALIGNED)
  Widget _buildCategoryShortcutBar(
    ProfileProvider profile,
    CategoryProvider catProvider,
    ItemProvider itemProvider,
  ) {
    final readymadeCount = itemProvider.items.where((i) => i.itemType == 'readymade').length;
    final purchaseCount = itemProvider.items.where((i) => i.itemType == 'purchase').length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: [
          // 1. Categories Pill
          Expanded(
            child: InkWell(
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (c) => const CategoryManagementScreen())),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: profile.themeColor.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: profile.themeColor.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.folder_outlined, size: 15, color: profile.themeColor),
                    const SizedBox(width: 4),
                    Text('Categories', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: profile.themeColor)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),

          // 2. Readymade Items Pill
          Expanded(
            child: InkWell(
              onTap: () => setState(() => _activeFilter = _activeFilter == 'Readymade' ? 'All' : 'Readymade'),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: _activeFilter == 'Readymade' ? Colors.purple.withValues(alpha: 0.2) : profile.cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _activeFilter == 'Readymade' ? Colors.purple : (profile.isDarkMode ? Colors.white10 : Colors.grey.shade200)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.inventory_2_outlined, size: 15, color: Colors.purple),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Readymade ($readymadeCount)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: profile.textColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),

          // 3. Purchased Items Pill
          Expanded(
            child: InkWell(
              onTap: () => setState(() => _activeFilter = _activeFilter == 'Purchased' ? 'All' : 'Purchased'),
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: _activeFilter == 'Purchased' ? Colors.blue.withValues(alpha: 0.2) : profile.cardColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _activeFilter == 'Purchased' ? Colors.blue : (profile.isDarkMode ? Colors.white10 : Colors.grey.shade200)),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.shopping_cart_outlined, size: 15, color: Colors.blue),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(
                        'Purchased ($purchaseCount)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: profile.textColor),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // 5. SEARCH & ACTION BAR (WITH FILTERS BUTTON INSIDE)
  Widget _buildSearchBar(ProfileProvider profile, ItemProvider itemProvider) {
    final lowStockCount = itemProvider.pendingAlertItems.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Container(
        decoration: BoxDecoration(
          color: profile.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
        ),
        child: TextField(
          controller: _searchController,
          onChanged: (v) => setState(() => _searchQuery = v),
          style: TextStyle(color: profile.textColor, fontWeight: FontWeight.bold, fontSize: 13),
          decoration: InputDecoration(
            hintText: 'Search categories, sub-items or vendors...',
            hintStyle: const TextStyle(fontSize: 12, color: Colors.grey),
            prefixIcon: const Icon(Icons.search, size: 20, color: Colors.grey),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_searchQuery.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.clear, size: 18, color: Colors.grey),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _searchQuery = '');
                    },
                  ),
                PopupMenuButton<String>(
                  onSelected: (val) {
                    setState(() {
                      if (val == 'reset') {
                        _activeFilter = 'All';
                        _searchQuery = '';
                        _searchController.clear();
                      } else {
                        _activeFilter = (_activeFilter == val) ? 'All' : val;
                      }
                    });
                  },
                  itemBuilder: (context) => [
                    PopupMenuItem(
                      value: 'LowStock',
                      child: Row(
                        children: [
                          Icon(Icons.warning_amber_rounded, size: 16, color: _activeFilter == 'LowStock' ? Colors.orange : profile.textColor),
                          const SizedBox(width: 8),
                          Text('Low Stock ($lowStockCount)', style: TextStyle(fontWeight: _activeFilter == 'LowStock' ? FontWeight.bold : FontWeight.normal)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'Readymade',
                      child: Row(
                        children: [
                          Icon(Icons.inventory_2_outlined, size: 16, color: _activeFilter == 'Readymade' ? Colors.purple : profile.textColor),
                          const SizedBox(width: 8),
                          Text('Readymade Items', style: TextStyle(fontWeight: _activeFilter == 'Readymade' ? FontWeight.bold : FontWeight.normal)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'Purchased',
                      child: Row(
                        children: [
                          Icon(Icons.shopping_cart_outlined, size: 16, color: _activeFilter == 'Purchased' ? Colors.blue : profile.textColor),
                          const SizedBox(width: 8),
                          Text('Purchased Items', style: TextStyle(fontWeight: _activeFilter == 'Purchased' ? FontWeight.bold : FontWeight.normal)),
                        ],
                      ),
                    ),
                    const PopupMenuDivider(),
                    const PopupMenuItem(
                      value: 'reset',
                      child: Text('Reset Filters', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                    ),
                  ],
                  child: Container(
                    margin: const EdgeInsets.only(right: 8),
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: _activeFilter != 'All' ? profile.themeColor.withValues(alpha: 0.15) : profile.scaffoldColor,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _activeFilter != 'All' ? profile.themeColor : (profile.isDarkMode ? Colors.white10 : Colors.grey.shade300)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tune_rounded, size: 14, color: _activeFilter != 'All' ? profile.themeColor : profile.secondaryTextColor),
                        const SizedBox(width: 4),
                        Text(
                          _activeFilter != 'All' ? _activeFilter : 'Filters ▾',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _activeFilter != 'All' ? profile.themeColor : profile.secondaryTextColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            border: InputBorder.none,
          ),
        ),
      ),
    );
  }

  // 7. CATEGORY ACCORDION LIST (Grouped Category Cards)
  Widget _buildCategoryAccordionList(
    ProfileProvider profile,
    CategoryProvider catProvider,
    ItemProvider itemProvider,
    TransactionProvider txProvider,
  ) {
    final List<String> categories = catProvider.categories.map((c) => c.name).toList();
    categories.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));

    final uncategorizedItems = itemProvider.getItemsByCategory('Uncategorized');
    if (uncategorizedItems.isNotEmpty && !categories.contains('Uncategorized')) {
      categories.add('Uncategorized');
    }

    if (categories.isEmpty) {
      return AppEmptyState(
        title: 'No inventory categories',
        subtitle: 'Tap "+ Add New Item" above to add items.',
        icon: Icons.inventory_2_outlined,
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0),
      child: Column(
        children: categories.map((catName) {
          final allItemsInCat = itemProvider.getItemsByCategory(catName);

          // Apply Filter Chips & Search Query
          final filteredItems = allItemsInCat.where((item) {
            bool matchSearch = _searchQuery.isEmpty || item.name.toLowerCase().contains(_searchQuery.toLowerCase());
            bool matchFilter = true;
            if (_activeFilter == 'LowStock') {
              matchFilter = itemProvider.isLowStock(item);
            } else if (_activeFilter == 'Readymade') {
              matchFilter = item.itemType == 'readymade';
            } else if (_activeFilter == 'Purchased') {
              matchFilter = item.itemType == 'purchase';
            }
            return matchSearch && matchFilter;
          }).toList();

          if (filteredItems.isEmpty && (_searchQuery.isNotEmpty || _activeFilter != 'All')) {
            return const SizedBox.shrink();
          }

          final lowStockCount = filteredItems.where((i) => itemProvider.isLowStock(i)).length;
          final bool isExpanded = _expandedCategories.contains(catName) || _searchQuery.isNotEmpty || _activeFilter != 'All';

          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: profile.cardColor,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade200),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.02),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              children: [
                // Category Accordion Header
                InkWell(
                  onTap: () {
                    setState(() {
                      if (_expandedCategories.contains(catName)) {
                        _expandedCategories.remove(catName);
                      } else {
                        _expandedCategories.add(catName);
                      }
                    });
                  },
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      children: [
                        _getCategoryIconWidget(catName, catProvider, profile),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            catName,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              color: profile.textColor,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: lowStockCount > 0 ? Colors.orange.withValues(alpha: 0.12) : Colors.green.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            lowStockCount > 0 ? '${filteredItems.length} Items • $lowStockCount Low Stock' : '${filteredItems.length} Items • Stock OK',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: lowStockCount > 0 ? Colors.orange : Colors.green,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                          color: profile.secondaryTextColor,
                        ),
                      ],
                    ),
                  ),
                ),

                // Expanded Item List Cards inside Category
                if (isExpanded) ...[
                  const Divider(height: 1),
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: filteredItems.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade100),
                    itemBuilder: (context, index) {
                      final item = filteredItems[index];
                      return _buildItemCardItem(item, profile, itemProvider, txProvider);
                    },
                  ),
                ],
              ],
            ),
          );
        }).toList(),
      ),
    );
  }

  // Individual Item Card Component (Matching Reference Image 1:1)
  Widget _buildItemCardItem(
    ItemModel item,
    ProfileProvider profile,
    ItemProvider itemProvider,
    TransactionProvider txProvider,
  ) {
    final isLow = itemProvider.isLowStock(item);
    final String itemType = item.itemType; // 'selling', 'purchase', 'readymade'

    // Type Pill Customization
    String typePillLabel = "Readymade Item";
    Color typePillBg = Colors.purple.withValues(alpha: 0.12);
    Color typePillColor = Colors.purple;

    if (itemType == 'selling') {
      typePillLabel = "Prepared In-Cart";
      typePillBg = Colors.teal.withValues(alpha: 0.12);
      typePillColor = Colors.teal;
    } else if (itemType == 'purchase') {
      typePillLabel = "Purchase Item";
      typePillBg = Colors.blue.withValues(alpha: 0.12);
      typePillColor = Colors.blue;
    }

    // Rate & Unit formatting
    final double itemRate = item.price ?? 0.0;
    final double displayPrice = itemRate > 0 ? itemRate : (item.purchasePrice ?? 0.0);
    final String unitText = item.unit.isNotEmpty ? item.unit : 'pcs';

    return Padding(
      padding: const EdgeInsets.all(14.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Row 1: Item Name + Pill Badge & Sales Count + Price
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.name,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              color: profile.textColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: typePillBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            typePillLabel,
                            style: TextStyle(fontSize: 9, fontWeight: FontWeight.bold, color: typePillColor),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Unit: $unitText • Category: ${item.category}',
                      style: TextStyle(fontSize: 11, color: profile.secondaryTextColor),
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '₹${displayPrice.toStringAsFixed(0)} / $unitText',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: profile.textColor),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),

          // Stock Info Status Row
          Row(
            children: [
              Text(
                '${item.currentStock % 1 == 0 ? item.currentStock.toInt() : item.currentStock.toStringAsFixed(1)} $unitText',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: isLow ? Colors.orange : Colors.green,
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: (isLow ? Colors.orange : Colors.green).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isLow ? Icons.warning_amber_rounded : Icons.check_circle_rounded,
                      size: 10,
                      color: isLow ? Colors.orange : Colors.green,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      isLow ? '${(item.minStock > 0 ? (item.currentStock / item.minStock * 100).toInt() : 15)}% LOW STOCK' : 'In Stock',
                      style: TextStyle(
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                        color: isLow ? Colors.orange : Colors.green,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Action Buttons Row (+ Add Stock | Edit | Sales History)
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () => _showUpdateStockBottomSheet(context, itemProvider, item, profile),
                icon: const Icon(Icons.add, size: 14),
                label: const Text('Add Stock', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const SizedBox(width: 8),

              OutlinedButton.icon(
                onPressed: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (c) => ItemManagementScreen(
                        category: item.category,
                        editItem: item,
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.edit_outlined, size: 14),
                label: const Text('Edit', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
              const Spacer(),

              IconButton(
                onPressed: () => _showItemActions(context, itemProvider, item, profile),
                icon: const Icon(Icons.more_vert_rounded, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _getCategoryIconWidget(String catName, CategoryProvider catProvider, ProfileProvider profile) {
    CategoryModel? cat;
    try {
      cat = catProvider.getCategoryByName(catName);
    } catch (_) {}

    final String catType = cat?.type.toLowerCase() ?? 'selling';

    IconData iconData = Icons.restaurant_menu_rounded;
    Color iconColor = profile.themeColor;

    if (catType == 'readymade') {
      iconData = Icons.inventory_2_outlined;
      iconColor = Colors.purple;
    } else if (catType == 'purchase') {
      iconData = Icons.shopping_cart_outlined;
      iconColor = Colors.blue;
    }

    return Container(
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: iconColor.withValues(alpha: 0.12),
        shape: BoxShape.circle,
      ),
      child: Icon(iconData, color: iconColor, size: 18),
    );
  }

  void _showItemActions(
    BuildContext context,
    ItemProvider provider,
    ItemModel item,
    ProfileProvider profile,
  ) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: profile.cardColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 24),
                decoration: BoxDecoration(
                  color: profile.secondaryTextColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            _actionTile(
              Icons.edit_note,
              'Quick Stock Update',
              Colors.blue,
              profile,
              () {
                Navigator.pop(context);
                _showUpdateStockBottomSheet(context, provider, item, profile);
              },
            ),
            _actionTile(
              item.lowStockAlert == 1 ? Icons.notifications_off_outlined : Icons.notifications_active_outlined,
              item.lowStockAlert == 1 ? 'Disable Low Stock Alert' : 'Enable Low Stock Alert',
              Colors.purple,
              profile,
              () {
                provider.toggleLowStockAlert(item.id!, item.lowStockAlert == 0);
                Navigator.pop(context);
              },
            ),
            _actionTile(
              Icons.edit,
              'Edit Item Details',
              Colors.orange,
              profile,
              () {
                Navigator.pop(context);
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (c) => ItemManagementScreen(
                      category: item.category,
                      editItem: item,
                    ),
                  ),
                );
              },
            ),
            _actionTile(
              Icons.delete_outline,
              'Delete Item',
              Colors.red,
              profile,
              () {
                Navigator.pop(context);
                _showDeleteConfirm(context, provider, item, profile);
              },
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  Widget _actionTile(
    IconData icon,
    String title,
    Color color,
    ProfileProvider profile,
    VoidCallback onTap,
  ) {
    return ListTile(
      leading: CircleAvatar(
        backgroundColor: color.withValues(alpha: 0.1),
        child: Icon(icon, color: color, size: 20),
      ),
      title: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: profile.textColor,
          fontSize: 14,
        ),
      ),
      trailing: Icon(
        Icons.arrow_forward_ios_rounded,
        size: 12,
        color: profile.secondaryTextColor.withValues(alpha: 0.3),
      ),
      onTap: onTap,
    );
  }

  // POPUP 1: TOTAL ITEMS OVERVIEW SHEET
  void _showTotalItemsSheet(
    BuildContext context,
    ItemProvider itemProvider,
    CategoryProvider catProvider,
    ProfileProvider profile,
  ) {
    final allItems = itemProvider.items;
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Total Inventory Items (${allItems.length})",
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.65),
        child: Column(
          children: [
            Expanded(
              child: ListView.separated(
                itemCount: allItems.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (ctx, index) {
                  final item = allItems[index];
                  final isLow = itemProvider.isLowStock(item);
                  return ListTile(
                    dense: true,
                    title: Text(item.name, style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor, fontSize: 13)),
                    subtitle: Text("Category: ${item.category} • Type: ${item.itemType}", style: TextStyle(fontSize: 11, color: profile.secondaryTextColor)),
                    trailing: Text(
                      "${item.currentStock % 1 == 0 ? item.currentStock.toInt() : item.currentStock.toStringAsFixed(1)} ${item.unit}",
                      style: TextStyle(fontWeight: FontWeight.w900, color: isLow ? Colors.orange : profile.textColor, fontSize: 13),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // POPUP 2: LOW STOCK RESTOCK CHECKLIST & DIRECT PURCHASE PLANNING
  void _showLowStockRestockSheet(
    BuildContext context,
    ItemProvider itemProvider,
    ProfileProvider profile,
  ) {
    final lowStockItems = itemProvider.pendingAlertItems;
    final reminderProvider = Provider.of<PurchaseReminderProvider>(context, listen: false);

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Low Stock Restock Checklist (${lowStockItems.length})",
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.65),
        child: StatefulBuilder(
          builder: (ctx, setSheetState) {
            if (lowStockItems.isEmpty) {
              return Padding(
                padding: const EdgeInsets.all(24.0),
                child: Center(
                  child: Column(
                    children: [
                      const Icon(Icons.check_circle_outline, color: Colors.green, size: 48),
                      const SizedBox(height: 12),
                      Text("All stock items are sufficient!", style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor)),
                    ],
                  ),
                ),
              );
            }

            return ListView.separated(
              itemCount: lowStockItems.length,
              separatorBuilder: (_, __) => const Divider(height: 1),
              itemBuilder: (ctx, index) {
                final item = lowStockItems[index];
                final bool isAlreadyPlanned = reminderProvider.reminders.any(
                  (r) => r.itemName.trim().toLowerCase() == item.name.trim().toLowerCase() && r.status == 'pending',
                );

                return ListTile(
                  dense: true,
                  leading: const CircleAvatar(
                    radius: 14,
                    backgroundColor: Colors.orange,
                    child: Icon(Icons.warning_amber_rounded, color: Colors.white, size: 16),
                  ),
                  title: Text(item.name, style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor, fontSize: 13)),
                  subtitle: Text("Available: ${item.currentStock.toStringAsFixed(0)} ${item.unit} (Min: ${item.minStock.toStringAsFixed(0)})", style: const TextStyle(fontSize: 11, color: Colors.grey)),
                  trailing: isAlreadyPlanned
                      ? Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(color: profile.themeColor.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                          child: Text("PLANNED", style: TextStyle(color: profile.themeColor, fontSize: 10, fontWeight: FontWeight.bold)),
                        )
                      : TextButton.icon(
                          onPressed: () async {
                            final reminder = PurchaseReminderModel(
                              itemName: item.name,
                              category: item.category,
                              quantity: item.minStock > 0 ? item.minStock : 10.0,
                              dueDate: DateTime.now(),
                              priority: 'High',
                              status: 'pending',
                            );
                            await reminderProvider.addReminder(reminder);
                            setSheetState(() {});
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text("✅ Planned Purchase created for ${item.name}! Added to Checklist."),
                                  backgroundColor: Colors.green,
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            }
                          },
                          icon: const Icon(Icons.add_shopping_cart_rounded, size: 14, color: Colors.orange),
                          label: const Text("+ PLAN PURCHASE", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.orange)),
                          style: TextButton.styleFrom(
                            backgroundColor: Colors.orange.withValues(alpha: 0.1),
                          ),
                        ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  // POPUP 3: STOCK INVESTMENT VALUATION BREAKDOWN SHEET
  void _showStockValuationSheet(
    BuildContext context,
    ItemProvider itemProvider,
    ProfileProvider profile,
    double totalStockValue,
  ) {
    final List<ItemModel> valuedItems = itemProvider.items.where((i) => i.currentStock > 0).toList();
    valuedItems.sort((a, b) {
      double valA = a.currentStock * (a.purchasePrice ?? a.price ?? 0.0);
      double valB = b.currentStock * (b.purchasePrice ?? b.price ?? 0.0);
      return valB.compareTo(valA); // Highest valuation first
    });

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Stock Investment Valuation",
      child: Container(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.65),
        child: Column(
          children: [
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: profile.themeColor.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: profile.themeColor.withValues(alpha: 0.2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text("TOTAL INVENTORY INVESTMENT", style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.grey, letterSpacing: 1)),
                  const SizedBox(height: 4),
                  Text("₹${NumberFormat('#,##,###').format(totalStockValue.toInt())}", style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: profile.themeColor)),
                  const SizedBox(height: 2),
                  const Text("Formula: SUM(Current Stock Quantity × Unit Rate)", style: TextStyle(fontSize: 10, color: Colors.grey)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                itemCount: valuedItems.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (ctx, index) {
                  final item = valuedItems[index];
                  final double rate = item.purchasePrice ?? item.price ?? 0.0;
                  final double itemValuation = item.currentStock * rate;

                  return ListTile(
                    dense: true,
                    title: Text(item.name, style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor, fontSize: 13)),
                    subtitle: Text("${item.currentStock % 1 == 0 ? item.currentStock.toInt() : item.currentStock.toStringAsFixed(1)} ${item.unit} @ ₹${rate.toStringAsFixed(0)} / ${item.unit}", style: TextStyle(fontSize: 11, color: profile.secondaryTextColor)),
                    trailing: Text("₹${NumberFormat('#,##,###').format(itemValuation.toInt())}", style: TextStyle(fontWeight: FontWeight.w900, color: profile.textColor, fontSize: 13)),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showCategoryPicker(
    BuildContext context,
    CategoryProvider catProvider,
    ProfileProvider profile,
  ) {
    final themeColor = profile.themeColor;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        height: MediaQuery.of(context).size.height * 0.7,
        decoration: BoxDecoration(
          color: profile.cardColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 24),
                decoration: BoxDecoration(
                  color: profile.secondaryTextColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'SELECT CATEGORY',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 16,
                    color: profile.textColor,
                    letterSpacing: 1,
                  ),
                ),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(context);
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const CategoryManagementScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.settings_suggest, size: 18),
                  label: const Text('MANAGE', style: TextStyle(fontWeight: FontWeight.bold)),
                  style: TextButton.styleFrom(foregroundColor: themeColor),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView.builder(
                itemCount: catProvider.categories.length,
                itemBuilder: (context, index) {
                  final cat = catProvider.categories[index];
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: profile.scaffoldColor,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: profile.isDarkMode ? Colors.white10 : Colors.grey.shade100,
                      ),
                    ),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: themeColor.withValues(alpha: 0.1),
                        child: Icon(Icons.folder_outlined, color: themeColor, size: 20),
                      ),
                      title: Text(
                        cat.name,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: profile.textColor,
                          fontSize: 14,
                        ),
                      ),
                      trailing: Icon(Icons.chevron_right, color: profile.secondaryTextColor),
                      onTap: () {
                        Navigator.pop(context);
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (c) => ItemManagementScreen(category: cat.name),
                          ),
                        );
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showUpdateStockBottomSheet(
    BuildContext context,
    ItemProvider provider,
    ItemModel item,
    ProfileProvider profile,
  ) {
    final stockController = TextEditingController(text: item.currentStock.toStringAsFixed(0));
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
        decoration: BoxDecoration(
          color: profile.cardColor,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(32)),
        ),
        padding: EdgeInsets.fromLTRB(
          24,
          24,
          24,
          MediaQuery.of(context).viewInsets.bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 24),
                decoration: BoxDecoration(
                  color: profile.secondaryTextColor.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Text(
              'Update Stock: ${item.name}',
              style: TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 18,
                color: profile.textColor,
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: stockController,
              keyboardType: TextInputType.number,
              autofocus: true,
              style: TextStyle(color: profile.textColor, fontWeight: FontWeight.bold),
              decoration: InputDecoration(
                labelText: 'New Stock Quantity (${item.unit})',
                filled: true,
                fillColor: profile.scaffoldColor,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () {
                final double? newQty = double.tryParse(stockController.text);
                if (newQty != null) {
                  item.currentStock = newQty;
                  provider.updateItem(item);
                  Navigator.pop(context);
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: profile.themeColor,
                foregroundColor: Colors.white,
                minimumSize: const Size(double.infinity, 50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              child: const Text('UPDATE STOCK', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  void _showDeleteConfirm(
    BuildContext context,
    ItemProvider provider,
    ItemModel item,
    ProfileProvider profile,
  ) {
    AppBottomSheet.showAction(
      context: context,
      profile: profile,
      title: 'Delete ${item.name}?',
      message: 'Are you sure you want to delete this item from your inventory?',
      confirmLabel: 'DELETE',
      isDestructive: true,
      icon: Icons.delete_outline,
    ).then((confirmed) {
      if (confirmed == true) {
        provider.softDeleteItem(item.id!);
      }
    });
  }
}
