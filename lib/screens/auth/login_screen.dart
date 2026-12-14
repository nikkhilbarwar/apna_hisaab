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
  bool _isLoading = false;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _loadSavedEmail();

    _bgAnimationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 4),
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

  Future<void> _handleAdminLogin() async {
    if (!_formKey.currentState!.validate()) return;
    final profile = Provider.of<ProfileProvider>(context, listen: false);

    final email = _emailController.text.trim();
    final password = _passwordController.text.trim();

    setState(() => _isLoading = true);
    try {
      await _authService.loginWithEmail(email, password);

      // Save last logged in email for autowrite on next logout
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
          title: "Login Failed",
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
            subtitle: const Text("+91 Support Line"),
            onTap: () async {
              final uri = Uri.parse("https://wa.me/919999999999");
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
        hsl.withLightness((hsl.lightness + 0.12).clamp(0.0, 1.0)).toColor();

    return Scaffold(
      body: Stack(
        children: [
          // 1. Dynamic Background Gradient matching App Theme
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    topGradientColor.withValues(alpha: 0.25),
                    themeColor.withValues(alpha: 0.08),
                    const Color(0xFFFAF7F5),
                  ],
                ),
              ),
            ),
          ),

          // 2. STACK BACKGROUND: Food Cart Image Watermark
          Positioned(
            top: 40,
            left: 0,
            right: 0,
            child: Opacity(
              opacity: 0.15, // Subtle watermark background effect
              child: Image.asset(
                'assets/app_image/foodcart.png',
                height: 240,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    const SizedBox.shrink(),
              ),
            ),
          ),

          // 3. Foreground Content View
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20.0),
              child: Column(
                children: [
                  const SizedBox(height: 12),

                  // Compact Header (Logo + Title + Subtitle)
                  Column(
                    children: [
                      // App Logo Icon
                      Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: themeColor.withValues(alpha: 0.2),
                              blurRadius: 12,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.asset(
                            'assets/icon/app_icon.png',
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) => Icon(
                              Icons.storefront_rounded,
                              size: 32,
                              color: themeColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),

                      // App Title
                      Text(
                        'Apna Hisaab',
                        style: TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w900,
                          color: themeColor,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 2),

                      // Subtitle
                      const Text(
                        'Food Cart Management & POS',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: Colors.grey,
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Welcome Text
                      Text(
                        "Welcome Back!",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: profile.textColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "Log in to manage your cart, orders & staff",
                        style: TextStyle(
                          fontSize: 12,
                          color: profile.secondaryTextColor,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),

                  // Form Card Container
                  Card(
                    elevation: 5,
                    shadowColor: Colors.black.withValues(alpha: 0.08),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.all(18.0),
                      child: _selectedRole == LoginRole.admin
                          ? _buildAdminForm(profile, themeColor)
                          : _buildStaffPairingView(profile, themeColor),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // Footer Support Link Only
                  GestureDetector(
                    onTap: _showSupportDialog,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          "Need help? ",
                          style: TextStyle(
                            fontSize: 13,
                            color: profile.secondaryTextColor,
                          ),
                        ),
                        Text(
                          "Contact support",
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: themeColor,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Admin Login Form Widget (Email & Password -> Login As Selector -> Login Button)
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
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: profile.textColor,
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _emailController,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(
              hintText: "Enter registered email",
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
                borderSide: BorderSide(color: themeColor, width: 2),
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
          const SizedBox(height: 14),

          // 2. Password Field
          Text(
            "Password",
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: profile.textColor,
            ),
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _passwordController,
            obscureText: _obscurePassword,
            decoration: InputDecoration(
              hintText: "••••••••",
              prefixIcon: Icon(Icons.lock_outline, color: themeColor, size: 20),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscurePassword
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  color: Colors.grey,
                  size: 20,
                ),
                onPressed: () =>
                    setState(() => _obscurePassword = !_obscurePassword),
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
                borderSide: BorderSide(color: themeColor, width: 2),
              ),
            ),
            validator: (val) {
              if (val == null || val.length < 6) {
                return "Password must be at least 6 characters";
              }
              return null;
            },
          ),

          // Forgot Password Option
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _showForgotPasswordDialog,
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: Text(
                "Forgot Password?",
                style: TextStyle(
                  color: themeColor,
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),

          // 3. "LOGIN AS:" SELECTOR MOVED BELOW TEXTFIELDS AS REQUESTED
          Text(
            "Login as:",
            style: TextStyle(
              fontSize: 12,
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
                  title: "Cart Owner / Admin",
                  icon: Icons.workspace_premium_rounded,
                  themeColor: themeColor,
                ),
              ),
              const SizedBox(width: 8),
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
          const SizedBox(height: 20),

          // 4. Main Login Button
          _isLoading
              ? Center(child: CircularProgressIndicator(color: themeColor))
              : SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    onPressed: _handleAdminLogin,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: themeColor,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      elevation: 2,
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          "Login to Apna Hisaab",
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(width: 8),
                        Icon(Icons.arrow_forward_rounded, size: 18),
                      ],
                    ),
                  ),
                ),
        ],
      ),
    );
  }

  // Staff Pairing View Widget (Selector -> QR Notice -> Scan Button)
  Widget _buildStaffPairingView(ProfileProvider profile, Color themeColor) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. "LOGIN AS:" SELECTOR
        Text(
          "Login as:",
          style: TextStyle(
            fontSize: 12,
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
                title: "Cart Owner / Admin",
                icon: Icons.workspace_premium_rounded,
                themeColor: themeColor,
              ),
            ),
            const SizedBox(width: 8),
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
            width: isSelected ? 2.0 : 1.0,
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
