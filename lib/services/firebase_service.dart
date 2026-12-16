import 'dart:io';
import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:image/image.dart' as img;
import 'package:apna_hisaab/models/transaction_model.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/models/item_model.dart';
import 'package:apna_hisaab/models/supplier_model.dart';
import 'package:apna_hisaab/models/category_model.dart';
import 'package:apna_hisaab/models/purchase_reminder_model.dart';
import 'package:apna_hisaab/models/recipe_model.dart';

class FirebaseService {
  final FirebaseFirestore _firestore = FirebaseFirestore.instance;

  static String? _activeLicenseKey;
  static String get activeLicenseKey => (_activeLicenseKey == null || _activeLicenseKey!.trim().isEmpty) ? 'NONE' : _activeLicenseKey!;
  static set activeLicenseKey(String? value) => _activeLicenseKey = value;

  bool get _isLicenseValid => activeLicenseKey != 'NONE';

  String? get _uid => FirebaseAuth.instance.currentUser?.uid;

  CollectionReference _collection(String name) {
    if (_isLicenseValid) {
      bool isUID = activeLicenseKey.length > 20 || activeLicenseKey.startsWith('USR_');
      final String id = activeLicenseKey.startsWith('USR_') ? activeLicenseKey.substring(4) : activeLicenseKey;
      
      final col = isUID 
        ? _firestore.collection('users').doc(id).collection(name)
        : _firestore.collection('licenses').doc(id).collection(name);
        
      debugPrint("🔍 FIREBASE: Path resolved -> ${col.path}");
      return col;
    }
    
    final uid = _uid;
    if (uid == null) {
      throw Exception("Authentication Required: Please enter a Store ID or Login.");
    }
    return _firestore.collection('users').doc(uid).collection(name);
  }

  DocumentReference _profileDoc() {
    if (_isLicenseValid) {
      bool isUID = activeLicenseKey.length > 20 || activeLicenseKey.startsWith('USR_');
      final String id = activeLicenseKey.startsWith('USR_') ? activeLicenseKey.substring(4) : activeLicenseKey;
      
      final doc = isUID
        ? _firestore.collection('users').doc(id).collection('profile').doc('business_info')
        : _firestore.collection('licenses').doc(id).collection('profile').doc('business_info');
        
      debugPrint("🔍 FIREBASE: Profile path resolved -> ${doc.path}");
      return doc;
    }
    
    final uid = _uid;
    if (uid == null) throw Exception("Authentication Required.");
    return _firestore.collection('users').doc(uid).collection('profile').doc('business_info');
  }

  // --- High-Speed Batch Sync with Compression ---
    Future<void> syncBatch(String collectionName, List<Map<String, dynamic>> dataList) async {
    if (dataList.isEmpty) return;
    
    final col = _collection(collectionName);

    // 2. We push in batches of 500 to optimize Firestore writes
    for (var i = 0; i < dataList.length; i += 500) {
      final batch = _firestore.batch();
      final chunk = dataList.sublist(i, i + 500 > dataList.length ? dataList.length : i + 500);
      
      for (var data in chunk) {
        final id = data['id']?.toString();
        if (id != null) {
          batch.set(col.doc(id), data, SetOptions(merge: true));
        }
      }
      await batch.commit();
    }
  }

  // --- Image Compression ---
  Future<Uint8List?> _compressImage(File file) async {
    try {
      final bytes = await file.readAsBytes();
      img.Image? image = img.decodeImage(bytes);
      if (image == null) return bytes;
      if (image.width > 400 || image.height > 400) {
        image = img.copyResize(image, width: 400, height: 400, interpolation: img.Interpolation.average);
      }
      return Uint8List.fromList(img.encodeJpg(image, quality: 60));
    } catch (e) {
      return null;
    }
  }

  Future<String?> uploadStaffImage(File imageFile, String staffId) async {
    try {
      final compressedBytes = await _compressImage(imageFile);
      if (compressedBytes == null) return null;
      return "base64:${base64Encode(compressedBytes)}";
    } catch (e) {
      return null;
    }
  }

