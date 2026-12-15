class StockMovementModel {
  int? id;
  String eventId; // Unique movement_uuid
  String transactionUuid;
  int itemId;
  String movementType; // SALE_DEDUCT, PURCHASE_ADD, MANUAL_ADJUST
  double quantityDelta;
  DateTime createdAt;
  String sourceDeviceId;
  String licenseId;
  int isCloudConfirmed;

  StockMovementModel({
    this.id,
    required this.eventId,
    required this.transactionUuid,
    required this.itemId,
    required this.movementType,
    required this.quantityDelta,
    required this.createdAt,
    required this.sourceDeviceId,
    this.licenseId = 'NONE',
    this.isCloudConfirmed = 0,
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'event_id': eventId,
      'transaction_uuid': transactionUuid,
      'item_id': itemId,
      'movement_type': movementType,
      'quantity_delta': quantityDelta,
      'created_at': createdAt.toIso8601String(),
      'source_device_id': sourceDeviceId,
      'license_id': licenseId,
      'is_cloud_confirmed': isCloudConfirmed,
    };
  }

  factory StockMovementModel.fromMap(Map<String, dynamic> map) {
    return StockMovementModel(
      id: map['id'] as int?,
      eventId: map['event_id']?.toString() ?? "",
      transactionUuid: map['transaction_uuid']?.toString() ?? "",
      itemId: (map['item_id'] as num?)?.toInt() ?? 0,
      movementType: map['movement_type']?.toString() ?? "SALE_DEDUCT",
      quantityDelta: (map['quantity_delta'] as num?)?.toDouble() ?? 0.0,
      createdAt: DateTime.tryParse(map['created_at']?.toString() ?? "") ?? DateTime.now(),
      sourceDeviceId: map['source_device_id']?.toString() ?? "DEV_LOCAL",
      licenseId: map['license_id']?.toString() ?? "NONE",
      isCloudConfirmed: (map['is_cloud_confirmed'] as num?)?.toInt() ?? 0,
    );
  }
}
