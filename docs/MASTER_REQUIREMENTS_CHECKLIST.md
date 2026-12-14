# Apna Hisaab — Master Requirements Checklist (Phase 3.0.1 Scope Reconciliation)

## I. Original 18 Core Improvement Requirements

| No. | Requirement | Description | Status | Relevant Files | Verification Detail |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 1 | **Real-time Dashboard Sync** | Multi-device sales, purchases, and totals refresh across devices | Fixed | `transaction_provider.dart`, `sync_provider.dart` | Firestore stream listener + SQLite `smartMerge` implemented. |
| 2 | **Cloud Sync Refresh Animation Fix** | Stop continuously spinning Cloud Sync animation | Fixed | `sync_provider.dart`, `transaction_provider.dart` | `finally` block ensures `_isSyncing = false` on completion/error. |
| 3 | **Transaction Navigation** | Return to correct screens after Sale, Purchase & Pending Order completion | Fixed | `transaction_provider.dart`, `sale_screen.dart` | Completion navigation flows verified; stock & payment modes updated. |
| 4 | **QR Staff Login Authorization** | QR pairing session permission-denied resolution | Implemented | `qr_pairing_screen.dart`, `firestore.rules` | Local `firestore.rules` created; pending production rules deployment. |
| 5 | **1:1 Square QR Scanner & Manual Code** | Full-screen feel scanner with 1:1 square frame and code entry box | Fixed | `companion_login_screen.dart` | Camera overlay with 1:1 square frame & code entry box directly below. |
| 6 | **Granular Staff Permissions** | Explicit granular checks for sales, stock, reports, staff | Fixed | `staff_auth_provider.dart`, `test/permission_service_test.dart` | Granular permission evaluation; explicit false overrides legacy true. |
| 7 | **Owner-Only History & Activity Logs** | Restrict Activity History to Owner; log staff actions | Fixed | `firestore.rules`, `activity_log_screen.dart` | `activity_logs` read rule restricted strictly to Owner (`isCanonicalOwner`). |
| 8 | **Admin Panel SaaS Improvements** | Support chat, license metrics, account/sale blocking, analytics | Implemented | `admin_panel_screen.dart` | Dark Navy Zoho/Petpooja SaaS dashboard layout. |
| 9 | **Remove Store Connection ID from Profile** | Hide Store ID from Profile UI without deleting backend data | Implemented | `profile_screen.dart` | Removed connection ID string from public UI view. |
| 10 | **Display Firebase UID in Admin Panel** | Display user Firebase UID in SaaS Admin Panel | Implemented | `admin_panel_screen.dart` | Displayed in user/license details modal. |
| 11 | **Fix Admin License Expiry Display** | Correct expiry calculation display in Admin Profile | Fixed | `profile_provider.dart`, `admin_panel_screen.dart` | Formatted lifetime vs date string display. |
| 12 | **Support Ticket Role Security** | Users create tickets; Admin response requires Admin claim | Fixed | `firestore.rules`, `test/permission_service_test.dart` | `isAdminResponse == true` restricted to Admin Custom Claims in rules. |
| 13 | **Professional Dashboard Redesign** | Zoho/Petpooja inspired modern UI redesign | Pending | `dashboard_screen.dart` | Scheduled for Phase 3.5 UI Redesign. |
| 14 | **Support Ticket Admin Notifications** | Notify all authorized Admin devices on new ticket | Pending | `notification_service.dart`, `functions/index.js` | Cloud messaging trigger on support ticket creation. |
| 15 | **Android Notification Channel & Sound** | System notification channel & custom notification sound | Implemented | `notification_service.dart`, `AndroidManifest.xml` | Configured local notification channel. |
| 16 | **Support Ticket Badge (9+)** | Open/In-Progress ticket count badge with 9+ behavior | Implemented | `admin_panel_screen.dart` | Badge counter logic implemented. |
| 17 | **Important Staff Action Alerts** | System alerts for critical actions (deletions, edits), not views | Implemented | `license_service.dart` | `logStoreActivity` logs critical actions only. |
| 18 | **Global Theme & Palette Restoration** | Global Light/Dark/System theme and professional palette reset | Implemented | `profile_provider.dart` | Dark/Light theme toggle & color palette options. |

---

## II. Additional Verified Scope Requirements

| No. | Requirement | Description | Status | Relevant Files | Verification Detail |
| :--- | :--- | :--- | :--- | :--- | :--- |
| 19 | **Advanced Owner-Only Staff Activity History** | Date/Staff filters, search, before/after details, device info, PDF export, staff reports | Verified | `activity_log_screen.dart`, `export_service.dart`, `license_service.dart`, `activity_log_model.dart`, `test/activity_log_test.dart` | Verified with 21 unit tests in `activity_log_test.dart` and 75 passing project tests. Enforces strict Owner-only access, blocks staff access even with forged permissions or Admin claims, resolves actor identity securely from authenticated sessions, supports date/staff/category/action filters and search, displays before/after audit diffs in detail bottom sheet, provides staff-wise reports (daily/weekly/monthly sales/purchase metrics without confusing sales with profit), supports multi-page PDF export, uses offline SQLite persistence, stable activity IDs for sync idempotency, and paginated infinite scrolling. |
| 20 | **Server-Side License Activation & Custom Claims** | Cloud Functions `activateLicense`, `verifyOwnerAccess`, `setAdminClaim` | Implemented | `functions/index.js` | Gen 1 Cloud Functions enforcing canonical `ownerId` & Admin claims. |
| 21 | **Responsive Thermal Printer PDF Widths** | 58mm & 80mm PDF receipt and KOT exports | Implemented | `export_service.dart` | Width-responsive thermal printing support. |
| 22 | **Reminders Notifications & Workmanager** | 1h before, exact time, and overdue periodic checks | Implemented | `notification_service.dart`, `main.dart` | Background reminder Workmanager tasks. |
| 23 | **App Launcher & System Notification Icons** | High-res app icons & HyperOS/MIUI notification icons | Implemented | `pubspec.yaml`, `AndroidManifest.xml` | Generated via `flutter_launcher_icons`. |
