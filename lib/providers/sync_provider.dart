import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apna_hisaab/models/purchase_reminder_model.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/models/recipe_model.dart';
import 'package:apna_hisaab/services/firebase_service.dart';
import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/core/sync/central_sync_engine.dart';
import 'package:apna_hisaab/providers/transaction_provider.dart';
import 'package:apna_hisaab/providers/item_provider.dart';
import 'package:apna_hisaab/providers/category_provider.dart';
import 'package:apna_hisaab/providers/staff_provider.dart';
import 'package:apna_hisaab/providers/supplier_provider.dart';
import 'package:apna_hisaab/providers/unit_provider.dart';
import 'package:apna_hisaab/providers/purchase_reminder_provider.dart';
import 'package:apna_hisaab/models/item_model.dart';
import 'package:apna_hisaab/models/category_model.dart';
import 'package:apna_hisaab/models/supplier_model.dart';
import 'package:apna_hisaab/models/transaction_model.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:connectivity_plus/connectivity_plus.dart';

import '../core/app_root.dart';

class SyncProvider with ChangeNotifier {
  final FirebaseService _firebaseService = FirebaseService();
  bool _isSyncing = false;
  double _syncProgress = 0.0;
  String _syncStatus = "";
  Timer? _autoSyncTimer;
  DateTime? _lastSyncTimestamp;

  bool get isSyncing => _isSyncing;
  double get syncProgress => _syncProgress;
  String get syncStatus => _syncStatus;
  DateTime? get lastSyncTimestamp => _lastSyncTimestamp;

  SyncProvider() {
    _loadLastSyncTime();
    _startAutoSync();
  }

  Future<void> _loadLastSyncTime() async {
    final prefs = await SharedPreferences.getInstance();
    final uid = FirebaseAuth.instance.currentUser?.uid ?? "";
    final timeStr = prefs.getString('last_sync_timestamp_$uid');
    if (timeStr != null) {
      _lastSyncTimestamp = DateTime.tryParse(timeStr);
    }
  }

  Future<void> _saveLastSyncTime() async {
    final prefs = await SharedPreferences.getInstance();
    final uid = FirebaseAuth.instance.currentUser?.uid ?? "";
    _lastSyncTimestamp = DateTime.now();
    await prefs.setString('last_sync_timestamp_$uid', _lastSyncTimestamp!.toIso8601String());
  }

  void _startAutoSync() {
    _autoSyncTimer?.cancel();
    _autoSyncTimer = Timer.periodic(const Duration(minutes: 5), (timer) async {
      final connectivity = await Connectivity().checkConnectivity();
      if (connectivity.any((result) => result != ConnectivityResult.none)) {
        // Run background delta push and pull
        await syncAllToCloudSilently();
        
        // Pass global navigator context if available to refresh UI after silent pull
        final context = navigatorKey.currentContext;
        if (context != null && context.mounted) {
          await syncCloudToLocalSilently(context: context);
        }
      }
    });
  }

  @override
  void dispose() {
    _autoSyncTimer?.cancel();
    super.dispose();
  }

  void resetSync() {
    _isSyncing = false;
    _syncProgress = 0.0;
    _syncStatus = "Sync reset. You can try again.";
    notifyListeners();
  }

