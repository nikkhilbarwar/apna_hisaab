import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:sqflite/sqflite.dart';
import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/core/sync/outbox_repository.dart';
import 'package:apna_hisaab/core/sync/sync_outbox_model.dart';
import 'package:apna_hisaab/services/firebase_service.dart';
import 'package:apna_hisaab/models/transaction_model.dart';

typedef SyncChangeCallback = void Function(String entityType);

class CentralSyncEngine {
  static final CentralSyncEngine instance = CentralSyncEngine._internal();
  factory CentralSyncEngine() => instance;
  CentralSyncEngine._internal();

  final FirebaseService _firebaseService = FirebaseService();
  final OutboxRepository _outboxRepo = OutboxRepository.instance;

  final Map<String, StreamSubscription> _activeSubscriptions = {};
  final List<SyncChangeCallback> _changeListeners = [];

  bool _isProcessingOutbox = false;
  Timer? _outboxFlushTimer;
  StreamSubscription? _connectivitySub;

  void addChangeListener(SyncChangeCallback listener) {
    if (!_changeListeners.contains(listener)) {
      _changeListeners.add(listener);
    }
  }

  void removeChangeListener(SyncChangeCallback listener) {
    _changeListeners.remove(listener);
  }

  void notifyChange(String entityType) {
    for (var listener in List<SyncChangeCallback>.from(_changeListeners)) {
      try {
        listener(entityType);
      } catch (e) {
        debugPrint("Error in Sync Engine Change Listener: $e");
      }
    }
  }

  /// Initialize Central Sync Engine: Starts Outbox Queue & Inbound Realtime Streams
  void initialize() {
    debugPrint("🚀 CENTRAL SYNC ENGINE: Initializing Real-time Sync Pipeline...");
    _setupConnectivityListener();
    _startOutboxFlushTimer();
    startRealtimeSubscriptions();
    processOutboxQueue();
  }