  Future<String?> uploadBusinessLogo(File file) async {
     try {
      final compressedBytes = await _compressImage(file);
      if (compressedBytes == null) return null;
      return "base64:${base64Encode(compressedBytes)}"; 
    } catch (e) {
      return null;
    }
  }

  Future<void> syncProfile(Map<String, dynamic> profileData) async {
    try {
      // 1. Save to active path (License or User) with 2s timeout
      await _profileDoc().set(profileData, SetOptions(merge: true)).timeout(const Duration(seconds: 2));

      // 2. DISCOVERY FIX: Always save a copy to the User path if we are in License mode
      if (activeLicenseKey != 'NONE' && _uid != null) {
        await _firestore.collection('users').doc(_uid).collection('profile').doc('business_info').set({
          'license_key': activeLicenseKey,
          'updated_at': FieldValue.serverTimestamp(),
          'email': profileData['email'],
          'business_name': profileData['business_name'],
        }, SetOptions(merge: true)).timeout(const Duration(seconds: 2));
      }
    } catch (e) {
      debugPrint("⚠️ FIREBASE: syncProfile skipped/error: $e");
    }
  }

  Future<Map<String, dynamic>?> fetchProfile() async {
    try {
      final doc = await _profileDoc().get();
      return doc.data() as Map<String, dynamic>?;
    } catch (e) {
      debugPrint("🔥 FIREBASE: Error fetching profile: $e");
      return null;
    }
  }

  Future<Map<String, dynamic>?> fetchProfileFromUserPath() async {
    try {
      if (_uid == null) return null;
      final doc = await _firestore.collection('users').doc(_uid).collection('profile').doc('business_info').get();
      return doc.data();
    } catch (e) {
      debugPrint("🔥 FIREBASE: Error fetching profile from user path: $e");
      return null;
    }
  }

  Future<bool> syncTransaction(TransactionModel tx) async {
    try {
      final docKey = (tx.transactionUuid.isNotEmpty)
          ? tx.transactionUuid
          : (tx.id?.toString() ?? "TX_${tx.date.millisecondsSinceEpoch}");
      final txMap = tx.toMap();

      if (_isLicenseValid) {
        final licenseRef = _firestore.collection('licenses').doc(activeLicenseKey);
        final txDocRef = licenseRef.collection('transactions').doc(docKey);
        final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
        final statsRef = licenseRef.collection('daily_stats').doc(today);

        // STAGE 1: Build Document References for Reads
        final List<Map<String, dynamic>> movementsToProcess = [];

        for (var snapshot in tx.itemSnapshots) {
          if (snapshot.id <= 0) continue;
          final double delta = (tx.type == 'sale' || tx.type == 'income')
              ? -snapshot.qty
              : (tx.type == 'purchase' ? snapshot.qty : 0.0);
          if (delta == 0) continue;

          final itemRef = licenseRef.collection('items').doc(snapshot.id.toString());
          final movementRef = itemRef.collection('movements').doc(snapshot.movementUuid);

          movementsToProcess.add({
            'itemRef': itemRef,
            'movementRef': movementRef,
            'snapshot': snapshot,
            'delta': delta,
          });
        }

        // STAGE 2: Execute Firestore Transaction (Reads FIRST, then Writes)
        await _firestore.runTransaction((transaction) async {
          // Read transaction doc
          final txDoc = await transaction.get(txDocRef);

          // Read movement docs
          final List<bool> movementExists = [];
          for (var item in movementsToProcess) {
            final mDoc = await transaction.get(item['movementRef'] as DocumentReference);
            movementExists.add(mDoc.exists);
          }

          // STAGE 3: Idempotent Validation & Writes
          // Set Transaction Document
          transaction.set(txDocRef, txMap, SetOptions(merge: true));

          // Increment daily stats & license tx count ONLY if transaction doc is new
          if (!txDoc.exists) {
            transaction.update(licenseRef, {
              'tx_count': FieldValue.increment(1),
              'last_activity': FieldValue.serverTimestamp(),
            });

            transaction.set(statsRef, {
              'count': FieldValue.increment(1),
              'date': today,
              'updated_at': FieldValue.serverTimestamp(),
            }, SetOptions(merge: true));
          }

          // Process Item Stock & Movement Logs
          for (int i = 0; i < movementsToProcess.length; i++) {
            final item = movementsToProcess[i];
            final bool alreadyApplied = movementExists[i];

            if (!alreadyApplied) {
              final DocumentReference mRef = item['movementRef'];
              final DocumentReference iRef = item['itemRef'];
              final snapshot = item['snapshot'] as TransactionItemSnapshot;
              final double delta = item['delta'];

              transaction.set(mRef, {
                'movement_uuid': snapshot.movementUuid,
                'transaction_uuid': docKey,
                'item_id': snapshot.id,
                'movement_type': tx.type == 'sale' ? 'SALE_DEDUCT' : 'PURCHASE_ADD',
                'delta': delta,
                'created_at': FieldValue.serverTimestamp(),
                'source_device_id': tx.deviceId,
              });

              transaction.update(iRef, {
                'current_stock': FieldValue.increment(delta),
                'updated_at': FieldValue.serverTimestamp(),
              });
            } else {
              debugPrint("⚠️ CLOUD IDEMPOTENCY: Movement ${item['snapshot'].movementUuid} already applied in Cloud. Skipping stock increment!");
            }
          }
        });
      } else {
        await _collection('transactions').doc(docKey).set(
          txMap,
          SetOptions(merge: true),
        );
      }
      return true;
    } catch (e) {
      debugPrint("Transaction Sync/Increment Error: $e");
      return false;
    }
  }

