import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:nali/widgets/liquid_glass.dart';
import 'package:nali/services/supabase_service.dart';
import 'package:nali/services/notification_service.dart';
import 'package:nali/services/settings_service.dart';

class CompactHeader extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final bool collapsed;
  final double expandedHeight;
  final double collapsedHeight;
  final VoidCallback? onSettings;
  final bool avatarOnlyWhenCollapsed;

  const CompactHeader({
    super.key,
    required this.title,
    this.collapsed = false,
    this.expandedHeight = 56,
    this.collapsedHeight = 48,
    this.onSettings,
    this.avatarOnlyWhenCollapsed = false,
  });

  @override
  Size get preferredSize => Size.fromHeight(expandedHeight + 8);

  Future<void> _openCompactMenu(BuildContext context) async {
    final box = context.findRenderObject() as RenderBox?;
    // Prefer the avatar's global position if available via context of the GestureDetector caller.
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Header menu',
      barrierColor: Colors.black.withOpacity(0.18),
      transitionDuration: const Duration(milliseconds: 320),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return const SizedBox.shrink();
      },
      transitionBuilder: (dialogContext, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: const Cubic(0.22, 1.15, 0.36, 1.0),
          reverseCurve: const Cubic(0.4, 0.0, 0.6, 1.0),
        );
        final topPad = MediaQuery.paddingOf(dialogContext).top + 52;
        return Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onTap: () => Navigator.of(dialogContext).pop(),
                behavior: HitTestBehavior.opaque,
                child: FadeTransition(
                  opacity: curved,
                  child: Container(color: Colors.transparent),
                ),
              ),
            ),
            Positioned(
              top: topPad,
              right: 12,
              child: AnimatedBuilder(
                animation: animation,
                builder: (_, child) {
                  // Gota: ancho y alto a destiempo; al cerrar la absorbe el avatar.
                  final v = animation.value;
                  final x = Curves.easeOutCubic.transform((v * 1.3).clamp(0.0, 1.0));
                  final y = Curves.easeInOutCubic.transform(v);
                  return Opacity(
                    opacity: (v * 3).clamp(0.0, 1.0),
                    child: Transform.translate(
                      offset: Offset(0, -44 * (1 - y)),
                      child: Transform(
                        alignment: Alignment.topRight,
                        transform: Matrix4.diagonal3Values(
                            0.14 + 0.86 * x,
                            0.08 + 0.92 * y + 0.1 * math.sin(math.pi * v),
                            1),
                        child: child,
                      ),
                    ),
                  );
                },
                child: Material(
                      color: Colors.transparent,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // Droplet stem connecting to avatar
                          Container(
                            margin: const EdgeInsets.only(right: 18),
                            width: 14,
                            height: 10,
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.12),
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(8)),
                            ),
                          ),
                          LiquidGlass(
                            blur: 28,
                            opacity: 0.20,
                            borderRadius: BorderRadius.circular(22),
                            borderWidth: 0.85,
                            enableSpecular: true,
                            child: SizedBox(
                              width: 248,
                              child: Padding(
                                padding: const EdgeInsets.all(10),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.stretch,
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                                      child: Text(
                                        title,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 17,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    _menuItem(
                                      icon: Icons.person_outline_rounded,
                                      label: SettingsService.instance.locale == 'en' ? 'Profile' : 'Perfil',
                                      onTap: () {
                                        Navigator.of(dialogContext).pop();
                                        Navigator.pushNamed(context, '/profile');
                                      },
                                    ),
                                    _menuItem(
                                      icon: Icons.notifications_none_rounded,
                                      label: 'Notificaciones',
                                      onTap: () {
                                        Navigator.of(dialogContext).pop();
                                        Navigator.pushNamed(context, '/notifications');
                                      },
                                    ),
                                    _menuItem(
                                      icon: Icons.settings_outlined,
                                      label: 'Ajustes',
                                      onTap: () {
                                        Navigator.of(dialogContext).pop();
                                        if (onSettings != null) {
                                          onSettings!();
                                        } else {
                                          Navigator.pushNamed(context, '/settings');
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _menuItem({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 13),
        child: Row(
          children: [
            Icon(icon, color: Colors.white.withOpacity(0.88), size: 21),
            const SizedBox(width: 13),
            Text(
              label,
              style: TextStyle(
                color: Colors.white.withOpacity(0.94),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compactAvatar = collapsed && avatarOnlyWhenCollapsed;

    return SafeArea(
      bottom: false,
      child: Align(
        alignment: compactAvatar ? Alignment.topRight : Alignment.topCenter,
        // Un único valor continuo: ancho, forma y contenido avanzan juntos.
        child: LayoutBuilder(
          builder: (context, box) => TweenAnimationBuilder<double>(
            tween: Tween(end: compactAvatar ? 1.0 : 0.0),
            duration: const Duration(milliseconds: 560),
            curve: Curves.easeInOutCubic,
            builder: (context, t, _) {
              final full = box.maxWidth - 24;
              final drop = math.sin(math.pi * t); // deformación de gota
              final radius = BorderRadius.circular(18 + 10 * t);
              return AnimatedContainer(
                duration: const Duration(milliseconds: 560),
                curve: Curves.easeInOutCubic,
                width: full + (48 - full) * t,
                height: (collapsed ? collapsedHeight : expandedHeight) +
                    5 * drop,
                margin: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: LiquidGlass(
                  blur: 22 + 2 * t,
                  opacity: 0.09 + 0.08 * t,
                  borderRadius: radius,
                  borderWidth: 0.55 + 0.25 * t,
                  enableSpecular: true,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      IgnorePointer(
                        ignoring: t > 0.5,
                        child: Opacity(
                          opacity: (1 - t * 1.8).clamp(0.0, 1.0),
                          child: OverflowBox(
                            alignment: Alignment.centerRight,
                            minWidth: full,
                            maxWidth: full,
                            child: Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 4),
                              child: Row(
                      children: [
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            title,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 20,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        AnimatedBuilder(
                          animation: NotificationService.instance,
                          builder: (context, _) {
                            final unread = NotificationService.instance.unread;
                            return IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 36,
                              ),
                              tooltip: 'Notifications',
                              onPressed: () => Navigator.pushNamed(
                                context,
                                '/notifications',
                              ),
                              icon: Badge(
                                isLabelVisible: unread > 0,
                                label: Text(
                                  '$unread',
                                  style: const TextStyle(fontSize: 10),
                                ),
                                backgroundColor: const Color(0xfffc3c44),
                                child: Icon(
                                  Icons.notifications_outlined,
                                  size: 22,
                                  color: Colors.white.withOpacity(0.82),
                                ),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 36,
                            minHeight: 36,
                          ),
                          icon: Icon(
                            Icons.settings_outlined,
                            size: 22,
                            color: Colors.white.withOpacity(0.82),
                          ),
                          onPressed: onSettings ??
                              () => Navigator.pushNamed(context, '/settings'),
                        ),
                        _avatar(context),
                      ],
                    ),
                            ),
                          ),
                        ),
                      ),
                      IgnorePointer(
                        ignoring: t <= 0.5,
                        child: Opacity(
                          opacity: ((t - 0.35) / 0.45).clamp(0.0, 1.0),
                          child: Center(
                              child: _avatar(context, compact: true)),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _avatar(BuildContext context, {bool compact = false}) {
    return GestureDetector(
      onTap: () {
        if (compact) {
          _openCompactMenu(context);
        } else {
          Navigator.pushNamed(context, '/profile');
        }
      },
      onLongPress: () {
        if (SupabaseService.isOwner) {
          Navigator.pushNamed(context, '/admin');
        } else {
          Navigator.pushNamed(context, '/settings');
        }
      },
      child: Padding(
        padding: EdgeInsets.only(right: compact ? 0 : 10),
        child: FutureBuilder<Map<String, dynamic>?>(
          future: SupabaseService.getProfile(),
          builder: (context, snapshot) {
            final avatarUrl = snapshot.data?['avatar_url'] as String?;
            final effect = SettingsService.instance.profileEffect;
            Widget avatar = CircleAvatar(
              radius: compact ? 17 : 16,
              backgroundColor: Colors.white12,
              backgroundImage: avatarUrl != null && avatarUrl.isNotEmpty
                  ? NetworkImage(avatarUrl)
                  : null,
              child: avatarUrl == null || avatarUrl.isEmpty
                  ? const Icon(Icons.person, size: 16, color: Colors.white70)
                  : null,
            );
            if (effect == 'glow') {
              avatar = Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xfffc3c44).withOpacity(0.38),
                      blurRadius: 9,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: avatar,
              );
            } else if (effect == 'glass') {
              avatar = Container(
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white.withOpacity(0.4)),
                ),
                child: avatar,
              );
            }
            return avatar;
          },
        ),
      ),
    );
  }
}