  void _setupConnectivityListener() {
    _connectivitySub?.cancel();
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      if (results.any((r) => r != ConnectivityResult.none)) {
        debugPrint("📡 CONNECTIVITY RESTORED: Triggering Outbox Queue Flush & Stream Sync...");
        processOutboxQueue();
        startRealtimeSubscriptions();
      }
    });
  }

  void _startOutboxFlushTimer() {
    _outboxFlushTimer?.cancel();
    _outboxFlushTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      processOutboxQueue();
    });
  }

  /// 1. OUTBOUND: Process Pending Local Operations in Outbox Queue
  Future<void> processOutboxQueue() async {
    if (_isProcessingOutbox) return;
    _isProcessingOutbox = true;

    try {
      final pendingOps = await _outboxRepo.getPendingOperations(limit: 50);
      if (pendingOps.isEmpty) {
        _isProcessingOutbox = false;
        return;
      }

      debugPrint("📦 SYNC ENGINE: Processing ${pendingOps.length} Outbox Items...");

      for (var op in pendingOps) {
        await _processSingleOutboxOp(op);
      }

      await _outboxRepo.purgeSynced();
    } catch (e) {
      debugPrint("❌ SYNC ENGINE OUTBOX ERROR: $e");
    } finally {
      _isProcessingOutbox = false;
    }
  }

  Future<void> _processSingleOutboxOp(SyncOutboxModel op) async {
    try {
      await _outboxRepo.updateStatus(op.operationId, 'syncing');

      // Route by entity type for idempotent upload handling
      if (op.entityType == 'transactions') {
        final tx = TransactionModel.fromMap(op.payload);
        final success = await _firebaseService.syncTransaction(tx);
        if (!success) throw Exception("Transaction Sync Failed for ${op.entityId}");
      } else {
        await _firebaseService.syncBatch(op.entityType, [op.payload]);
      }

      // Mark operation synced and update local row sync flag
      await _outboxRepo.updateStatus(op.operationId, 'synced');
      await DatabaseHelper.instance.updateSyncStatus(
        op.entityType,
        int.tryParse(op.entityId) ?? 0,
        1,
      );

      debugPrint("✅ SYNC ENGINE SUCCESS: ${op.action} ${op.entityType} #${op.entityId}");
    } catch (e) {
      debugPrint("⚠️ SYNC ENGINE UPLOAD RETRY (${op.retryCount + 1}): $e");
      final bool isAuthError = e.toString().toLowerCase().contains('auth') ||
          e.toString().toLowerCase().contains('permission-denied');

      await _outboxRepo.updateStatus(
        op.operationId,
        isAuthError ? 'pending' : (op.retryCount >= 5 ? 'failed' : 'pending'),
        lastError: e.toString(),
        retryCount: isAuthError ? op.retryCount : op.retryCount + 1,
      );
    }
  }

  /// 2. INBOUND: Real-time Multi-Device Firestore Stream Subscriptions
  void startRealtimeSubscriptions({bool isOwnerOrAdmin = true}) {
    final List<String> collectionsToSubscribe = [
      'transactions',
      'items',
      'categories',
      'units',
      'suppliers',
      'recipes',
      'purchase_reminders',
      'staff',
      'staff_advance',
      'staff_leave',
      'shift_history',
      if (isOwnerOrAdmin) 'activity_logs',
    ];

    for (var colName in collectionsToSubscribe) {
      _subscribeToCollectionStream(colName);
    }
  }

  void restartSubscriptions({bool isOwnerOrAdmin = true}) {
    debugPrint("🔄 CENTRAL SYNC ENGINE: Restarting Stream Subscriptions for License Path [${FirebaseService.activeLicenseKey}]...");
    stopSubscriptions();
    startRealtimeSubscriptions(isOwnerOrAdmin: isOwnerOrAdmin);
  }

  void _subscribeToCollectionStream(String colName) {
    if (_activeSubscriptions.containsKey(colName)) return;

    try {
      final String currentKey = FirebaseService.activeLicenseKey;
      debugPrint("📡 ATTACHING REALTIME STREAM [$colName] -> Path: licenses/$currentKey/$colName");

      final stream = _firebaseService.getCollectionStream(colName);
      final sub = stream.listen((snapshot) async {
        if (snapshot.docChanges.isEmpty) return;

        bool localDataChanged = false;
        final db = await DatabaseHelper.instance.database;

        for (var change in snapshot.docChanges) {
          final data = change.doc.data() as Map<String, dynamic>?;
          if (data == null) continue;

          data['is_synced'] = 1;
          final String docId = change.doc.id;

          if (change.type == DocumentChangeType.added ||
              change.type == DocumentChangeType.modified) {
            await _upsertLocalRecordFromCloud(db, colName, docId, data);
            localDataChanged = true;
          } else if (change.type == DocumentChangeType.removed) {
            await _deleteLocalRecordFromCloud(db, colName, docId);
            localDataChanged = true;
          }
        }

        if (localDataChanged) {
          debugPrint("⚡ SYNC ENGINE: Realtime cloud update merged for '$colName'!");
          notifyChange(colName);
        }
      }, onError: (e) {
        debugPrint("⚠️ Realtime Stream Error [$colName]: $e");
      });

      _activeSubscriptions[colName] = sub;
    } catch (e) {
      debugPrint("Could not subscribe to stream [$colName]: $e");
    }
  }

  Future<void> _upsertLocalRecordFromCloud(
    Database db,
    String colName,
    String docId,
    Map<String, dynamic> data,
  ) async {
    final String tableName = _mapCollectionToTable(colName);
    final int? id = int.tryParse(docId) ?? data['id'] as int?;

    if (id == null) return;

    // Check if local record has unsynced pending changes. If yes, DO NOT overwrite!
    final bool isUnsyncedLocally =
        await DatabaseHelper.instance.isRecordUnsyncedLocally(tableName, id);
    if (isUnsyncedLocally) {
      debugPrint("⚠️ INBOUND SYNC SKIP: Local record $tableName #$id has pending unsynced changes.");
      return;
    }

    data['id'] = id;
    data['is_synced'] = 1;

    // Special Stock Reconciliation for Items
    if (colName == 'items' && data['current_stock'] != null) {
      final double cloudStock = (data['current_stock'] as num).toDouble();
      await DatabaseHelper.instance.reconcileCloudItemStock(id, cloudStock, data);
      return;
    }

    // Special Handling for Transactions (Deduplicate movements via stock_movement_ledger)
    if (colName == 'transactions') {
      try {
        final tx = TransactionModel.fromMap(data);
        for (var snapshot in tx.itemSnapshots) {
          if (snapshot.movementUuid.isEmpty) continue;
          final double delta = (tx.type == 'sale' || tx.type == 'income')
              ? -snapshot.qty
              : (tx.type == 'purchase' ? snapshot.qty : 0.0);

          final existingLedger = await db.query(
            'stock_movement_ledger',
            where: 'event_id = ?',
            whereArgs: [snapshot.movementUuid],
            limit: 1,
          );

          if (existingLedger.isNotEmpty) {
            // Already present locally, mark cloud confirmed
            await db.update(
              'stock_movement_ledger',
              {'is_cloud_confirmed': 1},
              where: 'event_id = ?',
              whereArgs: [snapshot.movementUuid],
            );
          } else if (snapshot.id > 0 && delta != 0) {
            // New remote movement: Record in ledger & update local stock relatively
            await db.insert('stock_movement_ledger', {
              'event_id': snapshot.movementUuid,
              'transaction_uuid': tx.transactionUuid,
              'item_id': snapshot.id,
              'movement_type': tx.type == 'sale' ? 'SALE_DEDUCT' : 'PURCHASE_ADD',
              'quantity_delta': delta,
              'created_at': DateTime.now().toIso8601String(),
              'source_device_id': tx.deviceId,
              'license_id': tx.licenseId ?? 'NONE',
              'is_cloud_confirmed': 1,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);

            await db.rawUpdate(
              'UPDATE items SET current_stock = current_stock + ? WHERE id = ?',
              [delta, snapshot.id],
            );
          }
        }
      } catch (e) {
        debugPrint("Transaction stream processing error: $e");
      }
    }

    await db.insert(
      tableName,
      data,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> _deleteLocalRecordFromCloud(
    Database db,
    String colName,
    String docId,
  ) async {
    final String tableName = _mapCollectionToTable(colName);
    final int? id = int.tryParse(docId);
    if (id != null) {
      await db.delete(tableName, where: 'id = ?', whereArgs: [id]);
    }
  }

  String _mapCollectionToTable(String colName) {
    switch (colName) {
      case 'purchase_reminders':
        return 'purchase_reminders';
      case 'staff_advance':
        return 'staff_advance';
      case 'staff_leave':
        return 'staff_leave';
      default:
        return colName;
    }
  }

  void stopSubscriptions() {
    for (var sub in _activeSubscriptions.values) {
      sub.cancel();
    }
    _activeSubscriptions.clear();
    _outboxFlushTimer?.cancel();
    _connectivitySub?.cancel();
  }
}
