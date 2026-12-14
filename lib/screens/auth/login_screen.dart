import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:apna_hisaab/services/auth_service.dart';
import 'package:apna_hisaab/services/local_auth_service.dart';
import 'package:apna_hisaab/core/widgets/app_bottom_sheet.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/screens/auth/companion_login_screen.dart';
import 'package:apna_hisaab/screens/auth/auth_wrapper.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

enum LoginRole { admin, staff }

class _LoginScreenState extends State<LoginScreen> {
  final AuthService _authService = AuthService();
  final _formKey = GlobalKey<FormState>();

  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  LoginRole _selectedRole = LoginRole.admin;
  bool _isRegisterMode = false;
  bool _isLoading = false;
  bool _obscurePassword = true;
  bool _canCheckBiometric = false;

  @override
  void initState() {
    super.initState();
    _loadSavedEmail();
    _checkBiometrics();
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // Load last logged-in email automatically on logout/init
  Future<void> _loadSavedEmail() async {
    final prefs = await SharedPreferences.getInstance();
    final savedEmail = prefs.getString('last_logged_in_email') ??
        prefs.getString('saved_email') ??
        '';
    if (savedEmail.isNotEmpty && mounted) {
      setState(() {
        _emailController.text = savedEmail;
      });
    }
  }

  // Save email for auto-fill on next logout
  Future<void> _saveLastLoggedInEmail(String email) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_logged_in_email', email.trim());
    await prefs.setString('saved_email', email.trim());
  }

  Future<void> _checkBiometrics() async {
    final canCheck = await LocalAuthService.canCheckBiometrics();
    if (mounted) {
      setState(() {
        _canCheckBiometric = canCheck;
      });
    }
  }

