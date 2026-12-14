class StaffModel {
  int? id;
  String name;
  String role;
  double monthlySalary;
  DateTime joinDate;
  String contact;
  double totalLeaves;
  String? imagePath;
  String? imageUrl;
  int isSynced;
  double advance;
  double runtimeDeduction = 0.0;
  int isDeleted;
  DateTime? deletedAt;
  DateTime? updatedAt;
  String? licenseId;

  // New Staff Mode & Shift Fields
  bool isLoginEnabled;
  String staffCode;
  String loginPin;
  String permissions;
  String shiftInfo;
  String shiftHistory; // Added shift change history field (JSON string)

  StaffModel({
    this.id,
    required this.name,
    this.role = 'Staff',
    required this.monthlySalary,
    required this.joinDate,
    this.contact = '',
    this.totalLeaves = 0,
    this.imagePath,
    this.imageUrl,
    this.isSynced = 0,
    this.advance = 0,
    this.isDeleted = 0,
    this.deletedAt,
    this.updatedAt,
    this.licenseId,
    this.isLoginEnabled = false,
    this.staffCode = '',
    this.loginPin = '',
    this.permissions = '{"can_sale":true,"can_stock":false,"can_reports":false,"can_manage_staff":false}',
    this.shiftInfo = '8h (9 AM - 5 PM)',
    this.shiftHistory = '[]',
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'name': name,
      'role': role,
      'monthly_salary': monthlySalary,
      'join_date': joinDate.toIso8601String(),
      'contact': contact,
      'total_leaves': totalLeaves,
      'image_path': imagePath,
      'image_url': imageUrl,
      'is_synced': isSynced,
      'is_deleted': isDeleted,
      'deleted_at': deletedAt?.toIso8601String(),
      'updated_at': updatedAt?.toIso8601String() ?? DateTime.now().toIso8601String(),
      'license_id': licenseId ?? 'NONE',
      'is_login_enabled': isLoginEnabled ? 1 : 0,
      'staff_code': staffCode,
      'login_pin': loginPin,
      'permissions': permissions,
      'shift_info': shiftInfo,
      'shift_history': shiftHistory,
    };
  }

  factory StaffModel.fromMap(Map<String, dynamic> map) {
    bool toBool(dynamic value, {bool defaultValue = false}) {
      if (value == null) return defaultValue;
      if (value is bool) return value;
      if (value is num) return value != 0;
      if (value is String) {
        final lower = value.toLowerCase();
        return lower == 'true' || lower == '1' || lower == 'yes';
      }
      return defaultValue;
    }

    int? parseInt(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toInt();
      if (value is bool) return value ? 1 : 0;
      return int.tryParse(value.toString());
    }

    double parseDouble(dynamic value, double defaultValue) {
      if (value == null) return defaultValue;
      if (value is num) return value.toDouble();
      return double.tryParse(value.toString()) ?? defaultValue;
    }

    return StaffModel(
      id: parseInt(map['id']),
      name: (map['name'] ?? 'Unknown').toString().trim(),
      role: (map['role'] ?? 'Staff').toString().trim(),
      monthlySalary: parseDouble(map['monthly_salary'] ?? map['monthlySalary'], 0.0),
      joinDate: (map['join_date'] ?? map['joinDate']) != null
          ? DateTime.tryParse((map['join_date'] ?? map['joinDate']).toString()) ?? DateTime.now()
          : DateTime.now(),
      contact: (map['contact'] ?? '').toString().trim(),
      totalLeaves: parseDouble(map['total_leaves'] ?? map['totalLeaves'], 0.0),
      imagePath: (map['image_path'] ?? map['imagePath'])?.toString(),
      imageUrl: (map['image_url'] ?? map['imageUrl'])?.toString(),
      isSynced: parseInt(map['is_synced'] ?? map['isSynced'] ?? 0) ?? 0,
      advance: 0,
      isDeleted: parseInt(map['is_deleted'] ?? map['isDeleted'] ?? 0) ?? 0,
      deletedAt: (map['deleted_at'] ?? map['deletedAt']) != null ? DateTime.tryParse((map['deleted_at'] ?? map['deletedAt']).toString()) : null,
      updatedAt: (map['updated_at'] ?? map['updatedAt']) != null ? DateTime.tryParse((map['updated_at'] ?? map['updatedAt']).toString()) : null,
      licenseId: (map['license_id'] ?? map['licenseId'])?.toString(),
      isLoginEnabled: toBool(map['is_login_enabled'] ?? map['isLoginEnabled'] ?? map['login_enabled'] ?? map['loginEnabled']),
      staffCode: (map['staff_code'] ?? map['staffCode'] ?? map['staff_id'] ?? map['staffId'] ?? '').toString().trim(),
      loginPin: (map['login_pin'] ?? map['loginPin'] ?? map['pin'] ?? '').toString().trim(),
      permissions: map['permissions']?.toString() ?? '{"can_sale":true,"can_stock":false,"can_reports":false,"can_manage_staff":false}',
      shiftInfo: (map['shift_info'] ?? map['shiftInfo'] ?? '8h (9 AM - 5 PM)').toString().trim(),
      shiftHistory: (map['shift_history'] ?? map['shiftHistory'] ?? '[]').toString().trim(),
    );
  }

  double calculateCurrentPayable(double leaveDeduction) {
    if (monthlySalary <= 0) return 0.0;
    double net = monthlySalary - leaveDeduction - advance;
    return net < 0 ? 0.0 : net;
  }
}

