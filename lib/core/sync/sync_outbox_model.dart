import 'dart:convert';

class SyncOutboxModel {
  int? id;
  String operationId;
  String entityType; // transactions, items, categories, staff, etc.
  String entityId;
  String action; // INSERT, UPDATE, DELETE
  Map<String, dynamic> payload;
  DateTime createdAt;
  int retryCount;
  String status; // pending, syncing, synced, failed
  String? lastError;
  String licenseId;

  SyncOutboxModel({
    this.id,
    required this.operationId,
    required this.entityType,
    required this.entityId,
    required this.action,
    required this.payload,
    required this.createdAt,
    this.retryCount = 0,
    this.status = 'pending',
    this.lastError,
    this.licenseId = 'NONE',
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'operation_id': operationId,
      'entity_type': entityType,
      'entity_id': entityId,
      'action': action,
      'payload': jsonEncode(payload),
      'created_at': createdAt.toIso8601String(),
      'retry_count': retryCount,
      'status': status,
      'last_error': lastError,
      'license_id': licenseId,
    };
  }

  factory SyncOutboxModel.fromMap(Map<String, dynamic> map) {
    Map<String, dynamic> parsedPayload = {};
    if (map['payload'] != null) {
      try {
        parsedPayload = Map<String, dynamic>.from(
          map['payload'] is String
              ? jsonDecode(map['payload'])
              : map['payload'],
        );
      } catch (_) {}
    }

    return SyncOutboxModel(
      id: map['id'] as int?,
      operationId: map['operation_id']?.toString() ?? "",
      entityType: map['entity_type']?.toString() ?? "",
      entityId: map['entity_id']?.toString() ?? "",
      action: map['action']?.toString() ?? "INSERT",
      payload: parsedPayload,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? "") ?? DateTime.now(),
      retryCount: (map['retry_count'] as num?)?.toInt() ?? 0,
      status: map['status']?.toString() ?? "pending",
      lastError: map['last_error']?.toString(),
      licenseId: map['license_id']?.toString() ?? "NONE",
    );
  }
}
