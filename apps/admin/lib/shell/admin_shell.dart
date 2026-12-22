import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/change_password_page.dart';
import '../auth/role_provider.dart';
import '../auth/sign_out.dart';
import '../push/notification_permission.dart';
import '../push/notification_router.dart';

enum AdminSection {
  orders('Ordini', Icons.receipt_long),
  menu('Menu', Icons.restaurant_menu),
  loyalty('Fedeltà', Icons.card_giftcard),
  news('Novità', Icons.campaign),
  promotions('Promozioni', Icons.local_offer),
  customers('Clienti', Icons.people),
  riders('Rider', Icons.delivery_dining),
  zones('Zone', Icons.pin_drop),
  map('Mappa', Icons.map);

  const AdminSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

/// Sezioni visibili per ruolo: l'admin vede tutto; lo staff ordini, menu, rider e mappa
/// della propria sede (mai Fedeltà, Novità, Promozioni, Clienti). Gli altri ruoli non arrivano qui
/// (AuthGate), ma per sicurezza non vedono nulla oltre a Ordini.
List<AdminSection> sectionsForRole(AppRole role) => switch (role) {
      AppRole.admin => AdminSection.values,
      AppRole.staff => const [
          AdminSection.orders,
          AdminSection.menu,
          AdminSection.riders,
          AdminSection.map,
        ],
      _ => const [AdminSection.orders],
    };

class AdminShell extends ConsumerStatefulWidget {
  const AdminShell({super.key, required this.profile, this.pages = const {}});

  final Profile profile;
  final Map<AdminSection, WidgetBuilder> pages;

  @override
  ConsumerState<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends ConsumerState<AdminShell> {
  late List<AdminSection> _sections;
  final Set<AdminSection> _visited = {};
  int _index = 0;
  bool _loggingOut = false;
  StreamSubscription<String>? _openOrderSub;

  List<AdminSection> _sectionsFor(AppRole role) => sectionsForRole(role);

  @override
  void initState() {
    super.initState();
    _sections = _sectionsFor(widget.profile.role);
    _visited.add(_sections[_index]);
    // Tap su una notifica "nuovo ordine": torna alla sezione Ordini (la pagina
    // ordini ascolta la stessa richiesta e apre l'ordine).
    _openOrderSub =
        ref.read(notificationRouterProvider).openOrderRequests.listen((_) => _showOrders());
  }

  void _showOrders() {
    final i = _sections.indexOf(AdminSection.orders);
    if (!mounted || i < 0 || i == _index) return;
    setState(() {
      _index = i;
      _visited.add(AdminSection.orders);
    });
  }

  @override
  void dispose() {
    _openOrderSub?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(AdminShell old) {
    super.didUpdateWidget(old);
    if (old.profile.id != widget.profile.id || old.profile.role != widget.profile.role) {
      _sections = _sectionsFor(widget.profile.role);
      if (_index >= _sections.length) _index = 0;
      _visited
        ..clear()
        ..add(_sections[_index]);
    }
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      await signOutWithPushCleanup(ref, profile: widget.profile);
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  void _changePassword() => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const ChangePasswordPage()));

  String get _roleLabel =>
      widget.profile.role == AppRole.admin ? 'Amministratore' : 'Staff';

  Widget _page(AdminSection section) {
    final builder = widget.pages[section];
    if (builder == null) return const Center(child: Text('In arrivo'));
    return Builder(builder: builder);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  Flexible(
                    child: Text('Hamburgeria — Pannello',
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                  const Spacer(),
                  Text(_roleLabel),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _loggingOut ? null : _changePassword,
                    icon: const Icon(Icons.lock_reset),
                    label: const Text('Cambia password'),
                  ),
                  TextButton.icon(
                    onPressed: _loggingOut ? null : _logout,
                    icon: const Icon(Icons.logout),
                    label: const Text('Esci'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            const NotificationsDisabledBanner(),
            Expanded(
              child: Row(
                children: [
                  // Con molte sezioni su uno schermo basso il menu scorre (niente trabocco).
                  LayoutBuilder(
                    key: const ValueKey('shell-rail'),
                    builder: (context, constraints) => SingleChildScrollView(
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minHeight: constraints.maxHeight),
                        child: IntrinsicHeight(
                          child: NavigationRail(
                            selectedIndex: _index,
                            labelType: NavigationRailLabelType.all,
                            onDestinationSelected: (i) => setState(() {
                              _index = i;
                              _visited.add(_sections[i]);
                            }),
                            destinations: [
                              for (final s in _sections)
                                NavigationRailDestination(icon: Icon(s.icon), label: Text(s.label)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                  Expanded(
                    child: IndexedStack(
                      index: _index,
                      children: [
                        for (final s in _sections)
                          _visited.contains(s) ? _page(s) : const SizedBox.shrink(),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