class StaffAdvanceModel {
  int? id;
  int staffId;
  double amount;
  DateTime date;
  String status;
  int isSynced;
  DateTime? updatedAt;
  String? licenseId;

  StaffAdvanceModel({
    this.id,
    required this.staffId,
    required this.amount,
    required this.date,
    this.status = 'pending',
    this.isSynced = 0,
    this.updatedAt,
    this.licenseId,
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'staff_id': staffId,
      'amount': amount,
      'date': date.toIso8601String(),
      'status': status,
      'is_synced': isSynced,
      'updated_at': updatedAt?.toIso8601String() ?? date.toIso8601String(),
      'license_id': licenseId ?? 'NONE',
    };
  }

  factory StaffAdvanceModel.fromMap(Map<String, dynamic> map) {
    int? parseInt(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toInt();
      return int.tryParse(value.toString());
    }

    return StaffAdvanceModel(
      id: parseInt(map['id']),
      staffId: parseInt(map['staff_id']) ?? 0,
      amount: (map['amount'] as num? ?? 0).toDouble(),
      date: map['date'] != null
          ? DateTime.tryParse(map['date'].toString()) ?? DateTime.now()
          : DateTime.now(),
      status: map['status']?.toString() ?? 'pending',
      isSynced: parseInt(map['is_synced'] ?? 0) ?? 0,
      updatedAt: map['updated_at'] != null ? DateTime.tryParse(map['updated_at'].toString()) : null,
      licenseId: map['license_id']?.toString(),
    );
  }
}

class StaffLeaveModel {
  int? id;
  int staffId;
  DateTime date;
  double type; // 1.0 for full, 0.5 for half
  int isSynced;
  DateTime? updatedAt;
  String? licenseId;

  StaffLeaveModel({
    this.id,
    required this.staffId,
    required this.date,
    required this.type,
    this.isSynced = 0,
    this.updatedAt,
    this.licenseId,
  });

  Map<String, dynamic> toMap() {
    return {
      if (id != null) 'id': id,
      'staff_id': staffId,
      'date': DateTime(date.year, date.month, date.day).toIso8601String(),
      'type': type,
      'is_synced': isSynced,
      'updated_at': updatedAt?.toIso8601String() ?? date.toIso8601String(),
      'license_id': licenseId ?? 'NONE',
    };
  }

  factory StaffLeaveModel.fromMap(Map<String, dynamic> map) {
    int? parseInt(dynamic value) {
      if (value == null) return null;
      if (value is num) return value.toInt();
      return int.tryParse(value.toString());
    }

    return StaffLeaveModel(
      id: parseInt(map['id']),
      staffId: parseInt(map['staff_id']) ?? 0,
      date: map['date'] != null
          ? DateTime.tryParse(map['date'].toString()) ?? DateTime.now()
          : DateTime.now(),
      type: (map['type'] as num? ?? 0).toDouble(),
      isSynced: parseInt(map['is_synced'] ?? 0) ?? 0,
      updatedAt: map['updated_at'] != null ? DateTime.tryParse(map['updated_at'].toString()) : null,
      licenseId: map['license_id']?.toString(),
    );
  }
}
