import 'package:sqflite/sqflite.dart';
import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/core/sync/outbox_repository.dart';
import 'package:apna_hisaab/core/sync/central_sync_engine.dart';
import 'package:apna_hisaab/models/item_model.dart';

class ItemRepository {
  static final ItemRepository instance = ItemRepository._internal();
  factory ItemRepository() => instance;
  ItemRepository._internal();

  /// 1. Create Item Local-First
  Future<int> addItem(ItemModel item) async {
    final db = await DatabaseHelper.instance.database;

    final id = await db.insert(
      'items',
      item.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    item.id = id;

    await OutboxRepository.instance.enqueue(
      entityType: 'items',
      entityId: id.toString(),
      action: 'INSERT',
      payload: item.toMap(),
    );

    CentralSyncEngine.instance.processOutboxQueue();
    return id;
  }

  /// 2. Update Item / Stock Quantity Local-First
  Future<void> updateItem(ItemModel item) async {
    final db = await DatabaseHelper.instance.database;

    await db.update(
      'items',
      item.toMap(),
      where: 'id = ?',
      whereArgs: [item.id],
    );

    await OutboxRepository.instance.enqueue(
      entityType: 'items',
      entityId: item.id.toString(),
      action: 'UPDATE',
      payload: item.toMap(),
    );

    CentralSyncEngine.instance.processOutboxQueue();
  }

  /// 3. Soft Delete Item Local-First
  Future<void> softDeleteItem(int itemId) async {
    final db = await DatabaseHelper.instance.database;
    final now = DateTime.now().toIso8601String();

    await db.update(
      'items',
      {
        'is_deleted': 1,
        'deleted_at': now,
        'is_synced': 0,
        'updated_at': now,
      },
      where: 'id = ?',
      whereArgs: [itemId],
    );

    final result = await db.query('items', where: 'id = ?', whereArgs: [itemId]);
    if (result.isNotEmpty) {
      await OutboxRepository.instance.enqueue(
        entityType: 'items',
        entityId: itemId.toString(),
        action: 'UPDATE',
        payload: Map<String, dynamic>.from(result.first),
      );
    }

    CentralSyncEngine.instance.processOutboxQueue();
  }
}
