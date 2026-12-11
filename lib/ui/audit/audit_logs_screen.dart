import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';

import '../../core/money.dart';
import '../../core/reports.dart';
import '../../services/audit_service.dart';
import '../billing/bill_widgets.dart';
import '../reports/report_widgets.dart';
import '../widgets/common.dart';

// Audit Logs (FRD §4.14): who changed what and when. Read-only; the log is
// append-only in the Firestore rules.

const _types = {
  'invoice': 'Invoices',
  'payment': 'Payments',
  'order': 'Orders',
  'credit_note': 'Returns',
  'product': 'Products & stock',
  'customer': 'Shops',
  'user': 'Staff',
  'settings': 'Settings',
  'category': 'Categories',
  'brand': 'Brands',
};

String _typeLabel(String t) => _types[t] ?? (t.isEmpty ? 'Other' : t[0].toUpperCase() + t.substring(1));

IconData _icon(String t) => switch (t) {
      'invoice' => Icons.request_quote_outlined,
      'payment' => Icons.payments_outlined,
      'order' => Icons.receipt_long_outlined,
      'credit_note' => Icons.assignment_return_outlined,
      'product' => Icons.inventory_2_outlined,
      'customer' => Icons.storefront_outlined,
      'user' => Icons.badge_outlined,
      'settings' => Icons.settings_outlined,
      _ => Icons.history,
    };

class AuditLogsScreen extends StatefulWidget {
  const AuditLogsScreen({super.key});

  @override
  State<AuditLogsScreen> createState() => _AuditLogsScreenState();
}

class _AuditLogsScreenState extends State<AuditLogsScreen> {
  Period? _period = Period.thisWeek;
  DateSpan? _span = spanFor(Period.thisWeek, DateTime.now());
  String _q = '';
  String? _type;
  String? _user;
  late Stream<List<AuditEntry>> _stream = _watch();

  Stream<List<AuditEntry>> _watch() => context.read<AuditService>().between(_span!.from, _span!.to);

