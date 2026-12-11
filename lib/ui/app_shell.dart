import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../core/theme.dart';
import '../providers/session_provider.dart';
import '../providers/theme_provider.dart';
import 'alerts/alerts.dart';
import 'navigation.dart';
import 'widgets/brand_logo.dart';
import 'widgets/common.dart';

/// Sidebar on desktop, icon rail on tablets, drawer + app bar on phones.
class AppShell extends StatelessWidget {
  const AppShell({super.key, required this.location, required this.child});
  final String location;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionProvider>();
    final user = session.user;
    if (user == null) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final items = navFor(user.role);
    final width = MediaQuery.sizeOf(context).width;

    if (width < Breakpoints.compact) {
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: const BrandLogo(size: 32),
          actions: const [AlertsButton(), _ThemeButton(), _UserMenu(), SizedBox(width: 4)],
        ),
        drawer: Drawer(
          backgroundColor: Brand.navy,
          child: _Sidebar(items: items, location: location, inDrawer: true),
        ),
        body: SafeArea(child: child),
      );
    }

    final collapsed = width < Breakpoints.expanded;
    return Scaffold(
      body: Row(children: [
        SizedBox(
          width: collapsed ? 76 : 264,
          child: Material(color: Brand.navy, child: _Sidebar(items: items, location: location, collapsed: collapsed)),
        ),
        Expanded(child: child),
      ]),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.items, required this.location, this.collapsed = false, this.inDrawer = false});
  final List<NavItem> items;
  final String location;
  final bool collapsed;
  final bool inDrawer;

  @override
  Widget build(BuildContext context) {
    final active = activeItem(items, location);
    final session = context.watch<SessionProvider>();
    final user = session.user!;
    return SafeArea(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(collapsed ? 14 : 20, 22, 12, 20),
          child: collapsed ? const LogoMark(size: 46, onDark: true) : const BrandLogo(size: 44, onDark: true),
        ),
        if (!inDrawer)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: collapsed
                ? const Center(child: AlertsButton(onDark: true))
                : Container(
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const AlertsButton(onDark: true, expanded: true),
                  ),
          ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              for (final item in items)
                _NavTile(
                  item: item,
                  selected: identical(item, active),
                  collapsed: collapsed,
                  onTap: () {
                    if (inDrawer) Navigator.pop(context);
                    context.go(item.path);
                  },
                ),
            ],
          ),
        ),
        const Divider(color: Color(0x22FFFFFF)),
        if (collapsed)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(children: [
              const _ThemeButton(onDark: true),
              IconButton(
                tooltip: 'Sign out',
                icon: const Icon(Icons.logout, color: Colors.white70),
                onPressed: session.signOut,
              ),
            ]),
          )
        else
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 14),
            child: Row(children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: Brand.orange,
                child: Text(_initials(user.name), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 13)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: () {
                    if (inDrawer) Navigator.pop(context);
                    context.go('/profile');
                  },
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(user.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    Text(user.role.label, style: const TextStyle(color: Colors.white60, fontSize: 12)),
                  ]),
                ),
              ),
              if (!inDrawer) const _ThemeButton(onDark: true),
              IconButton(
                tooltip: 'Sign out',
                icon: const Icon(Icons.logout, color: Colors.white70, size: 20),
                onPressed: session.signOut,
              ),
            ]),
          ),
      ]),
    );
  }
}

class _NavTile extends StatelessWidget {
  const _NavTile({required this.item, required this.selected, required this.collapsed, required this.onTap});
  final NavItem item;
  final bool selected;
  final bool collapsed;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : Colors.white.withValues(alpha: 0.72);
    final tile = Material(
      color: selected ? Colors.white.withValues(alpha: 0.10) : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          height: 44,
          padding: EdgeInsets.symmetric(horizontal: collapsed ? 0 : 12),
          decoration: selected
              ? const BoxDecoration(border: Border(left: BorderSide(color: Brand.orange, width: 3)))
              : null,
          child: Row(
            mainAxisAlignment: collapsed ? MainAxisAlignment.center : MainAxisAlignment.start,
            children: [
              Icon(item.icon, size: 21, color: selected ? Brand.gold : fg),
              if (!collapsed) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(item.label,
                      style: TextStyle(color: fg, fontWeight: selected ? FontWeight.w600 : FontWeight.w500, fontSize: 14)),
                ),
                if (item.phase != null)
                  Text('Soon', style: TextStyle(color: Colors.white.withValues(alpha: 0.38), fontSize: 11)),
              ],
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: collapsed ? Tooltip(message: item.label, child: tile) : tile,
    );
  }
}

class _ThemeButton extends StatelessWidget {
  const _ThemeButton({this.onDark = false});
  final bool onDark;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeProvider>();
    final dark = theme.isDark(context);
    return IconButton(
      tooltip: dark ? 'Light theme' : 'Dark theme',
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined,
          size: 20, color: onDark ? Colors.white70 : null),
      onPressed: () => theme.toggle(context),
    );
  }
}

class _UserMenu extends StatelessWidget {
  const _UserMenu();

  @override
  Widget build(BuildContext context) {
    final session = context.watch<SessionProvider>();
    final user = session.user!;
    return PopupMenuButton<String>(
      tooltip: 'Account',
      icon: CircleAvatar(
        radius: 15,
        backgroundColor: Brand.orange,
        child: Text(_initials(user.name), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
      ),
      onSelected: (v) => v == 'profile' ? context.go('/profile') : session.signOut(),
      itemBuilder: (_) => [
        PopupMenuItem(enabled: false, child: Text('${user.name} · ${user.role.label}')),
        const PopupMenuItem(value: 'profile', child: Text('Profile')),
        const PopupMenuItem(value: 'logout', child: Text('Sign out')),
      ],
    );
  }
}

String _initials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  return (parts.first[0] + (parts.length > 1 ? parts.last[0] : '')).toUpperCase();
}
