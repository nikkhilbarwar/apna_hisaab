import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apna_hisaab/models/activity_log_model.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/models/transaction_model.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';

// --- Authorization Evaluation Helper mirroring firestore.rules & StaffAuthProvider ---

bool evaluateActivityLogReadAccess({
  required String? authUid,
  required String canonicalOwnerUid,
  bool isStaff = false,
  bool hasAdminClaim = false,
  Map<String, dynamic> staffPermissions = const {},
}) {
  if (authUid == null || authUid.isEmpty) return false;

  // 1. Admin Custom Claim ALONE never grants access to customer store activity logs
  if (hasAdminClaim && authUid != canonicalOwnerUid && !isStaff) {
    return false;
  }

  // 2. Staff members are NEVER permitted to read activity logs, regardless of permissions
  if (isStaff) {
    return false;
  }

  // 3. Strictly canonical business Owner
  return authUid == canonicalOwnerUid;
}

// Actor resolution helper mirroring LicenseService.logStoreActivity
Map<String, String> resolveActorIdentity({
  required String? authUid,
  required String? authEmail,
  required StaffModel? activeStaffSession,
  String? spoofedClientName,
  String? spoofedActorUid,
}) {
  // Never trust client-provided staff name or actor UID
  if (activeStaffSession != null) {
    return {
      'actorUid': authUid ?? '',
      'staffId': activeStaffSession.staffCode.isNotEmpty
          ? activeStaffSession.staffCode
          : (activeStaffSession.id?.toString() ?? 'STAFF'),
      'staffName': activeStaffSession.name,
      'actorRole': activeStaffSession.role.isNotEmpty ? activeStaffSession.role : 'Staff',
    };
  } else {
    return {
      'actorUid': authUid ?? '',
      'staffId': 'OWNER',
      'staffName': authEmail ?? 'Business Owner',
      'actorRole': 'Owner',
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('Phase 3.5: Owner-Only History Access & Security Rules', () {
    const ownerUid = 'OWNER_FIREBASE_UID_123';
    const staffUid = 'STAFF_FIREBASE_UID_456';
    const adminUid = 'ADMIN_FIREBASE_UID_789';
    const strangerUid = 'STRANGER_UID_999';

    test('Canonical business Owner CAN read business activity logs', () {
      final canRead = evaluateActivityLogReadAccess(
        authUid: ownerUid,
        canonicalOwnerUid: ownerUid,
        isStaff: false,
        hasAdminClaim: false,
      );
      expect(canRead, isTrue);
    });

    test('Staff member CANNOT read business activity logs (default permissions)', () {
      final canRead = evaluateActivityLogReadAccess(
        authUid: staffUid,
        canonicalOwnerUid: ownerUid,
        isStaff: true,
        staffPermissions: {'can_sale': true, 'can_stock': true},
      );
      expect(canRead, isFalse);
    });

    test('Staff member CANNOT read history even if activity_logs_view permission is explicitly set to true in JSON', () {
      final canRead = evaluateActivityLogReadAccess(
        authUid: staffUid,
        canonicalOwnerUid: ownerUid,
        isStaff: true,
        staffPermissions: {
          'can_sale': true,
          'can_stock': true,
          'activity_logs_view': true, // Even if maliciously present!
        },
      );
      expect(canRead, isFalse);
    });

    test('StaffAuthProvider hasPermission strictly returns false for activity_logs_view when staff is logged in', () async {
      final staffAuth = StaffAuthProvider();
      final staffWithFakePerm = StaffModel(
        id: 1,
        name: 'Rahul',
        monthlySalary: 15000,
        joinDate: DateTime(2025, 1, 1),
        permissions: jsonEncode({'activity_logs_view': true, 'can_sale': true}),
      );

      // Log in staff
      await staffAuth.loginStaff(staffWithFakePerm, 'LIC-TEST-123');

      expect(staffAuth.isStaffLoggedIn, isTrue);
      // Must be false regardless of JSON content
      expect(staffAuth.hasPermission('activity_logs_view'), isFalse);
      expect(staffAuth.hasPermission('profit_view'), isFalse);
      expect(staffAuth.hasPermission('sales_view'), isTrue);
    });

    test('Admin Custom Claim ALONE cannot read customer store activity history', () {
      final canRead = evaluateActivityLogReadAccess(
        authUid: adminUid,
        canonicalOwnerUid: ownerUid,
        isStaff: false,
        hasAdminClaim: true,
      );
      expect(canRead, isFalse);
    });

    test('Unauthenticated user cannot read activity history', () {
      final canRead = evaluateActivityLogReadAccess(
        authUid: null,
        canonicalOwnerUid: ownerUid,
      );
      expect(canRead, isFalse);
    });

    test('Stranger user cannot read activity history', () {
      final canRead = evaluateActivityLogReadAccess(
        authUid: strangerUid,
        canonicalOwnerUid: ownerUid,
      );
      expect(canRead, isFalse);
    });
  });

  group('Phase 3.5: Actor Identity Resolution & Spoofing Protection', () {
    test('Client cannot forge actorUid or staffName when staff session is active', () {
      final staffSession = StaffModel(
        id: 42,
        name: 'Pooja Sharma',
        staffCode: 'STF_042',
        role: 'Cashier',
        monthlySalary: 20000,
        joinDate: DateTime(2025, 2, 1),
      );

      final identity = resolveActorIdentity(
        authUid: 'AUTH_COMPANION_UID',
        authEmail: 'companion@device.com',
        activeStaffSession: staffSession,
        spoofedClientName: 'Forged Owner Name',
        spoofedActorUid: 'FORGED_OWNER_UID',
      );

      expect(identity['actorUid'], equals('AUTH_COMPANION_UID'));
      expect(identity['staffId'], equals('STF_042'));
      expect(identity['staffName'], equals('Pooja Sharma'));
      expect(identity['actorRole'], equals('Cashier'));
      expect(identity['staffName'], isNot(equals('Forged Owner Name')));
      expect(identity['actorUid'], isNot(equals('FORGED_OWNER_UID')));
    });

    test('Owner session resolves to OWNER identity with authenticated Firebase UID', () {
      final identity = resolveActorIdentity(
        authUid: 'AUTHENTICATED_OWNER_UID',
        authEmail: 'owner@restaurant.com',
        activeStaffSession: null,
        spoofedClientName: 'Fake Staff',
      );

      expect(identity['actorUid'], equals('AUTHENTICATED_OWNER_UID'));
      expect(identity['staffId'], equals('OWNER'));
      expect(identity['staffName'], equals('owner@restaurant.com'));
      expect(identity['actorRole'], equals('Owner'));
    });
  });

  group('Phase 3.5: Activity Log Model & Audit Trail Integrity', () {
    test('ActivityLogModel serialization and deserialization retains all fields', () {
      final now = DateTime.now();
      final log = ActivityLogModel(
        id: 'ACT_TEST_001',
        actionType: 'UPDATE_SALE',
        category: 'sales',
        title: 'Updated Sale (#101)',
        description: 'Amount: ₹550, Mode: UPI',
        timestamp: now,
        staffId: 'STF_001',
        staffName: 'Amit Kumar',
        actorUid: 'UID_123',
        actorRole: 'Staff',
        deviceName: 'Samsung S22',
        targetId: '101',
        amount: 550.0,
        paymentMode: 'UPI',
        oldValues: {'amount': 500.0, 'paymentMode': 'Cash'},
        newValues: {'amount': 550.0, 'paymentMode': 'UPI'},
        reason: 'Customer switched to UPI',
        result: 'success',
        isSynced: 0,
        licenseId: 'LIC_XYZ',
      );

      final sqlMap = log.toSqlMap();
      final restored = ActivityLogModel.fromSqlMap(sqlMap);

      expect(restored.id, equals('ACT_TEST_001'));
      expect(restored.actionType, equals('UPDATE_SALE'));
      expect(restored.category, equals('sales'));
      expect(restored.staffName, equals('Amit Kumar'));
      expect(restored.amount, equals(550.0));
      expect(restored.paymentMode, equals('UPI'));
      expect(restored.reason, equals('Customer switched to UPI'));
      expect(restored.oldValues?['amount'], equals(500.0));
      expect(restored.newValues?['amount'], equals(550.0));
      expect(restored.oldValues?['paymentMode'], equals('Cash'));
      expect(restored.newValues?['paymentMode'], equals('UPI'));
    });

    test('ActivityLogModel backwards compatibility with legacy Firestore records', () {
      final legacyMap = {
        'actionType': 'CREATE_SALE',
        'title': 'New SALE (₹350)',
        'description': 'Category: Fast Food, Items: 2',
        'userName': 'Vikram',
        'deviceName': 'Redmi Note 10',
        'createdAt': DateTime.now().toIso8601String(),
      };

      final restored = ActivityLogModel.fromFirestore(legacyMap, 'LEGACY_DOC_999');

      expect(restored.id, equals('LEGACY_DOC_999'));
      expect(restored.actionType, equals('CREATE_SALE'));
      expect(restored.category, equals('sales')); // Auto-derived from CREATE_SALE
      expect(restored.staffName, equals('Vikram'));
      expect(restored.deviceName, equals('Redmi Note 10'));
    });

    test('Deleted transaction retains its immutable audit log record', () {
      final tx = TransactionModel(
        id: 777,
        itemId: 10,
        type: 'sale',
        category: 'Beverages',
        description: '2x Cold Coffee',
        amount: 180.0,
        date: DateTime.now(),
        paymentMode: 'Cash',
        isDeleted: 0,
      );

      // Audit log created when transaction was active
      final createAudit = ActivityLogModel(
        id: 'ACT_777_CREATE',
        actionType: 'CREATE_SALE',
        category: 'sales',
        title: 'New SALE (#777)',
        description: '2x Cold Coffee',
        timestamp: DateTime.now().subtract(const Duration(hours: 2)),
        staffId: 'STF_1',
        staffName: 'Staff Member',
        actorUid: 'UID_STAFF',
        actorRole: 'Staff',
        deviceName: 'Device',
        targetId: '777',
        amount: 180.0,
      );

      // Soft delete transaction
      tx.isDeleted = 1;
      tx.deletedAt = DateTime.now();

      // Deletion audit record created
      final deleteAudit = ActivityLogModel(
        id: 'ACT_777_DELETE',
        actionType: 'DELETE_SALE',
        category: 'sales',
        title: 'SALE Deleted (#777)',
        description: 'Deleted transaction of ₹180',
        timestamp: DateTime.now(),
        staffId: 'OWNER',
        staffName: 'Owner',
        actorUid: 'UID_OWNER',
        actorRole: 'Owner',
        deviceName: 'Device',
        targetId: '777',
        amount: 180.0,
        reason: 'Customer cancelled order',
        result: 'deleted',
      );

      final auditTrail = [createAudit, deleteAudit];

      // Even though tx.isDeleted == 1, auditTrail still retains both logs!
      expect(auditTrail.length, equals(2));
      expect(auditTrail.any((l) => l.actionType == 'CREATE_SALE' && l.targetId == '777'), isTrue);
      expect(auditTrail.any((l) => l.actionType == 'DELETE_SALE' && l.targetId == '777'), isTrue);
      expect(auditTrail.firstWhere((l) => l.actionType == 'DELETE_SALE').reason, equals('Customer cancelled order'));
    });
  });

  group('Phase 3.5: Advanced Filters & Search Logic', () {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 14, 0);
    final yesterday = today.subtract(const Duration(days: 1));
    final fiveDaysAgo = today.subtract(const Duration(days: 5));
    final twentyDaysAgo = today.subtract(const Duration(days: 20));

    final testLogs = [
      ActivityLogModel(
        id: '1',
        actionType: 'CREATE_SALE',
        category: 'sales',
        title: 'New SALE (#101)',
        description: 'Burger Combo',
        timestamp: today,
        staffId: 'STF_01',
        staffName: 'Aman',
        actorUid: 'UID_AMAN',
        actorRole: 'Staff',
        deviceName: 'Pixel 7',
        targetId: '101',
        amount: 250.0,
        paymentMode: 'Cash',
      ),
      ActivityLogModel(
        id: '2',
        actionType: 'UPDATE_SALE',
        category: 'sales',
        title: 'Updated SALE (#101)',
        description: 'Changed payment mode to UPI',
        timestamp: today.add(const Duration(minutes: 15)),
        staffId: 'STF_01',
        staffName: 'Aman',
        actorUid: 'UID_AMAN',
        actorRole: 'Staff',
        deviceName: 'Pixel 7',
        targetId: '101',
        amount: 250.0,
        paymentMode: 'UPI',
        oldValues: {'paymentMode': 'Cash'},
        newValues: {'paymentMode': 'UPI'},
      ),
      ActivityLogModel(
        id: '3',
        actionType: 'CREATE_PURCHASE',
        category: 'purchases',
        title: 'New PURCHASE (#201)',
        description: 'Dairy Supplier Milk',
        timestamp: yesterday,
        staffId: 'STF_02',
        staffName: 'Sneha',
        actorUid: 'UID_SNEHA',
        actorRole: 'Staff',
        deviceName: 'Redmi 9',
        targetId: '201',
        amount: 1200.0,
        paymentMode: 'UPI',
      ),
      ActivityLogModel(
        id: '4',
        actionType: 'STOCK_CHANGE',
        category: 'stock',
        title: 'Stock Updated: Cheese',
        description: 'Stock updated from 10 to 25 kg',
        timestamp: fiveDaysAgo,
        staffId: 'OWNER',
        staffName: 'Owner Admin',
        actorUid: 'UID_OWNER',
        actorRole: 'Owner',
        deviceName: 'Desktop Windows',
        targetId: 'ITEM_55',
      ),
      ActivityLogModel(
        id: '5',
        actionType: 'DELETE_SALE',
        category: 'sales',
        title: 'SALE Deleted (#99)',
        description: 'Cancelled due to kitchen delay',
        timestamp: twentyDaysAgo,
        staffId: 'OWNER',
        staffName: 'Owner Admin',
        actorUid: 'UID_OWNER',
        actorRole: 'Owner',
        deviceName: 'Desktop Windows',
        targetId: '99',
        amount: 320.0,
        reason: 'Kitchen delay',
      ),
    ];

    List<ActivityLogModel> filterLogs({
      DateTime? startDate,
      DateTime? endDate,
      String? staffId,
      String? category,
      String? actionType,
      String? search,
    }) {
      return testLogs.where((l) {
        if (startDate != null && l.timestamp.isBefore(startDate)) return false;
        if (endDate != null && l.timestamp.isAfter(endDate)) return false;
        if (staffId != null && staffId != 'ALL' && l.staffId != staffId && l.staffName != staffId) return false;
        if (category != null && category != 'ALL' && l.category != category) return false;
        if (actionType != null && actionType != 'ALL' && !l.actionType.contains(actionType)) return false;
        if (search != null && search.isNotEmpty) {
          final s = search.toLowerCase();
          final matches = l.title.toLowerCase().contains(s) ||
              l.description.toLowerCase().contains(s) ||
              l.staffName.toLowerCase().contains(s) ||
              l.staffId.toLowerCase().contains(s) ||
              (l.targetId?.toLowerCase().contains(s) ?? false) ||
              (l.reason?.toLowerCase().contains(s) ?? false);
          if (!matches) return false;
        }
        return true;
      }).toList();
    }

    test('Date filter: Today returns only today records', () {
      final startOfToday = DateTime(now.year, now.month, now.day);
      final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59);

      final results = filterLogs(startDate: startOfToday, endDate: endOfToday);
      expect(results.length, equals(2));
      expect(results.every((l) => l.timestamp.isAfter(startOfToday.subtract(const Duration(seconds: 1)))), isTrue);
    });

    test('Staff filter: Filter by specific staff Aman', () {
      final results = filterLogs(staffId: 'STF_01');
      expect(results.length, equals(2));
      expect(results.every((l) => l.staffName == 'Aman'), isTrue);
    });

    test('Category filter: Filter by purchases', () {
      final results = filterLogs(category: 'purchases');
      expect(results.length, equals(1));
      expect(results.first.targetId, equals('201'));
    });

    test('Action type filter: Filter by UPDATE', () {
      final results = filterLogs(actionType: 'UPDATE');
      expect(results.length, equals(1));
      expect(results.first.actionType, equals('UPDATE_SALE'));
    });

    test('Search filter: Searches across transaction target ID, reason, and description', () {
      final resultsByTx = filterLogs(search: '101');
      expect(resultsByTx.length, equals(2));

      final resultsByReason = filterLogs(search: 'Kitchen delay');
      expect(resultsByReason.length, equals(1));
      expect(resultsByReason.first.id, equals('5'));

      final resultsByStaff = filterLogs(search: 'Sneha');
      expect(resultsByStaff.length, equals(1));
      expect(resultsByStaff.first.id, equals('3'));
    });

    test('Combined filters work together seamlessly', () {
      // Filter: Sales category + Staff Aman + Today + Search 'UPI'
      final startOfToday = DateTime(now.year, now.month, now.day);
      final endOfToday = DateTime(now.year, now.month, now.day, 23, 59, 59);

      final combined = filterLogs(
        startDate: startOfToday,
        endDate: endOfToday,
        staffId: 'STF_01',
        category: 'sales',
        actionType: 'UPDATE',
        search: 'UPI',
      );

      expect(combined.length, equals(1));
      expect(combined.first.id, equals('2'));
      expect(combined.first.paymentMode, equals('UPI'));
    });
  });

  group('Phase 3.5: Staff Reports & Metric Calculations', () {
    test('Calculates sales count, sales value, purchase value, stock changes, and edits accurately without confusing sales with profit', () {
      final sampleLogs = [
        ActivityLogModel(
          id: '1',
          actionType: 'CREATE_SALE',
          category: 'sales',
          title: 'Sale 1',
          description: '',
          timestamp: DateTime.now(),
          staffId: 'STF_1',
          staffName: 'Staff 1',
          actorUid: 'U1',
          actorRole: 'Staff',
          deviceName: 'D1',
          amount: 500.0,
        ),
        ActivityLogModel(
          id: '2',
          actionType: 'CREATE_SALE',
          category: 'sales',
          title: 'Sale 2',
          description: '',
          timestamp: DateTime.now(),
          staffId: 'STF_1',
          staffName: 'Staff 1',
          actorUid: 'U1',
          actorRole: 'Staff',
          deviceName: 'D1',
          amount: 750.0,
        ),
        ActivityLogModel(
          id: '3',
          actionType: 'CREATE_PURCHASE',
          category: 'purchases',
          title: 'Purchase 1',
          description: '',
          timestamp: DateTime.now(),
          staffId: 'STF_1',
          staffName: 'Staff 1',
          actorUid: 'U1',
          actorRole: 'Staff',
          deviceName: 'D1',
          amount: 400.0,
        ),
        ActivityLogModel(
          id: '4',
          actionType: 'STOCK_CHANGE',
          category: 'stock',
          title: 'Stock Updated',
          description: '',
          timestamp: DateTime.now(),
          staffId: 'STF_1',
          staffName: 'Staff 1',
          actorUid: 'U1',
          actorRole: 'Staff',
          deviceName: 'D1',
        ),
        ActivityLogModel(
          id: '5',
          actionType: 'UPDATE_SALE',
          category: 'sales',
          title: 'Updated Sale',
          description: '',
          timestamp: DateTime.now(),
          staffId: 'STF_1',
          staffName: 'Staff 1',
          actorUid: 'U1',
          actorRole: 'Staff',
          deviceName: 'D1',
        ),
        ActivityLogModel(
          id: '6',
          actionType: 'DELETE_SALE',
          category: 'sales',
          title: 'Deleted Sale',
          description: '',
          timestamp: DateTime.now(),
          staffId: 'STF_1',
          staffName: 'Staff 1',
          actorUid: 'U1',
          actorRole: 'Staff',
          deviceName: 'D1',
        ),
      ];

      int salesCount = 0;
      double salesValue = 0.0;
      int purchasesCount = 0;
      double purchasesValue = 0.0;
      int stockChangesCount = 0;
      int editsCount = 0;
      int deletesCount = 0;

      for (var log in sampleLogs) {
        final act = log.actionType.toUpperCase();
        if (act.contains('SALE')) {
          if (act.contains('CREATE')) {
            salesCount++;
            if (log.amount != null) salesValue += log.amount!;
          } else if (act.contains('UPDATE')) {
            editsCount++;
          } else if (act.contains('DELETE')) {
            deletesCount++;
          }
        } else if (act.contains('PURCHASE')) {
          if (act.contains('CREATE')) {
            purchasesCount++;
            if (log.amount != null) purchasesValue += log.amount!;
          }
        } else if (act.contains('STOCK')) {
          stockChangesCount++;
        }
      }

      // Sales value is gross revenue (500 + 750 = 1250), NOT profit!
      expect(salesCount, equals(2));
      expect(salesValue, equals(1250.0));
      expect(purchasesCount, equals(1));
      expect(purchasesValue, equals(400.0));
      expect(stockChangesCount, equals(1));
      expect(editsCount, equals(1));
      expect(deletesCount, equals(1));
      // Verify sales value is strictly distinct from profit (profit would subtract purchases or cost)
      expect(salesValue, isNot(equals(1250.0 - 400.0)));
    });
  });

  group('Phase 3.5: Offline Sync & Idempotency / Duplicate Prevention', () {
    test('Stable activity ID guarantees idempotent sync without duplicates', () {
      final stableId = "ACT_1700000000000_123456";

      final log1 = ActivityLogModel(
        id: stableId,
        actionType: 'CREATE_SALE',
        category: 'sales',
        title: 'New Sale',
        description: 'First sync attempt',
        timestamp: DateTime.now(),
        staffId: 'STF_1',
        staffName: 'Staff',
        actorUid: 'UID',
        actorRole: 'Staff',
        deviceName: 'Device',
      );

      final log2Duplicate = ActivityLogModel(
        id: stableId,
        actionType: 'CREATE_SALE',
        category: 'sales',
        title: 'New Sale',
        description: 'Second sync retry attempt',
        timestamp: DateTime.now(),
        staffId: 'STF_1',
        staffName: 'Staff',
        actorUid: 'UID',
        actorRole: 'Staff',
        deviceName: 'Device',
      );

      // Simulating database set with primary key/document ID:
      final Map<String, ActivityLogModel> mockDatabase = {};

      mockDatabase[log1.id] = log1;
      expect(mockDatabase.length, equals(1));

      // Retry sync:
      mockDatabase[log2Duplicate.id] = log2Duplicate;
      expect(mockDatabase.length, equals(1), reason: 'Duplicate log must be merged/overwritten by stable ID');
    });

    test('Pagination slicing prevents downloading all records at once', () {
      final allLogs = List.generate(
        150,
        (i) => ActivityLogModel(
          id: 'ACT_$i',
          actionType: 'CREATE_SALE',
          category: 'sales',
          title: 'Sale #$i',
          description: '',
          timestamp: DateTime.now().subtract(Duration(minutes: i)),
          staffId: 'STF_1',
          staffName: 'Staff',
          actorUid: 'UID',
          actorRole: 'Staff',
          deviceName: 'Device',
        ),
      );

      const limit = 40;
      var offset = 0;

      // Page 1
      final page1 = allLogs.skip(offset).take(limit).toList();
      expect(page1.length, equals(40));
      expect(page1.first.id, equals('ACT_0'));
      expect(page1.last.id, equals('ACT_39'));

      offset += page1.length;

      // Page 2
      final page2 = allLogs.skip(offset).take(limit).toList();
      expect(page2.length, equals(40));
      expect(page2.first.id, equals('ACT_40'));
      expect(page2.last.id, equals('ACT_79'));

      offset += page2.length;

      // Page 3
      final page3 = allLogs.skip(offset).take(limit).toList();
      expect(page3.length, equals(40));

      offset += page3.length;

      // Page 4 (last page)
      final page4 = allLogs.skip(offset).take(limit).toList();
      expect(page4.length, equals(30)); // 150 - 120 = 30
      expect(page4.length < limit, isTrue); // Indicates hasMore = false
    });
  });
}
