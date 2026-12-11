import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/app_user.dart';
import '../../providers/data_providers.dart';
import '../../providers/session_provider.dart';
import '../widgets/common.dart';
import 'salesman_form.dart';

class SalesmenScreen extends StatefulWidget {
  const SalesmenScreen({super.key});

  @override
  State<SalesmenScreen> createState() => _SalesmenScreenState();
}

class _SalesmenScreenState extends State<SalesmenScreen> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<UsersProvider>();
    final q = _query.trim().toLowerCase();
    final rows = provider.salesmen.where((u) {
      if (q.isEmpty) return true;
      return [u.name, u.email, u.username ?? '', u.phone, u.employeeId ?? ''].any((f) => f.toLowerCase().contains(q));
    }).toList();

    void openForm([AppUser? u]) => showAppDialog(context, SalesmanForm(user: u), maxWidth: 680);

    return PageScaffold(
      title: 'Salesmen',
      subtitle: '${provider.salesmen.where((u) => u.active).length} active of ${provider.salesmen.length}',
      actions: [
        FilledButton.icon(
          icon: const Icon(Icons.person_add_alt_outlined, size: 18),
          label: const Text('Add salesman'),
          onPressed: openForm,
        ),
      ],
      toolbar: SearchField(hint: 'Search name, email, phone or ID', onChanged: (v) => setState(() => _query = v)),
      body: LiveListGate(
        loading: provider.loading,
        error: provider.error,
        child: rows.isEmpty
            ? EmptyState(
                icon: Icons.badge_outlined,
                title: provider.salesmen.isEmpty ? 'No salesmen yet' : 'No salesmen match your search',
                message: provider.salesmen.isEmpty ? 'Create a login for each member of your sales team.' : null,
                action: provider.salesmen.isEmpty
                    ? FilledButton.icon(onPressed: openForm, icon: const Icon(Icons.person_add_alt), label: const Text('Add salesman'))
                    : null,
              )
            : DataList<AppUser>(
                rows: rows,
                onTap: openForm,
                columns: [
                  ColumnSpec('Name', flex: 3, (u) => _NameCell(u)),
                  ColumnSpec('Employee ID', flex: 2, (u) => Text(u.employeeId ?? '—')),
                  ColumnSpec('Phone', flex: 2, (u) => Text(u.phone)),
                  ColumnSpec('Email', flex: 3, (u) => Text(u.email, overflow: TextOverflow.ellipsis)),
                  ColumnSpec('Status', flex: 2, (u) => StatusChip(active: u.active)),
                ],
                trailing: (u) => _Actions(user: u, onEdit: () => openForm(u)),
                mobileCard: (u) => Row(children: [
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      _NameCell(u),
                      const SizedBox(height: 4),
                      Text(u.phone, style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                    ]),
                  ),
                  StatusChip(active: u.active),
                  _Actions(user: u, onEdit: () => openForm(u)),
                ]),
              ),
      ),
    );
  }
}

class _NameCell extends StatelessWidget {
  const _NameCell(this.u);
  final AppUser u;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(u.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (u.username != null)
            Text('@${u.username}', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
        ],
      );
}

class _Actions extends StatelessWidget {
  const _Actions({required this.user, required this.onEdit});
  final AppUser user;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
        tooltip: 'More',
        onSelected: (v) async {
          switch (v) {
            case 'edit':
              onEdit();
            case 'reset':
              await runGuarded(
                context,
                () => FirebaseAuth.instance.sendPasswordResetEmail(email: user.email),
                success: 'Password reset email sent to ${user.email}',
              );
            case 'toggle':
              if (user.active) {
                final ok = await confirmAction(
                  context,
                  title: 'Deactivate ${user.name}?',
                  message: 'They will be signed out and blocked from the app. Their orders and invoices are kept.',
                  confirm: 'Deactivate',
                );
                if (!ok || !context.mounted) return;
              }
              await runGuarded(
                context,
                () => context
                    .read<UsersProvider>()
                    .repo
                    .setActive(context.read<SessionProvider>().user!, user, !user.active),
                success: user.active ? 'Salesman deactivated' : 'Salesman activated',
              );
          }
        },
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'edit', child: Text('Edit')),
          const PopupMenuItem(value: 'reset', child: Text('Send password reset email')),
          PopupMenuItem(value: 'toggle', child: Text(user.active ? 'Deactivate' : 'Activate')),
        ],
      );
}
