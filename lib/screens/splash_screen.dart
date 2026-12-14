import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:apna_hisaab/providers/profile_provider.dart';
import 'package:apna_hisaab/services/auth_service.dart';
import 'package:apna_hisaab/screens/auth/auth_wrapper.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with TickerProviderStateMixin {
  // Animation controllers
  late AnimationController _entryController;
  late AnimationController _floatController;
  late AnimationController _bgFloatController;
  late AnimationController _progressController;

  // Staggered Animations
  late Animation<double> _fadeAnimation;
  late Animation<double> _scaleAnimation;
  late Animation<Offset> _slideAnimation;
  late Animation<double> _heroFloatAnimation;

  String _loadingStatus = "Initializing app...";

  @override
  void initState() {
    super.initState();

    // 1. Entry Animation (1.2s)
    _entryController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _fadeAnimation = CurvedAnimation(
      parent: _entryController,
      curve: const Interval(0.0, 0.6, curve: Curves.easeIn),
    );

    _scaleAnimation = Tween<double>(begin: 0.85, end: 1.0).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(0.1, 0.8, curve: Curves.easeOutBack),
      ),
    );

    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.15),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _entryController,
        curve: const Interval(0.2, 0.9, curve: Curves.easeOutCubic),
      ),
    );

    // 2. Hero Floating Animation (2.5s loop)
    _floatController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2500),
    )..repeat(reverse: true);

    _heroFloatAnimation = Tween<double>(begin: -8.0, end: 8.0).animate(
      CurvedAnimation(
        parent: _floatController,
        curve: Curves.easeInOutSine,
      ),
    );

    // 3. Background Icons Floating Animation (4s loop)
    _bgFloatController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4000),
    )..repeat(reverse: true);

    // 4. Progress Controller
    _progressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );

    _entryController.forward();
    _startInitialization();
  }

  @override
  void dispose() {
    _entryController.dispose();
    _floatController.dispose();
    _bgFloatController.dispose();
    _progressController.dispose();
    super.dispose();
  }

  Future<void> _startInitialization() async {
    // Step 1: System Init
    _updateStatus("Requesting permissions...", 0.2);
    try {
      await [
        Permission.storage,
        Permission.camera,
        Permission.notification,
      ].request();
    } catch (e) {
      debugPrint("Permission request error: $e");
    }

    // Step 2: Restore Silent Auth Session
    _updateStatus("Checking user session...", 0.5);
    try {
      final authService = AuthService();
      await authService.handleSilentSignIn();
    } catch (e) {
      debugPrint("Silent Sign-in error: $e");
    }

    // Step 3: Loading Local Profile & Database
    _updateStatus("Restoring local store...", 0.8);
    await Future.delayed(const Duration(milliseconds: 400));

    // Step 4: Finalizing Dashboard
    _updateStatus("Initializing dashboard...", 1.0);
    await Future.delayed(const Duration(milliseconds: 400));

    if (mounted) {
      Navigator.pushReplacement(
        context,
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 600),
          pageBuilder: (context, animation, secondaryAnimation) =>
              const AuthWrapper(),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(opacity: animation, child: child);
          },
        ),
      );
    }
  }

  void _updateStatus(String status, double progress) {
    if (mounted) {
      setState(() {
        _loadingStatus = status;
      });
      _progressController.animateTo(
        progress,
        duration: const Duration(milliseconds: 400),
        curve: Curves.easeOut,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = Provider.of<ProfileProvider>(context);

    // Dynamic App Theme Color from ProfileProvider
    final Color dynamicThemeColor = profile.themeColor;
    final HSLColor hsl = HSLColor.fromColor(dynamicThemeColor);
    final Color topGradientColor =
        hsl.withLightness((hsl.lightness + 0.06).clamp(0.0, 1.0)).toColor();
    final Color bottomGradientColor =
        hsl.withLightness((hsl.lightness - 0.10).clamp(0.0, 1.0)).toColor();

    // Check if user has a custom business name saved
    final String customBusinessName = profile.displayBusinessName;
    final bool hasCustomBusiness = customBusinessName.isNotEmpty &&
        customBusinessName != 'My Business' &&
        customBusinessName != 'Apna Hisaab' &&
        customBusinessName != 'Support Team';

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              topGradientColor,
              dynamicThemeColor,
              bottomGradientColor,
            ],
          ),
        ),
        child: Stack(
          children: [
            // 1. Animated Floating Background Food Icons
            Positioned.fill(
              child: AnimatedFloatingBackground(
                animation: _bgFloatController,
              ),
            ),

            // 2. Main Animated Content
            SafeArea(
              child: FadeTransition(
                opacity: _fadeAnimation,
                child: SlideTransition(
                  position: _slideAnimation,
                  child: ScaleTransition(
                    scale: _scaleAnimation,
                    child: Column(
                      children: [
                        const SizedBox(height: 10),

                        // Top Hero Illustration (Food Cart Image + Floating Badges)
                        Expanded(
                          flex: 5,
                          child: Center(
                            child: AnimatedBuilder(
                              animation: _heroFloatAnimation,
                              builder: (context, child) {
                                return Transform.translate(
                                  offset: Offset(0, _heroFloatAnimation.value),
                                  child: _buildHeroIllustration(dynamicThemeColor),
                                );
                              },
                            ),
                          ),
                        ),

                        // Branding & App Details Section
                        Expanded(
                          flex: 4,
                          child: Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 24.0),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.start,
                              children: [
                                // App Logo Icon without white background
                                _buildCleanLogo(profile),
                                const SizedBox(height: 12),

                                // App Main Title
                                const Text(
                                  'Apna Hisaab',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 32,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.white,
                                    letterSpacing: -0.5,
                                    shadows: [
                                      Shadow(
                                        color: Colors.black26,
                                        blurRadius: 8,
                                        offset: Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 4),

                                // Dynamic Business Name (for old/existing user) OR Default Subtitle
                                if (hasCustomBusiness) ...[
                                  Container(
                                    margin: const EdgeInsets.only(top: 2),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 4),
                                    decoration: BoxDecoration(
                                      color:
                                          Colors.white.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color:
                                            Colors.white.withValues(alpha: 0.3),
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.storefront_rounded,
                                          size: 14,
                                          color: Colors.white,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          customBusinessName,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: Colors.white,
                                            letterSpacing: 0.3,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                ] else ...[
                                  const Text(
                                    'Food Cart Management & POS',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white70,
                                      letterSpacing: 0.2,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                ],

                                // Feature Bullets
                                Text(
                                  'POS  •  Stock  •  Reports  •  Staff',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.white.withValues(alpha: 0.9),
                                    letterSpacing: 0.5,
                                  ),
                                ),
                                const Spacer(),

                                // Animated Dynamic Loading Bar
                                _buildGlowingProgressBar(),
                                const SizedBox(height: 10),

                                // Dynamic Status Text
                                AnimatedSwitcher(
                                  duration: const Duration(milliseconds: 300),
                                  child: Text(
                                    _loadingStatus,
                                    key: ValueKey(_loadingStatus),
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                      color:
                                          Colors.white.withValues(alpha: 0.85),
                                    ),
                                  ),
                                ),

                                const SizedBox(height: 24),

                                // Footer Version Text
                                Text(
                                  'v1.0.2  •  Designed for Smart Street Vendors',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.white.withValues(alpha: 0.65),
                                    letterSpacing: 0.3,
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Clean App Logo Widget without white background box
  Widget _buildCleanLogo(ProfileProvider profile) {
    final bool hasCustomLogo = profile.logoPath.isNotEmpty &&
        File(profile.logoPath).existsSync();

    return Container(
      width: 64,
      height: 64,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: hasCustomLogo
            ? Image.file(
                File(profile.logoPath),
                fit: BoxFit.cover,
              )
            : Image.asset(
                'assets/icon/app_icon.png',
                fit: BoxFit.contain,
              ),
      ),
    );
  }

  // Hero Illustration with foodcart.png asset and floating badges
  Widget _buildHeroIllustration(Color themeColor) {
    return SizedBox(
      width: 330,
      height: 270,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Main Food Cart Image Asset
          Image.asset(
            'assets/app_image/foodcart.png',
            width: 280,
            height: 240,
            fit: BoxFit.contain,
            errorBuilder: (context, error, stackTrace) {
              return Container(
                width: 220,
                height: 180,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Icon(
                  Icons.storefront_rounded,
                  size: 80,
                  color: Colors.white,
                ),
              );
            },
          ),

          // Top-Left Badge: POS
          Positioned(
            left: 12,
            top: 18,
            child: _buildBadgePill(
              icon: Icons.receipt_long_rounded,
              label: "POS",
              iconColor: const Color(0xFF43A047),
            ),
          ),

          // Top-Right Badge: Stock Alert
          Positioned(
            right: 12,
            top: 24,
            child: _buildBadgePill(
              icon: Icons.warning_amber_rounded,
              label: "Stock Alert",
              iconColor: const Color(0xFFE65100),
            ),
          ),

          // Bottom-Left Floating Coin Badge
          Positioned(
            left: 24,
            bottom: 30,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFFFD54F),
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 2),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.2),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const Text(
                "₹",
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF5D4037),
                ),
              ),
            ),
          ),

          // Bottom-Right Checklist Badge
          Positioned(
            right: 28,
            bottom: 25,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.15),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: const Icon(
                Icons.fact_check_rounded,
                size: 18,
                color: Color(0xFF29B6F6),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // Floating Badge Pill Widget
  Widget _buildBadgePill({
    required IconData icon,
    required String label,
    required Color iconColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: iconColor),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.bold,
              color: Colors.black87,
            ),
          ),
        ],
      ),
    );
  }

  // Glowing Progress Bar Widget matching dynamic theme
  Widget _buildGlowingProgressBar() {
    return Container(
      width: 240,
      height: 10,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(10),
      ),
      child: AnimatedBuilder(
        animation: _progressController,
        builder: (context, child) {
          return Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: _progressController.value.clamp(0.05, 1.0),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  gradient: const LinearGradient(
                    colors: [
                      Color(0xFFFFECB3),
                      Color(0xFFFFF59D),
                      Colors.white,
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.85),
                      blurRadius: 8,
                      spreadRadius: 1,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

// Widget for Animated Floating Background Food Cart Icons
class AnimatedFloatingBackground extends StatelessWidget {
  final AnimationController animation;

  const AnimatedFloatingBackground({
    super.key,
    required this.animation,
  });

  static const List<_BgIconData> _iconItems = [
    _BgIconData(Icons.fastfood_rounded, Offset(0.1, 0.08), 24, 0.15),
    _BgIconData(Icons.storefront_rounded, Offset(0.85, 0.07), 28, 0.12),
    _BgIconData(Icons.local_pizza_rounded, Offset(0.12, 0.32), 26, 0.14),
    _BgIconData(Icons.shopping_bag_rounded, Offset(0.88, 0.35), 24, 0.12),
    _BgIconData(Icons.receipt_long_rounded, Offset(0.06, 0.62), 22, 0.13),
    _BgIconData(Icons.icecream_rounded, Offset(0.9, 0.60), 26, 0.14),
    _BgIconData(Icons.coffee_rounded, Offset(0.14, 0.85), 24, 0.12),
    _BgIconData(Icons.lunch_dining_rounded, Offset(0.84, 0.88), 26, 0.15),
    _BgIconData(Icons.ramen_dining_rounded, Offset(0.48, 0.04), 22, 0.10),
    _BgIconData(Icons.takeout_dining_rounded, Offset(0.50, 0.94), 24, 0.12),
  ];

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.of(context).size;

    return AnimatedBuilder(
      animation: animation,
      builder: (context, child) {
        final double animValue = animation.value; // 0.0 to 1.0

        return Stack(
          children: _iconItems.asMap().entries.map((entry) {
            final int index = entry.key;
            final _BgIconData item = entry.value;

            // Calculate staggered float offset
            final double direction = index.isEven ? 1.0 : -1.0;
            final double floatY =
                math.sin(animValue * math.pi + index) * 10 * direction;
            final double floatX =
                math.cos(animValue * math.pi + index) * 5 * direction;
            final double rotation = (animValue - 0.5) * 0.2 * direction;

            return Positioned(
              left: item.relPos.dx * size.width + floatX,
              top: item.relPos.dy * size.height + floatY,
              child: Transform.rotate(
                angle: rotation,
                child: Icon(
                  item.icon,
                  size: item.size,
                  color: Colors.white.withValues(alpha: item.opacity),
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
