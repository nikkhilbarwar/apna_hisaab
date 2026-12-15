import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:google_sign_in_all_platforms_desktop/google_sign_in_all_platforms_desktop.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:apna_hisaab/core/database/database_helper.dart';
import 'package:apna_hisaab/services/firebase_service.dart';

class AuthService {
  static final AuthService _instance = AuthService._internal();
  factory AuthService() => _instance;
  AuthService._internal();

  final FirebaseAuth _auth = FirebaseAuth.instance;
  final GoogleSignIn _googleSignIn = GoogleSignIn(
    serverClientId: '654285631870-k04ef18g3g8536olbtpeh3ce51cjfvh3.apps.googleusercontent.com',
    scopes: ['email', 'profile', 'openid'],
  );

  User? get currentUser => _auth.currentUser;
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  Future<UserCredential?> registerWithEmail(String email, String password) async {
    try {
      final userCredential = await _auth.createUserWithEmailAndPassword(
        email: email,
        password: password,
      );
      await userCredential.user?.reload();
      return userCredential;
    } catch (e) {
      debugPrint("Registration Error: $e");
      rethrow;
    }
  }

  Future<UserCredential?> loginWithEmail(String email, String password) async {
    try {
      final userCredential = await _auth.signInWithEmailAndPassword(
        email: email,
        password: password,
      );
      // Force reload user to verify server status (handles re-enabled accounts instantly)
      await userCredential.user?.reload();
      return userCredential;
    } catch (e) {
      debugPrint("Login Error: $e");
      if (e is FirebaseAuthException && e.code == 'user-disabled') {
        await signOut();
      }
      rethrow;
    }
  }

  Future<void> sendPasswordResetEmail(String email) async {
    try {
      await _auth.sendPasswordResetEmail(email: email);
    } catch (e) {
      debugPrint("Password Reset Error: $e");
      rethrow;
    }
  }

