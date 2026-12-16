import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:path/path.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:apna_hisaab/models/transaction_model.dart';
import 'package:apna_hisaab/models/item_model.dart';
import 'package:apna_hisaab/models/supplier_model.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/models/category_model.dart';
import 'package:apna_hisaab/models/purchase_reminder_model.dart';
import 'package:apna_hisaab/models/activity_log_model.dart';

import 'package:apna_hisaab/services/firebase_service.dart' as app_fs;

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;
  static String? _currentUserId;

  DatabaseHelper._init();

  static void resetDatabase() {
    debugPrint("🔄 DB: Resetting database singleton...");
    _database = null;
    _currentUserId = null;
  }

  Future<Database> get database async {
    final user = FirebaseAuth.instance.currentUser;
    final String userId = user?.uid ?? "GUEST";
    final String licenseId = app_fs.FirebaseService.activeLicenseKey;

    if (_currentUserId != userId) {
      await closeDatabase();
      _currentUserId = userId;
      
      final dbPath = await getDatabasesPath();
      final newPath = join(dbPath, 'food_cart_$userId.db');

      // 🔄 AUTO-MIGRATION: Look for the most relevant existing database to adopt
      if (!await File(newPath).exists()) {
        final oldPartitionedPath = join(dbPath, 'food_cart_${userId}_$licenseId.db');
        final offlinePath = join(dbPath, 'food_cart_${userId}_NONE.db');
        
        String? sourcePath;
        if (await File(oldPartitionedPath).exists()) {
          sourcePath = oldPartitionedPath;
        } else if (await File(offlinePath).exists()) {
          sourcePath = offlinePath;
        } else {
          // Deep Search for any other partitioned DB for this user
          try {
            final dir = Directory(dbPath);
            final files = dir.listSync();
            for (var file in files) {
              if (file.path.contains('food_cart_$userId') && file.path.endsWith('.db')) {
                sourcePath = file.path;
                break; 
              }
            }
          } catch (_) {}
        }

        if (sourcePath != null) {
          debugPrint("🚚 DB_MIGRATION: Adopting existing DB from $sourcePath");
          await File(sourcePath).copy(newPath);
        }
      }

      debugPrint("📂 DB: Opening Unified DB -> food_cart_$userId.db");
      _database = await _initDB('food_cart_$userId.db');
    }

    if (_database != null) return _database!;
    _database = await _initDB('food_cart_$userId.db');
    return _database!;
  }

  Future<void> closeDatabase() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    if (Platform.isWindows || Platform.isLinux) {
      return await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 42,
          onCreate: _createDB,
          onUpgrade: (db, oldVersion, newVersion) async {
            debugPrint("MIGRATION: Upgrading from $oldVersion to $newVersion");
            await _onUpgrade(db, oldVersion, newVersion);
          },
        ),
      );
    }

    return await openDatabase(
      path, 
      version: 42,
      onCreate: _createDB, 
      onUpgrade: (db, oldVersion, newVersion) async {
        debugPrint("MIGRATION: Upgrading from $oldVersion to $newVersion");
        await _onUpgrade(db, oldVersion, newVersion);
      }
    );
  }

  Future<void> _ensureTableColumn(Database db, String tableName, String columnName, String columnType) async {
    try {
      var tableInfo = await db.rawQuery('PRAGMA table_info($tableName)');
      var columns = tableInfo.map((row) => row['name']).toList();
      if (!columns.contains(columnName)) {
        debugPrint("MIGRATION: Adding column $columnName to $tableName");
        await db.execute('ALTER TABLE $tableName ADD COLUMN $columnName $columnType');
      }
    } catch (e) {
      debugPrint("MIGRATION ERROR: Could not add $columnName to $tableName: $e");
    }
  }

  // Helper to ensure license_id exists in all tables
  Future<void> _addLicenseIdToTables(Database db) async {
    final tables = [
      'transactions', 'items', 'suppliers', 'staff', 
      'categories', 'units', 'purchase_reminders', 'recipes',
      'staff_advance', 'staff_leave'
    ];
    for (var table in tables) {
      await _ensureTableColumn(db, table, 'license_id', 'TEXT DEFAULT "NONE"');
    }
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 42) {
      await _ensureTableColumn(db, 'transactions', 'transaction_uuid', 'TEXT');
      await _ensureTableColumn(db, 'transactions', 'device_id', 'TEXT DEFAULT "DEV_LOCAL"');
      await _createStockMovementLedgerTable(db);

      // Backfill transaction_uuid for legacy transactions deterministically
      try {
        await db.execute('''
          UPDATE transactions 
          SET transaction_uuid = 'tx_legacy_' || COALESCE(license_id, 'DEV') || '_' || id || '_' || replace(replace(replace(date, '-', ''), 'T', ''), ':', '')
          WHERE transaction_uuid IS NULL OR transaction_uuid = ''
        ''');
      } catch (e) {
        debugPrint("MIGRATION v42 BACKFILL WARNING: $e");
      }
    }
    if (oldVersion < 41) {
      await _createSyncOutboxTable(db);
    }
    if (oldVersion < 40) {
      await _addLicenseIdToTables(db);
    }

    debugPrint("DEBUG: Running migration from $oldVersion to $newVersion");
    
    // Self-healing migration for version 39
    if (oldVersion < 39) {
      final tables = [
        'items', 'transactions', 'categories', 'staff', 'suppliers', 
        'units', 'purchase_reminders', 'recipes', 'staff_advance', 'staff_leave'
      ];

      for (var table in tables) {
        await _ensureTableColumn(db, table, 'is_synced', 'INTEGER DEFAULT 0');
        await _ensureTableColumn(db, table, 'updated_at', 'TEXT');
        
        // Add soft delete columns to relevant tables
        if (table != 'recipes' && table != 'staff_advance' && table != 'staff_leave') {
          await _ensureTableColumn(db, table, 'is_deleted', 'INTEGER DEFAULT 0');
          await _ensureTableColumn(db, table, 'deleted_at', 'TEXT');
        }
      }

      // Additional specific columns that might be missing
      await _ensureTableColumn(db, 'items', 'purchase_price', 'REAL');
      await _ensureTableColumn(db, 'items', 'transport_cost', 'REAL');
      await _ensureTableColumn(db, 'items', 'linked_item_ids', 'TEXT');
      await _ensureTableColumn(db, 'items', 'linked_category_ids', 'TEXT');
      await _ensureTableColumn(db, 'items', 'icon', 'TEXT');
      
      await _ensureTableColumn(db, 'transactions', 'cash_amount', 'REAL DEFAULT 0');
      await _ensureTableColumn(db, 'transactions', 'upi_amount', 'REAL DEFAULT 0');
      await _ensureTableColumn(db, 'transactions', 'customer_contact', 'TEXT DEFAULT ""');
      await _ensureTableColumn(db, 'transactions', 'status', 'TEXT DEFAULT "completed"');

      await _ensureTableColumn(db, 'categories', 'display_order', 'INTEGER DEFAULT 0');
      await _ensureTableColumn(db, 'categories', 'use_category_stock', 'INTEGER DEFAULT 0');
      await _ensureTableColumn(db, 'categories', 'stock_qty', 'REAL DEFAULT 0');
      await _ensureTableColumn(db, 'categories', 'low_stock_limit', 'REAL DEFAULT 10');

      await _ensureTableColumn(db, 'staff', 'role', 'TEXT DEFAULT "Staff"');
      await _ensureTableColumn(db, 'staff', 'is_login_enabled', 'INTEGER DEFAULT 0');
      await _ensureTableColumn(db, 'staff', 'staff_code', 'TEXT DEFAULT ""');
      await _ensureTableColumn(db, 'staff', 'login_pin', 'TEXT DEFAULT ""');
      await _ensureTableColumn(db, 'staff', 'permissions', 'TEXT DEFAULT "{\\"can_sale\\":true,\\"can_stock\\":false,\\"can_reports\\":false}"');
      await _ensureTableColumn(db, 'staff', 'shift_info', 'TEXT DEFAULT "8h (9 AM - 5 PM)"');
      await _ensureTableColumn(db, 'staff', 'shift_history', 'TEXT DEFAULT "[]"');
      
      await _ensureTableColumn(db, 'staff_advance', 'status', 'TEXT DEFAULT "pending"');
    }

    if (oldVersion < 19) {
      try { await db.execute('ALTER TABLE categories ADD COLUMN display_order INTEGER DEFAULT 0'); } catch(_) {}
    }
    if (oldVersion < 20) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS units (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          name TEXT,
          is_synced INTEGER DEFAULT 0
        )
      ''');
    }
    if (oldVersion < 21) {
      try { await db.execute('ALTER TABLE categories ADD COLUMN use_category_stock INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE categories ADD COLUMN stock_qty REAL DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE categories ADD COLUMN low_stock_limit REAL DEFAULT 10'); } catch(_) {}
    }
    if (oldVersion < 22) {
      try { await db.execute('ALTER TABLE items ADD COLUMN icon TEXT'); } catch(_) {}
    }
    if (oldVersion < 23) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS purchase_reminders (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          item_id INTEGER,
          item_name TEXT,
          category TEXT,
          quantity REAL,
          expected_price REAL,
          note TEXT,
          priority TEXT,
          due_date TEXT,
          status TEXT,
          is_synced INTEGER DEFAULT 0
        )
      ''');
    }
    if (oldVersion < 24) {
      try { await db.execute('ALTER TABLE staff ADD COLUMN image_path TEXT'); } catch(_) {}
      await db.execute('''
        CREATE TABLE IF NOT EXISTS staff_advance (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          staff_id INTEGER,
          amount REAL,
          date TEXT,
          is_synced INTEGER DEFAULT 0
        )
      ''');
    }
    if (oldVersion < 25) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS staff_leave (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          staff_id INTEGER,
          date TEXT,
          type REAL,
          is_synced INTEGER DEFAULT 0
        )
      ''');
    }
    if (oldVersion < 26) {
      try {
        await db.execute('ALTER TABLE staff ADD COLUMN role TEXT DEFAULT "Staff"');
      } catch (e) {
        debugPrint("Error adding role column: $e");
      }
    }
    if (oldVersion < 27) {
      try { await db.execute('ALTER TABLE items ADD COLUMN is_deleted INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE items ADD COLUMN deleted_at TEXT'); } catch(_) {}
      try { await db.execute('ALTER TABLE categories ADD COLUMN is_deleted INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE categories ADD COLUMN deleted_at TEXT'); } catch(_) {}
      try { await db.execute('ALTER TABLE staff ADD COLUMN is_deleted INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE staff ADD COLUMN deleted_at TEXT'); } catch(_) {}
    }
    if (oldVersion < 28) {
      try { await db.execute('ALTER TABLE items ADD COLUMN purchase_price REAL'); } catch(_) {}
      try { await db.execute('ALTER TABLE items ADD COLUMN transport_cost REAL'); } catch(_) {}
    }
    if (oldVersion < 29) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS recipes (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          product_id INTEGER,
          material_id INTEGER,
          quantity REAL,
          is_synced INTEGER DEFAULT 0
        )
      ''');
    }
    if (oldVersion < 30) {
      // Handled by the check at the start of _onUpgrade
    }
    if (oldVersion < 37) {
      try { await db.execute('ALTER TABLE suppliers ADD COLUMN is_deleted INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE suppliers ADD COLUMN deleted_at TEXT'); } catch(_) {}
      try { await db.execute('ALTER TABLE units ADD COLUMN is_deleted INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE units ADD COLUMN deleted_at TEXT'); } catch(_) {}
    }
    if (oldVersion < 35) {
      try { await db.execute('ALTER TABLE staff_advance ADD COLUMN status TEXT DEFAULT "pending"'); } catch(_) {}
    }
    if (oldVersion < 36) {
      try { await db.execute('ALTER TABLE staff ADD COLUMN is_login_enabled INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE staff ADD COLUMN staff_code TEXT DEFAULT ""'); } catch(_) {}
      try { await db.execute('ALTER TABLE staff ADD COLUMN login_pin TEXT DEFAULT ""'); } catch(_) {}
      try { await db.execute('ALTER TABLE staff ADD COLUMN permissions TEXT DEFAULT "{\\"can_sale\\":true,\\"can_stock\\":false,\\"can_reports\\":false}"'); } catch(_) {}
    }
    if (oldVersion < 38) {
      try { await db.execute('ALTER TABLE purchase_reminders ADD COLUMN is_deleted INTEGER DEFAULT 0'); } catch(_) {}
      try { await db.execute('ALTER TABLE purchase_reminders ADD COLUMN deleted_at TEXT'); } catch(_) {}
    }
  }

  Future _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE transactions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_id INTEGER,
        type TEXT,
        category TEXT,
        description TEXT,
        amount REAL,
        paid_amount REAL DEFAULT 0,
        quantity REAL,
        unit TEXT,
        rate REAL,
        payment_mode TEXT,
        date TEXT,
        is_synced INTEGER DEFAULT 0,
        cash_amount REAL DEFAULT 0,
        upi_amount REAL DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT,
        customer_contact TEXT DEFAULT "",
        status TEXT DEFAULT "completed",
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        category TEXT,
        unit TEXT,
        min_stock REAL,
        current_stock REAL,
        price REAL,
        half_price REAL,
        full_unit TEXT,
        half_unit TEXT,
        full_qty REAL,
        half_qty REAL,
        item_type TEXT DEFAULT "selling",
        is_synced INTEGER DEFAULT 0,
        low_stock_alert INTEGER DEFAULT 1,
        icon TEXT,
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT,
        purchase_price REAL,
        transport_cost REAL,
        linked_item_ids TEXT,
        linked_category_ids TEXT,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE suppliers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        contact TEXT,
        items_supplied TEXT,
        notes TEXT,
        is_synced INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE staff (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        role TEXT DEFAULT "Staff",
        monthly_salary REAL,
        advance REAL DEFAULT 0,
        join_date TEXT,
        contact TEXT,
        total_leaves REAL DEFAULT 0,
        image_path TEXT,
        image_url TEXT,
        is_synced INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE staff_advance (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        staff_id INTEGER,
        amount REAL,
        date TEXT,
        status TEXT DEFAULT "pending",
        is_synced INTEGER DEFAULT 0,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE staff_leave (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        staff_id INTEGER,
        date TEXT,
        type REAL,
        is_synced INTEGER DEFAULT 0,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE categories (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        icon_name TEXT,
        type TEXT DEFAULT "selling",
        is_synced INTEGER DEFAULT 0,
        display_order INTEGER DEFAULT 0,
        use_category_stock INTEGER DEFAULT 0,
        stock_qty REAL DEFAULT 0,
        low_stock_limit REAL DEFAULT 10,
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE units (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT,
        is_synced INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE purchase_reminders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        item_id INTEGER,
        item_name TEXT,
        category TEXT,
        quantity REAL,
        expected_price REAL,
        note TEXT,
        priority TEXT,
        due_date TEXT,
        status TEXT,
        is_synced INTEGER DEFAULT 0,
        is_deleted INTEGER DEFAULT 0,
        deleted_at TEXT,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await db.execute('''
      CREATE TABLE recipes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        product_id INTEGER,
        material_id INTEGER,
        quantity REAL,
        is_synced INTEGER DEFAULT 0,
        updated_at TEXT,
        license_id TEXT DEFAULT "NONE"
      )
    ''');

    await _createSyncOutboxTable(db);
    await _createStockMovementLedgerTable(db);
  }

  Future<void> _createSyncOutboxTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS sync_outbox (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        operation_id TEXT UNIQUE,
        entity_type TEXT,
        entity_id TEXT,
        action TEXT,
        payload TEXT,
        created_at TEXT,
        retry_count INTEGER DEFAULT 0,
        status TEXT DEFAULT 'pending',
        last_error TEXT,
        license_id TEXT DEFAULT 'NONE'
      )
    ''');
  }

  Future<void> _createStockMovementLedgerTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS stock_movement_ledger (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        event_id TEXT UNIQUE NOT NULL,
        transaction_uuid TEXT NOT NULL,
        item_id INTEGER NOT NULL,
        movement_type TEXT NOT NULL,
        quantity_delta REAL NOT NULL,
        created_at TEXT NOT NULL,
        source_device_id TEXT NOT NULL,
        license_id TEXT DEFAULT 'NONE',
        is_cloud_confirmed INTEGER DEFAULT 0
      )
    ''');
  }

  Future<void> clearAllData() async {
    final db = await database;
    debugPrint("🧹 DB: Clearing all tables...");
    await db.transaction((txn) async {
      final tables = [
        'transactions', 'items', 'categories', 'staff', 
        'staff_advance', 'staff_leave', 'suppliers', 
        'units', 'purchase_reminders', 'recipes'
      ];
      for (var table in tables) {
        try {
          await txn.delete(table);
          debugPrint("✅ DB: Cleared table $table");
        } catch (e) {
          debugPrint("⚠️ DB: Failed to clear table $table: $e");
        }
      }
    });
  }

  Future<int> batchInsert(String table, List<Map<String, dynamic>> dataList) async {
    if (dataList.isEmpty) return 0;
    final db = await instance.database;
    debugPrint("📂 DB: Batch Insert into $table [Path: ${db.path}]");

    // Self-healing: Ensure columns exist before batch insert
    final firstEntry = dataList.first;
    for (var columnName in firstEntry.keys) {
      // Basic type inference for column creation
      String columnType = 'TEXT';
      if (firstEntry[columnName] is int) columnType = 'INTEGER DEFAULT 0';
      if (firstEntry[columnName] is double) columnType = 'REAL DEFAULT 0';
      
      await _ensureTableColumn(db, table, columnName, columnType);
    }

    int count = 0;
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (var data in dataList) {
        batch.insert(table, data, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      try {
        final results = await batch.commit(noResult: false);
        count = results.length;
        debugPrint("✅ DB: Batch insert successful for $table ($count/${dataList.length} rows)");
      } catch (e) {
        debugPrint("🔥 DB: Batch insert FAILED for $table: $e");
        rethrow;
      }
    });
    return count;
  }

  /// Single Atomic SQLite Transaction for Transaction Insert, Stock Ledger & Outbox Enqueue
  Future<int> addTransactionAtomicIdempotent(TransactionModel tx) async {
    final db = await database;
    int id = 0;

    await db.transaction((txn) async {
      // 1. Verify existence INSIDE the atomic SQLite transaction
      final existing = await txn.query(
        'transactions',
        where: 'transaction_uuid = ?',
        whereArgs: [tx.transactionUuid],
      );

      if (existing.isNotEmpty) {
        final existingMap = existing.first;
        final double existingAmount = (existingMap['amount'] as num).toDouble();

        final bool isPayloadIdentical =
            (existingAmount - tx.amount).abs() < 0.001 &&
            existingMap['type'] == tx.type &&
            existingMap['category'] == tx.category &&
            existingMap['payment_mode'] == tx.paymentMode;

        if (!isPayloadIdentical) {
          debugPrint("🚨 PAYLOAD CONFLICT: Tx ${tx.transactionUuid} duplicate payload mismatch!");
          await txn.insert('activity_logs', {
            'id': "LOG_${DateTime.now().millisecondsSinceEpoch}",
            'actionType': 'PAYLOAD_CONFLICT_WARNING',
            'category': 'sales',
            'title': 'Conflicting Financial Payload Ignored',
            'description': 'Ignored payload overwrite for Tx ${tx.transactionUuid}',
            'timestamp': DateTime.now().toIso8601String(),
            'staffId': 'SYSTEM',
            'staffName': 'Sync Engine',
            'actorUid': tx.deviceId,
            'actorRole': 'System',
            'deviceName': tx.deviceId,
            'licenseId': tx.licenseId ?? 'NONE',
          });
        }

        // CRITICAL RETURN EARLY: Do NOT update stock, insert ledger, or enqueue outbox!
        id = existingMap['id'] as int;
        return;
      }

      // 2. Perform Insert & Verify Success
      id = await txn.insert('transactions', tx.toMap(), conflictAlgorithm: ConflictAlgorithm.ignore);
      if (id <= 0) {
        throw Exception("SQLite Transaction Insert Failed for ${tx.transactionUuid}");
      }
      tx.id = id;

      // 3. Process Stock Movements & Ledger in SAME Transaction
      for (var snapshot in tx.itemSnapshots) {
        final double delta = (tx.type == 'sale' || tx.type == 'income')
            ? -snapshot.qty
            : (tx.type == 'purchase' ? snapshot.qty : 0.0);
        if (delta == 0) continue;

        // Insert ledger entry first
        final ledgerId = await txn.insert('stock_movement_ledger', {
          'event_id': snapshot.movementUuid,
          'transaction_uuid': tx.transactionUuid,
          'item_id': snapshot.id,
          'movement_type': tx.type == 'sale' ? 'SALE_DEDUCT' : 'PURCHASE_ADD',
          'quantity_delta': delta,
          'created_at': DateTime.now().toIso8601String(),
          'source_device_id': tx.deviceId,
          'license_id': tx.licenseId ?? 'NONE',
          'is_cloud_confirmed': 0,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);

        // Update item stock ONLY after ledger entry is verified
        if (ledgerId > 0 && snapshot.id > 0) {
          await txn.rawUpdate(
            'UPDATE items SET current_stock = current_stock + ? WHERE id = ?',
            [delta, snapshot.id],
          );
        }
      }

      // 4. Enqueue Outbox with STABLE Operation ID in SAME Transaction
      final stableOpId = "OP_TX_${tx.transactionUuid}";
      await txn.rawInsert('''
        INSERT INTO sync_outbox (operation_id, entity_type, entity_id, action, payload, created_at, status, retry_count, license_id)
        VALUES (?, ?, ?, ?, ?, ?, ?, 0, ?)
        ON CONFLICT(operation_id) DO UPDATE SET
          payload = excluded.payload,
          created_at = excluded.created_at
        WHERE status NOT IN ('syncing', 'synced')
      ''', [
        stableOpId,
        'transactions',
        tx.transactionUuid,
        'INSERT',
        jsonEncode(tx.toMap()),
        DateTime.now().toIso8601String(),
        'pending',
        tx.licenseId ?? 'NONE',
      ]);
    });

    return id;
  }

  /// Check if local record has unsynced pending changes
  Future<bool> isRecordUnsyncedLocally(String tableName, dynamic id) async {
    try {
      final db = await database;
      final result = await db.query(
        tableName,
        columns: ['is_synced'],
        where: 'id = ? OR transaction_uuid = ?',
        whereArgs: [id, id.toString()],
        limit: 1,
      );
      if (result.isNotEmpty && result.first['is_synced'] == 0) {
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Reconciles Cloud Stock Snapshot with Pending Unconfirmed Local Stock Movements
  Future<void> reconcileCloudItemStock(int itemId, double cloudStock, Map<String, dynamic> itemData) async {
    final db = await database;
    try {
      final pendingResult = await db.rawQuery('''
        SELECT SUM(quantity_delta) as pending_delta 
        FROM stock_movement_ledger 
        WHERE item_id = ? AND is_cloud_confirmed = 0
      ''', [itemId]);

      final double pendingDelta = (pendingResult.first['pending_delta'] as num?)?.toDouble() ?? 0.0;
      final double effectiveStock = cloudStock + pendingDelta;

      itemData['current_stock'] = effectiveStock;
      itemData['is_synced'] = 1;

      await db.insert(
        'items',
        itemData,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (e) {
      debugPrint("Error reconciling cloud stock: $e");
    }
  }

  /// Implementation of "Last Write Wins" (LWW) for Delta Sync.
  /// Overwrites local data ONLY if cloud's updated_at is newer.
  Future<void> smartMerge(String table, List<Map<String, dynamic>> dataList) async {
    if (dataList.isEmpty) return;
    final db = await instance.database;

    // Self-healing: Ensure columns exist before merge
    final firstEntry = dataList.first;
    for (var columnName in firstEntry.keys) {
      String columnType = 'TEXT';
      if (firstEntry[columnName] is int) columnType = 'INTEGER DEFAULT 0';
      if (firstEntry[columnName] is double) columnType = 'REAL DEFAULT 0';
      
      await _ensureTableColumn(db, table, columnName, columnType);
    }
    
    await db.transaction((txn) async {
      for (var cloudMap in dataList) {
        final id = cloudMap['id'];
        final String? uuid = cloudMap['transaction_uuid']?.toString();

        List<Map<String, dynamic>> localRecords = [];
        if (table == 'transactions' && uuid != null && uuid.isNotEmpty) {
          localRecords = await txn.query(table, where: 'id = ? OR transaction_uuid = ?', whereArgs: [id ?? -1, uuid], limit: 1);
        } else if (id != null) {
          localRecords = await txn.query(table, where: 'id = ?', whereArgs: [id], limit: 1);
        }

        if (localRecords.isEmpty) {
          // New record from cloud
          await txn.insert(table, cloudMap, conflictAlgorithm: ConflictAlgorithm.replace);
        } else {
          final localMap = localRecords.first;
          final localId = localMap['id'];
          final cloudUpdatedAtStr = cloudMap['updated_at']?.toString();
          final localUpdatedAtStr = localMap['updated_at']?.toString();

          if (cloudUpdatedAtStr != null && localUpdatedAtStr != null) {
            final cloudTime = DateTime.tryParse(cloudUpdatedAtStr);
            final localTime = DateTime.tryParse(localUpdatedAtStr);

            if (cloudTime != null && localTime != null) {
              if (cloudTime.isAfter(localTime)) {
                // Cloud is newer -> Update local
                await txn.update(table, cloudMap, where: 'id = ?', whereArgs: [localId]);
              } else if (cloudTime.isAtSameMomentAs(localTime)) {
                if (localMap['is_synced'] == 0) {
                   await txn.update(table, {'is_synced': 1}, where: 'id = ?', whereArgs: [localId]);
                }
              }
            }
          } else {
            await txn.update(table, cloudMap, where: 'id = ?', whereArgs: [localId]);
          }
        }
      }
    });

    if (table == 'transactions') {
      await cleanupDuplicateTransactions();
    }
  }

  /// Self-healing cleanup of duplicate transactions sharing same transaction_uuid or identical pending signature
  Future<void> cleanupDuplicateTransactions() async {
    try {
      final db = await database;
      await db.execute('''
        DELETE FROM transactions 
        WHERE id NOT IN (
          SELECT MAX(id) 
          FROM transactions 
          GROUP BY COALESCE(transaction_uuid, id)
        )
      ''');
      debugPrint("✅ DB: Duplicate transactions cleaned up successfully!");
    } catch (e) {
      debugPrint("Error cleaning up duplicate transactions: $e");
    }
  }

  Future<int> updateSyncStatus(String table, int id, int status) async {
    final db = await instance.database;
    return await db.update(table, {'is_synced': status}, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getUnsyncedData(String table) async {
    final db = await instance.database;
    return await db.query(table, where: 'is_synced = ?', whereArgs: [0]);
  }

  Future<int> insertTransaction(TransactionModel tx) async {
    final db = await instance.database;
    tx.updatedAt = DateTime.now();
    final map = tx.toMap();
    map['license_id'] = app_fs.FirebaseService.activeLicenseKey;
    return await db.insert('transactions', map, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> insertRecipe(int productId, int materialId, double quantity, {int? isSynced}) async {
    final db = await instance.database;
    return await db.insert('recipes', {
      'product_id': productId,
      'material_id': materialId,
      'quantity': quantity,
      'is_synced': isSynced ?? 0,
      'license_id': app_fs.FirebaseService.activeLicenseKey,
    });
  }

  Future<List<Map<String, dynamic>>> getRecipesByProduct(int productId) async {
    final db = await instance.database;
    return await db.query('recipes', where: 'product_id = ?', whereArgs: [productId]);
  }

  Future<int> deleteRecipesByProduct(int productId) async {
    final db = await instance.database;
    return await db.delete('recipes', where: 'product_id = ?', whereArgs: [productId]);
  }
  Future<int> updateTransaction(TransactionModel tx) async {
    final db = await instance.database;
    tx.updatedAt = DateTime.now();
    tx.isSynced = 0;
    return await db.update('transactions', tx.toMap(), where: 'id = ?', whereArgs: [tx.id]);
  }
  Future<int> softDeleteTransaction(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('transactions', {'is_deleted': 1, 'deleted_at': now, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> restoreTransaction(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('transactions', {'is_deleted': 0, 'deleted_at': null, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> permanentDeleteTransaction(int id) async {
    final db = await instance.database;
    return await db.delete('transactions', where: 'id = ?', whereArgs: [id]);
  }
  Future<List<TransactionModel>> getAllTransactions() async {
    final db = await instance.database;
    final licenseId = app_fs.FirebaseService.activeLicenseKey;

    // 🚑 ATTEMPT RESCUE: Automatically tag orphaned records with current license for future syncing
    try {
      await db.execute(
        "UPDATE transactions SET license_id = ?, is_synced = 0 WHERE license_id = '' OR license_id IS NULL OR license_id = 'NONE' OR license_id = 'null'", 
        [licenseId]
      );
    } catch (_) {}

    final result = await db.query('transactions', orderBy: 'date DESC');
    return result.map((json) => TransactionModel.fromMap(json)).toList();
  }
  Future<List<TransactionModel>> getUnsyncedTransactions() async {
    final db = await instance.database;
    final result = await db.query('transactions', where: 'is_synced = ? AND is_deleted = 0', whereArgs: [0]);
    return result.map((json) => TransactionModel.fromMap(json)).toList();
  }
  Future<int> updateTransactionSyncStatus(dynamic id, int status, {String? uuid}) async {
    final db = await instance.database;
    if (uuid != null && uuid.isNotEmpty) {
      return await db.update(
        'transactions',
        {'is_synced': status},
        where: 'id = ? OR transaction_uuid = ?',
        whereArgs: [id, uuid],
      );
    }
    return await updateSyncStatus('transactions', id is int ? id : int.tryParse(id.toString()) ?? 0, status);
  }

  Future<void> markAllExistingTransactionsSynced() async {
    try {
      final db = await instance.database;
      await db.update('transactions', {'is_synced': 1});
      debugPrint("✅ DB: All existing transactions marked as synced!");
    } catch (e) {
      debugPrint("Error marking transactions synced: $e");
    }
  }

  Future<int> insertItem(ItemModel item) async {
    final db = await instance.database;
    try {
      debugPrint("DB: Inserting item: ${item.name} (ID: ${item.id})");
      item.updatedAt = DateTime.now();
      final map = item.toMap();
      map['license_id'] = app_fs.FirebaseService.activeLicenseKey;
      
      // Self-healing for single insert
      for (var col in map.keys) {
         if (col == 'id') continue;
         String type = 'TEXT';
         if (map[col] is int) type = 'INTEGER DEFAULT 0';
         if (map[col] is double) type = 'REAL DEFAULT 0';
         await _ensureTableColumn(db, 'items', col, type);
      }

      return await db.insert('items', map, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (e) {
      debugPrint("DB ERROR: Failed to insert item ${item.name}: $e");
      return -1;
    }
  }
  
  static String lastRestoreError = "";
  static int lastRestoreSuccessCount = 0;
  static int lastRestoreFailCount = 0;

  Future<void> safeRestoreItems(List<Map<String, dynamic>> itemsFromFirebase) async {
    lastRestoreError = "";
    lastRestoreSuccessCount = 0;
    lastRestoreFailCount = 0;

    debugPrint("RESTORE: Starting restore for ${itemsFromFirebase.length} items");
    
    for (var itemMap in itemsFromFirebase) {
      try {
        final item = ItemModel.fromMap(itemMap);
        await insertItem(item);
        lastRestoreSuccessCount++;
      } catch (e) {
        lastRestoreFailCount++;
        lastRestoreError = e.toString();
        debugPrint("FAILED ITEM: $itemMap | ERROR: $e");
      }
    }
    
    debugPrint("RESTORE COMPLETE: Success: $lastRestoreSuccessCount, Fail: $lastRestoreFailCount");
  }
  Future<List<ItemModel>> getAllItems() async {
    final db = await instance.database;
    final licenseId = app_fs.FirebaseService.activeLicenseKey;
    
    // 🚑 ATTEMPT RESCUE: Automatically tag orphaned items
    try {
      await db.execute(
        "UPDATE items SET license_id = ?, is_synced = 0 WHERE license_id = '' OR license_id IS NULL OR license_id = 'NONE' OR license_id = 'null'", 
        [licenseId]
      );
    } catch (_) {}

    final result = await db.query('items');
    return result.map((json) => ItemModel.fromMap(json)).toList();
  }
  Future<int> updateItem(ItemModel item) async {
    final db = await instance.database;
    item.updatedAt = DateTime.now();
    item.isSynced = 0;
    return await db.update('items', item.toMap(), where: 'id = ?', whereArgs: [item.id]);
  }
  Future<int> updateItemStock(int id, double newStock) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('items', {'current_stock': newStock, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> updateCategoryItemsStock(String categoryName, double newStock) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update(
      'items',
      {'current_stock': newStock, 'updated_at': now, 'is_synced': 0},
      where: 'category = ?',
      whereArgs: [categoryName],
    );
  }
  Future<int> softDeleteItem(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('items', {'is_deleted': 1, 'deleted_at': now, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> restoreItem(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('items', {'is_deleted': 0, 'deleted_at': null, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> permanentDeleteItem(int id) async {
    final db = await instance.database;
    return await db.delete('items', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> insertCategory(CategoryModel category) async {
    final db = await instance.database;
    final map = category.toMap();
    map['license_id'] = app_fs.FirebaseService.activeLicenseKey;

    // Self-healing for categories
    for (var col in map.keys) {
      if (col == 'id') continue;
      String type = 'TEXT';
      if (map[col] is int) type = 'INTEGER DEFAULT 0';
      if (map[col] is double) type = 'REAL DEFAULT 0';
      await _ensureTableColumn(db, 'categories', col, type);
    }

    return await db.insert('categories', map, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  Future<List<CategoryModel>> getAllCategories() async {
    final db = await instance.database;
    final licenseId = app_fs.FirebaseService.activeLicenseKey;

    // 🚑 ATTEMPT RESCUE
    try {
      await db.execute(
        "UPDATE categories SET license_id = ?, is_synced = 0 WHERE license_id = '' OR license_id IS NULL OR license_id = 'NONE' OR license_id = 'null'", 
        [licenseId]
      );
    } catch (_) {}

    final result = await db.query('categories', orderBy: 'display_order ASC');
    return result.map((json) => CategoryModel.fromMap(json)).toList();
  }
  Future<int> updateCategory(CategoryModel category) async {
    final db = await instance.database;
    return await db.update('categories', category.toMap(), where: 'id = ?', whereArgs: [category.id]);
  }
  Future<int> updateCategoryStock(int id, double newStock) async {
    final db = await instance.database;
    return await db.update('categories', {'stock_qty': newStock, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> softDeleteCategory(int id) async {
    final db = await instance.database;
    return await db.update('categories', {'is_deleted': 1, 'deleted_at': DateTime.now().toIso8601String(), 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> restoreCategory(int id) async {
    final db = await instance.database;
    return await db.update('categories', {'is_deleted': 0, 'deleted_at': null, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> permanentDeleteCategory(int id) async {
    final db = await instance.database;
    return await db.delete('categories', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> insertStaff(StaffModel staff) async {
    final db = await instance.database;
    final map = staff.toMap();
    map['license_id'] = app_fs.FirebaseService.activeLicenseKey;
    
    // Self-healing for staff
    for (var col in map.keys) {
      if (col == 'id') continue;
      String type = 'TEXT';
      if (map[col] is int) type = 'INTEGER DEFAULT 0';
      if (map[col] is double) type = 'REAL DEFAULT 0';
      await _ensureTableColumn(db, 'staff', col, type);
    }
    
    return await db.insert('staff', map, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  Future<List<StaffModel>> getAllStaff() async {
    final db = await instance.database;
    final licenseId = app_fs.FirebaseService.activeLicenseKey;

    try {
      await db.execute(
        "UPDATE staff SET license_id = ?, is_synced = 0 WHERE license_id = '' OR license_id IS NULL OR license_id = 'NONE' OR license_id = 'null'", 
        [licenseId]
      );
    } catch (_) {}

    final result = await db.query('staff');
    return result.map((json) => StaffModel.fromMap(json)).toList();
  }
  Future<int> updateStaff(StaffModel staff) async {
    final db = await instance.database;
    return await db.update('staff', staff.toMap(), where: 'id = ?', whereArgs: [staff.id]);
  }
  Future<int> softDeleteStaff(int id) async {
    final db = await instance.database;
    return await db.update('staff', {'is_deleted': 1, 'deleted_at': DateTime.now().toIso8601String(), 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> restoreStaff(int id) async {
    final db = await instance.database;
    return await db.update('staff', {'is_deleted': 0, 'deleted_at': null, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> permanentDeleteStaff(int id) async {
    final db = await instance.database;
    return await db.delete('staff', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> insertSupplier(SupplierModel supplier) async {
    final db = await instance.database;
    final map = supplier.toMap();
    map['license_id'] = app_fs.FirebaseService.activeLicenseKey;
    
    // Self-healing for suppliers
    for (var col in map.keys) {
      if (col == 'id') continue;
      String type = 'TEXT';
      if (map[col] is int) type = 'INTEGER DEFAULT 0';
      if (map[col] is double) type = 'REAL DEFAULT 0';
      await _ensureTableColumn(db, 'suppliers', col, type);
    }

    return await db.insert('suppliers', map, conflictAlgorithm: ConflictAlgorithm.replace);
  }
  Future<List<SupplierModel>> getAllSuppliers() async {
    final db = await instance.database;
    final licenseId = app_fs.FirebaseService.activeLicenseKey;

    try {
      await db.execute(
        "UPDATE suppliers SET license_id = ?, is_synced = 0 WHERE license_id = '' OR license_id IS NULL OR license_id = 'NONE' OR license_id = 'null'", 
        [licenseId]
      );
    } catch (_) {}

    final result = await db.query('suppliers');
    return result.map((json) => SupplierModel.fromMap(json)).toList();
  }
  Future<int> updateSupplier(SupplierModel supplier) async {
    final db = await instance.database;
    return await db.update('suppliers', supplier.toMap(), where: 'id = ?', whereArgs: [supplier.id]);
  }
  Future<int> softDeleteSupplier(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('suppliers', {'is_deleted': 1, 'deleted_at': now, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> restoreSupplier(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('suppliers', {'is_deleted': 0, 'deleted_at': null, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> permanentDeleteSupplier(int id) async {
    final db = await instance.database;
    return await db.delete('suppliers', where: 'id = ?', whereArgs: [id]);
  }

  Future<int> insertUnit(String name, {int? id, int isSynced = 0}) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.insert(
      'units', 
      {
        'id': id,
        'name': name, 
        'is_synced': isSynced,
        'is_deleted': 0,
        'updated_at': now,
        'license_id': app_fs.FirebaseService.activeLicenseKey,
      }, 
      conflictAlgorithm: ConflictAlgorithm.replace
    );
  }

  Future<int> updateUnit(int id, String name) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update(
      'units',
      {
        'name': name,
        'is_synced': 0,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }
  Future<List<Map<String, dynamic>>> getAllUnits() async {
    final db = await instance.database;
    final licenseId = app_fs.FirebaseService.activeLicenseKey;

    try {
      await db.execute(
        "UPDATE units SET license_id = ?, is_synced = 0 WHERE license_id = '' OR license_id IS NULL OR license_id = 'NONE' OR license_id = 'null'", 
        [licenseId]
      );
    } catch (_) {}

    return await db.query('units');
  }
  Future<int> softDeleteUnit(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('units', {'is_deleted': 1, 'deleted_at': now, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> restoreUnit(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('units', {'is_deleted': 0, 'deleted_at': null, 'updated_at': now, 'is_synced': 0}, where: 'id = ?', whereArgs: [id]);
  }
  Future<int> permanentDeleteUnit(int id) async {
    final db = await instance.database;
    return await db.delete('units', where: 'id = ?', whereArgs: [id]);
  }

  // Purchase Reminders
  Future<int> insertPurchaseReminder(PurchaseReminderModel reminder) async {
    final db = await instance.database;
    reminder.updatedAt = DateTime.now();
    reminder.isSynced = 0;
    final map = reminder.toMap();
    map['license_id'] = app_fs.FirebaseService.activeLicenseKey;
    
    // Self-healing for purchase_reminders
    for (var col in map.keys) {
      if (col == 'id') continue;
      String type = 'TEXT';
      if (map[col] is int) type = 'INTEGER DEFAULT 0';
      if (map[col] is double) type = 'REAL DEFAULT 0';
      await _ensureTableColumn(db, 'purchase_reminders', col, type);
    }

    return await db.insert('purchase_reminders', map, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<int> updatePurchaseReminder(PurchaseReminderModel reminder) async {
    final db = await instance.database;
    reminder.updatedAt = DateTime.now();
    reminder.isSynced = 0;
    return await db.update('purchase_reminders', reminder.toMap(), where: 'id = ?', whereArgs: [reminder.id]);
  }

  Future<int> softDeletePurchaseReminder(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('purchase_reminders', {
      'is_deleted': 1, 
      'deleted_at': now, 
      'updated_at': now, 
      'is_synced': 0
    }, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> restorePurchaseReminder(int id) async {
    final db = await instance.database;
    final now = DateTime.now().toIso8601String();
    return await db.update('purchase_reminders', {
      'is_deleted': 0, 
      'deleted_at': null, 
      'updated_at': now, 
      'is_synced': 0
    }, where: 'id = ?', whereArgs: [id]);
  }

  Future<int> permanentDeletePurchaseReminder(int id) async {
    final db = await instance.database;
    return await db.delete('purchase_reminders', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<PurchaseReminderModel>> getAllPurchaseReminders() async {
    final db = await instance.database;
    final licenseId = app_fs.FirebaseService.activeLicenseKey;

    try {
      await db.execute(
        "UPDATE purchase_reminders SET license_id = ?, is_synced = 0 WHERE license_id = '' OR license_id IS NULL OR license_id = 'NONE' OR license_id = 'null'", 
        [licenseId]
      );
    } catch (_) {}

    final result = await db.query('purchase_reminders', where: 'is_deleted = 0', orderBy: 'due_date ASC');
    return result.map((json) => PurchaseReminderModel.fromMap(json)).toList();
  }

  Future<int> insertActivityLog(ActivityLogModel log) async {
    final db = await instance.database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS activity_logs (
          id TEXT PRIMARY KEY,
          action_type TEXT,
          category TEXT,
          title TEXT,
          description TEXT,
          timestamp TEXT,
          staff_id TEXT,
          staff_name TEXT,
          actor_uid TEXT,
          actor_role TEXT,
          device_name TEXT,
          target_id TEXT,
          amount REAL,
          payment_mode TEXT,
          old_values TEXT,
          new_values TEXT,
          reason TEXT,
          result TEXT,
          is_synced INTEGER DEFAULT 0,
          license_id TEXT DEFAULT "NONE"
        )
      ''');
    } catch (_) {}
    return await db.insert('activity_logs', log.toSqlMap(), conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<List<ActivityLogModel>> getActivityLogs({
    int limit = 50,
    int offset = 0,
    String? staffId,
    String? category,
    String? actionType,
    DateTime? startDate,
    DateTime? endDate,
    String? searchQuery,
  }) async {
    final db = await instance.database;
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS activity_logs (
          id TEXT PRIMARY KEY,
          action_type TEXT,
          category TEXT,
          title TEXT,
          description TEXT,
          timestamp TEXT,
          staff_id TEXT,
          staff_name TEXT,
          actor_uid TEXT,
          actor_role TEXT,
          device_name TEXT,
          target_id TEXT,
          amount REAL,
          payment_mode TEXT,
          old_values TEXT,
          new_values TEXT,
          reason TEXT,
          result TEXT,
          is_synced INTEGER DEFAULT 0,
          license_id TEXT DEFAULT "NONE"
        )
      ''');
    } catch (_) {}

    final whereClauses = <String>[];
    final whereArgs = <dynamic>[];

    if (staffId != null && staffId.isNotEmpty && staffId != 'ALL') {
      whereClauses.add('(staff_id = ? OR staff_name = ?)');
      whereArgs.add(staffId);
      whereArgs.add(staffId);
    }
    if (category != null && category.isNotEmpty && category != 'ALL') {
      whereClauses.add('category = ?');
      whereArgs.add(category);
    }
    if (actionType != null && actionType.isNotEmpty && actionType != 'ALL') {
      whereClauses.add('action_type = ?');
      whereArgs.add(actionType);
    }
    if (startDate != null) {
      whereClauses.add('timestamp >= ?');
      whereArgs.add(startDate.toIso8601String());
    }
    if (endDate != null) {
      whereClauses.add('timestamp <= ?');
      whereArgs.add(endDate.toIso8601String());
    }
    if (searchQuery != null && searchQuery.isNotEmpty) {
      whereClauses.add('(title LIKE ? OR description LIKE ? OR staff_name LIKE ?)');
      whereArgs.add('%$searchQuery%');
      whereArgs.add('%$searchQuery%');
      whereArgs.add('%$searchQuery%');
    }

    final whereString = whereClauses.isNotEmpty ? whereClauses.join(' AND ') : null;

    try {
      final result = await db.query(
        'activity_logs',
        where: whereString,
        whereArgs: whereArgs.isNotEmpty ? whereArgs : null,
        orderBy: 'timestamp DESC',
        limit: limit,
        offset: offset,
      );
      return result.map((json) => ActivityLogModel.fromSqlMap(json)).toList();
    } catch (e) {
      debugPrint("DatabaseHelper getActivityLogs error: $e");
      return [];
    }
  }
}