  @override
  Widget build(BuildContext context) {
    return PageScaffold(
      title: 'Audit logs',
      subtitle: 'Every change to bills, payments, prices, stock, shops and staff — who did it and when',
      toolbar: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        PeriodPicker(
          period: _period,
          span: _span,
          onChanged: (p, s) => setState(() {
            _period = p;
            _span = s;
            _stream = _watch();
          }),
        ),
      ]),
      body: StreamBuilder<List<AuditEntry>>(
        stream: _stream,
        builder: (context, snap) {
          if (snap.hasError) {
            return EmptyState(icon: Icons.cloud_off_outlined, title: 'Could not load the log', message: friendlyError(snap.error!));
          }
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          final all = snap.data!;
          final users = {for (final e in all) e.userId: e.userName}.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
          final types = {for (final e in all) e.entityType}.toList()..sort((a, b) => _typeLabel(a).compareTo(_typeLabel(b)));
          final rows = all
              .where((e) => e.matches(_q) && (_type == null || e.entityType == _type) && (_user == null || e.userId == _user))
              .toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              SearchField(hint: 'Search: invoice no., shop, product…', onChanged: (v) => setState(() => _q = v)),
              FilterDropdown<String>(
                label: 'Area',
                value: types.contains(_type) ? _type : null,
                items: [
                  const DropdownMenuItem(value: null, child: Text('Everything')),
                  for (final t in types) DropdownMenuItem(value: t, child: Text(_typeLabel(t))),
                ],
                onChanged: (v) => setState(() => _type = v),
              ),
              FilterDropdown<String>(
                label: 'Done by',
                value: users.any((u) => u.key == _user) ? _user : null,
                items: [
                  const DropdownMenuItem(value: null, child: Text('Everyone')),
                  for (final u in users) DropdownMenuItem(value: u.key, child: Text(u.value.isEmpty ? u.key : u.value)),
                ],
                onChanged: (v) => setState(() => _user = v),
              ),
              ExportButton(
                enabled: rows.isNotEmpty,
                fileName: 'audit-log-${_span!.from.toIso8601String().substring(0, 10)}',
                sheet: 'Audit log',
                rows: () => [
                  ['Date & time', 'User', 'Role', 'Area', 'Action', 'Summary', 'Before', 'After'],
                  for (final e in rows)
                    [
                      e.at == null ? '' : fmtDateTime(e.at!),
                      e.userName,
                      e.userRole,
                      _typeLabel(e.entityType),
                      e.action,
                      e.summary,
                      e.before == null ? '' : jsonEncode(e.before, toEncodable: (o) => o.toString()),
                      e.after == null ? '' : jsonEncode(e.after, toEncodable: (o) => o.toString()),
                    ],
                ],
              ),
            ]),
            const SizedBox(height: 8),
            Text(
              '${rows.length} entr${rows.length == 1 ? 'y' : 'ies'}${all.length >= 1500 ? ' (latest 1,500 in this period — pick a shorter period to see older ones)' : ''}',
              style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant, fontSize: 12.5),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: rows.isEmpty
                  ? const EmptyState(icon: Icons.history, title: 'Nothing logged', message: 'No changes match in this period.')
                  : Card(
                      clipBehavior: Clip.antiAlias,
                      child: ListView.separated(
                        itemCount: rows.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (_, i) => _EntryTile(rows[i]),
                      ),
                    ),
            ),
          ]);
        },
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile(this.e);
  final AuditEntry e;

  String? get _route => switch (e.entityType) {
        'invoice' => '/invoices/${e.entityId}',
        'order' => '/orders/${e.entityId}',
        'customer' => '/shops/${e.entityId}',
        'payment' => '/payments?receipt=${e.entityId}',
        'credit_note' => '/credit-notes',
        _ => null,
      };

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final changes = _changes();
    final route = e.entityId == '*' ? null : _route;
    return ExpansionTile(
      leading: CircleAvatar(
        radius: 18,
        backgroundColor: cs.primaryContainer.withValues(alpha: 0.6),
        child: Icon(_icon(e.entityType), size: 18, color: cs.onPrimaryContainer),
      ),
      title: Text(e.summary.isEmpty ? e.action : e.summary, style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text(
        '${e.at == null ? 'just now' : fmtDateTime(e.at!)} · ${e.userName}'
        '${e.userRole.isEmpty ? '' : ' (${e.userRole})'} · ${_typeLabel(e.entityType)} · ${e.verb}',
        style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5),
      ),
      childrenPadding: const EdgeInsets.fromLTRB(72, 0, 20, 14),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (changes.isEmpty) Text('No field details recorded.', style: TextStyle(color: cs.onSurfaceVariant)),
        for (final c in changes)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 170, child: Text(c.$1, style: TextStyle(color: cs.onSurfaceVariant))),
              if (c.$2 != null) ...[
                Flexible(child: Text(c.$2!, style: TextStyle(color: cs.error, decoration: TextDecoration.lineThrough))),
                const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.arrow_forward, size: 14)),
              ],
              Flexible(child: Text(c.$3 ?? '—', style: const TextStyle(fontWeight: FontWeight.w600))),
            ]),
          ),
        if (route != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: TextButton.icon(
              onPressed: () => context.go(route),
              icon: const Icon(Icons.open_in_new, size: 16),
              label: const Text('Open'),
            ),
          ),
      ],
    );
  }

  /// (field, before, after) rows with readable values.
  List<(String, String?, String?)> _changes() {
    final b = e.before ?? const {}, a = e.after ?? const {};
    final keys = {...b.keys, ...a.keys}.where((k) => k != 'productIds').toList();
    return [
      for (final k in keys) (_field(k), b.containsKey(k) ? _value(k, b[k]) : null, a.containsKey(k) ? _value(k, a[k]) : null),
    ];
  }

  static String _field(String k) {
    final s = k
        .replaceAll('Paise', '')
        .replaceAllMapped(RegExp(r'([a-z])([A-Z])'), (m) => '${m[1]} ${m[2]!.toLowerCase()}');
    return s.isEmpty ? k : s[0].toUpperCase() + s.substring(1);
  }

  static const _moneyKeys = {'total', 'grandTotal', 'paid', 'amount', 'discount', 'charges'};

  static String _value(String k, Object? v) {
    if (v == null) return '—';
    if (v is int && (k.endsWith('Paise') || _moneyKeys.contains(k))) return Money.format(v);
    if (v is List) return v.join(', ');
    if (v is Map) return jsonEncode(v, toEncodable: (o) => o.toString());
    if (v is bool) return v ? 'Yes' : 'No';
    return v.toString();
  }
}
