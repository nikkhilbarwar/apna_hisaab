import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/core/sync/outbox_repository.dart';
import 'package:apna_hisaab/core/sync/central_sync_engine.dart';
import 'package:apna_hisaab/models/transaction_model.dart';

class TransactionRepository {
  static final TransactionRepository instance = TransactionRepository._internal();
  factory TransactionRepository() => instance;
  TransactionRepository._internal();

  /// 1. Create Sale/Transaction Local-First with Single Atomic SQLite Transaction
  Future<int> addTransaction(TransactionModel tx) async {
    final id = await DatabaseHelper.instance.addTransactionAtomicIdempotent(tx);
    CentralSyncEngine.instance.processOutboxQueue();
    return id;
  }

  /// 2. Update Transaction Local-First
  Future<void> updateTransaction(TransactionModel tx) async {
    final db = await DatabaseHelper.instance.database;

    await db.update(
      'transactions',
      tx.toMap(),
      where: 'id = ?',
      whereArgs: [tx.id],
    );

    await OutboxRepository.instance.enqueue(
      entityType: 'transactions',
      entityId: tx.id.toString(),
      action: 'UPDATE',
      payload: tx.toMap(),
    );

    CentralSyncEngine.instance.processOutboxQueue();
  }

  /// 3. Soft Delete Transaction Local-First
  Future<void> softDeleteTransaction(int txId) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();

    await db.update(
      'transactions',
      {
        'is_deleted': 1,
        'deleted_at': now,
        'is_synced': 0,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [txId],
    );

    final result = await db.query('transactions', where: 'id = ?', whereArgs: [txId]);
    if (result.isNotEmpty) {
      await OutboxRepository.instance.enqueue(
        entityType: 'transactions',
        entityId: txId.toString(),
        action: 'UPDATE',
        payload: Map<String, dynamic>.from(result.first),
      );
    }

    CentralSyncEngine.instance.processOutboxQueue();
  }
}
