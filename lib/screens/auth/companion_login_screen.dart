import 'dart:io';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/services/license_service.dart';
import 'package:apna_hisaab/services/firebase_service.dart';
import 'package:apna_hisaab/screens/auth/auth_wrapper.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:permission_handler/permission_handler.dart';

class CompanionLoginScreen extends StatefulWidget {
  const CompanionLoginScreen({super.key});

  @override
  State<CompanionLoginScreen> createState() => _CompanionLoginScreenState();
}

class _CompanionLoginScreenState extends State<CompanionLoginScreen> {
  final MobileScannerController _scannerController = MobileScannerController();
  final TextEditingController _codeController = TextEditingController();

  bool _isProcessing = false;
  bool _hasCameraPermission = false;
  String? _statusText;

  @override
  void initState() {
    super.initState();
    _requestCameraPermission();
    _codeController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  Future<void> _requestCameraPermission() async {
    try {
      final status = await Permission.camera.request();
      if (status.isGranted && mounted) {
        setState(() {
          _hasCameraPermission = true;
        });
      }
    } catch (e) {
      debugPrint("Camera permission error: $e");
    }
  }

  @override
  void dispose() {
    _scannerController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) async {
    if (_isProcessing) return;

    final List<Barcode> barcodes = capture.barcodes;
    for (final barcode in barcodes) {
      final rawValue = barcode.rawValue?.trim();
      if (rawValue != null && rawValue.isNotEmpty) {
        String code = rawValue;
        if (code.startsWith('APNA_HISAAB_STAFF_QR:')) {
          _processStaffQrCode(code);
          break;
        } else if (code.startsWith('APNA_HISAAB_PAIRING:')) {
          code = code.replaceFirst('APNA_HISAAB_PAIRING:', '').trim();
          if (code.length == 6 && int.tryParse(code) != null) {
            _processPairingCode(code);
            break;
          }
        } else if (code.length == 6 && int.tryParse(code) != null) {
          _processPairingCode(code);
          break;
        }
      }
    }
  }

  Future<void> _processStaffQrCode(String payload) async {
    final parts = payload.split(':');
    if (parts.length < 4) return;

    final licenseKey = parts[1].trim();
    final staffCode = parts[2].trim();
    final staffIdStr = parts[3].trim();

    setState(() {
      _isProcessing = true;
      _statusText = 'Logging in as staff member ($staffCode)...';
    });

    try {
      await LicenseService.ensureAuth();

      // Fetch staff document from Cloud Firestore with multi-fallback search
      final docRef = FirebaseFirestore.instance
          .collection('licenses')
          .doc(licenseKey)
          .collection('staff')
          .doc(staffIdStr);

      DocumentSnapshot<Map<String, dynamic>>? doc = await docRef.get();

      // Fallback 1: Query by integer 'id' field
      if (!doc.exists) {
        final intId = int.tryParse(staffIdStr);
        if (intId != null) {
          final snap = await FirebaseFirestore.instance
              .collection('licenses')
              .doc(licenseKey)
              .collection('staff')
              .where('id', isEqualTo: intId)
              .limit(1)
              .get();
          if (snap.docs.isNotEmpty) doc = snap.docs.first;
        }
      }

      // Fallback 2: Query by 'staff_code' or 'staffCode'
      if (!doc.exists && staffCode.isNotEmpty) {
        var snap = await FirebaseFirestore.instance
            .collection('licenses')
            .doc(licenseKey)
            .collection('staff')
            .where('staff_code', isEqualTo: staffCode)
            .limit(1)
            .get();
        if (snap.docs.isNotEmpty) {
          doc = snap.docs.first;
        } else {
          snap = await FirebaseFirestore.instance
              .collection('licenses')
              .doc(licenseKey)
              .collection('staff')
              .where('staffCode', isEqualTo: staffCode)
              .limit(1)
              .get();
          if (snap.docs.isNotEmpty) doc = snap.docs.first;
        }
      }

      // Fallback 3: Query all staff docs under this license
      if (!doc.exists) {
        final allSnap = await FirebaseFirestore.instance
            .collection('licenses')
            .doc(licenseKey)
            .collection('staff')
            .get();
        for (var d in allSnap.docs) {
          final map = d.data();
          final String dId = map['id']?.toString() ?? d.id;
          final String dCode = map['staff_code']?.toString() ?? map['staffCode']?.toString() ?? '';
          if (dId == staffIdStr || (staffCode.isNotEmpty && dCode == staffCode)) {
            doc = d;
            break;
          }
        }
      }

      if (doc == null || !doc.exists) {
        setState(() {
          _isProcessing = false;
          _statusText = null;
        });
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Staff member not found or revoked.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final data = doc.data()!;
      final bool isLoginEnabled = data['is_login_enabled'] == 1 ||
          data['isLoginEnabled'] == true ||
          data['login_enabled'] == true;

      if (!isLoginEnabled) {
        setState(() {
          _isProcessing = false;
          _statusText = null;
        });
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('This staff login has been disabled by the store owner.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final staffModel = StaffModel.fromMap(data);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('license_key', licenseKey);
      FirebaseService.activeLicenseKey = licenseKey;

      if (!mounted) return;
      final staffAuthProvider = Provider.of<StaffAuthProvider>(context, listen: false);
      await staffAuthProvider.loginStaff(staffModel, licenseKey);
      await prefs.setBool('is_companion_device', false);

      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (c) => const AuthWrapper()),
          (route) => false,
        );
      }
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _statusText = null;
      });
      if (mounted) {
        String errorMsg = e.toString();
        if (errorMsg.contains('permission-denied')) {
          errorMsg = 'Firestore Permission Denied: Enable Anonymous Auth in Firebase Console & Publish updated Firestore Rules.';
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Staff QR Login Error: $errorMsg'),
            backgroundColor: Colors.red,
            duration: const Duration(seconds: 5),
          ),
        );
      }
    }
  }

  Future<void> _processPairingCode(String code) async {
    if (code.length != 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter a valid 6-digit pairing code'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    setState(() {
      _isProcessing = true;
      _statusText = 'Connecting to primary device...';
    });

    try {
      // 1. Ensure Firebase Auth session exists BEFORE performing any Firestore operations
      await LicenseService.ensureAuth();

      final docRef = LicenseService.firestore.collection('pairing_sessions').doc(code);
      final doc = await docRef.get();

      if (!doc.exists) {
        setState(() {
          _isProcessing = false;
          _statusText = null;
        });
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Invalid or expired QR/pairing code'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final data = doc.data() as Map<String, dynamic>;
      final expiresAt = (data['expiresAt'] as num?)?.toInt();
      final createdAt = (data['createdAt'] as num?)?.toInt();
      final nowMs = DateTime.now().millisecondsSinceEpoch;

      bool isExpired = false;
      if (expiresAt != null) {
        isExpired = nowMs > expiresAt;
      } else if (createdAt != null) {
        isExpired = (nowMs - createdAt) > (5 * 60 * 1000); // 5 minutes
      }

      if (isExpired) {
        setState(() {
          _isProcessing = false;
          _statusText = null;
        });
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Pairing code expired. Please generate a new code on primary device.'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }

      final licenseKey = data['licenseKey'];
      final deviceName = await LicenseService.getDeviceId();

      // Send connection request with device name
      await docRef.update({
        'status': 'requesting',
        'deviceName': deviceName,
      });

      setState(() {
        _statusText = 'Waiting for owner approval on primary device ($deviceName)...';
      });

      // Listen via real-time stream instead of polling for instant response (up to 60s timeout)
      bool approved = false;
      StreamSubscription? sub;
      final completer = Completer<bool>();

      sub = docRef.snapshots().listen((snapshot) {
        if (!snapshot.exists) {
          if (!completer.isCompleted) completer.complete(false);
          return;
        }
        final snapData = snapshot.data() as Map<String, dynamic>?;
        final status = snapData?['status'];
        if (status == 'approved') {
          if (!completer.isCompleted) completer.complete(true);
        } else if (status == 'rejected') {
          if (!completer.isCompleted) completer.complete(false);
        }
      }, onError: (e) {
        debugPrint("Pairing stream error: $e");
      });

      try {
        approved = await completer.future.timeout(const Duration(seconds: 60));
      } catch (_) {
        approved = false;
      } finally {
        sub?.cancel();
      }

      if (!approved) {
        setState(() {
          _isProcessing = false;
          _statusText = null;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Pairing request timed out or was rejected'),
              backgroundColor: Colors.red,
            ),
          );
        }
        return;
      }

      // Re-fetch approved doc to get staff/owner details assigned by admin on primary device
      final approvedDoc = await docRef.get();
      final approvedData = approvedDoc.data() as Map<String, dynamic>? ?? {};

      final actorType = approvedData['actorType'] ?? 'owner';
      final staffName = approvedData['staffName'] ?? 'Store Owner';
      final staffCode = approvedData['staffCode'] ?? 'OWNER';
      final staffRole = approvedData['staffRole'] ?? 'Owner';
      final staffPermissions = approvedData['staffPermissions'] ?? '{}';
      final staffId = approvedData['staffId'];

      // Activate license locally & mark as companion device or staff session
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('license_key', licenseKey);
      FirebaseService.activeLicenseKey = licenseKey;

      if (actorType == 'staff') {
        final staffModel = StaffModel(
          id: staffId is int ? staffId : int.tryParse(staffId?.toString() ?? '0'),
          name: staffName,
          role: staffRole,
          staffCode: staffCode,
          monthlySalary: 0,
          joinDate: DateTime.now(),
          isLoginEnabled: true,
          permissions: staffPermissions,
        );
        final staffAuthProvider = Provider.of<StaffAuthProvider>(context, listen: false);
        await staffAuthProvider.loginStaff(staffModel, licenseKey);
        await prefs.setBool('is_companion_device', false);
      } else {
        await prefs.setBool('is_companion_device', true);
      }

      // Ensure Firebase Auth session exists
      await LicenseService.ensureAuth();

      // Fetch and cache store profile from cloud so Business Card shows store name
      try {
        final profileDoc = await FirebaseFirestore.instance
            .collection('licenses')
            .doc(licenseKey)
            .collection('profile')
            .doc('business_info')
            .get();
        if (profileDoc.exists && profileDoc.data() != null) {
          final pData = profileDoc.data()!;
          if (pData['business_name'] != null) await prefs.setString('business_name', pData['business_name']);
          if (pData['owner_name'] != null) await prefs.setString('owner_name', pData['owner_name']);
          if (pData['contact'] != null) await prefs.setString('contact', pData['contact']);
          if (pData['address'] != null) await prefs.setString('address', pData['address']);
          if (pData['logo_path'] != null) await prefs.setString('logo_path', pData['logo_path']);
          if (pData['footer_note'] != null) await prefs.setString('footer_note', pData['footer_note']);
        }
      } catch (e) {
        debugPrint("Companion profile fetch note: $e");
      }

      // Safely register/update device in connected_devices
      try {
        await LicenseService.firestore.collection('connected_devices').doc(code).set({
          'deviceId': code,
          'deviceName': deviceName,
          'actorName': staffName,
          'actorRole': staffRole,
          'staffCode': staffCode,
          'actorType': actorType,
          'loginTime': FieldValue.serverTimestamp(),
          'licenseKey': licenseKey,
        }, SetOptions(merge: true));
      } catch (e) {
        debugPrint("Connected device registry note: $e");
      }

      if (mounted) {
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (c) => const AuthWrapper()),
          (route) => false,
        );
      }
    } catch (e) {
      setState(() {
        _isProcessing = false;
        _statusText = null;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context);
    final isDesktop = Platform.isWindows || Platform.isLinux || Platform.isMacOS;

    return Scaffold(
      backgroundColor: profile.scaffoldColor,
      appBar: AppBar(
        elevation: 0,
        title: const Text(
          'Companion Device Pairing',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Colors.white),
        ),
        flexibleSpace: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [profile.themeColor.withValues(alpha: 0.8), profile.themeColor],
            ),
          ),
        ),
      ),
      body: SingleChildScrollView(
        child: Column(
          children: [
            const SizedBox(height: 20),
            // Content Views
            !isDesktop
                ? Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Scan Staff / Owner QR Code',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: profile.textColor),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Text(
                          'Align the 1:1 QR frame below with the QR code on the primary device screen.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: profile.secondaryTextColor),
                        ),
                      ),
                      const SizedBox(height: 16),

                      // 1:1 Aspect Ratio Square Scanner View with Overlay Frame
                      Center(
                        child: Container(
                          width: 280,
                          height: 280,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: profile.themeColor, width: 3),
                            boxShadow: [
                              BoxShadow(
                                color: profile.themeColor.withValues(alpha: 0.25),
                                blurRadius: 20,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Stack(
                            children: [
                              _hasCameraPermission
                                  ? MobileScanner(
                                      controller: _scannerController,
                                      onDetect: _onDetect,
                                    )
                                  : Container(
                                      color: Colors.black,
                                      child: Center(
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            const Icon(Icons.camera_alt_outlined, color: Colors.white54, size: 36),
                                            const SizedBox(height: 8),
                                            const Text(
                                              "Camera Access Needed",
                                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                                            ),
                                            const SizedBox(height: 12),
                                            ElevatedButton(
                                              onPressed: _requestCameraPermission,
                                              style: ElevatedButton.styleFrom(
                                                backgroundColor: profile.themeColor,
                                                foregroundColor: Colors.white,
                                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                              ),
                                              child: const Text("ALLOW CAMERA", style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                              // 1:1 Target Frame Overlay
                              Container(
                                decoration: BoxDecoration(
                                  border: Border.all(color: Colors.white70, width: 2),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                              if (_isProcessing)
                                Container(
                                  color: Colors.black.withValues(alpha: 0.8),
                                  child: Center(
                                    child: Column(
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        const CircularProgressIndicator(color: Colors.white),
                                        const SizedBox(height: 16),
                                        Padding(
                                          padding: const EdgeInsets.symmetric(horizontal: 16),
                                          child: Text(
                                            _statusText ?? 'Connecting...',
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                                          ),
                                        ),
                                        const SizedBox(height: 24),
                                        TextButton.icon(
                                          onPressed: () {
                                            setState(() {
                                              _isProcessing = false;
                                              _statusText = null;
                                            });
                                          },
                                          icon: const Icon(Icons.cancel_rounded, color: Colors.redAccent, size: 18),
                                          label: const Text('CANCEL', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.bold, fontSize: 12)),
                                          style: TextButton.styleFrom(
                                            backgroundColor: Colors.white.withValues(alpha: 0.1),
                                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 24),
                      // Quick Manual Code Entry Box directly below scanner
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Column(
                          children: [
                            Text(
                              'OR ENTER 6-DIGIT CODE BELOW',
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: profile.secondaryTextColor, letterSpacing: 1),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: _codeController,
                                    keyboardType: TextInputType.number,
                                    maxLength: 6,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: profile.textColor, letterSpacing: 4),
                                    decoration: InputDecoration(
                                      counterText: '',
                                      hintText: '000000',
                                      filled: true,
                                      fillColor: profile.cardColor,
                                      contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(16), borderSide: BorderSide.none),
                                      suffixIcon: _codeController.text.isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(Icons.clear_rounded, size: 18),
                                              onPressed: () => _codeController.clear(),
                                            )
                                          : null,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                ElevatedButton(
                                  onPressed: _isProcessing ? null : () => _processPairingCode(_codeController.text.trim()),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: profile.themeColor,
                                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                                  ),
                                  child: _isProcessing
                                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                      : const Icon(Icons.arrow_forward_rounded, color: Colors.white),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                    ],
                  )
                : Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(color: profile.themeColor.withValues(alpha: 0.1), shape: BoxShape.circle),
                          child: Icon(Icons.password_rounded, size: 48, color: profile.themeColor),
                        ),
                        const SizedBox(height: 24),
                        Text('Enter 6-Digit Pairing Code', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: profile.textColor)),
                        const SizedBox(height: 8),
                        Text('Enter the 6-digit code shown on the primary device screen to pair instantly.', textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: profile.secondaryTextColor)),
                        const SizedBox(height: 32),

                        TextField(
                          controller: _codeController,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: profile.textColor, letterSpacing: 8),
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: '000000',
                            filled: true,
                            fillColor: profile.cardColor,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(20), borderSide: BorderSide.none),
                            suffixIcon: _codeController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 20),
                                    onPressed: () => _codeController.clear(),
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(height: 24),

                        ElevatedButton(
                          onPressed: _isProcessing ? null : () => _processPairingCode(_codeController.text.trim()),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: profile.themeColor,
                            minimumSize: const Size(double.infinity, 54),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                          ),
                          child: _isProcessing
                              ? const CircularProgressIndicator(color: Colors.white)
                              : const Text('CONNECT & LOGIN', style: TextStyle(fontWeight: FontWeight.w900, letterSpacing: 1, color: Colors.white)),
                        ),
                      ],
                    ),
                  ),
          ],
        ),
      ),
    );
  }
}
