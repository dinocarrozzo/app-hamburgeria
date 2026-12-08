import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/role_provider.dart';
import '../push/push_registrar.dart';

enum AdminSection {
  orders('Ordini', Icons.receipt_long),
  menu('Menu', Icons.restaurant_menu),
  loyalty('Fedeltà', Icons.card_giftcard),
  news('Novità', Icons.campaign);

  const AdminSection(this.label, this.icon);

  final String label;
  final IconData icon;
}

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

  List<AdminSection> _sectionsFor(AppRole role) => role == AppRole.admin
      ? AdminSection.values
      : const [AdminSection.orders, AdminSection.menu];

  @override
  void initState() {
    super.initState();
    _sections = _sectionsFor(widget.profile.role);
    _visited.add(_sections[_index]);
    WidgetsBinding.instance.addPostFrameCallback((_) => _startPush());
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
      _startPush();
    }
  }

  void _startPush() {
    if (!mounted) return;
    ref.read(pushRegistrarProvider).start(widget.profile);
  }

  Future<void> _logout() async {
    if (_loggingOut) return;
    setState(() => _loggingOut = true);
    try {
      // Prima il token push, poi la sessione (serve ancora l'autenticazione).
      await ref.read(pushRegistrarProvider).unregister();
    } catch (_) {
      // Mai bloccare l'uscita.
    }
    try {
      await ref.read(authRepositoryProvider).signOut();
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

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
                  Text('Hamburgeria — Pannello',
                      style: Theme.of(context).textTheme.titleMedium),
                  const Spacer(),
                  Text(_roleLabel),
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: _loggingOut ? null : _logout,
                    icon: const Icon(Icons.logout),
                    label: const Text('Esci'),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: Row(
                children: [
                  NavigationRail(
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