  // --- Deep Scan Helpers for Data Recovery ---
  
  /// Performs a deep scan across all possible data paths for a collection.
  /// This ensures that data from User paths, License paths, and Root paths are merged.
  Future<List<Map<String, dynamic>>> _deepScanDocs(String collectionName, {DateTime? since}) async {
    final String currentLicense = activeLicenseKey;
    final String? currentUid = _uid;
    
    debugPrint("🔍 FIREBASE: Starting Deep Scan for '$collectionName'...");
    
    // 1. Define paths to scan
    List<CollectionReference> pathsToScan = [];
    
    // Path A: License Path (Primary)
    if (_isLicenseValid) {
      pathsToScan.add(_firestore.collection('licenses').doc(currentLicense).collection(collectionName));
    }
    
    // Path B: User Path (Most common fallback)
    if (currentUid != null) {
      pathsToScan.add(_firestore.collection('users').doc(currentUid).collection(collectionName));
    }
    
    // Path C: Root Path (Legacy fallback)
    pathsToScan.add(_firestore.collection(collectionName));

    // 2. Execute fetches in parallel with robust query fallback
    final snapshots = await Future.wait(pathsToScan.map((col) async {
      try {
        if (since != null) {
          try {
            final snap = await col.where('updated_at', isGreaterThan: since.toIso8601String()).get();
            if (snap.docs.isNotEmpty) return snap;
          } catch (_) {}
        }
        return await col.get();
      } catch (e) {
        debugPrint("⚠️ FIREBASE Scan Skip [${col.path}]: $e");
        return null;
      }
    }));

    // 3. Merge results by ID (De-duplicate)
    Map<String, Map<String, dynamic>> mergedData = {};
    
    for (var snap in snapshots) {
      if (snap != null && snap.docs.isNotEmpty) {
        debugPrint("✅ FIREBASE: Found ${snap.docs.length} docs in ${snap.docs.first.reference.parent.path}");
        for (var doc in snap.docs) {
          final data = doc.data() as Map<String, dynamic>;
          // Ensure 'id' field is present and correct
          final id = data['id']?.toString() ?? doc.id;
          
          // Use document ID as key to prevent duplicates
          // If we have duplicates, the first one encountered (usually License path) wins
          if (!mergedData.containsKey(id)) {
             if (data['id'] == null) data['id'] = int.tryParse(doc.id) ?? doc.id.hashCode;
             mergedData[id] = data;
          }
        }
      }
    }
    
    debugPrint("📦 FIREBASE: Deep Scan for '$collectionName' finished. Total Unique Docs: ${mergedData.length}");
    return mergedData.values.toList();
  }

