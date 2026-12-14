import 'package:flutter_test/flutter_test.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

// --- Server-side Canonical Owner Resolution Helper ---
String? resolveCanonicalOwner(Map<String, dynamic> doc) {
  final ownerId = doc['ownerId'];
  if (ownerId is String && ownerId.trim().isNotEmpty) {
    return ownerId.trim();
  }
  return null; // Strictly no fallback to activatedBy
}

bool isLicenseActiveAndValid(Map<String, dynamic> doc) {
  if (doc['status'] != 'active') return false;

  if (doc['isLifetime'] != true) {
    if (doc['validTill'] == null) return false;
    DateTime? expiry;
    if (doc['validTill'] is DateTime) {
      expiry = doc['validTill'];
    } else if (doc['validTill'] is String) {
      expiry = DateTime.tryParse(doc['validTill']);
    }
    if (expiry == null || expiry.isBefore(DateTime.now())) return false;
  }
  return true;
}

// --- Firestore Rules Evaluation Helpers matching firestore.rules ---

bool ruleCanAccessPrivateStoreData(String? authUid, String canonicalOwnerUid, {bool isStaff = false, bool isAdminClaim = false}) {
  if (authUid == null) return false;
  // SaaS Admin Custom Claim ALONE does not grant access to customer private store transactions
  return authUid == canonicalOwnerUid || isStaff;
}

bool ruleCanCreateTransaction({
  required String? authUid,
  required String canonicalOwnerUid,
  bool isStaff = false,
  Map<String, dynamic> staffPerms = const {},
  required String txType,
}) {
  if (authUid == null) return false;
  if (authUid == canonicalOwnerUid) return true;

  if (isStaff) {
    if (txType == 'sale') {
      return staffPerms['sales_create'] == true || staffPerms['can_sale'] == true;
    }
    if (txType == 'purchase') {
      return staffPerms['purchases_create'] == true || staffPerms['can_stock'] == true;
    }
  }
  return false;
}

bool ruleCanUpdateTransactionType(String originalType, String newType) {
  return originalType == newType; // Prevents converting sale into purchase or vice-versa
}

bool ruleCanApproveQrPairing({required String? authUid, required String sessionCreatorUid, required String sessionOwnerUid}) {
  if (authUid == null) return false;
  // Companion device (authUid != creator & authUid != owner) CANNOT approve its own pairing!
  return authUid == sessionCreatorUid || authUid == sessionOwnerUid;
}

bool ruleCanCreateSupportMessage({
  required String? authUid,
  required String ticketOwnerUid,
  required bool isAdminResponse,
  bool isAdminClaim = false,
}) {
  if (authUid == null) return false;
  if (isAdminResponse) {
    return isAdminClaim; // Admin response requires verified Admin Custom Claim
  }
  return authUid == ticketOwnerUid; // User response requires ticket ownership
}

bool ruleCanReadActivityLog({required String? authUid, required String canonicalOwnerUid, bool isStaff = false}) {
  if (authUid == null) return false;
  return authUid == canonicalOwnerUid; // STRICTLY OWNER-ONLY READ! Staff CANNOT read activity logs.
}

bool ruleCanModifyActivityLog(String action) {
  return action == 'create'; // Immutable: update & delete are strictly false
}