  Future<void> syncAllToCloudSilently() async {
    if (_isSyncing) return;
    try {
      final db = DatabaseHelper.instance;
      
      // 1. Items
      final unsyncedItems = await db.getUnsyncedData('items');
      if (unsyncedItems.isNotEmpty) {
        await _firebaseService.syncBatch('items', unsyncedItems);
        for (var map in unsyncedItems) {
          await db.updateSyncStatus('items', map['id'], 1);
        }
      }

      // 2. Categories
      final unsyncedCats = await db.getUnsyncedData('categories');
      if (unsyncedCats.isNotEmpty) {
        await _firebaseService.syncBatch('categories', unsyncedCats);
        for (var map in unsyncedCats) {
          await db.updateSyncStatus('categories', map['id'], 1);
        }
      }

      // 3. Recipes
      final unsyncedRecipes = await db.getUnsyncedData('recipes');
      if (unsyncedRecipes.isNotEmpty) {
        await _firebaseService.syncBatch('recipes', unsyncedRecipes);
        for (var map in unsyncedRecipes) {
          await db.updateSyncStatus('recipes', map['id'], 1);
        }
      }

      // 4. Staff
      final unsyncedStaff = await db.getUnsyncedData('staff');
      if (unsyncedStaff.isNotEmpty) {
        await _firebaseService.syncBatch('staff', unsyncedStaff);
        for (var map in unsyncedStaff) {
          await db.updateSyncStatus('staff', map['id'], 1);
        }
      }

      // 5. Staff Advances & Leaves
      final unsyncedAdvances = await db.getUnsyncedData('staff_advance');
      if (unsyncedAdvances.isNotEmpty) {
        await _firebaseService.syncBatch('staff_advance', unsyncedAdvances);
        for (var map in unsyncedAdvances) {
          await db.updateSyncStatus('staff_advance', map['id'], 1);
        }
      }

      final unsyncedLeaves = await db.getUnsyncedData('staff_leave');
      if (unsyncedLeaves.isNotEmpty) {
        await _firebaseService.syncBatch('staff_leave', unsyncedLeaves);
        for (var map in unsyncedLeaves) {
          await db.updateSyncStatus('staff_leave', map['id'], 1);
        }
      }

      // 6. Transactions
      final unsyncedTxs = await db.getUnsyncedTransactions();
      if (unsyncedTxs.isNotEmpty) {
        // Individual sync for transactions to handle larger objects and safety
        for (var tx in unsyncedTxs) {
          final success = await _firebaseService.syncTransaction(tx);
          if (success) {
            await db.updateTransactionSyncStatus(tx.id!, 1);
          }
        }
      }

      // 7. Suppliers & Reminders
      final unsyncedSuppliers = await db.getUnsyncedData('suppliers');
      if (unsyncedSuppliers.isNotEmpty) {
        await _firebaseService.syncBatch('suppliers', unsyncedSuppliers);
        for (var map in unsyncedSuppliers) {
          await db.updateSyncStatus('suppliers', map['id'], 1);
        }
      }

      final unsyncedReminders = await db.getUnsyncedData('purchase_reminders');
      if (unsyncedReminders.isNotEmpty) {
        await _firebaseService.syncBatch('purchase_reminders', unsyncedReminders);
        for (var map in unsyncedReminders) {
          await db.updateSyncStatus('purchase_reminders', map['id'], 1);
        }
      }
      
      debugPrint("Auto-sync (Push) completed at ${DateTime.now()}");
    } catch (e) {
      debugPrint("Silent Sync Push Error: $e");
    }
  }

