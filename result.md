# Apna Hisaab (List Maker) - Complete Architectural & Interlinked Screen Walkthrough (Hinglish Guide)

Yeh document **Apna Hisaab** app ke poore architecture, har ek screen, unke aapas ke connections (interlinks), aur background logic ko detail me **Hinglish** (Simple English words me Hindi explanation) me explain karta hai.

---

## 1. App Startup & Initialization Flow

### `main.dart` & `AppRoot`
- **Kaam kya karta hai**: App sabse pehle yahi se start hota hai. Yeh Flutter bindings initialize karta hai, Firebase (`Firebase.initializeApp`), local SQLite database (`DatabaseHelper`), aur sare global State Providers (`Provider`) ko set up karta hai.
- **Sare Providers**:
  - `ProfileProvider`: Business ki details, logo, theme colors, aur settings manage karta hai.
  - `TransactionProvider`: Sales, purchases, aur cart checkout handling.
  - `ItemProvider` & `CategoryProvider`: Stock items aur categories manage karna.
  - `StaffProvider` & `StaffAuthProvider`: Staff roster, salaries, advances, aur Staff Login / RBAC permissions.
  - `SyncProvider`: Cloud backup, restore, aur offline data sync.

### `AuthWrapper` (`lib/screens/auth/auth_wrapper.dart`)
- **Connections**: App start hote hi `AuthWrapper` check karta hai ki user logged in hai ya nahi.
- **Logic**:
  1. Agar staff logged in hai (`StaffAuthProvider.isStaffLoggedIn == true`) $\rightarrow$ Seedha `MainNavigation` par bhej deta hai.
  2. Agar companion device paired hai (`is_companion_device == true` aur license key saved hai) $\rightarrow$ Seedha `MainNavigation` par bhej deta hai.
  3. Agar primary owner ka Firebase user logged in hai aur license activated hai $\rightarrow$ Background me auto-restore check (`_checkAndRestoreData`) chala kar `MainNavigation` open karta hai.
  4. Agar kuch bhi nahi hai $\rightarrow$ `LoginScreen` ya `ActivationScreen` dikhata hai.

---

## 2. Authentication & Login Workflows (Har Login Tarika)

### A. `LoginScreen` (`lib/screens/auth/login_screen.dart`)
- **Connections**: `AuthWrapper` se connected hai. Yaha se `ActivationScreen` ya Forgot Password dialog open hota hai.
- **Logic**:
  - Email/Password se standard login.
  - Google Sign-In (`AuthService.signInWithGoogle()`) jisme stale tokens clear karne ke liye pre-signout logic use kiya gaya hai.
  - Success hone par `AuthWrapper` par redirect karta hai.

### B. `ActivationScreen` (`lib/screens/auth/activation_screen.dart`)
- **Connections**: Naye users ke liye license activation screen.
- **Logic**:
  - User apni License Key daalta hai, `LicenseService.verifyLicense()` key ko validate karta hai, device ID bind karta hai, aur app activate ho jata hai.

### C. `CompanionLoginScreen` (`lib/screens/auth/companion_login_screen.dart`)
- **Connections**: Staff ya secondary device par primary owner ka QR code scan karne ke liye.
- **Logic**:
  - Device camera ya manual entry se 6-digit pairing code (`APNA_HISAAB_PAIRING:XXXXXX`) read karta hai.
  - Firestore `pairing_sessions/{code}` par request bhejta hai aur real-time `.snapshots()` stream se owner ke approval ka wait karta hai.
  - Owner jaise hi primary device se approve karta hai, staff details load hoti hain, device `connected_devices` me register hota hai, aur app `MainNavigation` par chal jata hai.

### D. `StaffLoginScreen` (`lib/screens/auth/staff_login_screen.dart`)
- **Connections**: Staff members ke liye Store License Key + Staff Code + 4-digit PIN login.
- **Logic**:
  - Step 1: Store License Key enter ya scan karo.
  - Step 2: Staff Code aur 4-digit PIN daalo.
  - Staff verify hone par `StaffAuthProvider.loginStaff` chalta hai, device `connected_devices` me log hota hai, aur dashboard open hota hai.