  Future<UserCredential?> signInWithGoogle() async {
    try {
      // 1. Desktop Flow (Windows, macOS, Linux) via System Default Browser
      if (!kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
        return await _signInWithGoogleDesktop();
      }

      // 2. Mobile / Web Flow (Android, iOS, Web)
      try {
        await _googleSignIn.signOut();
      } catch (_) {}

      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      if (googleUser == null) {
        debugPrint("Google Sign-In: User cancelled the flow.");
        return null;
      }

      final GoogleSignInAuthentication googleAuth = await googleUser.authentication;

      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: googleAuth.accessToken,
        idToken: googleAuth.idToken,
      );

      final UserCredential userCredential = await _auth.signInWithCredential(credential);
      await userCredential.user?.reload();
      return userCredential;
    } on PlatformException catch (e) {
      debugPrint("❌ GOOGLE SIGN IN PLATFORM EXCEPTION: ${e.code} - ${e.message}");
      try {
        await _googleSignIn.signOut();
      } catch (_) {}

      if (e.code == 'sign_in_failed' || (e.message != null && e.message!.contains('10'))) {
        throw 'Google Sign-In Error (10): SHA-1 fingerprint is required in Firebase Console for package com.griller.zone.';
      } else if (e.code == 'sign_in_canceled') {
        return null;
      }
      rethrow;
    } catch (e) {
      debugPrint("❌ GOOGLE LOGIN CRITICAL ERROR: $e");
      try {
        await _googleSignIn.signOut();
      } catch (_) {}
      if (e is FirebaseAuthException && e.code == 'user-disabled') {
        await signOut();
      }
      rethrow;
    }
  }

  /// Desktop Google OAuth via default system browser + local loopback server
  Future<UserCredential?> _signInWithGoogleDesktop() async {
    try {
      debugPrint("🌐 Launching Windows Desktop Google Login via Loopback Server (Port 8000)...");

      final googleDesktopSignIn = GoogleSignInAllPlatformsDesktop();
      googleDesktopSignIn.init(
        const GoogleSignInParams(
          clientId: '654285631870-k04ef18g3g8536olbtpeh3ce51cjfvh3.apps.googleusercontent.com',
          scopes: ['email', 'profile', 'openid'],
          redirectPort: 8000,
        ),
      );

      // Trigger online browser sign in
      GoogleSignInCredentials? creds = await googleDesktopSignIn.signInOnline();

      if (creds == null) {
        debugPrint("Desktop Google Login: User cancelled or no credentials returned.");
        return null;
      }

      // Exchange Google OAuth credentials with Firebase Auth
      final AuthCredential credential = GoogleAuthProvider.credential(
        accessToken: creds.accessToken,
        idToken: creds.idToken,
      );

      final userCredential = await _auth.signInWithCredential(credential);
      await userCredential.user?.reload();
      debugPrint("✅ Windows Desktop Google Login Success: ${userCredential.user?.email}");
      return userCredential;
    } catch (e) {
      debugPrint("❌ Windows Desktop Google Login Error: $e");
      rethrow;
    }
  }

  Future<void> signOut() async {
    try {
      debugPrint("🚪 Starting Sign-Out Process...");
      
      // 1. Reset Database instances (closes old DB and resets currentUserId)
      try {
        DatabaseHelper.resetDatabase();
        FirebaseService.activeLicenseKey = 'NONE';
      } catch (e) {
        debugPrint("DB Reset Skip: $e");
      }
      
      // 2. Clear all local storage
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.clear();
      } catch (e) {
        debugPrint("Prefs Clear Skip: $e");
      }
      
      // 3. Sign out from Google
      try {
        await _googleSignIn.signOut();
      } catch (e) {
        debugPrint("Google Sign-Out Skip: $e");
      }

      // 4. Sign out from Firebase
      try {
        await _auth.signOut();
      } catch (e) {
        debugPrint("Firebase Sign-Out Skip: $e");
      }
      
      debugPrint("✅ Full Sign-out and data cleanup complete.");
    } catch (e) {
      debugPrint("Sign-Out Fatal Error: $e");
    }
  }

  Future<void> deleteAccount() async {
    try {
      User? user = _auth.currentUser;
      if (user != null) {
        final uid = user.uid;
        final firestore = FirebaseFirestore.instance;

        // Get user profile first to find license key
        final userDoc = await firestore.collection('users').doc(uid).get();
        final userData = userDoc.data();
        final licenseKey = userData?['license_key'] ?? userData?['licenseKey'];

        // 1. Reset License if exists
        if (licenseKey != null && licenseKey.toString().isNotEmpty) {
          await firestore.collection('licenses').doc(licenseKey).update({
            'activated': false,
            'activeDeviceId': null,
            'activatedAt': null,
          }).catchError((e) => debugPrint("License Reset Skip: $e"));
        }

        // 2. Delete all user data from various collections
        final collections = [
          'items', 'categories', 'transactions', 'staff', 
          'suppliers', 'units', 'reminders', 'support_tickets'
        ];

        for (var collection in collections) {
          try {
            final snapshots = await firestore.collection(collection)
                .where('createdBy', isEqualTo: uid).get();
            
            // Delete in batches to avoid permission/timeout issues
            final batch = firestore.batch();
            for (var doc in snapshots.docs) {
              batch.delete(doc.reference);
            }
            await batch.commit();
          } catch (e) {
            debugPrint("Error cleaning $collection: $e");
          }
        }

        // 3. Delete the main user doc
        await firestore.collection('users').doc(uid).delete().catchError((e) => debugPrint("User Doc Delete Skip: $e"));

        // 4. Sign out from Google first if applicable
        await _googleSignIn.signOut();
        
        // 5. Delete the Auth User (This requires recent login)
        await user.delete();
      }
    } catch (e) {
      debugPrint("Delete Account Error: $e");
      rethrow;
    }
  }

  /// Silently sign in the user if they were previously signed in.
  /// Re-validates session with server so disabled/re-enabled accounts update in real-time.
  Future<void> handleSilentSignIn() async {
    try {
      // 1. Check if user is already in Firebase (Standard Persistence)
      if (_auth.currentUser != null) {
        try {
          await _auth.currentUser!.reload();
          await _auth.currentUser!.getIdToken(true);
        } catch (e) {
          debugPrint("Silent sign-in re-validation note: $e");
          if (e is FirebaseAuthException && e.code == 'user-disabled') {
            await signOut();
            return;
          }
        }
        return;
      }

      // 2. If not in Firebase, check if Google has a session
      final GoogleSignInAccount? googleUser = await _googleSignIn.signInSilently();
      if (googleUser != null) {
        final GoogleSignInAuthentication googleAuth = await googleUser.authentication;
        final AuthCredential credential = GoogleAuthProvider.credential(
          accessToken: googleAuth.accessToken,
          idToken: googleAuth.idToken,
        );
        final userCredential = await _auth.signInWithCredential(credential);
        await userCredential.user?.reload();
        debugPrint("Silent Login Success: Firebase session restored via Google");
      }
    } catch (e) {
      debugPrint("Silent Sign-In Error: $e");
    }
  }
}