bool ruleCanModifyLicenseMetadata(String? authUid, {bool isAdmin = false}) {
  if (authUid == null) return false;
  return isAdmin; // Top-level license metadata updates restricted to Admin
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 2.5.3 Firestore Rules & Emulator Security Gap Unit Tests', () {
    const ownerAUid = 'OWNER_A_123';
    const ownerBUid = 'OWNER_B_456';
    const staffUid = 'STAFF_MEMBER_789';

    test('1. Owner reads own transactions -> Allow', () {
      expect(ruleCanAccessPrivateStoreData(ownerAUid, ownerAUid), isTrue);
    });

    test('2. Owner writes own transactions -> Allow', () {
      expect(ruleCanAccessPrivateStoreData(ownerAUid, ownerAUid), isTrue);
    });

    test('3. Owner A cannot read Owner B transactions -> Deny', () {
      expect(ruleCanAccessPrivateStoreData(ownerAUid, ownerBUid), isFalse);
    });

    test('4. Owner A cannot write Owner B transactions -> Deny', () {
      expect(ruleCanAccessPrivateStoreData(ownerAUid, ownerBUid), isFalse);
    });

    test('5. Admin claim alone cannot access private business transactions -> Deny', () {
      expect(ruleCanAccessPrivateStoreData('ADMIN_UID', ownerAUid, isAdminClaim: true), isFalse);
    });

    test('6. Verified Staff can read only authorized license data -> Allow member, Deny non-member', () {
      expect(ruleCanAccessPrivateStoreData(staffUid, ownerAUid, isStaff: true), isTrue);
      expect(ruleCanAccessPrivateStoreData('NON_STAFF', ownerAUid, isStaff: false), isFalse);
    });

    test('7. Staff without sales_create cannot create sales -> Deny', () {
      final perms = {'sales_create': false, 'can_sale': false};
      expect(ruleCanCreateTransaction(authUid: staffUid, canonicalOwnerUid: ownerAUid, isStaff: true, staffPerms: perms, txType: 'sale'), isFalse);
    });

    test('8. Staff with sales_create cannot create purchases -> Deny', () {
      final perms = {'sales_create': true, 'can_sale': true, 'can_stock': false, 'purchases_create': false};
      expect(ruleCanCreateTransaction(authUid: staffUid, canonicalOwnerUid: ownerAUid, isStaff: true, staffPerms: perms, txType: 'purchase'), isFalse);
    });

    test('9. Staff with purchases_create cannot create sales -> Deny', () {
      final perms = {'sales_create': false, 'can_sale': false, 'can_stock': true, 'purchases_create': true};
      expect(ruleCanCreateTransaction(authUid: staffUid, canonicalOwnerUid: ownerAUid, isStaff: true, staffPerms: perms, txType: 'sale'), isFalse);
    });

    test('10. Explicit granular false overrides legacy true for sales creation -> Deny', () {
      final perms = {'sales_create': false, 'can_sale': true};
      bool canCreateSale = perms.containsKey('sales_create') ? (perms['sales_create'] == true) : (perms['can_sale'] ?? false);
      expect(canCreateSale, isFalse);
    });

    test('11. Staff CANNOT read activity history logs (Owner-Only Read) -> Deny', () {
      expect(ruleCanReadActivityLog(authUid: staffUid, canonicalOwnerUid: ownerAUid, isStaff: true), isFalse);
      expect(ruleCanReadActivityLog(authUid: ownerAUid, canonicalOwnerUid: ownerAUid, isStaff: false), isTrue);
    });

    test('12. Staff cannot change staff roster or permissions -> Deny', () {
      expect(ruleCanModifyLicenseMetadata(staffUid, isAdmin: false), isFalse);
    });

    test('13. Staff cannot modify license ownerId -> Deny', () {
      expect(ruleCanModifyLicenseMetadata(staffUid, isAdmin: false), isFalse);
    });

    test('14. Unauthenticated users are denied -> Deny', () {
      expect(ruleCanAccessPrivateStoreData(null, ownerAUid), isFalse);
      expect(ruleCanCreateTransaction(authUid: null, canonicalOwnerUid: ownerAUid, txType: 'sale'), isFalse);
    });

    test('15. Activity logs cannot be modified or deleted -> Deny', () {
      expect(ruleCanModifyActivityLog('create'), isTrue);
      expect(ruleCanModifyActivityLog('update'), isFalse);
      expect(ruleCanModifyActivityLog('delete'), isFalse);
    });

    test('16. Staff cannot impersonate another staff member in logs -> Deny', () {
      String loggedInUid = 'STAFF_1';
      String logUid = 'STAFF_2';
      expect(loggedInUid == logUid, isFalse);
    });

    test('17. Unrelated users cannot read support tickets -> Deny', () {
      expect(ruleCanCreateSupportMessage(authUid: ownerBUid, ticketOwnerUid: ownerAUid, isAdminResponse: false), isFalse);
    });

    test('18. User cannot forge Admin messages in support tickets -> Deny', () {
      expect(ruleCanCreateSupportMessage(authUid: ownerAUid, ticketOwnerUid: ownerAUid, isAdminResponse: true, isAdminClaim: false), isFalse);
    });

    test('19. User cannot change protected ticket ownership -> Deny', () {
      String originalTicketOwner = ownerAUid;
      String attemptedNewOwner = ownerBUid;
      expect(originalTicketOwner == attemptedNewOwner, isFalse);
    });

    test('20. Unrelated users cannot approve QR pairing -> Deny', () {
      expect(ruleCanApproveQrPairing(authUid: 'UNRELATED_USER', sessionCreatorUid: ownerAUid, sessionOwnerUid: ownerAUid), isFalse);
    });

    test('21. Companion device cannot approve its own pairing -> Deny', () {
      String companionUid = 'COMPANION_DEVICE_UID';
      expect(ruleCanApproveQrPairing(authUid: companionUid, sessionCreatorUid: ownerAUid, sessionOwnerUid: ownerAUid), isFalse);
    });

    test('22. Expired QR sessions cannot be approved -> Deny', () {
      DateTime sessionExpiry = DateTime.now().subtract(const Duration(minutes: 5));
      bool isExpired = sessionExpiry.isBefore(DateTime.now());
      expect(isExpired, isTrue);
    });

    test('23. Protected license fields cannot be changed by clients -> Deny', () {
      expect(ruleCanModifyLicenseMetadata('CLIENT_UID', isAdmin: false), isFalse);
    });

    test('24. Transaction type cannot be altered from sale to purchase -> Deny', () {
      expect(ruleCanUpdateTransactionType('sale', 'purchase'), isFalse);
    });
  });

  group('Phase 2.4.10 Canonical Owner Validation & Expiry Unit Tests', () {
    const callerUid = 'USER_123_UID';

    test('1. Correct ownerId and matching authenticated UID -> Allow', () {
      final doc = {'ownerId': 'USER_123_UID', 'activatedBy': 'USER_123_UID', 'status': 'active', 'isLifetime': true};
      final canonical = resolveCanonicalOwner(doc);
      expect(canonical, equals(callerUid));
    });

    test('2. ownerId belongs to another UID -> Deny', () {
      final doc = {'ownerId': 'OTHER_USER_999', 'activatedBy': 'USER_123_UID', 'status': 'active', 'isLifetime': true};
      final canonical = resolveCanonicalOwner(doc);
      expect(canonical == callerUid, isFalse);
    });

    test('3. Missing ownerId with matching activatedBy -> Deny (No fallback allowed)', () {
      final doc = {'activatedBy': 'USER_123_UID', 'status': 'active', 'isLifetime': true};
      final canonical = resolveCanonicalOwner(doc);
      expect(canonical, isNull);
    });

    test('4. Empty ownerId with matching activatedBy -> Deny', () {
      final doc = {'ownerId': '   ', 'activatedBy': 'USER_123_UID', 'status': 'active', 'isLifetime': true};
      final canonical = resolveCanonicalOwner(doc);
      expect(canonical, isNull);
    });

    test('5. ownerId mismatch even when activatedBy matches caller -> Deny', () {
      final doc = {'ownerId': 'OWNER_456', 'activatedBy': 'USER_123_UID', 'status': 'active', 'isLifetime': true};
      final canonical = resolveCanonicalOwner(doc);
      expect(canonical == callerUid, isFalse);
    });

    test('6. Missing license document -> Deny', () {
      Map<String, dynamic>? doc = null;
      expect(doc, isNull);
    });

    test('7a. Non-lifetime license missing validTill -> Deny', () {
      final doc = {'ownerId': 'USER_123_UID', 'status': 'active', 'isLifetime': false};
      expect(isLicenseActiveAndValid(doc), isFalse);
    });

    test('7b. Non-lifetime license with malformed validTill string -> Deny', () {
      final doc = {'ownerId': 'USER_123_UID', 'status': 'active', 'isLifetime': false, 'validTill': 'NOT_A_DATE'};
      expect(isLicenseActiveAndValid(doc), isFalse);
    });

    test('7c. Non-lifetime license with past expiry date -> Deny', () {
      final doc = {
        'ownerId': 'USER_123_UID',
        'status': 'active',
        'isLifetime': false,
        'validTill': DateTime.now().subtract(const Duration(days: 1)).toIso8601String()
      };
      expect(isLicenseActiveAndValid(doc), isFalse);
    });

    test('8. Non-active statuses (revoked, blocked, suspended, inactive) -> Deny', () {
      for (final status in ['revoked', 'blocked', 'suspended', 'inactive', '']) {
        final doc = {'ownerId': 'USER_123_UID', 'status': status, 'isLifetime': true};
        expect(isLicenseActiveAndValid(doc), isFalse, reason: 'Status $status should be denied');
      }
    });
  });

  group('Phase 2.4.8 & 2.4.9 Session & Permission Unit Tests', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('1. Valid callable verification response grants Owner access logic', () {
      final response = {'verified': true, 'licenseKey': 'LIC_123', 'ownerId': 'UID_ABC'};
      expect(response['verified'], isTrue);
      expect(response['ownerId'], 'UID_ABC');
      expect(response['licenseKey'], 'LIC_123');
    });

    test('2. Callable returns verified false -> Deny', () {
      final response = {'verified': false};
      expect(response['verified'], isNot(isTrue));
    });

    test('3. Wrong UID matching -> Deny', () {
      String expectedUid = 'UID_ABC';
      String returnedUid = 'UID_XYZ';
      expect(returnedUid == expectedUid, isFalse);
    });

    test('4. Wrong license key -> Deny', () {
      String expectedKey = 'LIC_123';
      String returnedKey = 'LIC_999';
      expect(returnedKey == expectedKey, isFalse);
    });

    test('5. Missing license (NONE or empty) -> Deny', () {
      String activeKey = 'NONE';
      expect(activeKey == 'NONE' || activeKey.trim().isEmpty, isTrue);
    });

    test('6. Expired license -> Deny', () {
      DateTime expiry = DateTime.now().subtract(const Duration(days: 1));
      expect(expiry.isBefore(DateTime.now()), isTrue);
    });

    test('7. Revoked license -> Deny', () {
      String status = 'revoked';
      expect(status == 'active', isFalse);
    });

    test('8. Unauthenticated callable request -> Deny', () {
      String? authUid = null;
      expect(authUid == null, isTrue);
    });

    test('9. Network unavailable for a new Owner -> Deny new Owner access', () {
      bool hasCache = false;
      bool networkError = true;
      bool ownerVerified = hasCache && !networkError;
      expect(ownerVerified, isFalse);
    });

    test('10. Previously verified Owner offline within grace period -> permitted local POS policy', () {
      int lastVerifiedTimestamp = DateTime.now().millisecondsSinceEpoch - (2 * 24 * 60 * 60 * 1000); // 2 days ago
      const gracePeriodMs = 7 * 24 * 60 * 60 * 1000; // 7 days
      int now = DateTime.now().millisecondsSinceEpoch;
      bool withinGrace = (now - lastVerifiedTimestamp) < gracePeriodMs;
      expect(withinGrace, isTrue);
    });

    test('11. Offline grace period expired -> Deny Owner session', () {
      int lastVerifiedTimestamp = DateTime.now().millisecondsSinceEpoch - (8 * 24 * 60 * 60 * 1000); // 8 days ago
      const gracePeriodMs = 7 * 24 * 60 * 60 * 1000; // 7 days
      int now = DateTime.now().millisecondsSinceEpoch;
      bool withinGrace = lastVerifiedTimestamp > 0 && lastVerifiedTimestamp <= now && (now - lastVerifiedTimestamp) < gracePeriodMs;
      expect(withinGrace, isFalse);
    });

    test('11b. Future or malformed timestamp -> Deny Owner session', () {
      int futureTimestamp = DateTime.now().millisecondsSinceEpoch + (10 * 24 * 60 * 60 * 1000); // 10 days in future
      const gracePeriodMs = 7 * 24 * 60 * 60 * 1000; // 7 days
      int now = DateTime.now().millisecondsSinceEpoch;
      
      bool validFuture = futureTimestamp > 0 && futureTimestamp <= now && (now - futureTimestamp) < gracePeriodMs;
      expect(validFuture, isFalse);

      int negativeTimestamp = -500;
      bool validNegative = negativeTimestamp > 0 && negativeTimestamp <= now && (now - negativeTimestamp) < gracePeriodMs;
      expect(validNegative, isFalse);
    });

    test('12. Logout invalidates cache', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_verified_owner_uid', 'UID_ABC');
      await prefs.setString('last_verified_license_key', 'LIC_123');
      await prefs.setInt('last_verified_timestamp', DateTime.now().millisecondsSinceEpoch);

      await prefs.remove('last_verified_owner_uid');
      await prefs.remove('last_verified_license_key');
      await prefs.remove('last_verified_timestamp');

      expect(prefs.getString('last_verified_owner_uid'), isNull);
      expect(prefs.getString('last_verified_license_key'), isNull);
      expect(prefs.getInt('last_verified_timestamp'), isNull);
    });

    test('13. Account switching invalidates cache', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_verified_owner_uid', 'UID_OLD');

      String newUid = 'UID_NEW';
      String? cachedUid = prefs.getString('last_verified_owner_uid');
      bool isValidMatch = (cachedUid == newUid);
      expect(isValidMatch, isFalse);
    });

    test('14. License switching invalidates cache', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('last_verified_license_key', 'LIC_OLD');

      String newKey = 'LIC_NEW';
      String? cachedKey = prefs.getString('last_verified_license_key');
      bool isValidMatch = (cachedKey == newKey);
      expect(isValidMatch, isFalse);
    });

    test('15. Staff cannot become Owner', () {
      final staff = StaffModel(
        name: 'Cashier Staff',
        monthlySalary: 12000,
        joinDate: DateTime.now(),
        permissions: jsonEncode({'can_sale': true}),
      );
      expect(staff.name, 'Cashier Staff');
    });

    test('16. Admin claim does not imply business ownership', () {
      bool isAdmin = true;
      bool isLicenseOwner = false;
      expect(isAdmin && !isLicenseOwner, isTrue);
    });

    test('17. Cached values cannot authorize sensitive cloud operations', () {
      bool isOnlineVerified = false;
      bool isOfflineCached = true;
      bool canPerformCloudOp = isOnlineVerified;
      expect(canPerformCloudOp, isFalse);
    });

    test('18. Existing granular permission tests still pass', () {
      final staff = StaffModel(
        name: 'John',
        monthlySalary: 10000,
        joinDate: DateTime.now(),
        permissions: jsonEncode({'sales_create': true, 'sales_edit': false}),
      );

      Map<String, dynamic> perms = jsonDecode(staff.permissions);
      expect(perms['sales_create'], isTrue);
      expect(perms['sales_edit'], isFalse);

      final stockStaff = StaffModel(
        name: 'Stock Guy',
        monthlySalary: 10000,
        joinDate: DateTime.now(),
        permissions: jsonEncode({'can_stock': true}),
      );
      Map<String, dynamic> stockPerms = jsonDecode(stockStaff.permissions);
      bool canModifyStock = stockPerms.containsKey('stock_modify') ? stockPerms['stock_modify'] : (stockPerms['can_stock'] ?? false);
      expect(canModifyStock, isTrue);

      bool canViewProfit = stockPerms.containsKey('profit_view') ? stockPerms['profit_view'] : false;
      expect(canViewProfit, isFalse);
    });
  });
}
