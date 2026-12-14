import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'dart:math';
import 'dart:async';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/providers/staff_provider.dart';
import 'package:apna_hisaab/models/staff_model.dart';
import 'package:apna_hisaab/services/firebase_service.dart';
import 'package:apna_hisaab/services/license_service.dart';

class QrPairingScreen extends StatefulWidget {
  const QrPairingScreen({super.key});

  @override
  State<QrPairingScreen> createState() => _QrPairingScreenState();
}

class _QrPairingScreenState extends State<QrPairingScreen> {
  String? _pairingSessionId;
  StreamSubscription? _sessionSub;
  bool _isApproved = false;
  String? _connectingDevice;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _generatePairingSession();
    });
  }

  Future<void> _generatePairingSession() async {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    final user = FirebaseAuth.instance.currentUser;

    String licenseKey = FirebaseService.activeLicenseKey;
    if (licenseKey == 'NONE' || licenseKey.isEmpty) {
      licenseKey = profile.licenseKey;
    }
    if (licenseKey == 'NONE' || licenseKey.isEmpty) {
      if (user?.uid != null && user!.uid.isNotEmpty) {
        licenseKey = "USR_${user.uid}";
      } else if (user?.email != null && user!.email!.isNotEmpty) {
        licenseKey = user.email!.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
      } else {
        licenseKey = await LicenseService.getDeviceId();
      }
    }

    final sessionId = (100000 + Random().nextInt(900000)).toString();

    // Set state IMMEDIATELY so QR Code displays with ZERO delay
    if (mounted) {
      setState(() => _pairingSessionId = sessionId);
    }

    final now = DateTime.now();
    final expiresAt = now.add(const Duration(minutes: 5));

    // Async write session to Firestore in background
    LicenseService.firestore.collection('pairing_sessions').doc(sessionId).set({
      'pairingCode': sessionId,
      'licenseKey': licenseKey,
      'status': 'pending',
      'deviceName': '',
      'createdAt': now.millisecondsSinceEpoch,
      'expiresAt': expiresAt.millisecondsSinceEpoch,
    }).catchError((e) {
      debugPrint("Error writing pairing session: $e");
    });

    // Listen for connection request from scanning device
    _sessionSub = LicenseService.firestore.collection('pairing_sessions').doc(sessionId).snapshots().listen((doc) {
      if (doc.exists && mounted) {
        final data = doc.data() as Map<String, dynamic>;
        final status = data['status'];
        final deviceName = data['deviceName'] ?? 'Unknown Device';

        if (status == 'requesting') {
          setState(() {
            _connectingDevice = deviceName;
          });
        }
      }
    }, onError: (e) {
      debugPrint("Pairing listener error: $e");
    });
  }

  Future<void> _approveConnection() async {
    if (_pairingSessionId == null) return;

    final staffProvider = Provider.of<StaffProvider>(context, listen: false);
    await staffProvider.fetchStaff();
    final staffList = staffProvider.allStaff.where((s) => s.isDeleted == 0).toList();

    dynamic selectedTarget = 'owner';

    if (!mounted) return;
    await showDialog(
      context: context,
      builder: (context) {
        dynamic tempSelected = 'owner';
        return StatefulBuilder(
          builder: (context, setDialogState) => AlertDialog(
            title: const Text('Assign Login Account / Staff'),
            content: SizedBox(
              width: double.maxFinite,
              child: ListView(
                shrinkWrap: true,
                children: [
                  RadioListTile<dynamic>(
                    title: const Text('Store Owner / Main Admin', style: TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: const Text('Full access to all features'),
                    value: 'owner',
                    groupValue: tempSelected,
                    onChanged: (val) => setDialogState(() => tempSelected = val),
                  ),
                  const Divider(),
                  if (staffList.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(8.0),
                      child: Text('No active staff members found.', style: TextStyle(color: Colors.grey)),
                    )
                  else
                    ...staffList.map((staff) => RadioListTile<dynamic>(
                          title: Text(staff.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                          subtitle: Text('Code: ${staff.staffCode} | Role: ${staff.role}'),
                          value: staff,
                          groupValue: tempSelected,
                          onChanged: (val) => setDialogState(() => tempSelected = val),
                        )),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
              ElevatedButton(
                onPressed: () {
                  selectedTarget = tempSelected;
                  Navigator.pop(context);
                },
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green),
                child: const Text('APPROVE & LOGIN'),
              ),
            ],
          ),
        );
      },
    );

    String actorName = 'Store Owner';
    String actorRole = 'Owner';
    String staffCode = 'OWNER';
    String actorType = 'owner';
    String permissions = '{}';
    int? staffId;

    if (selectedTarget is StaffModel) {
      actorName = selectedTarget.name;
      actorRole = selectedTarget.role;
      staffCode = selectedTarget.staffCode.isNotEmpty ? selectedTarget.staffCode : 'STF_${selectedTarget.id}';
      actorType = 'staff';
      permissions = selectedTarget.permissions;
      staffId = selectedTarget.id;
    }

    await LicenseService.firestore.collection('pairing_sessions').doc(_pairingSessionId).update({
      'status': 'approved',
      'actorType': actorType,
      'staffId': staffId,
      'staffName': actorName,
      'staffCode': staffCode,
      'staffRole': actorRole,
      'staffPermissions': permissions,
    });

    if (!mounted) return;
    final user = FirebaseAuth.instance.currentUser;
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    String effectiveKey = FirebaseService.activeLicenseKey;
    if (effectiveKey == 'NONE' || effectiveKey.trim().isEmpty) {
      effectiveKey = profile.licenseKey;
    }
    if (effectiveKey == 'NONE' || effectiveKey.trim().isEmpty) {
      if (user?.uid != null && user!.uid.isNotEmpty) {
        effectiveKey = "USR_${user.uid}";
      }
    }

    final deviceKey = _connectingDevice ?? 'Companion Device';
    await LicenseService.firestore.collection('connected_devices').doc(_pairingSessionId).set({
      'deviceId': _pairingSessionId,
      'deviceName': deviceKey,
      'actorName': actorName,
      'actorRole': actorRole,
      'staffCode': staffCode,
      'actorType': actorType,
      'loginTime': FieldValue.serverTimestamp(),
      'licenseKey': effectiveKey,
    }, SetOptions(merge: true));

    // await LicenseService.logStoreActivity(
    //   actionType: 'STAFF_PAIRING',
    //   title: 'Device Logged In',
    //   description: 'Device: $deviceKey logged in as $actorName ($actorRole, Code: $staffCode)',
    // );

    setState(() => _isApproved = true);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Device paired and logged in as $actorName successfully!'), backgroundColor: Colors.green),
    );

    // Automatically navigate back after 1.5 seconds so owner returns to settings/profile
    Future.delayed(const Duration(milliseconds: 1500), () {
      if (mounted) {
        Navigator.pop(context);
      }
    });
  }

  @override
  void dispose() {
    _sessionSub?.cancel();
    if (_pairingSessionId != null) {
      LicenseService.firestore.collection('pairing_sessions').doc(_pairingSessionId).delete().catchError((_) {});
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context);

    return Scaffold(
      backgroundColor: profile.scaffoldColor,
      appBar: AppBar(
        title: const Text('Companion QR Pairing', style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: Colors.white)),
        flexibleSpace: Container(
          decoration: BoxDecoration(gradient: LinearGradient(colors: [profile.themeColor.withValues(alpha: 0.8), profile.themeColor])),
        ),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Link Companion Device', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: profile.textColor)),
              const SizedBox(height: 8),
              Text('Have staff!\nscan this QR code with their camera from the login screen to log in instantly.', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: profile.secondaryTextColor)),
              const SizedBox(height: 32),

              Container(
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  color: profile.cardColor,
                  borderRadius: BorderRadius.circular(32),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.05), blurRadius: 20, offset: const Offset(0, 10))],
                ),
                child: Column(
                  children: [
                    if (_pairingSessionId != null) ...[
                      QrImageView(
                        data: 'APNA_HISAAB_PAIRING:$_pairingSessionId',
                        version: QrVersions.auto,
                        size: 200.0,
                        backgroundColor: Colors.white,
                      ),
                      const SizedBox(height: 20),
                      const Text('PAIRING CODE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.grey, letterSpacing: 1.5)),
                      const SizedBox(height: 6),
                      Text(_pairingSessionId!, style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: profile.themeColor, fontFamily: 'monospace', letterSpacing: 4)),
                    ] else ...[
                      const CircularProgressIndicator(),
                    ],
                  ],
                ),
              ),

              const SizedBox(height: 32),
              if (_connectingDevice != null && !_isApproved) ...[
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(color: Colors.orange.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(16), border: Border.all(color: Colors.orange.withValues(alpha: 0.3))),
                  child: Column(
                    children: [
                      Text('QR Code Scanned By:', style: TextStyle(fontWeight: FontWeight.bold, color: profile.textColor)),
                      const SizedBox(height: 4),
                      Text(_connectingDevice!, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: profile.themeColor)),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _approveConnection,
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.green, minimumSize: const Size(double.infinity, 48)),
                        child: const Text('APPROVE STAFF LOGIN', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
                      ),
                    ],
                  ),
                ),
              ] else if (_isApproved) ...[
                const Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.check_circle_rounded, color: Colors.green, size: 24),
                    SizedBox(width: 8),
                    Text('Staff Device Logged In Successfully!', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }


}
