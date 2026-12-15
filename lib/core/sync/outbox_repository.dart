import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/core/sync/sync_outbox_model.dart';
import 'package:apna_hisaab/services/firebase_service.dart';

class OutboxRepository {
  static final OutboxRepository instance = OutboxRepository._internal();
  factory OutboxRepository() => instance;
  OutboxRepository._internal();

  /// Enqueue a local mutation operation into SQLite sync_outbox
  Future<int> enqueue({
    required String entityType,
    required String entityId,
    required String action,
    required Map<String, dynamic> payload,
  }) async {
    try {
      final db = await DatabaseHelper.instance.database;
      final licenseId = FirebaseService.activeLicenseKey;
      final operationId = "${entityType}_${entityId}_${DateTime.now().microsecondsSinceEpoch}";

      final outboxItem = SyncOutboxModel(
        operationId: operationId,
        entityType: entityType,
        entityId: entityId,
        action: action,
        payload: payload,
        createdAt: DateTime.now(),
        licenseId: licenseId,
      );

      final id = await db.insert(
        'sync_outbox',
        outboxItem.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      debugPrint("📦 OUTBOX: Enqueued $action $entityType #$entityId (opId: $operationId)");
      return id;
    } catch (e) {
      debugPrint("❌ OUTBOX ENQUEUE ERROR: $e");
      rethrow;
    }
  }

  /// Get pending operations waiting to be uploaded
  Future<List<SyncOutboxModel>> getPendingOperations({int limit = 50}) async {
    try {
      final db = await DatabaseHelper.instance.database;
      final result = await db.query(
        'sync_outbox',
        where: 'status = ? OR status = ?',
        whereArgs: ['pending', 'failed'],
        orderBy: 'id ASC',
        limit: limit,
      );

      return result.map((map) => SyncOutboxModel.fromMap(map)).toList();
    } catch (e) {
      debugPrint("❌ OUTBOX QUERY ERROR: $e");
      return [];
    }
  }

  /// Mark operation status
  Future<void> updateStatus(
    String operationId,
    String status, {
    String? lastError,
    int? retryCount,
  }) async {
    try {
      final db = await DatabaseHelper.instance.database;
      final Map<String, dynamic> values = {
        'status': status,
        if (lastError != null) 'last_error': lastError,
        if (retryCount != null) 'retry_count': retryCount,
      };

      await db.update(
        'sync_outbox',
        values,
        where: 'operation_id = ?',
        whereArgs: [operationId],
      );
    } catch (e) {
      debugPrint("❌ OUTBOX STATUS UPDATE ERROR: $e");
    }
  }

  /// Remove completed synced entries from outbox table
  Future<void> purgeSynced() async {
    try {
      final db = await DatabaseHelper.instance.database;
      await db.delete(
        'sync_outbox',
        where: 'status = ?',
        whereArgs: ['synced'],
      );
    } catch (e) {
      debugPrint("❌ OUTBOX PURGE ERROR: $e");
    }
  }
}