  Future<void> _handleBiometricLogin() async {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    final authenticated = await LocalAuthService.authenticate();

    if (authenticated) {
      final currentUser = FirebaseAuth.instance.currentUser;
      if (currentUser != null && mounted) {
        // User has active session, navigate directly
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const AuthWrapper()),
        );
      } else {
        // Try logging in with saved credentials if available
        final prefs = await SharedPreferences.getInstance();
        final savedEmail = prefs.getString('last_logged_in_email') ?? '';
        final savedPass = prefs.getString('saved_password') ?? '';

        if (savedEmail.isNotEmpty && savedPass.isNotEmpty) {
          setState(() => _isLoading = true);
          try {
            await _authService.loginWithEmail(savedEmail, savedPass);
            if (mounted) {
              Navigator.of(context).pushReplacement(
                MaterialPageRoute(builder: (context) => const AuthWrapper()),
              );
            }
          } catch (e) {
            if (mounted) {
              AppBottomSheet.showAction(
                context: context,
                profile: profile,
                title: "Biometric Login",
                message:
                    "Session expired. Please log in with your email and password once.",
                confirmLabel: "OK",
                icon: Icons.lock_outline,
              );
            }
          } finally {
            if (mounted) setState(() => _isLoading = false);
          }
        } else {
          if (mounted) {
            AppBottomSheet.showAction(
              context: context,
              profile: profile,
              title: "Biometric Login",
              message:
                  "Please log in with email & password once to enable Fingerprint login.",
              confirmLabel: "OK",
              icon: Icons.fingerprint,
            );
          }
        }
      }
    }
  }

  Future<void> _handleAdminLogin() async {
    if (!_formKey.currentState!.validate()) return;
    final profile = Provider.of<ProfileProvider>(context, listen: false);

    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    setState(() => _isLoading = true);
    try {
      if (_isRegisterMode) {
        await _authService.registerWithEmail(email, password);
      } else {
        await _authService.loginWithEmail(email, password);
      }

      // Auto-save email for auto-fill on next logout
      await _saveLastLoggedInEmail(email);

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const AuthWrapper()),
        );
      }
    } catch (e) {
      if (mounted) {
        String message = "Authentication failed";
        if (e is FirebaseAuthException) {
          switch (e.code) {
            case 'invalid-credential':
            case 'wrong-password':
            case 'user-not-found':
              message =
                  "Invalid email or password. Please check your credentials.";
              break;
            case 'email-already-in-use':
              message =
                  "This email is already registered. Please log in instead.";
              break;
            case 'weak-password':
              message = "Password should be at least 6 characters long.";
              break;
            case 'user-disabled':
              message = "This account has been disabled.";
              break;
            default:
              message = e.message ?? "Authentication failed";
          }
        }
        AppBottomSheet.showAction(
          context: context,
          profile: profile,
          title: _isRegisterMode ? "Registration Failed" : "Login Failed",
          message: message,
          confirmLabel: "RETRY",
          icon: Icons.error_outline,
          isDestructive: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showForgotPasswordDialog() {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    final TextEditingController resetEmailController =
        TextEditingController(text: _emailController.text);

    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Forgot Password?",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            "Enter your registered email address below to receive a password reset link.",
            textAlign: TextAlign.center,
            style: TextStyle(height: 1.5),
          ),
          const SizedBox(height: 24),
          TextField(
            controller: resetEmailController,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              labelText: "Email Address",
              prefixIcon: const Icon(Icons.email_outlined),
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
          const SizedBox(height: 28),
          ElevatedButton(
            onPressed: () async {
              final email = resetEmailController.text.trim();
              if (email.isEmpty || !email.contains('@')) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text("Please enter a valid email")),
                );
                return;
              }
              try {
                await _authService.sendPasswordResetEmail(email);
                if (mounted) {
                  Navigator.pop(context);
                  AppBottomSheet.showAction(
                    context: context,
                    profile: profile,
                    title: "Reset Email Sent",
                    message:
                        "A password reset link has been sent to $email. Please check your inbox and SPAM folder.",
                    confirmLabel: "OK",
                    icon: Icons.mark_email_read,
                    confirmColor: Colors.green,
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text("Error: ${e.toString().split(']').last}")),
                  );
                }
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              minimumSize: const Size(double.infinity, 50),
              elevation: 0,
            ),
            child: const Text("SEND RESET LINK",
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(
              "CANCEL",
              style: TextStyle(
                  color: profile.secondaryTextColor,
                  fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  void _showSupportDialog() {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    AppBottomSheet.show(
      context: context,
      profile: profile,
      title: "Need Help & Support?",
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.headset_mic_rounded,
              size: 48, color: Color(0xFFF9682C)),
          const SizedBox(height: 12),
          Text(
            "Apna Hisaab Support Team",
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: profile.textColor,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            "For account access, license keys, or technical assistance, contact our official support:",
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13, color: profile.secondaryTextColor, height: 1.4),
          ),
          const SizedBox(height: 24),
          ListTile(
            leading: const Icon(Icons.email_outlined, color: Colors.blue),
            title: const Text("Email Support"),
            subtitle: const Text("dev.grillerzone@gmail.com"),
            onTap: () async {
              final uri = Uri.parse("mailto:dev.grillerzone@gmail.com");
              if (await canLaunchUrl(uri)) await launchUrl(uri);
            },
          ),
          ListTile(
            leading: const Icon(Icons.support_agent_rounded, color: Colors.green),
            title: const Text("WhatsApp & Call"),
            subtitle: const Text("+91 Support Line"),
            onTap: () async {
              final uri = Uri.parse("https://wa.me/919999999999");
              if (await canLaunchUrl(uri)) await launchUrl(uri);
            },
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: () => Navigator.pop(context),
            style: ElevatedButton.styleFrom(
              backgroundColor: profile.themeColor,
              foregroundColor: Colors.white,
              minimumSize: const Size(double.infinity, 48),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            child: const Text("OK, GOT IT",
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context);
    final themeColor = profile.themeColor;

    return Scaffold(
      backgroundColor: const Color(0xFFFAF7F5),
      body: SingleChildScrollView(
        child: Column(
          children: [
            // Top Warm Theme Gradient Header
            Container(
              width: double.infinity,
              padding: const EdgeInsets.only(
                  top: 54, bottom: 28, left: 24, right: 24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    themeColor.withValues(alpha: 0.15),
                    themeColor.withValues(alpha: 0.05),
                    const Color(0xFFFAF7F5),
                  ],
                ),
              ),
              child: Column(
                children: [
                  // Food Cart Header Icon
                  Container(
                    width: 72,
                    height: 72,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: themeColor.withValues(alpha: 0.18),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    padding: const EdgeInsets.all(12),
                    child: Image.asset(
                      'assets/icon/app_icon.png',
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) => Icon(
                        Icons.storefront_rounded,
                        size: 36,
                        color: themeColor,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // App Title
                  Text(
                    'Apna Hisaab',
                    style: TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      color: themeColor,
                      letterSpacing: -0.5,
                    ),
                  ),
                  const SizedBox(height: 4),

                  // Subtitle
                  const Text(
                    'Food Cart Management & POS',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: Colors.grey,
                      letterSpacing: 0.2,
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Welcome Header
                  Text(
                    _isRegisterMode ? "Create Business Account" : "Welcome Back!",
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: profile.textColor,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _isRegisterMode
                        ? "Register your cart to manage sales, stock & staff"
                        : "Log in to manage your cart, orders & staff",
                    style: TextStyle(
                      fontSize: 13,
                      color: profile.secondaryTextColor,
                    ),
                  ),
                ],
              ),
            ),

            // Main Form & Role Selection Card
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
              child: Card(
                elevation: 6,
                shadowColor: Colors.black.withValues(alpha: 0.08),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24),
                ),
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(22.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Role Selector: Cart Owner / Admin vs Cart Staff / Cashier
                      Text(
                        "Login as:",
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: profile.textColor,
                        ),
                      ),
                      const SizedBox(height: 10),

                      Row(
                        children: [
                          Expanded(
                            child: _buildRoleSelectorTile(
                              role: LoginRole.admin,
                              title: "Cart Owner / Admin",
                              icon: Icons.workspace_premium_rounded,
                              themeColor: themeColor,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _buildRoleSelectorTile(
                              role: LoginRole.staff,
                              title: "Cart Staff / Cashier",
                              icon: Icons.badge_outlined,
                              themeColor: themeColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 24),

                      // CONDITIONAL UI BASED ON ROLE:
                      if (_selectedRole == LoginRole.admin) ...[
                        // ADMIN EMAIL & PASSWORD FORM
                        Form(
                          key: _formKey,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Email Address Input
                              Text(
                                "Email Address",
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: profile.textColor,
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextFormField(
                                controller: _emailController,
                                keyboardType: TextInputType.emailAddress,
                                decoration: InputDecoration(
                                  hintText: "Enter registered email",
                                  prefixIcon: Icon(Icons.email_outlined,
                                      color: themeColor),
                                  filled: true,
                                  fillColor: const Color(0xFFF9F9FB),
                                  contentPadding: const EdgeInsets.symmetric(
                                      vertical: 14, horizontal: 16),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(
                                        color: Colors.grey.shade300),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(
                                        color: Colors.grey.shade300),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(
                                        color: themeColor, width: 2),
                                  ),
                                ),
                                validator: (val) {
                                  if (val == null || val.trim().isEmpty) {
                                    return "Please enter your email";
                                  }
                                  if (!val.contains('@')) {
                                    return "Please enter a valid email address";
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 16),

                              // Password Input
                              Text(
                                "Password",
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: profile.textColor,
                                ),
                              ),
                              const SizedBox(height: 8),
                              TextFormField(
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                decoration: InputDecoration(
                                  hintText: "••••••••",
                                  prefixIcon: Icon(Icons.lock_outline,
                                      color: themeColor),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      color: Colors.grey,
                                    ),
                                    onPressed: () => setState(() =>
                                        _obscurePassword = !_obscurePassword),
                                  ),
                                  filled: true,
                                  fillColor: const Color(0xFFF9F9FB),
                                  contentPadding: const EdgeInsets.symmetric(
                                      vertical: 14, horizontal: 16),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(
                                        color: Colors.grey.shade300),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(
                                        color: Colors.grey.shade300),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(14),
                                    borderSide: BorderSide(
                                        color: themeColor, width: 2),
                                  ),
                                ),
                                validator: (val) {
                                  if (val == null || val.length < 6) {
                                    return "Password must be at least 6 characters";
                                  }
                                  return null;
                                },
                              ),

                              // Forgot Password Option (Login mode only)
                              if (!_isRegisterMode)
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                    onPressed: _showForgotPasswordDialog,
                                    child: Text(
                                      "Forgot Password?",
                                      style: TextStyle(
                                        color: themeColor,
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                )
                              else
                                const SizedBox(height: 16),

                              // Main Admin Login / Register Button
                              _isLoading
                                  ? Center(
                                      child: CircularProgressIndicator(
                                          color: themeColor))
                                  : SizedBox(
                                      width: double.infinity,
                                      height: 52,
                                      child: ElevatedButton(
                                        onPressed: _handleAdminLogin,
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: themeColor,
                                          foregroundColor: Colors.white,
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(14),
                                          ),
                                          elevation: 3,
                                        ),
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            Text(
                                              _isRegisterMode
                                                  ? "Register Business"
                                                  : "Login to Apna Hisaab",
                                              style: const TextStyle(
                                                fontSize: 16,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            const Icon(
                                                Icons.arrow_forward_rounded,
                                                size: 20),
                                          ],
                                        ),
                                      ),
                                    ),
                            ],
                          ),
                        ),
                      ] else ...[
                        // STAFF QR PAIRING CARD (No ID/Password required)
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: themeColor.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: themeColor.withValues(alpha: 0.2),
                            ),
                          ),
                          child: Column(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: themeColor.withValues(alpha: 0.15),
                                      blurRadius: 10,
                                    ),
                                  ],
                                ),
                                child: Icon(
                                  Icons.qr_code_scanner_rounded,
                                  size: 40,
                                  color: themeColor,
                                ),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                "Staff QR Code Pairing",
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w900,
                                  color: profile.textColor,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                "Staff members do not need password. Simply scan the QR code generated on the Cart Owner's screen to log in.",
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: profile.secondaryTextColor,
                                  height: 1.4,
                                ),
                              ),
                              const SizedBox(height: 20),

                              SizedBox(
                                width: double.infinity,
                                height: 50,
                                child: ElevatedButton.icon(
                                  onPressed: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (context) =>
                                            const CompanionLoginScreen(),
                                      ),
                                    );
                                  },
                                  icon: const Icon(Icons.qr_code_scanner,
                                      color: Colors.white),
                                  label: const Text(
                                    "SCAN ADMIN QR CODE",
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 14,
                                      color: Colors.white,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: themeColor,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      // Fingerprint / Face ID Button (If available & in Admin mode)
                      if (_selectedRole == LoginRole.admin &&
                          _canCheckBiometric) ...[
                        const SizedBox(height: 16),
                        Center(
                          child: TextButton.icon(
                            onPressed: _handleBiometricLogin,
                            icon: Icon(Icons.fingerprint_rounded,
                                color: themeColor, size: 22),
                            label: Text(
                              "Or log in with Fingerprint / Face ID",
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: themeColor,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 24),

            // Footer Links
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24.0),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        _isRegisterMode
                            ? "Already have a cart? "
                            : "New cart? ",
                        style: TextStyle(
                          fontSize: 13,
                          color: profile.secondaryTextColor,
                        ),
                      ),
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _isRegisterMode = !_isRegisterMode;
                            _selectedRole = LoginRole.admin;
                          });
                        },
                        child: Text(
                          _isRegisterMode
                              ? "Log in here"
                              : "Register your business",
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: themeColor,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),

                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        "Need help? ",
                        style: TextStyle(
                          fontSize: 13,
                          color: profile.secondaryTextColor,
                        ),
                      ),
                      GestureDetector(
                        onTap: _showSupportDialog,
                        child: Text(
                          "Contact support",
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: themeColor,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Custom Segmented Tile Widget for Role Selection
  Widget _buildRoleSelectorTile({
    required LoginRole role,
    required String title,
    required IconData icon,
    required Color themeColor,
  }) {
    final bool isSelected = _selectedRole == role;

    return GestureDetector(
      onTap: () {
        setState(() {
          _selectedRole = role;
        });
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? themeColor.withValues(alpha: 0.1)
              : const Color(0xFFF9F9FB),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? themeColor : Colors.grey.shade300,
            width: isSelected ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 18,
              color: isSelected ? themeColor : Colors.grey.shade600,
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight:
                      isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected ? themeColor : Colors.grey.shade700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
