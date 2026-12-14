import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/services/firebase_service.dart';

class StaffAuthProvider with ChangeNotifier {
  StaffModel? _currentStaff;
  bool _isStaffLoggedIn = false;
  bool _isLoading = true;
  StreamSubscription? _staffStatusSub;

  StaffModel? get currentStaff => _currentStaff;
  bool get isStaffLoggedIn => _isStaffLoggedIn;
  bool get isLoading => _isLoading;

  StaffAuthProvider() {
    loadStaffSession();
  }

  @override
  void dispose() {
    _staffStatusSub?.cancel();
    super.dispose();
  }

  Future<void> loadStaffSession() async {
    _isLoading = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      final staffData = prefs.getString('current_staff_session');
      final licenseKey = prefs.getString('staff_license_key');

      if (staffData != null && licenseKey != null && licenseKey.isNotEmpty) {
        FirebaseService.activeLicenseKey = licenseKey;
        _currentStaff = StaffModel.fromMap(jsonDecode(staffData));
        _isStaffLoggedIn = true;

        // Start listening to real-time revocation status
        listenToStaffStatusRealTime(licenseKey, _currentStaff?.id);
      } else {
        _currentStaff = null;
        _isStaffLoggedIn = false;
      }
    } catch (e) {
      debugPrint("Error loading staff session: $e");
      _isStaffLoggedIn = false;
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> loginStaff(StaffModel staff, String licenseKey) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('current_staff_session', jsonEncode(staff.toMap()));
      await prefs.setString('staff_license_key', licenseKey);

      FirebaseService.activeLicenseKey = licenseKey;
      _currentStaff = staff;
      _isStaffLoggedIn = true;

      // Listen to real-time status updates in Firestore
      listenToStaffStatusRealTime(licenseKey, staff.id);

      notifyListeners();
    } catch (e) {
      debugPrint("Error saving staff session: $e");
    }
  }

  Future<void> logoutStaff() async {
    try {
      await _staffStatusSub?.cancel();
      _staffStatusSub = null;

      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('current_staff_session');
      await prefs.remove('staff_license_key');

      FirebaseService.activeLicenseKey = 'NONE';
      _currentStaff = null;
      _isStaffLoggedIn = false;
      notifyListeners();
    } catch (e) {
      debugPrint("Error clearing staff session: $e");
    }
  }

  /// Listens to real-time revocation / status changes of the logged in staff member in Firestore.
  /// If the Owner disables login or deletes the staff, logs out instantly in real time!
  void listenToStaffStatusRealTime(String licenseKey, int? staffId) async {
    if (licenseKey.isEmpty || staffId == null) return;
    await _staffStatusSub?.cancel();

    try {
      final docRef = FirebaseFirestore.instance
          .collection('licenses')
          .doc(licenseKey)
          .collection('staff')
          .doc(staffId.toString());

      _staffStatusSub = docRef.snapshots().listen((snapshot) async {
        if (snapshot.exists && snapshot.data() != null) {
          final data = snapshot.data()!;
          final bool isLoginEnabled = data['is_login_enabled'] == 1 ||
              data['isLoginEnabled'] == true ||
              data['login_enabled'] == true;
          final bool isDeleted = (data['is_deleted'] ?? 0) == 1;

          if (!isLoginEnabled || isDeleted) {
            debugPrint("🚫 Real-Time Revocation: Staff $staffId login disabled by owner.");
            await logoutStaff();
          } else {
            // Update permissions in real-time if changed by Admin
            if (data['permissions'] != null && _currentStaff != null) {
              _currentStaff!.permissions = data['permissions'].toString();
              notifyListeners();
            }
          }
        } else if (!snapshot.exists && _isStaffLoggedIn) {
          // Staff document deleted from cloud
          debugPrint("🚫 Real-Time Revocation: Staff $staffId deleted from cloud.");
          await logoutStaff();
        }
      }, onError: (e) {
        debugPrint("Staff status real-time listener error: $e");
      });
    } catch (e) {
      debugPrint("Error initializing staff real-time listener: $e");
    }
  }

  /// Granular permission check for Staff members.
  /// Owner (Firebase user) returns true for all features.
  bool hasPermission(String permission) {
    if (_currentStaff == null) return true; // Default to true for owner (Firebase session)

    // CRITICAL SECURITY: Staff must never access activity logs or profit views
    if (permission == 'activity_logs_view' ||
        permission == 'profit_view' ||
        permission == 'can_view_profit') {
      return false;
    }

    try {
      final perms = jsonDecode(_currentStaff!.permissions);

      // 1. Sales & POS Permissions
      if (permission == 'can_sale' || permission == 'sales_view') {
        return perms['can_sale'] ?? perms['sales_view'] ?? true;
      }
      if (permission == 'can_give_discount' || permission == 'discount_view') {
        return perms['can_give_discount'] ?? false;
      }
      if (permission == 'can_edit_price' || permission == 'edit_price_view') {
        return perms['can_edit_price'] ?? false;
      }
      if (permission == 'can_delete_order' || permission == 'delete_order_view') {
        return perms['can_delete_order'] ?? false;
      }

      // 2. Inventory & Stock Permissions
      if (permission == 'can_stock' || permission == 'stock_view') {
        return perms['can_stock'] ?? false;
      }
      if (permission == 'can_manage_items' || permission == 'items_view') {
        return perms['can_manage_items'] ?? false;
      }

      // 3. Reports & Staff Management
      if (permission == 'can_reports' || permission == 'reports_view') {
        return perms['can_reports'] ?? false;
      }
      if (permission == 'can_manage_staff' || permission == 'staff_view') {
        return perms['can_manage_staff'] ?? false;
      }

      return perms[permission] ?? false;
    } catch (e) {
      debugPrint("Error checking permission: $e");
      return false;
    }
  }
}
