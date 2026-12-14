import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';

class ActivityLogModel {
  final String id;
  final String actionType; // e.g. CREATE_SALE, UPDATE_SALE, DELETE_SALE, STOCK_CHANGE
  final String category; // sales, purchases, stock, items, staff, system
  final String title;
  final String description;
  final DateTime timestamp;
  final String staffId; // Staff code/ID or 'OWNER'
  final String staffName;
  final String actorUid;
  final String actorRole; // Owner, Staff, Admin
  final String deviceName;
  final String? targetId; // Transaction ID, Item ID, etc.
  final double? amount;
  final String? paymentMode;
  final Map<String, dynamic>? oldValues;
  final Map<String, dynamic>? newValues;
  final String? reason;
  final String? result; // success, rejected, cancelled
  final int isSynced;
  final String licenseId;

  ActivityLogModel({
    required this.id,
    required this.actionType,
    required this.category,
    required this.title,
    required this.description,
    required this.timestamp,
    required this.staffId,
    required this.staffName,
    required this.actorUid,
    required this.actorRole,
    required this.deviceName,
    this.targetId,
    this.amount,
    this.paymentMode,
    this.oldValues,
    this.newValues,
    this.reason,
    this.result,
    this.isSynced = 0,
    this.licenseId = 'NONE',
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'actionType': actionType,
      'category': category,
      'title': title,
      'description': description,
      'timestamp': timestamp.toIso8601String(),
      'staffId': staffId,
      'staffName': staffName,
      'actorUid': actorUid,
      'actorRole': actorRole,
      'deviceName': deviceName,
      if (targetId != null) 'targetId': targetId,
      if (amount != null) 'amount': amount,
      if (paymentMode != null) 'paymentMode': paymentMode,
      if (oldValues != null) 'oldValues': jsonEncode(oldValues),
      if (newValues != null) 'newValues': jsonEncode(newValues),
      if (reason != null) 'reason': reason,
      if (result != null) 'result': result,
      'is_synced': isSynced,
      'license_id': licenseId,
      // Legacy Firestore backward-compatibility fields
      'userName': staffName,
      'createdAt': timestamp.toIso8601String(),
    };
  }

  Map<String, dynamic> toSqlMap() {
    return {
      'id': id,
      'action_type': actionType,
      'category': category,
      'title': title,
      'description': description,
      'timestamp': timestamp.toIso8601String(),
      'staff_id': staffId,
      'staff_name': staffName,
      'actor_uid': actorUid,
      'actor_role': actorRole,
      'device_name': deviceName,
      'target_id': targetId,
      'amount': amount,
      'payment_mode': paymentMode,
      'old_values': oldValues != null ? jsonEncode(oldValues) : null,
      'new_values': newValues != null ? jsonEncode(newValues) : null,
      'reason': reason,
      'result': result,
      'is_synced': isSynced,
      'license_id': licenseId,
    };
  }

  factory ActivityLogModel.fromSqlMap(Map<String, dynamic> map) {
    Map<String, dynamic>? parseJson(dynamic val) {
      if (val == null) return null;
      if (val is Map) return Map<String, dynamic>.from(val);
      if (val is String && val.trim().isNotEmpty) {
        try {
          return Map<String, dynamic>.from(jsonDecode(val));
        } catch (_) {}
      }
      return null;
    }

    DateTime parseTime(dynamic val) {
      if (val is String && val.isNotEmpty) {
        return DateTime.tryParse(val) ?? DateTime.now();
      }
      return DateTime.now();
    }

    return ActivityLogModel(
      id: map['id']?.toString() ?? '',
      actionType: map['action_type']?.toString() ?? map['actionType']?.toString() ?? 'ACTION',
      category: map['category']?.toString() ?? _deriveCategory(map['action_type'] ?? map['actionType']),
      title: map['title']?.toString() ?? 'Store Activity',
      description: map['description']?.toString() ?? '',
      timestamp: parseTime(map['timestamp']),
      staffId: map['staff_id']?.toString() ?? map['staffId']?.toString() ?? 'OWNER',
      staffName: map['staff_name']?.toString() ?? map['staffName']?.toString() ?? map['userName']?.toString() ?? 'Owner/Staff',
      actorUid: map['actor_uid']?.toString() ?? map['actorUid']?.toString() ?? '',
      actorRole: map['actor_role']?.toString() ?? map['actorRole']?.toString() ?? 'Owner',
      deviceName: map['device_name']?.toString() ?? map['deviceName']?.toString() ?? 'Device',
      targetId: map['target_id']?.toString() ?? map['targetId']?.toString(),
      amount: map['amount'] != null ? double.tryParse(map['amount'].toString()) : null,
      paymentMode: map['payment_mode']?.toString() ?? map['paymentMode']?.toString(),
      oldValues: parseJson(map['old_values'] ?? map['oldValues']),
      newValues: parseJson(map['new_values'] ?? map['newValues']),
      reason: map['reason']?.toString(),
      result: map['result']?.toString() ?? 'success',
      isSynced: (map['is_synced'] as num?)?.toInt() ?? 0,
      licenseId: map['license_id']?.toString() ?? map['licenseId']?.toString() ?? 'NONE',
    );
  }

  factory ActivityLogModel.fromFirestore(Map<String, dynamic> map, String docId) {
    Map<String, dynamic>? parseJson(dynamic val) {
      if (val == null) return null;
      if (val is Map) return Map<String, dynamic>.from(val);
      if (val is String && val.trim().isNotEmpty) {
        try {
          return Map<String, dynamic>.from(jsonDecode(val));
        } catch (_) {}
      }
      return null;
    }

    DateTime parseTimestamp(dynamic val) {
      if (val is Timestamp) return val.toDate();
      if (val is String && val.isNotEmpty) {
        return DateTime.tryParse(val) ?? DateTime.now();
      }
      return DateTime.now();
    }

    final actionType = map['actionType']?.toString() ?? 'ACTION';

    return ActivityLogModel(
      id: docId,
      actionType: actionType,
      category: map['category']?.toString() ?? _deriveCategory(actionType),
      title: map['title']?.toString() ?? 'Store Activity',
      description: map['description']?.toString() ?? '',
      timestamp: parseTimestamp(map['timestamp'] ?? map['createdAt']),
      staffId: map['staffId']?.toString() ?? 'OWNER',
      staffName: map['staffName']?.toString() ?? map['userName']?.toString() ?? 'Owner/Staff',
      actorUid: map['actorUid']?.toString() ?? '',
      actorRole: map['actorRole']?.toString() ?? 'Owner',
      deviceName: map['deviceName']?.toString() ?? 'Device',
      targetId: map['targetId']?.toString(),
      amount: map['amount'] != null ? double.tryParse(map['amount'].toString()) : null,
      paymentMode: map['paymentMode']?.toString(),
      oldValues: parseJson(map['oldValues']),
      newValues: parseJson(map['newValues']),
      reason: map['reason']?.toString(),
      result: map['result']?.toString() ?? 'success',
      isSynced: 1,
      licenseId: map['licenseId']?.toString() ?? 'NONE',
    );
  }

  static String _deriveCategory(dynamic actionType) {
    if (actionType == null) return 'system';
    final act = actionType.toString().toUpperCase();
    if (act.contains('SALE')) return 'sales';
    if (act.contains('PURCHASE')) return 'purchases';
    if (act.contains('STOCK')) return 'stock';
    if (act.contains('ITEM') || act.contains('CATEGORY')) return 'items';
    if (act.contains('STAFF')) return 'staff';
    return 'system';
  }
}
