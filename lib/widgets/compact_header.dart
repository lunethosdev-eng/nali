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
    await showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Header menu',
      barrierColor: Colors.black.withOpacity(0.16),
      transitionDuration: const Duration(milliseconds: 260),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 62, right: 16),
              child: Material(
                color: Colors.transparent,
                child: LiquidGlass(
                  blur: 26,
                  opacity: 0.20,
                  borderRadius: BorderRadius.circular(22),
                  borderWidth: 0.8,
                  enableSpecular: true,
                  child: SizedBox(
                    width: 238,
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
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.82, end: 1).animate(curved),
            alignment: Alignment.topRight,
            child: child,
          ),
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
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeInOutCubic,
          width: compactAvatar ? 48 : double.infinity,
          height: collapsed ? collapsedHeight : expandedHeight,
          margin: EdgeInsets.fromLTRB(
            compactAvatar ? 12 : 12,
            4,
            12,
            0,
          ),
          padding: EdgeInsets.symmetric(horizontal: compactAvatar ? 0 : 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(compactAvatar ? 28 : 20),
          ),
          child: LiquidGlass(
            blur: compactAvatar ? 24 : 22,
            opacity: compactAvatar ? 0.17 : 0.09,
            borderRadius: BorderRadius.circular(compactAvatar ? 28 : 18),
            borderWidth: compactAvatar ? 0.8 : 0.55,
            enableSpecular: true,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 320),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: compactAvatar
                  ? Center(
                      key: const ValueKey('avatar-only'),
                      child: _avatar(context, compact: true),
                    )
                  : Row(
                      key: const ValueKey('expanded-header'),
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
    );
  }

  Widget _avatar(BuildContext context, {bool compact = false}) {
    return GestureDetector(
      onTap: () {
        if (compact) {
          _openCompactMenu(context);
        } else {
          Navigator.pushNamed(context, '/profile_edit');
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