---

## 3. Main Navigation & 4 Core Tabs

### `MainNavigation` (`lib/screens/main_navigation.dart`)
- **Connections**: App ka main shell hai jisme neeche/upar 4 tabs hote hain: **Home (Dashboard)**, **Stock**, **Reports**, aur **Staff**.
- **Logic**:
  - Agar staff logged in hai, toh unke permissions (`can_sale`, `can_stock`, `can_reports`, `can_manage_staff`) ke hisab se tabs aur features restrict ya allow hote hain.

### A. `DashboardScreen` (HOME Tab)
- **Connections**: `CartDetailsScreen`, `EntryScreen`, `TransactionDetailSheet`.
- **Logic**:
  - Aaj ki total sales, payment overview (Cash, UPI, Credit), quick actions (New Sale, Purchase), aur recent transactions ki list dikhata hai.

### B. `StockScreen` (STOCK Tab)
- **Connections**: Items, Categories, Barcode Scanner.
- **Logic**:
  - Inventory items, stock quantities, price management, aur category filtering. Kisi bhi stock change par `LicenseService.logStoreActivity` call hota hai.

### C. `ReportsScreen` (REPORTS Tab)
- **Connections**: `ExportService` (PDF & Excel generation).
- **Logic**:
  - Sales revenue, purchase totals, profit analysis, aur date-range filtering.

### D. `StaffScreen` (STAFF Tab)
- **Connections**: Staff Roster, Salary calculations, Advance ledger, Connected Devices shortcut chip.
- **Logic**:
  - Staff add karna, salary manage karna, advance amounts add/delete karna (date & time ke sath history show karna), aur active connected devices view karna.

---

## 4. Secondary Screens, Settings & Admin Modules

### A. `ProfileScreen` (`lib/screens/profile/profile_screen.dart`)
- **Connections**: `BusinessCard`, `ActivationScreen`, `PrinterSettingsScreen`, `ActivityLogScreen`, `QrPairingScreen`, `ConnectedDevicesModal`, Support Tickets.
- **Logic**:
  - **Business Card**: Store ka naam, owner name, phone, address, aur logo display karta hai (staff ke liye yeh read-only hota hai).
  - **Connected Devices & Sessions**: Ek real-time modal jisme saare active logged-in devices (Online/Offline status ke sath) dikhte hain, aur owner kisi bhi remote device ka session **Revoke / Logout** kar sakta hai.
  - **Security PIN**, **Payment QR Upload**, **Printer Settings**, aur **Support Tickets** manage hote hain.

### B. `AdminPanelScreen` (`lib/screens/admin/admin_panel_screen.dart`)
- **Connections**: Super Admin backend panel.
- **Logic**:
  - Sirf authorized admin emails ke liye accessible hai. Yaha se customer licenses, device resets, aur support tickets resolve/delete kiye jate hain.

### C. `ActivityLogScreen` (`lib/screens/history/activity_log_screen.dart`)
- **Connections**: Owner audit timeline aur staff reports.
- **Logic**:
  - Local SQLite logs aur Cloud Firestore logs (`licenses/{licenseKey}/activity_logs`) ko real-time me merge karke dikhata hai taaki ek device par ki gayi entry (jaise Purchase) doosre device par turant history me dikh jaye.

---

## 5. Database & Cloud Synchronization Layer

### A. `LicenseService` (`lib/services/license_service.dart`)
- **Kaam**: License key verification (`verifyLicense`), device ID generate karna, store activity log push karna (`logStoreActivity`), aur support tickets handle karna.

### B. `FirebaseService` (`lib/services/firebase_service.dart`)
- **Kaam**: Firestore database ko active license key ke mutabiq partition karna (`licenses/{licenseKey}/...` ya `users/{uid}/...`).

### C. `DatabaseHelper` (`lib/core/database/database_helper.dart`)
- **Kaam**: Local SQLite database jo offline-first operation ke liye transactions, items, staff, aur activity logs ko local device par store karta hai.

### D. `SyncProvider` (`lib/providers/sync_provider.dart`)
- **Kaam**: Cloud backup export/import, server se full data restore, aur background synchronization queue.