  // --- Real-time Streams for Central Sync Engine ---
  Stream<QuerySnapshot> getCollectionStream(String collectionName) {
    try {
      return _collection(collectionName).snapshots();
    } catch (e) {
      debugPrint("Error getting collection stream [$collectionName]: $e");
      return const Stream.empty();
    }
  }

  // --- Fetch Methods for masterRestoreFromCloud ---
  Future<List<CategoryModel>> fetchAllCategories({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('categories', since: since);
    return rawDocs.map((data) => CategoryModel.fromMap(data)).toList();
  }

  Future<List<ItemModel>> fetchAllItems({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('items', since: since);
    return rawDocs.map((data) => ItemModel.fromMap(data)).toList();
  }

  Future<List<TransactionModel>> fetchAllTransactions({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('transactions', since: since);
    return rawDocs.map((data) => TransactionModel.fromMap(data)).toList();
  }

  Future<List<StaffModel>> fetchAllStaff({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('staff', since: since);
    return rawDocs.map((data) => StaffModel.fromMap(data)).toList();
  }

  Future<List<SupplierModel>> fetchAllSuppliers({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('suppliers', since: since);
    return rawDocs.map((data) => SupplierModel.fromMap(data)).toList();
  }

  Future<List<PurchaseReminderModel>> fetchAllPurchaseReminders({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('purchase_reminders', since: since);
    return rawDocs.map((data) => PurchaseReminderModel.fromMap(data)).toList();
  }

  Future<List<RecipeModel>> fetchAllRecipes({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('recipes', since: since);
    return rawDocs.map((data) => RecipeModel.fromMap(data)).toList();
  }

  Future<List<Map<String, dynamic>>> fetchAllUnits({DateTime? since}) async {
    return await _deepScanDocs('units', since: since);
  }

  // --- Sync Single Methods ---
  Future<void> syncItem(ItemModel item) async => await _collection('items').doc(item.id?.toString()).set(item.toMap(), SetOptions(merge: true));
  Future<void> syncCategory(CategoryModel category) async => await _collection('categories').doc(category.id?.toString()).set(category.toMap(), SetOptions(merge: true));
  Future<void> syncStaffAdvance(StaffAdvanceModel advance) async => await _collection('staff_advance').doc(advance.id?.toString()).set(advance.toMap(), SetOptions(merge: true));
  Future<void> syncStaffLeave(StaffLeaveModel leave) async => await _collection('staff_leave').doc(leave.id?.toString()).set(leave.toMap(), SetOptions(merge: true));

  Future<List<StaffAdvanceModel>> fetchAllStaffAdvances({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('staff_advance', since: since);
    return rawDocs.map((data) => StaffAdvanceModel.fromMap(data)).toList();
  }

  Future<List<StaffLeaveModel>> fetchAllStaffLeaves({DateTime? since}) async {
    final rawDocs = await _deepScanDocs('staff_leave', since: since);
    return rawDocs.map((data) => StaffLeaveModel.fromMap(data)).toList();
  }
  Future<void> syncSupplier(SupplierModel supplier) async => await _collection('suppliers').doc(supplier.id?.toString()).set(supplier.toMap(), SetOptions(merge: true));
  Future<void> syncPurchaseReminder(PurchaseReminderModel reminder) async => await _collection('purchase_reminders').doc(reminder.id?.toString()).set(reminder.toMap(), SetOptions(merge: true));
  Future<void> syncRecipe(RecipeModel recipe) async => await _collection('recipes').doc(recipe.id?.toString()).set(recipe.toMap(), SetOptions(merge: true));
  Future<void> syncUnit(Map<String, dynamic> unit) async => await _collection('units').doc(unit['id']?.toString() ?? unit['name']).set(unit, SetOptions(merge: true));

  // --- Delete Methods ---
  Future<void> deleteTransaction(int id) async => await _collection('transactions').doc(id.toString()).delete();
  Future<void> deleteItem(int id) async => await _collection('items').doc(id.toString()).delete();
  Future<void> deleteCategory(int id) async => await _collection('categories').doc(id.toString()).delete();
  Future<void> deleteStaff(int id) async => await _collection('staff').doc(id.toString()).delete();
  Future<void> deleteStaffAdvance(int id) async => await _collection('staff_advance').doc(id.toString()).delete();
  Future<void> deleteStaffLeave(int id) async => await _collection('staff_leave').doc(id.toString()).delete();
  Future<void> deleteSupplier(int id) async => await _collection('suppliers').doc(id.toString()).delete();
  Future<void> deletePurchaseReminder(int id) async => await _collection('purchase_reminders').doc(id.toString()).delete();
  Future<void> deleteRecipe(int id) async => await _collection('recipes').doc(id.toString()).delete();

  Future<void> deleteRecipesByProductId(int productId) async {
    final snap = await _collection('recipes').where('product_id', isEqualTo: productId).get();
    final batch = _firestore.batch();
    for (var doc in snap.docs) {
      batch.delete(doc.reference);
    }
    await batch.commit();
  }

  Future<void> deleteStaffAdvancesByStaffId(int staffId) async {
    final snap = await _collection('staff_advance').where('staff_id', isEqualTo: staffId).get();
    final batch = _firestore.batch();
    for (var doc in snap.docs) {
      batch.delete(doc.reference);
    }
    await batch.commit();
  }

  Future<void> deleteStaffLeavesByStaffId(int staffId) async {
    final snap = await _collection('staff_leave').where('staff_id', isEqualTo: staffId).get();
    final batch = _firestore.batch();
    for (var doc in snap.docs) {
      batch.delete(doc.reference);
    }
    await batch.commit();
  }

  // --- Fetch All Data for SyncProvider Restore ---
  Future<Map<String, dynamic>> fetchAllUserData() async {
    final String currentLicense = activeLicenseKey;
    debugPrint("☁️ FIREBASE: Starting full data fetch. Active License: $currentLicense");

    // Helper to safely execute a fetch future
    Future<T> safeFetch<T>(Future<T> future, String label, T defaultValue) async {
      try {
        final result = await future;
        return result;
      } catch (e) {
        debugPrint("🔥 FIREBASE ERROR [Fetching $label]: $e");
        return defaultValue;
      }
    }

    // 1. Try deep scanning across current locations
    List<ItemModel> items = await safeFetch(fetchAllItems(), "items", <ItemModel>[]);
    
    // 2. Fetch all other data using merged deep scans
    final results = await Future.wait([
      safeFetch(fetchAllTransactions(), "transactions", <TransactionModel>[]),
      safeFetch(fetchAllCategories(), "categories", <CategoryModel>[]),
      safeFetch(fetchAllStaff(), "staff", <StaffModel>[]),
      safeFetch(fetchAllSuppliers(), "suppliers", <SupplierModel>[]),
      safeFetch(fetchAllUnits(), "units", <Map<String, dynamic>>[]),
      safeFetch(fetchAllPurchaseReminders(), "purchase_reminders", <PurchaseReminderModel>[]),
      safeFetch(fetchAllRecipes(), "recipes", <RecipeModel>[]),
      safeFetch(fetchAllStaffAdvances(), "staff_advances", <StaffAdvanceModel>[]),
      safeFetch(fetchAllStaffLeaves(), "staff_leaves", <StaffLeaveModel>[]),
      safeFetch(_profileDoc().get(), "profile_snapshot", null),
    ]);

    return {
      'transactions': results[0],
      'items': items,
      'categories': results[1],
      'staff': results[2],
      'suppliers': results[3],
      'units': results[4],
      'purchase_reminders': results[5],
      'recipes': results[6],
      'staff_advances': results[7],
      'staff_leaves': results[8],
      'profile': results[9] != null ? (results[9] as DocumentSnapshot).data() : null,
    };
  }

  // Compatibility
  Future<void> syncStaff(StaffModel staff) async => await _collection('staff').doc(staff.id?.toString()).set(staff.toMap());

  // --- Analytics for Admin ---
  Future<Map<String, int>> getLicenseStats(String licenseKey) async {
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);
    final weekAgo = now.subtract(const Duration(days: 7));
    final monthAgo = now.subtract(const Duration(days: 30));

    final statsSnap = await _firestore
        .collection('licenses')
        .doc(licenseKey)
        .collection('daily_stats')
        .get();

    int today = 0;
    int week = 0;
    int month = 0;

    for (var doc in statsSnap.docs) {
      final dateStr = doc.id;
      final data = doc.data();
      final count = (data['count'] ?? 0) as int;

      try {
        final date = DateFormat('yyyy-MM-dd').parse(dateStr);
        if (dateStr == todayStr) today = count;
        if (date.isAfter(weekAgo) || dateStr == todayStr) week += count;
        if (date.isAfter(monthAgo) || dateStr == todayStr) month += count;
      } catch (e) {
        debugPrint("Date parse error: $e");
      }
    }

    // Also fetch the grand total from the license doc itself
    final licenseDoc = await _firestore.collection('licenses').doc(licenseKey).get();
    int total = (licenseDoc.data()?['tx_count'] ?? 0) as int;

    return {
      'today': today,
      'week': week,
      'month': month,
      'total': total,
    };
  }

  // --- Fix: Recalculate stats from actual transaction documents ---
  Future<int> recalculateLicenseStats(String licenseKeyOrId) async {
    debugPrint("Recalc: Starting for $licenseKeyOrId");

    DocumentReference? licenseRef;

    // 1. Find the correct License Document Reference
    final docById = await _firestore.collection('licenses').doc(licenseKeyOrId).get();
    if (docById.exists) {
      licenseRef = docById.reference;
    } else {
      final query = await _firestore.collection('licenses').where('licenseKey', isEqualTo: licenseKeyOrId).limit(1).get();
      if (query.docs.isNotEmpty) {
        licenseRef = query.docs.first.reference;
      }
    }

    if (licenseRef == null) {
      debugPrint("Recalc: License doc not found for $licenseKeyOrId");
      return 0;
    }

    final realId = licenseRef.id;

    // 2. Fetch Transactions from multiple possible locations
    // Location A: licenses/{id}/transactions (Preferred)
    var txSnap = await licenseRef.collection('transactions').get();
    debugPrint("Recalc: Path A (licenses/$realId/transactions) found ${txSnap.docs.length}");

    // Location B: users/{uid}/transactions (Legacy/Fallback)
    if (txSnap.docs.isEmpty) {
      final licDoc = await licenseRef.get();
      final licData = licDoc.data() as Map<String, dynamic>?;
      final uid = licData?['uid'] ?? licData?['owner_id'] ?? licData?['activatedBy'] ?? licData?['activated_by'];

      if (uid != null) {
        debugPrint("Recalc: Trying Fallback Path for UID: $uid");
        txSnap = await _firestore.collection('users').doc(uid).collection('transactions').get();
        debugPrint("Recalc: Path B (users/$uid/transactions) found ${txSnap.docs.length}");
      }
    }

    int totalCount = txSnap.docs.length;
    if (totalCount == 0) return 0;

    // 3. Aggregate stats by date
    Map<String, int> dailyCounts = {};
    for (var doc in txSnap.docs) {
      final data = doc.data();
      String? dateStr;

      final d = data['date'] ?? data['created_at'] ?? data['updated_at'];
      if (d is Timestamp) {
        dateStr = DateFormat('yyyy-MM-dd').format(d.toDate());
      } else if (d != null) {
        // Handle ISO strings or simple date strings
        dateStr = d.toString().split('T')[0].split(' ')[0];
      }

      if (dateStr != null && dateStr.length >= 10) {
        final key = dateStr.substring(0, 10);
        dailyCounts[key] = (dailyCounts[key] ?? 0) + 1;
      }
    }

    // 4. Update Firestore in a Batch
    final batch = _firestore.batch();

    // Update main license document
    batch.update(licenseRef, {
      'tx_count': totalCount,
      'last_recalc_at': FieldValue.serverTimestamp(),
    });

    // Update daily stats breakdown
    for (var entry in dailyCounts.entries) {
      final statsRef = licenseRef.collection('daily_stats').doc(entry.key);
      batch.set(statsRef, {
        'count': entry.value,
        'date': entry.key,
        'updated_at': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }

    await batch.commit();
    debugPrint("Recalc: Successfully updated stats for $totalCount transactions.");
    return totalCount;
  }
}
