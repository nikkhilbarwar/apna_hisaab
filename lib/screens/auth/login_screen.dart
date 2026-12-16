import 'dart:math' as math;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:apna_hisaab/services/auth_service.dart';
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

class _LoginScreenState extends State<LoginScreen>
    with SingleTickerProviderStateMixin {
  final AuthService _authService = AuthService();
  final _formKey = GlobalKey<FormState>();

  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  late AnimationController _bgAnimationController;

  LoginRole _selectedRole = LoginRole.admin;
  bool _isRegisterMode = false;
  bool _isLoading = false;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _loadSavedEmail();

    // Continuous Background Floating Animation (4s loop)
    _bgAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4000),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _bgAnimationController.dispose();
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

  Future<void> _handleEmailAuth() async {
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

      await _saveLastLoggedInEmail(email);

      if (mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const AuthWrapper()),
        );
      }
    } catch (e) {
      if (mounted) {
        String title = _isRegisterMode ? "Registration Failed" : "Login Failed";
        String message = "Authentication failed. Please try again.";
        IconData errorIcon = Icons.lock_outline;

        if (e is FirebaseAuthException) {
          switch (e.code) {
            case 'wrong-password':
              title = "Incorrect Password";
              message =
                  "The password you entered is incorrect. Please check your password and try again, or tap 'Forgot Password?' to reset it.";
              errorIcon = Icons.lock_clock_outlined;
              break;
            case 'invalid-credential':
              title = "Incorrect Password / Email";
              message =
                  "The email or password you entered is incorrect. Please verify your credentials and try again.";
              errorIcon = Icons.lock_outline;
              break;
            case 'user-not-found':
              title = "Account Not Found";
              message =
                  "No account exists with this email address. Please check the email or register a new business.";
              errorIcon = Icons.person_off_outlined;
              break;
            case 'email-already-in-use':
              title = "Email Already Registered";
              message =
                  "This email is already registered. Please log in with your password instead.";
              errorIcon = Icons.mark_email_read_outlined;
              break;
            case 'weak-password':
              title = "Weak Password";
              message = "Password should be at least 6 characters long.";
              errorIcon = Icons.warning_amber_rounded;
              break;
            case 'user-disabled':
              title = "Account Disabled";
              message =
                  "This account has been disabled. Please contact support if you think this is a mistake.";
              errorIcon = Icons.block_rounded;
              break;
            case 'too-many-requests':
              title = "Too Many Attempts";
              message =
                  "Too many failed login attempts. Please wait a few minutes or reset your password.";
              errorIcon = Icons.timer_outlined;
              break;
            default:
              message = e.message ?? "Authentication failed";
          }
        }
        AppBottomSheet.showAction(
          context: context,
          profile: profile,
          title: title,
          message: message,
          confirmLabel: "RETRY",
          icon: errorIcon,
          isDestructive: true,
        );
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _handleGoogleSignIn() async {
    final profile = Provider.of<ProfileProvider>(context, listen: false);
    setState(() => _isLoading = true);
    try {
      final user = await _authService.signInWithGoogle();
      if (user != null && user.user?.email != null) {
        await _saveLastLoggedInEmail(user.user!.email!);
      }

      if (user != null && mounted) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (context) => const AuthWrapper()),
        );
      } else if (mounted) {
        AppBottomSheet.showAction(
          context: context,
          profile: profile,
          title: "Google Sign-In",
          message: "Unable to complete Google authentication.",
          confirmLabel: "RETRY",
          icon: Icons.error_outline,
        );
      }
    } catch (e) {
      if (mounted) {
        AppBottomSheet.showAction(
          context: context,
          profile: profile,
          title: "Google Error",
          message: e.toString(),
          confirmLabel: "OK",
          icon: Icons.error_outline,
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
          const SizedBox(height: 20),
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
          const SizedBox(height: 24),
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
          Icon(Icons.headset_mic_rounded,
              size: 44, color: profile.themeColor),
          const SizedBox(height: 10),
          Text(
            "Apna Hisaab Support Team",
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: profile.textColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            "For account access, license keys, or technical assistance, contact our official support:",
            textAlign: TextAlign.center,
            style: TextStyle(
                fontSize: 13, color: profile.secondaryTextColor, height: 1.4),
          ),
          const SizedBox(height: 20),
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
            subtitle: const Text("+91 9992256959"),
            onTap: () async {
              final uri = Uri.parse("https://wa.me/917988039453");
              if (await canLaunchUrl(uri)) await launchUrl(uri);
            },
          ),
          const SizedBox(height: 16),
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

    final HSLColor hsl = HSLColor.fromColor(themeColor);
    final Color topGradientColor =
        hsl.withLightness((hsl.lightness + 0.18).clamp(0.0, 1.0)).toColor();

    return Scaffold(
      resizeToAvoidBottomInset: true,
      backgroundColor: const Color(0xFFF7F5FA),
      body: Stack(
        children: [
          // 1. STACK LAYER 1: Light Theme Soft Background Gradient
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    topGradientColor.withValues(alpha: 0.35),
                    themeColor.withValues(alpha: 0.08),
                    const Color(0xFFF7F5FA),
                  ],
                ),
              ),
            ),
          ),

          // 2. STACK LAYER 2: Animated Floating Food & Cart Icons
          Positioned.fill(
            child: AnimatedFloatingBackground(
              animation: _bgAnimationController,
              themeColor: themeColor,
            ),
          ),

          // 3. STACK LAYER 3: Main Adaptive Layout (Shrinks to fit screen by default, scrollable when keypad opens)
          SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final bool isKeyboardOpen =
                    MediaQuery.of(context).viewInsets.bottom > 0;
                final bool isSmallScreen = constraints.maxHeight < 680;

                return SingleChildScrollView(
                  physics: isKeyboardOpen
                      ? const BouncingScrollPhysics()
                      : const ClampingScrollPhysics(),
                  padding: const EdgeInsets.symmetric(horizontal: 18.0),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: constraints.maxHeight,
                    ),
                    child: IntrinsicHeight(
                      child: Column(
                        children: [
                          const SizedBox(height: 8),

                          // Food Cart Hero Image (Inside SafeArea, perfectly centered above title)
                          SizedBox(
                            height: isSmallScreen ? 90 : 115,
                            child: Image.asset(
                              'assets/app_image/foodcart.png',
                              fit: BoxFit.contain,
                              errorBuilder: (context, error, stackTrace) => Icon(
                                Icons.storefront_rounded,
                                size: 65,
                                color: themeColor,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),

                          // Transparent Header Texts
                          Text(
                            'Apna Hisaab',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: isSmallScreen ? 22 : 26,
                              fontWeight: FontWeight.w900,
                              color: themeColor,
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Food Cart Management & POS',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: Colors.black54,
                            ),
                          ),
                          const SizedBox(height: 10),

                          // Welcome Section
                          Text(
                            _isRegisterMode ? "Create Account" : "Welcome Back!",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: isSmallScreen ? 16 : 18,
                              fontWeight: FontWeight.w900,
                              color: profile.textColor,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _isRegisterMode
                                ? "Register to manage your cart, orders & staff"
                                : "Log in to manage your cart, orders & staff",
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12,
                              color: profile.secondaryTextColor,
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Main Card Container (Stretches smoothly to fit screen when keyboard closed)
                          Expanded(
                            child: Card(
                              elevation: 6,
                              margin: EdgeInsets.zero,
                              shadowColor: Colors.black.withValues(alpha: 0.08),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                              color: Colors.white,
                              child: Padding(
                                padding: const EdgeInsets.all(18.0),
                                child: _selectedRole == LoginRole.admin
                                    ? _buildAdminForm(profile, themeColor)
                                    : _buildStaffPairingView(profile, themeColor),
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),

                          // Footer Support Link outside card
                          GestureDetector(
                            onTap: _showSupportDialog,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 10.0),
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    "Need help? ",
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: profile.secondaryTextColor,
                                    ),
                                  ),
                                  Text(
                                    "Contact support",
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: themeColor,
                                      decoration: TextDecoration.underline,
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
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  // Admin Login / Register Form Widget matching screenshot exactly
  Widget _buildAdminForm(ProfileProvider profile, Color themeColor) {
    return Form(
      key: _formKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Email Address Field
          Text(
            "Email Address",
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.bold,
              color: profile.textColor,
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: "Enter registered email",
              hintStyle: const TextStyle(fontSize: 13, color: Colors.grey),
              prefixIcon: Icon(Icons.email_outlined, color: themeColor, size: 20),
              filled: true,
              fillColor: const Color(0xFFF9F9FB),
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: themeColor, width: 1.5),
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

          // 2. Password Field with Forgot Password on Right
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                "Password",
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: profile.textColor,
                ),
              ),
              if (!_isRegisterMode)
                GestureDetector(
                  onTap: _showForgotPasswordDialog,
                  child: Text(
                    "Forgot Password?",
                    style: TextStyle(
                      color: themeColor,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            textInputAction: TextInputAction.done,
            style: const TextStyle(fontSize: 14),
            decoration: InputDecoration(
              hintText: "••••••••",
              hintStyle: const TextStyle(fontSize: 13, color: Colors.grey),
              prefixIcon: Icon(Icons.lock_outline, color: themeColor, size: 20),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: Colors.grey,
                  size: 20,
                ),
                onPressed: () {
                  final selection = _passwordController.selection;
                  setState(() {
                    _obscurePassword = !_obscurePassword;
                  });
                  if (selection.start >= 0 && selection.end >= 0 && selection.end <= _passwordController.text.length) {
                    _passwordController.selection = selection;
                  }
                },
              ),
              filled: true,
              fillColor: const Color(0xFFF9F9FB),
              contentPadding:
                  const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade300),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: themeColor, width: 1.5),
              ),
            ),
            validator: (val) {
              if (val == null || val.length < 6) {
                return "Password must be at least 6 characters";
              }
              return null;
            },
          ),
          const SizedBox(height: 16),

          // 3. "LOGIN AS:" SELECTOR (Shown only in Login mode, hidden in Register mode)
          if (!_isRegisterMode) ...[
            Text(
              "Login as:",
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: profile.textColor,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: _buildRoleSelectorTile(
                    role: LoginRole.admin,
                    title: "Owner / Admin",
                    icon: Icons.workspace_premium_rounded,
                    themeColor: themeColor,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _buildRoleSelectorTile(
                    role: LoginRole.staff,
                    title: "Staff",
                    icon: Icons.badge_outlined,
                    themeColor: themeColor,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
          ],

          // 4. Main Action Button (Login to Apna Hisaab / Register Account)
          _isLoading
              ? Center(child: CircularProgressIndicator(color: themeColor))
              : SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton(
                    onPressed: _handleEmailAuth,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: themeColor,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 2,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          _isRegisterMode
                              ? "Register Account"
                              : "Login to Apna Hisaab",
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(width: 8),
                        const Icon(Icons.arrow_forward_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
          const SizedBox(height: 16),

          // 5. OR DIVIDER
          const Row(
            children: [
              Expanded(child: Divider()),
              Padding(
                padding: EdgeInsets.symmetric(horizontal: 10.0),
                child: Text(
                  "OR",
                  style: TextStyle(
                    color: Colors.grey,
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Expanded(child: Divider()),
            ],
          ),
          const SizedBox(height: 16),

          // 6. Google Auth Button (Sign in with Google / Register via Google)
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              onPressed: _isLoading ? null : _handleGoogleSignIn,
              icon: Image.network(
                'https://www.gstatic.com/marketing-cms/assets/images/d5/dc/cfe9ce8b4425b410b49b7f2dd3f3/g.webp=s96-fcrop64=1,00000000ffffffff-rw',
                height: 20,
                errorBuilder: (context, error, stackTrace) =>
                    const Icon(Icons.g_mobiledata_rounded, size: 24),
              ),
              label: Text(
                _isRegisterMode ? "Register via Google" : "Sign in with Google",
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.black87,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                side: BorderSide(color: Colors.grey.shade300),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // 7. Registration Toggle Link inside Card
          Center(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  _isRegisterMode
                      ? "Already have an account? "
                      : "New to Apna Hisaab? ",
                  style: TextStyle(
                    fontSize: 12,
                    color: profile.secondaryTextColor,
                  ),
                ),
                GestureDetector(
                  onTap: () {
                    setState(() {
                      _isRegisterMode = !_isRegisterMode;
                    });
                  },
                  child: Text(
                    _isRegisterMode
                        ? "Login here"
                        : "Register your business",
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: themeColor,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // Staff Pairing View Widget
  Widget _buildStaffPairingView(ProfileProvider profile, Color themeColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. "LOGIN AS:" SELECTOR
        Text(
          "Login as:",
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: profile.textColor,
          ),
        ),
        const SizedBox(height: 8),

        Row(
          children: [
            Expanded(
              child: _buildRoleSelectorTile(
                role: LoginRole.admin,
                title: "Owner / Admin",
                icon: Icons.workspace_premium_rounded,
                themeColor: themeColor,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _buildRoleSelectorTile(
                role: LoginRole.staff,
                title: "Staff",
                icon: Icons.badge_outlined,
                themeColor: themeColor,
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),

        // 2. Staff QR Code Notice Container
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: themeColor.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: themeColor.withValues(alpha: 0.2),
            ),
          ),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: themeColor.withValues(alpha: 0.15),
                      blurRadius: 8,
                    ),
                  ],
                ),
                child: Icon(
                  Icons.qr_code_scanner_rounded,
                  size: 32,
                  color: themeColor,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                "Staff QR Code Pairing",
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                  color: profile.textColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                "Staff members do not need passwords. Simply scan the QR code from the Cart Owner's device to log in.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 12,
                  color: profile.secondaryTextColor,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 16),

              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const CompanionLoginScreen(),
                      ),
                    );
                  },
                  icon: const Icon(Icons.qr_code_scanner,
                      color: Colors.white, size: 20),
                  label: const Text(
                    "SCAN ADMIN QR CODE",
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: Colors.white,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: themeColor,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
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
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? themeColor.withValues(alpha: 0.1)
              : const Color(0xFFF9F9FB),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? themeColor : Colors.grey.shade300,
            width: isSelected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: isSelected ? themeColor : Colors.grey.shade600,
            ),
            const SizedBox(width: 4),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight:
                      isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected ? themeColor : Colors.grey.shade800,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Widget for Animated Floating Background Food Cart Icons
class AnimatedFloatingBackground extends StatelessWidget {
  final AnimationController animation;
  final Color themeColor;

  const AnimatedFloatingBackground({
    super.key,
    required this.animation,
    required this.themeColor,
  });

  static const List<_BgIconData> _iconItems = [
    _BgIconData(Icons.fastfood_rounded, Offset(0.06, 0.03), 26, 0.25),
    _BgIconData(Icons.local_pizza_rounded, Offset(0.85, 0.04), 28, 0.25),
    _BgIconData(Icons.ramen_dining_rounded, Offset(0.48, 0.01), 24, 0.22),
    _BgIconData(Icons.bakery_dining_rounded, Offset(0.24, 0.06), 22, 0.20),
    _BgIconData(Icons.local_bar_rounded, Offset(0.72, 0.07), 22, 0.20),
    _BgIconData(Icons.storefront_rounded, Offset(0.04, 0.16), 26, 0.22),
    _BgIconData(Icons.shopping_bag_rounded, Offset(0.90, 0.16), 26, 0.22),
    _BgIconData(Icons.set_meal_rounded, Offset(0.18, 0.22), 24, 0.20),
    _BgIconData(Icons.soup_kitchen_rounded, Offset(0.78, 0.22), 24, 0.20),
    _BgIconData(Icons.receipt_long_rounded, Offset(0.03, 0.34), 24, 0.20),
    _BgIconData(Icons.icecream_rounded, Offset(0.92, 0.34), 26, 0.20),
    _BgIconData(Icons.kebab_dining_rounded, Offset(0.12, 0.44), 22, 0.18),
    _BgIconData(Icons.brunch_dining_rounded, Offset(0.84, 0.44), 24, 0.18),
    _BgIconData(Icons.coffee_rounded, Offset(0.04, 0.56), 24, 0.18),
    _BgIconData(Icons.lunch_dining_rounded, Offset(0.90, 0.56), 26, 0.18),
    _BgIconData(Icons.cake_rounded, Offset(0.14, 0.66), 22, 0.16),
    _BgIconData(Icons.restaurant_rounded, Offset(0.82, 0.66), 24, 0.16),
    _BgIconData(Icons.takeout_dining_rounded, Offset(0.05, 0.78), 24, 0.16),
    _BgIconData(Icons.tapas_rounded, Offset(0.88, 0.78), 24, 0.16),
    _BgIconData(Icons.flatware_rounded, Offset(0.16, 0.88), 22, 0.15),
    _BgIconData(Icons.room_service_rounded, Offset(0.80, 0.88), 24, 0.15),
    _BgIconData(Icons.local_offer_rounded, Offset(0.48, 0.95), 22, 0.15),
  ];

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.of(context).size;

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final double animValue = animation.value;

        return Stack(
          children: _iconItems.asMap().entries.map((entry) {
            final int index = entry.key;
            final _BgIconData item = entry.value;

            final double direction = index.isEven ? 1.0 : -1.0;
            final double floatY =
                math.sin(animValue * math.pi + index) * 12 * direction;
            final double floatX =
                math.cos(animValue * math.pi + index) * 6 * direction;
            final double rotation = (animValue - 0.5) * 0.25 * direction;

            return Positioned(
              left: item.relPos.dx * size.width + floatX,
              top: item.relPos.dy * size.height + floatY,
              child: Transform.rotate(
                angle: rotation,
                child: Icon(
                  item.icon,
                  size: item.size,
                  color: themeColor.withValues(alpha: item.opacity),
                ),
              ),
            );
          }).toList(),
        );
      },
    );
  }
}

class _BgIconData {
  final IconData icon;
  final Offset relPos;
  final double size;
  final double opacity;

  const _BgIconData(this.icon, this.relPos, this.size, this.opacity);
}
