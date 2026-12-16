import 'dart:io';

import 'package:flutter/material.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/services/firebase_service.dart';
import 'package:apna_hisaab/core/sync/central_sync_engine.dart';
import 'package:apna_hisaab/core/sync/outbox_repository.dart';

class StaffProvider with ChangeNotifier {
  List<StaffModel> _staffList = [];
  final FirebaseService _firebaseService = FirebaseService();
  bool _isSyncing = false;
  DateTime _selectedMonth = DateTime.now();

  List<StaffModel> get staffList => _staffList.where((s) => s.isDeleted == 0).toList();
  List<StaffModel> get deletedStaff => _staffList.where((s) => s.isDeleted == 1).toList();
  List<StaffModel> get allStaff => _staffList;
  bool get isSyncing => _isSyncing;
  DateTime get selectedMonth => _selectedMonth;

  void setSelectedMonth(DateTime month) {
    _selectedMonth = month;
    fetchStaff();
  }

  StaffProvider() {
    fetchStaff();
    _setupConnectivityListener();
    CentralSyncEngine.instance.addChangeListener((entityType) async {
      if (entityType == 'staff' || entityType == 'staff_leave' || entityType == 'staff_advance' || entityType == 'shift_history') {
        await fetchStaff();
      }
    });
  }

  void _setupConnectivityListener() {
    Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> results) {
      if (results.any((result) => result != ConnectivityResult.none)) {
        syncAllPendingStaff();
      }
    });
  }

  Future<void> fetchStaff() async {
    try {
      _staffList = await DatabaseHelper.instance.getAllStaff();
      
      for (var staff in _staffList) {
        final advances = await getStaffAdvances(staff.id!);
        // Sum ALL advances for the selected month (both pending and settled)
        // This ensures historical reports show correct totals and Net Payable resets to 0 when settled.
        final monthlyAdvances = advances.where((a) => 
          a.date.year == _selectedMonth.year && a.date.month == _selectedMonth.month
        ).toList();
        staff.advance = monthlyAdvances.fold(0.0, (sum, item) => sum + item.amount);
        
        final leaves = await getStaffLeaves(staff.id!);
        
        // Accurate Deduction: Based on actual days in the selected month
        double totalDeduction = 0;
        double totalLeavesCount = 0;
        
        for (var leave in leaves) {
          // Only deduct for leaves in the selected month
          if (leave.date.year == _selectedMonth.year && leave.date.month == _selectedMonth.month) {
            int daysInMonth = DateUtils.getDaysInMonth(leave.date.year, leave.date.month);
            double perDaySalary = staff.monthlySalary / daysInMonth;
            totalDeduction += leave.type * perDaySalary;
            totalLeavesCount += leave.type;
          }
        }
        
        staff.totalLeaves = totalLeavesCount;
        staff.runtimeDeduction = totalDeduction; 
      }
      notifyListeners();
    } catch (e) {
      debugPrint("Error fetching staff: $e");
    }
  }

  // To check if there's any upcoming leave in the next 3 days
  List<StaffLeaveModel> getUpcomingLeaves(int staffId) {
    // This needs to be called after leaves are loaded or from a cached list
    // For simplicity, we can fetch it when needed or keep a global map
    return []; // Placeholder for now, will implement in the UI or here
  }

  Future<List<StaffLeaveModel>> getStaffLeaves(int staffId) async {
    final db = await DatabaseHelper.instance.database;
    final result = await db.query('staff_leave', where: 'staff_id = ?', whereArgs: [staffId]);
    return result.map((json) => StaffLeaveModel.fromMap(json)).toList();
  }

  Future<void> toggleLeave(int staffId, DateTime date) async {
    try {
      final db = await DatabaseHelper.instance.database;
      final dateStr = DateTime(date.year, date.month, date.day).toIso8601String();
      
      final existing = await db.query('staff_leave', 
        where: 'staff_id = ? AND date = ?', 
        whereArgs: [staffId, dateStr]
      );

      if (existing.isEmpty) {
        // Add Full Leave (1.0)
        final leave = StaffLeaveModel(staffId: staffId, date: date, type: 1.0);
        int id = await db.insert('staff_leave', leave.toMap());
        leave.id = id;
        
        await OutboxRepository.instance.enqueue(
          entityType: 'staff_leave',
          entityId: id.toString(),
          action: 'INSERT',
          payload: leave.toMap(),
        );
        try {
          await _firebaseService.syncStaffLeave(leave);
          await DatabaseHelper.instance.updateSyncStatus('staff_leave', id, 1);
        } catch (e) {
          debugPrint("Leave Sync Error: $e");
        }
      } else {
        final currentType = (existing.first['type'] as num).toDouble();
        final leaveId = existing.first['id'] as int;
        
        if (currentType == 1.0) {
          // Switch to Half Day (0.5)
          await db.update('staff_leave', {'type': 0.5, 'is_synced': 0}, where: 'id = ?', whereArgs: [leaveId]);
          final updatedLeave = StaffLeaveModel.fromMap({...existing.first, 'type': 0.5});
          await OutboxRepository.instance.enqueue(
            entityType: 'staff_leave',
            entityId: leaveId.toString(),
            action: 'UPDATE',
            payload: updatedLeave.toMap(),
          );
          try {
            await _firebaseService.syncStaffLeave(updatedLeave);
            await DatabaseHelper.instance.updateSyncStatus('staff_leave', leaveId, 1);
          } catch (e) {
            debugPrint("Leave Update Sync Error: $e");
          }
        } else {
          // Remove Leave (Present / Work Day)
          await db.delete('staff_leave', where: 'id = ?', whereArgs: [leaveId]);
          await OutboxRepository.instance.enqueue(
            entityType: 'staff_leave',
            entityId: leaveId.toString(),
            action: 'DELETE',
            payload: {'id': leaveId, 'is_deleted': 1},
          );
          try {
            await _firebaseService.deleteStaffLeave(leaveId);
          } catch (e) {
            debugPrint("Leave Delete Sync Error: $e");
          }
        }
      }
      CentralSyncEngine.instance.processOutboxQueue();
      await fetchStaff();
    } catch (e) {
      debugPrint("Error toggling leave: $e");
    }
  }

  Future<List<StaffAdvanceModel>> getStaffAdvances(int staffId) async {
    final db = await DatabaseHelper.instance.database;
    final result = await db.query('staff_advance', where: 'staff_id = ?', whereArgs: [staffId], orderBy: 'date DESC');
    return result.map((json) => StaffAdvanceModel.fromMap(json)).toList();
  }

  Future<void> addAdvance(int staffId, double amount) async {
    try {
      final advance = StaffAdvanceModel(
        staffId: staffId,
        amount: amount,
        date: _selectedMonth.year == DateTime.now().year && _selectedMonth.month == DateTime.now().month
            ? DateTime.now()
            : DateTime(_selectedMonth.year, _selectedMonth.month, 1, 12, 0),
      );
      
      final db = await DatabaseHelper.instance.database;
      int id = await db.insert('staff_advance', advance.toMap());
      advance.id = id;
      
      // Update the main staff record's cached advance sum
      await fetchStaff();
      
      // Sync to Firebase
      try {
        await _firebaseService.syncStaffAdvance(advance);
        await DatabaseHelper.instance.updateSyncStatus('staff_advance', id, 1);
      } catch (e) {
        debugPrint("Advance Sync Error: $e");
      }
    } catch (e) {
      debugPrint("Error adding advance: $e");
    }
  }

  Future<void> syncAllPendingStaff() async {
    if (_isSyncing) return;
    _isSyncing = true;
    try {
      // Sync staff members
      final unsyncedStaff = await DatabaseHelper.instance.getUnsyncedData('staff');
      for (var map in unsyncedStaff) {
        final staff = StaffModel.fromMap(map);
        await _firebaseService.syncStaff(staff);
        await DatabaseHelper.instance.updateSyncStatus('staff', staff.id!, 1);
      }
      
      // Sync staff advances
      final unsyncedAdvances = await DatabaseHelper.instance.getUnsyncedData('staff_advance');
      for (var map in unsyncedAdvances) {
        final advance = StaffAdvanceModel.fromMap(map);
        await _firebaseService.syncStaffAdvance(advance);
        await DatabaseHelper.instance.updateSyncStatus('staff_advance', advance.id!, 1);
      }

      // Sync staff leaves
      final unsyncedLeaves = await DatabaseHelper.instance.getUnsyncedData('staff_leave');
      for (var map in unsyncedLeaves) {
        final leave = StaffLeaveModel.fromMap(map);
        await _firebaseService.syncStaffLeave(leave);
        await DatabaseHelper.instance.updateSyncStatus('staff_leave', leave.id!, 1);
      }

      await fetchStaff();
    } catch (e) {
      debugPrint("Background Staff Sync Error: $e");
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  Future<void> addStaff(StaffModel staff) async {
    try {
      staff.name = staff.name.trim();
      staff.role = staff.role.trim();
      staff.isSynced = 0;
      double initialAdvance = staff.advance;
      staff.advance = 0;

      // Auto-generate staff code if empty or STF_
      if (staff.staffCode.trim().isEmpty || staff.staffCode.startsWith('STF_')) {
        int nextNum = 101 + _staffList.length;
        staff.staffCode = "STF-$nextNum";
      }

      // Auto-generate 4-digit PIN if empty
      if (staff.loginPin.trim().isEmpty) {
        int nextPin = 1234 + (_staffList.length * 11);
        staff.loginPin = nextPin.toString();
      }

      // 1. Insert to local DB to get ID
      int id = await DatabaseHelper.instance.insertStaff(staff);
      staff.id = id;

      // 2. Handle initial advance (if any)
      if (initialAdvance > 0) {
        final advance = StaffAdvanceModel(
          staffId: id,
          amount: initialAdvance,
          date: staff.joinDate,
        );
        final db = await DatabaseHelper.instance.database;
        int advId = await db.insert('staff_advance', advance.toMap());
        advance.id = advId;
        
        try {
          await _firebaseService.syncStaffAdvance(advance);
          await DatabaseHelper.instance.updateSyncStatus('staff_advance', advId, 1);
        } catch (e) {
          debugPrint("Initial Advance Sync Error: $e");
        }
      }

      // 3. Process and upload image if exists
      if (staff.imagePath != null && staff.imagePath!.isNotEmpty) {
        final file = File(staff.imagePath!);
        if (await file.exists()) {
          final imageUrl = await _firebaseService.uploadStaffImage(file, id.toString());
          if (imageUrl != null) {
            staff.imageUrl = imageUrl;
            // Update local DB with imageUrl immediately
            await DatabaseHelper.instance.updateStaff(staff);
          }
        }
      }

      // 4. Refresh local list
      await fetchStaff();

      // 5. Sync final staff record (including imageUrl) to Firebase
      try {
        await _firebaseService.syncStaff(staff);
        await DatabaseHelper.instance.updateSyncStatus('staff', id, 1);
      } catch (e) {
        debugPrint("Immediate Staff Sync Failed: $e");
      }
    } catch (e) {
      debugPrint("Error adding staff: $e");
    }
  }

  Future<void> updateStaff(StaffModel staff) async {
    try {
      staff.name = staff.name.trim();
      staff.role = staff.role.trim();

      // 1. Find the old staff data to get the old image path
      final oldStaff = _staffList.firstWhere((s) => s.id == staff.id);
      final String? oldLocalPath = oldStaff.imagePath;

      staff.isSynced = 0;
      
      // 2. If image has changed, upload new one and delete old local file
      if (staff.imagePath != null && staff.imagePath!.isNotEmpty && 
          staff.imagePath != oldLocalPath && !staff.imagePath!.startsWith('http')) {
        
        final file = File(staff.imagePath!);
        if (await file.exists()) {
          final imageUrl = await _firebaseService.uploadStaffImage(file, staff.id.toString());
          if (imageUrl != null) {
            staff.imageUrl = imageUrl;
            
            // Delete OLD local file from phone to save space
            if (oldLocalPath != null && oldLocalPath.isNotEmpty) {
              final oldFile = File(oldLocalPath);
              if (await oldFile.exists()) {
                await oldFile.delete();
                debugPrint("Deleted old local image: $oldLocalPath");
              }
            }
          }
        }
      }

      await DatabaseHelper.instance.updateStaff(staff);
      await fetchStaff();
      
      try {
        await _firebaseService.syncStaff(staff);
        await DatabaseHelper.instance.updateSyncStatus('staff', staff.id!, 1);
      } catch (e) {
        debugPrint("Update Staff Sync Error: $e");
      }
    } catch (e) {
      debugPrint("Error updating staff: $e");
    }
  }

  Future<void> softDeleteStaff(int id) async {
    try {
      await DatabaseHelper.instance.softDeleteStaff(id);
      int index = _staffList.indexWhere((s) => s.id == id);
      if (index != -1) {
        _staffList[index].isDeleted = 1;
        _staffList[index].deletedAt = DateTime.now();
        _staffList[index].isSynced = 0;
        try {
          await _firebaseService.syncStaff(_staffList[index]);
          await DatabaseHelper.instance.updateSyncStatus('staff', id, 1);
        } catch (e) {
          debugPrint("Soft Delete Sync Error: $e");
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint("Error soft deleting staff: $e");
    }
  }

  Future<void> restoreStaff(int id) async {
    try {
      await DatabaseHelper.instance.restoreStaff(id);
      int index = _staffList.indexWhere((s) => s.id == id);
      if (index != -1) {
        _staffList[index].isDeleted = 0;
        _staffList[index].deletedAt = null;
        _staffList[index].isSynced = 0;
        try {
          await _firebaseService.syncStaff(_staffList[index]);
          await DatabaseHelper.instance.updateSyncStatus('staff', id, 1);
        } catch (e) {
          debugPrint("Restore Sync Error: $e");
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint("Error restoring staff: $e");
    }
  }

  Future<void> permanentDeleteStaff(int id) async {
    try {
      final staff = _staffList.firstWhere((s) => s.id == id);
      if (staff.imagePath != null && staff.imagePath!.isNotEmpty) {
        final file = File(staff.imagePath!);
        if (await file.exists()) await file.delete();
      }

      final db = await DatabaseHelper.instance.database;
      await db.delete('staff_advance', where: 'staff_id = ?', whereArgs: [id]);
      await db.delete('staff_leave', where: 'staff_id = ?', whereArgs: [id]);

      await DatabaseHelper.instance.permanentDeleteStaff(id);
      await _firebaseService.deleteStaff(id);
      _staffList.removeWhere((s) => s.id == id);
      notifyListeners();
    } catch (e) {
      debugPrint("Error permanent deleting staff: $e");
    }
  }

  Future<void> updateAdvance(StaffAdvanceModel advance) async {
    try {
      final db = await DatabaseHelper.instance.database;
      await db.update('staff_advance', advance.toMap(), where: 'id = ?', whereArgs: [advance.id]);
      
      // Sync to Firebase
      try {
        await _firebaseService.syncStaffAdvance(advance);
        await DatabaseHelper.instance.updateSyncStatus('staff_advance', advance.id!, 1);
      } catch (e) {
        debugPrint("Update Advance Sync Error: $e");
      }
      
      await fetchStaff();
    } catch (e) {
      debugPrint("Error updating advance: $e");
    }
  }

  Future<void> deleteAdvance(int id) async {
    try {
      final db = await DatabaseHelper.instance.database;
      await db.delete('staff_advance', where: 'id = ?', whereArgs: [id]);
      
      // Sync to Firebase
      await _firebaseService.deleteStaffAdvance(id);
      
      await fetchStaff();
    } catch (e) {
      debugPrint("Error deleting advance: $e");
    }
  }

  Future<void> clearStaffAdvances(int staffId) async {
    try {
      final db = await DatabaseHelper.instance.database;
      await db.delete('staff_advance', where: 'staff_id = ?', whereArgs: [staffId]);
      
      // Update from Firebase (Delete docs)
      await _firebaseService.deleteStaffAdvancesByStaffId(staffId);
      
      await fetchStaff();
    } catch (e) {
      debugPrint("Error clearing advances: $e");
    }
  }
  Future<void> clearStaffLeaves(int staffId) async {
    try {
      final db = await DatabaseHelper.instance.database;
      await db.delete('staff_leave', where: 'staff_id = ?', whereArgs: [staffId]);
      
      // Update from Firebase (Delete docs)
      await _firebaseService.deleteStaffLeavesByStaffId(staffId);

      await fetchStaff();
    } catch (e) {
      debugPrint("Error clearing leaves: $e");
    }
  }

  Future<void> settleMonth(int staffId, DateTime month, double netPayable) async {
    try {
      final db = await DatabaseHelper.instance.database;
      final monthStart = DateTime(month.year, month.month, 1).toIso8601String();
      final monthEnd = DateTime(month.year, month.month + 1, 0, 23, 59, 59).toIso8601String();

      // 1. Mark existing pending advances as 'settled' for this month
      await db.update(
        'staff_advance',
        {'status': 'settled', 'is_synced': 0, 'updated_at': DateTime.now().toIso8601String()},
        where: 'staff_id = ? AND status = ? AND date >= ? AND date <= ?',
        whereArgs: [staffId, 'pending', monthStart, monthEnd]
      );

      // 2. Add the remaining Net Payable as a 'settled' entry to close the month
      if (netPayable > 0) {
        final finalPayment = StaffAdvanceModel(
          staffId: staffId,
          amount: netPayable,
          date: DateTime.now(),
          status: 'settled',
        );
        int id = await db.insert('staff_advance', finalPayment.toMap());
        finalPayment.id = id;
        try {
          await _firebaseService.syncStaffAdvance(finalPayment);
          await DatabaseHelper.instance.updateSyncStatus('staff_advance', id, 1);
        } catch (e) {
          debugPrint("Final Payment Sync Error: $e");
        }
      }
      
      await fetchStaff();
      await syncAllPendingStaff();
    } catch (e) {
      debugPrint("Error settling month: $e");
    }
  }

  double calculatePayable(StaffModel staff) {
    return staff.calculateCurrentPayable(staff.runtimeDeduction);
  }

  double calculateLeaveDeduction(StaffModel staff) {
    return staff.runtimeDeduction;
  }

  double calculateAdvanceTotal(StaffModel staff) {
    return staff.advance;
  }

  List<StaffLeaveModel> getMonthlyLeaves(int staffId) {
    // This is a placeholder that returns a list based on the runtime total 
    // Since leaves are already calculated into runtimeDeduction, we can 
    // derive a count or use a dedicated list if your provider has it.
    // For now, let's return a simulated list to avoid the error.
    return [];
  }

  DateTime calculateNextSalaryDate(DateTime joinDate) {
    DateTime now = DateTime.now();
    DateTime nextMonth = DateTime(now.year, now.month + 1, joinDate.day);
    if (nextMonth.month != (now.month + 1) % 12 && nextMonth.month != 12) {
       return DateTime(now.year, now.month + 2, 0);
    }
    return nextMonth;
  }

  Future<void> updateStaffLoginDetails(int staffId, bool enabled, String code, String pin, String permissions) async {
    try {
      final index = _staffList.indexWhere((s) => s.id == staffId);
      if (index != -1) {
        final staff = _staffList[index];
        staff.isLoginEnabled = enabled;
        staff.staffCode = code;
        staff.loginPin = pin;
        staff.permissions = permissions;
        staff.isSynced = 0;
        
        await DatabaseHelper.instance.updateStaff(staff);
        await _firebaseService.syncStaff(staff);
        await DatabaseHelper.instance.updateSyncStatus('staff', staffId, 1);
        notifyListeners();
      }
    } catch (e) {
      debugPrint("Error updating staff login details: $e");
    }
  }

  Future<StaffModel?> getStaffByCode(String code) async {
    final searchCode = code.trim().toUpperCase();
    try {
      // 1. Local Search
      await fetchStaff();
      final localStaff = _staffList.where(
        (s) => s.staffCode.trim().toUpperCase() == searchCode && s.isLoginEnabled && s.isDeleted == 0,
      );
      if (localStaff.isNotEmpty) {
        debugPrint("✅ STAFF_PROVIDER: Found staff locally: ${localStaff.first.name}");
        return localStaff.first;
      }

      // 2. Cloud Fallback
      debugPrint("🔍 STAFF_PROVIDER: Checking Cloud for Code: $searchCode");
      final cloudStaff = await _firebaseService.fetchAllStaff();
      
      if (cloudStaff.isNotEmpty) {
        debugPrint("📊 STAFF_PROVIDER: Found ${cloudStaff.length} staff in cloud. Codes: ${cloudStaff.map((s) => s.staffCode).toList()}");
        
        final match = cloudStaff.where(
          (s) => s.staffCode.trim().toUpperCase() == searchCode && s.isLoginEnabled && s.isDeleted == 0
        );

        if (match.isNotEmpty) {
          final staff = match.first;
          debugPrint("✅ STAFF_PROVIDER: Match found in cloud: ${staff.name}");
          // Save to local for next time
          await DatabaseHelper.instance.insertStaff(staff..isSynced = 1);
          await fetchStaff();
          return staff;
        }
      }
      debugPrint("❌ STAFF_PROVIDER: No match found for $searchCode");
      return null;
    } catch (e) {
      debugPrint("🔥 STAFF_PROVIDER: Error finding staff: $e");
      return null;
    }
  }

  double get totalMonthlySalary => _staffList.where((s) => s.isDeleted == 0).fold(0, (sum, s) => sum + s.monthlySalary);
  double get totalAdvanceGiven => _staffList.where((s) => s.isDeleted == 0).fold(0, (sum, s) => sum + s.advance);
  double get totalNetPayable => _staffList.where((s) => s.isDeleted == 0).fold(0, (sum, s) => sum + s.calculateCurrentPayable(s.runtimeDeduction));
}