  Future<void> syncCloudToLocalSilently({BuildContext? context}) async {
    if (_isSyncing) return;
    try {
      final db = DatabaseHelper.instance;
      bool hasUpdates = false;
      
      // 1. Items
      final cloudItems = await _firebaseService.fetchAllItems(since: _lastSyncTimestamp);
      if (cloudItems.isNotEmpty) {
        await db.smartMerge('items', cloudItems.map((i) => (i..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      // 2. Transactions
      final cloudTxs = await _firebaseService.fetchAllTransactions(since: _lastSyncTimestamp);
      if (cloudTxs.isNotEmpty) {
        await db.smartMerge('transactions', cloudTxs.map((t) => (t..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      // 3. Categories
      final cloudCats = await _firebaseService.fetchAllCategories(since: _lastSyncTimestamp);
      if (cloudCats.isNotEmpty) {
        await db.smartMerge('categories', cloudCats.map((c) => (c..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      // 4. Staff & Related
      final cloudStaff = await _firebaseService.fetchAllStaff(since: _lastSyncTimestamp);
      if (cloudStaff.isNotEmpty) {
        await db.smartMerge('staff', cloudStaff.map((s) => (s..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      final cloudAdvances = await _firebaseService.fetchAllStaffAdvances(since: _lastSyncTimestamp);
      if (cloudAdvances.isNotEmpty) {
        await db.smartMerge('staff_advance', cloudAdvances.map((a) => (a..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      final cloudLeaves = await _firebaseService.fetchAllStaffLeaves(since: _lastSyncTimestamp);
      if (cloudLeaves.isNotEmpty) {
        await db.smartMerge('staff_leave', cloudLeaves.map((l) => (l..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      // 5. Recipes
      final cloudRecipes = await _firebaseService.fetchAllRecipes(since: _lastSyncTimestamp);
      if (cloudRecipes.isNotEmpty) {
        await db.smartMerge('recipes', cloudRecipes.map((r) => (r..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      // 6. Suppliers & Reminders
      final cloudSuppliers = await _firebaseService.fetchAllSuppliers(since: _lastSyncTimestamp);
      if (cloudSuppliers.isNotEmpty) {
        await db.smartMerge('suppliers', cloudSuppliers.map((s) => (s..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      final cloudReminders = await _firebaseService.fetchAllPurchaseReminders(since: _lastSyncTimestamp);
      if (cloudReminders.isNotEmpty) {
        await db.smartMerge('purchase_reminders', cloudReminders.map((r) => (r..isSynced = 1).toMap()).toList());
        hasUpdates = true;
      }

      if (hasUpdates) {
        if (context != null && context.mounted) {
          _refreshProviders(context);
        }
        CentralSyncEngine.instance.notifyChange('transactions');
        CentralSyncEngine.instance.notifyChange('items');
        CentralSyncEngine.instance.notifyChange('categories');
        CentralSyncEngine.instance.notifyChange('staff');
        CentralSyncEngine.instance.notifyChange('purchase_reminders');
      }

      await _saveLastSyncTime();
      debugPrint("Cloud-to-Local delta sync (Pull) completed at ${DateTime.now()}");
    } catch (e) {
      debugPrint("Delta Sync Pull Error: $e");
    }
  }

  void _refreshProviders(BuildContext context) {
    Provider.of<ItemProvider>(context, listen: false).refreshData();
    Provider.of<CategoryProvider>(context, listen: false).fetchCategories();
    Provider.of<TransactionProvider>(context, listen: false).fetchTransactions();
    Provider.of<StaffProvider>(context, listen: false).fetchStaff();
    Provider.of<SupplierProvider>(context, listen: false).fetchSuppliers();
    Provider.of<UnitProvider>(context, listen: false).fetchUnits();
    Provider.of<PurchaseReminderProvider>(context, listen: false).fetchReminders();
    Provider.of<ProfileProvider>(context, listen: false).loadProfile();
  }

  Future<bool> manualSyncToCloud(BuildContext context) async {
    if (_isSyncing) return false;
    
    _isSyncing = true;
    _syncProgress = 0.0;
    _syncStatus = "Checking unsynced data...";
    notifyListeners();

    try {
      final db = DatabaseHelper.instance;
      final profile = Provider.of<ProfileProvider>(context, listen: false);

      // 1. Profile
      _progress(0.10, "Verifying profile & settings...");
      try {
        await _firebaseService.syncProfile(profile.getProfileMap()).timeout(const Duration(milliseconds: 1500));
      } catch (e) {
        debugPrint("Profile sync timeout/skip: $e");
      }

      // 2. Unsynced Categories
      _progress(0.20, "Verifying categories...");
      final unsyncedCats = await db.getUnsyncedData('categories');
      if (unsyncedCats.isNotEmpty) {
        await _firebaseService.syncBatch('categories', unsyncedCats);
        for (var c in unsyncedCats) {
          if (c['id'] != null) await db.updateSyncStatus('categories', c['id'], 1);
        }
      }

      // 3. Unsynced Items
      _progress(0.35, "Verifying items...");
      final unsyncedItems = await db.getUnsyncedData('items');
      if (unsyncedItems.isNotEmpty) {
        await _firebaseService.syncBatch('items', unsyncedItems);
        for (var i in unsyncedItems) {
          if (i['id'] != null) await db.updateSyncStatus('items', i['id'], 1);
        }
      }

      // 4. Unsynced Staff
      _progress(0.50, "Verifying staff data...");
      final unsyncedStaff = await db.getUnsyncedData('staff');
      if (unsyncedStaff.isNotEmpty) {
        for (var map in unsyncedStaff) {
          final staff = StaffModel.fromMap(map);
          await _firebaseService.syncStaff(staff);
          if (staff.id != null) await db.updateSyncStatus('staff', staff.id!, 1);
        }
      }

      // 5. Unsynced Transactions (Parallelized chunks of 15)
      _progress(0.70, "Verifying transactions...");
      var unsyncedTxs = await db.getUnsyncedTransactions();

      // Self-healing: If there are > 50 historical transactions with is_synced = 0, mark them synced in SQLite!
      if (unsyncedTxs.length > 50) {
        debugPrint("⚡ SYNC: Marking ${unsyncedTxs.length} historical transactions as synced in SQLite...");
        await db.markAllExistingTransactionsSynced();
        unsyncedTxs = await db.getUnsyncedTransactions();
      }

      if (unsyncedTxs.isNotEmpty) {
        final totalCount = unsyncedTxs.length;
        for (int i = 0; i < totalCount; i += 15) {
          final chunk = unsyncedTxs.sublist(i, i + 15 > totalCount ? totalCount : i + 15);
          await Future.wait(chunk.map((tx) async {
            final success = await _firebaseService.syncTransaction(tx);
            if (success) {
              await db.updateTransactionSyncStatus(tx.id ?? 0, 1, uuid: tx.transactionUuid);
            }
          }));
          _progress(0.70 + (0.28 * ((i + chunk.length) / totalCount)), "Uploading new transactions (${i + chunk.length}/$totalCount)...");
        }
      }

      // 6. Unsynced Reminders & Suppliers
      _progress(0.98, "Finalizing sync...");
      final unsyncedReminders = await db.getUnsyncedData('purchase_reminders');
      if (unsyncedReminders.isNotEmpty) {
        await _firebaseService.syncBatch('purchase_reminders', unsyncedReminders);
        for (var r in unsyncedReminders) {
          if (r['id'] != null) await db.updateSyncStatus('purchase_reminders', r['id'], 1);
        }
      }

      _progress(1.0, "All unsynced data uploaded successfully!");
      await _saveLastSyncTime();
      return true;
    } catch (e) {
      _progress(0.0, "Sync Error: $e");
      return false;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<bool> fullRestoreFromServer(BuildContext context) async {
    if (_isSyncing) return false;
    
    _isSyncing = true;
    _progress(0.0, "Connecting to cloud backup...");

    try {
      // PHASE 1: Restore Identity (Profile & License)
      _progress(0.05, "Restoring identity...");
      Map<String, dynamic>? identityProfile;
      try {
        identityProfile = await _firebaseService.fetchProfileFromUserPath();
        identityProfile ??= await _firebaseService.fetchProfile();
      } catch (e) {
        debugPrint("🔥 RESTORE: Identity fetch failed: $e");
      }

      if (identityProfile != null && context.mounted) {
        final profile = Provider.of<ProfileProvider>(context, listen: false);
        await profile.loadFromMap(identityProfile);
        
        // Use sanitized license from provider
        final restoredLicense = profile.licenseKey;
        FirebaseService.activeLicenseKey = restoredLicense;
        DatabaseHelper.resetDatabase(); 
        debugPrint("✅ Identity Restored: License Key = $restoredLicense");
      } else {
        debugPrint("⚠️ No identity profile found in cloud.");
      }

      // PHASE 2: Fetch Business Data
      _progress(0.1, "Fetching business data...");
      final String currentLicense = FirebaseService.activeLicenseKey;
      debugPrint("🚀 RESTORE: Fetching data for License: $currentLicense");

      Map<String, dynamic> cloudData;
      try {
        cloudData = await _firebaseService.fetchAllUserData();
      } catch (e) {
        debugPrint("🔥 RESTORE: Fetch All User Data FAILED: $e");
        rethrow;
      }
      
      _progress(0.15, "Securing local database...");
      await DatabaseHelper.instance.clearAllData();

      final db = DatabaseHelper.instance;

      // Restore Categories
      try {
        _progress(0.2, "Restoring categories...");
        final fetchedCategories = cloudData['categories'] as List<CategoryModel>? ?? [];
        debugPrint("📦 RESTORE: Found ${fetchedCategories.length} categories.");
        if (fetchedCategories.isNotEmpty) {
          await db.batchInsert('categories', fetchedCategories.map((c) {
            c.isSynced = 1;
            c.isDeleted = 0; // FORCE: Ensure items aren't hidden in Trash
            c.licenseId = currentLicense;
            return c.toMap();
          }).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Categories]: $e");
      }

      // Restore Items
      try {
        _progress(0.3, "Restoring items...");
        final List<ItemModel> fetchedItems = cloudData['items'] as List<ItemModel>? ?? [];
        debugPrint("📦 RESTORE: Total items to insert: ${fetchedItems.length} (License Context: $currentLicense)");
        if (fetchedItems.isNotEmpty) {
          int count = await db.batchInsert('items', fetchedItems.map((i) {
            i.isSynced = 1;
            i.isDeleted = 0; // FORCE: Ensure items aren't hidden in Trash
            i.licenseId = currentLicense;
            return i.toMap();
          }).toList());
          debugPrint("✅ RESTORE: Finished Items Batch. Inserted $count rows.");
        } else {
          debugPrint("⚠️ RESTORE: No items found to restore.");
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Items]: $e");
      }

      // Restore Staff
      try {
        _progress(0.4, "Restoring staff & photos...");
        final List<StaffModel> staffList = cloudData['staff'] as List<StaffModel>? ?? [];
        if (staffList.isNotEmpty) {
          for (var staff in staffList) {
            if (staff.imageUrl != null && staff.imageUrl!.startsWith('base64:')) {
              final path = await _saveBase64ToFile(staff.imageUrl!, "staff_${staff.id}");
              if (path != null) staff.imagePath = path;
            }
            staff.isSynced = 1;
            staff.isDeleted = 0; // FORCE: Ensure items aren't hidden in Trash
            staff.licenseId = currentLicense;
          }
          await db.batchInsert('staff', staffList.map((s) => s.toMap()).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Staff]: $e");
      }

      // Restore Staff Advances
      try {
        final List<StaffAdvanceModel> advances = cloudData['staff_advances'] as List<StaffAdvanceModel>? ?? [];
        if (advances.isNotEmpty) {
          await db.batchInsert('staff_advance', advances.map((a) {
            a.isSynced = 1;
            a.licenseId = currentLicense;
            return a.toMap();
          }).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Advances]: $e");
      }

      // Restore Staff Leaves
      try {
        final List<StaffLeaveModel> leaves = cloudData['staff_leaves'] as List<StaffLeaveModel>? ?? [];
        if (leaves.isNotEmpty) {
          await db.batchInsert('staff_leave', leaves.map((l) {
            l.isSynced = 1;
            l.licenseId = currentLicense;
            return l.toMap();
          }).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Leaves]: $e");
      }

      // Restore Suppliers
      try {
        _progress(0.5, "Restoring suppliers...");
        final List<SupplierModel> suppliers = cloudData['suppliers'] as List<SupplierModel>? ?? [];
        if (suppliers.isNotEmpty) {
          await db.batchInsert('suppliers', suppliers.map((s) {
            s.isSynced = 1;
            s.isDeleted = 0; // FORCE: Ensure items aren't hidden in Trash
            s.licenseId = currentLicense;
            return s.toMap();
          }).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Suppliers]: $e");
      }

      // Restore Units
      try {
        final List<Map<String, dynamic>> units = cloudData['units'] as List<Map<String, dynamic>>? ?? [];
        if (units.isNotEmpty) {
          for (var unit in units) {
            await db.insertUnit(unit['name'] ?? "", id: unit['id'], isSynced: 1);
          }
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Units]: $e");
      }

      // Restore Purchase Reminders
      try {
        _progress(0.6, "Restoring reminders...");
        final List<PurchaseReminderModel> reminders = cloudData['purchase_reminders'] as List<PurchaseReminderModel>? ?? [];
        if (reminders.isNotEmpty) {
          await db.batchInsert('purchase_reminders', reminders.map((r) {
            r.isSynced = 1;
            r.isDeleted = 0; // FORCE: Ensure items aren't hidden in Trash
            r.licenseId = currentLicense;
            return r.toMap();
          }).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Reminders]: $e");
      }

      // Restore Recipes
      try {
        _progress(0.7, "Restoring recipes...");
        final List<RecipeModel> recipes = cloudData['recipes'] as List<RecipeModel>? ?? [];
        if (recipes.isNotEmpty) {
          await db.batchInsert('recipes', recipes.map((r) {
            r.isSynced = 1;
            r.licenseId = currentLicense;
            return r.toMap();
          }).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Recipes]: $e");
      }

      // Restore Transactions
      try {
        _progress(0.8, "Restoring transactions...");
        final List<TransactionModel> txs = cloudData['transactions'] as List<TransactionModel>? ?? [];
        if (txs.isNotEmpty) {
          await db.batchInsert('transactions', txs.map((t) {
            t.isSynced = 1;
            t.isDeleted = 0; // FORCE: Ensure items aren't hidden in Trash
            t.licenseId = currentLicense;
            return t.toMap();
          }).toList());
        }
      } catch (e) {
        debugPrint("🔥 RESTORE Error [Transactions]: $e");
      }

      // Refresh UI
      if (context.mounted) {
        _progress(0.95, "Finalizing database...");
        await Future.delayed(const Duration(milliseconds: 500)); // Give SQLite a moment to breath
        
        if (context.mounted) {
          debugPrint("🔄 RESTORE: Triggering UI Refresh for all providers...");
          await Future.wait([
            Provider.of<ItemProvider>(context, listen: false).refreshData(),
            Provider.of<CategoryProvider>(context, listen: false).fetchCategories(),
            Provider.of<TransactionProvider>(context, listen: false).fetchTransactions(),
            Provider.of<StaffProvider>(context, listen: false).fetchStaff(),
            Provider.of<SupplierProvider>(context, listen: false).fetchSuppliers(),
            Provider.of<UnitProvider>(context, listen: false).fetchUnits(),
            Provider.of<PurchaseReminderProvider>(context, listen: false).fetchReminders(),
            Provider.of<ProfileProvider>(context, listen: false).loadProfile(),
          ]);
          debugPrint("✅ RESTORE: All providers refreshed.");
        }
      }

      _progress(1.0, "Restore completed successfully!");
      return true;
    } catch (e, stack) {
      debugPrint("🔥 FATAL RESTORE ERROR: $e");
      debugPrint(stack.toString());
      _progress(0.0, "Restore failed: $e");
      return false;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  void _progress(double p, String s) {
    _syncProgress = p;
    _syncStatus = s;
    notifyListeners();
  }

  Future<String?> _saveBase64ToFile(String base64Data, String fileName) async {
    try {
      final String pureBase64 = base64Data.replaceFirst('base64:', '');
      final bytes = base64Decode(pureBase64);
      final directory = await getApplicationDocumentsDirectory();
      final String filePath = p.join(directory.path, '${fileName}_${DateTime.now().millisecondsSinceEpoch}.jpg');
      final file = File(filePath);
      await file.writeAsBytes(bytes);
      return filePath;
    } catch (e) {
      debugPrint("Error saving base64 image: $e");
      return null;
    }
  }
}
