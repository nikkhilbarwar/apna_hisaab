import 'dart:async';
import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:provider/provider.dart';
import 'package:apna_hisaab/services/auth_service.dart';
import 'package:apna_hisaab/core/widgets/app_bottom_sheet.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/providers/sync_provider.dart';
import 'package:apna_hisaab/providers/transaction_provider.dart';
import 'package:apna_hisaab/providers/item_provider.dart';
import 'package:apna_hisaab/providers/staff_auth_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apna_hisaab/services/license_service.dart';
import 'package:apna_hisaab/screens/main_navigation.dart';
import 'package:apna_hisaab/screens/auth/login_screen.dart';
import 'package:apna_hisaab/screens/auth/activation_screen.dart';

class AuthWrapper extends StatefulWidget {
  const AuthWrapper({super.key});

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<AuthWrapper> {
  bool _isCurrentlyRestoring = false;
  bool _hasCheckedRestore = false; // Flag to prevent infinite loop
  bool _hasDoneInitialChecks = false; // Guard for heartbeat and other checks

  Future<void> _checkAndRestoreData(BuildContext context) async {
    // Only run if not already running and not already checked
    if (_isCurrentlyRestoring || _hasCheckedRestore) return;

    try {
      final txProvider = Provider.of<TransactionProvider>(context, listen: false);
      final itemProvider = Provider.of<ItemProvider>(context, listen: false);
      final syncProvider = Provider.of<SyncProvider>(context, listen: false);

      await txProvider.fetchTransactions();
      await itemProvider.fetchItems();

      // Only trigger auto-restore on fresh install if ALL local tables are completely empty
      final bool isDbEmpty = txProvider.transactions.isEmpty &&
          txProvider.pendingTransactions.isEmpty &&
          itemProvider.allItems.isEmpty;

      if (isDbEmpty) {
        debugPrint("AuthWrapper: Local DB empty, attempting auto-restore...");

        if (mounted) setState(() => _isCurrentlyRestoring = true);

        bool success = false;
        try {
          success = await Future.any([
            syncProvider.fullRestoreFromServer(context),
            Future.delayed(const Duration(seconds: 4)).then((_) => false),
          ]);
        } catch (e) {
          debugPrint("AuthWrapper: Restore timeout or error: $e");
        }

        if (success && mounted) {
          debugPrint("AuthWrapper: Auto-Restore Success.");
          await txProvider.fetchTransactions();
          await itemProvider.fetchItems();
        }

        if (mounted) {
          setState(() {
            _isCurrentlyRestoring = false;
            _hasCheckedRestore = true;
          });
        }
      } else {
        if (mounted) setState(() => _hasCheckedRestore = true);
      }
    } catch (e) {
      debugPrint("AuthWrapper Restore Check Error: $e");
      if (mounted) {
        setState(() {
          _isCurrentlyRestoring = false;
          _hasCheckedRestore = true;
        });
      }
    }
  }

  void _showSlowRestoreDialog(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Restoring Backup",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            "Your data is being restored from the cloud. This is taking longer than expected due to your internet speed or large backup size.\n\nYou can wait or continue to the app. Restoration will continue in the background.",
            textAlign: TextAlign.center,
            style: TextStyle(height: 1.5),
          ),
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text("CONTINUE IN BACKGROUND", style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              "WAIT",
              style: TextStyle(color: profile.secondaryTextColor, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _checkAnnouncement(BuildContext context) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final doc = await LicenseService.firestore
          .collection('admin_settings')
          .doc('announcement')
          .get();

      if (doc.exists) {
        final data = doc.data()!;
        final String message = data['message'] ?? "";
        final String lastSeen = prefs.getString('last_announcement') ?? "";

        if (message.isNotEmpty && message != lastSeen) {
          if (mounted) {
            _showAnnouncementDialog(context, message);
            await prefs.setString('last_announcement', message);
          }
        }
      }
    } catch (e) {
      debugPrint("Announcement Check Error: $e");
    }
  }

  void _showAnnouncementDialog(BuildContext context, String message) {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "ANNOUNCEMENT",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.orange.withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.campaign, color: Colors.orange, size: 40),
          ),
          const SizedBox(height: 24),
          Text(
            message,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 16,
              color: profile.textColor,
              height: 1.5,
            ),
          ),
          const SizedBox(height: 32),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 50),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text("OK, GOT IT", style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Future<void> _updateUserHeartbeat(ProfileProvider profile) async {
    if (profile.isActivated && profile.licenseKey.isNotEmpty) {
      try {
        await LicenseService.verifyLicense(profile.licenseKey);
        debugPrint("User heartbeat updated: ${profile.licenseKey}");
      } catch (e) {
        debugPrint("Heartbeat Update Error: $e");
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<StaffAuthProvider>(
      builder: (context, staffAuth, _) {
        if (staffAuth.isLoading) {
          return const _LoadingScreen(message: 'Verifying Staff Session...');
        }

        if (staffAuth.isStaffLoggedIn) {
          // Trigger restore check for Staff too (to get items/categories)
          WidgetsBinding.instance.addPostFrameCallback((_) {
             _checkAndRestoreData(context);
          });
          
          if (_isCurrentlyRestoring) {
            return Consumer<SyncProvider>(
              builder: (context, sync, child) => _LoadingScreen(
                message: 'Setting up store...',
                subMessage: sync.syncStatus,
                progress: sync.syncProgress,
              ),
            );
          }
          return const MainNavigation();
        }

        return StreamBuilder<User?>(
          stream: AuthService().authStateChanges,
          builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const _LoadingScreen(message: 'Authenticating...');
        }

        if (snapshot.hasData && snapshot.data != null) {
          final user = snapshot.data!;

          // Trigger restore check immediately for ANY logged in user
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _checkAndRestoreData(context);
          });

          // If we are in the middle of a restore, show the restore screen
          if (_isCurrentlyRestoring) {
            return Consumer<SyncProvider>(
              builder: (context, sync, child) => _LoadingScreen(
                message: 'Restoring your data...',
                subMessage: sync.syncStatus,
                progress: sync.syncProgress,
              ),
            );
          }

          return Consumer<ProfileProvider>(
            builder: (context, profile, child) {
              if (profile.isLoading) {
                return const _LoadingScreen(message: 'Loading Profile...');
              }

              bool isAdmin =
                  user.email == "nikkhilbarwar@gmail.com" ||
                  user.email == "anitamishra1714@gmail.com" ||
                  user.email == "missadvocate06@gmail.com";

              if (isAdmin || profile.isActivated) {
                // Trigger additional checks ONCE after login
                WidgetsBinding.instance.addPostFrameCallback((_) async {
                  if (_hasDoneInitialChecks) return;
                  _hasDoneInitialChecks = true;

                  if (isAdmin) {
                    final prefs = await SharedPreferences.getInstance();
                    final uid = user.uid;
                    await prefs.setString(
                      'admin_id_$uid',
                      user.email ?? "Super Admin",
                    );
                    await prefs.setBool('is_sys_admin_$uid', true);
                  }
                  _checkAnnouncement(context);
                  _updateUserHeartbeat(profile);
                });
                return const MainNavigation();
              } else {
                return const ActivationScreen();
              }
            },
          );
        }

        return const LoginScreen();
          },
        );
      },
    );
  }
}

class _LoadingScreen extends StatelessWidget {
  final String message;
  final String? subMessage;
  final double? progress;

  const _LoadingScreen({required this.message, this.subMessage, this.progress});

  // Unused method commented out
  // Future<void> _updateUserHeartbeat(ProfileProvider profile) async {
  //   if (profile.isActivated && profile.licenseKey.isNotEmpty) {
  //     try {
  //       await LicenseService.verifyLicense(profile.licenseKey);
  //       debugPrint("User heartbeat updated: ${profile.licenseKey}");
  //     } catch (e) {
  //       debugPrint("Heartbeat Update Error: $e");
  //     }
  //   }
  // }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (progress != null)
                CircularProgressIndicator(value: progress)
              else
                const CircularProgressIndicator(),
              const SizedBox(height: 24),
              Text(
                message,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              if (subMessage != null) ...[
                const SizedBox(height: 8),
                Text(
                  subMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.grey),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
