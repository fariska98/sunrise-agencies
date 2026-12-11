import 'package:flutter/material.dart';

import '../../services/auth_service.dart';

/// Layout breakpoints.
abstract final class Breakpoints {
  static const compact = 700.0;
  static const expanded = 1100.0;

  static bool isCompact(BuildContext c) => MediaQuery.sizeOf(c).width < compact;
  static bool isExpanded(BuildContext c) => MediaQuery.sizeOf(c).width >= expanded;
}

/// Standard page frame: title row with actions, optional toolbar, then body.
class PageScaffold extends StatelessWidget {
  const PageScaffold({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.actions = const [],
    this.toolbar,
    this.leading,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget? toolbar;
  final Widget? leading;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final compact = Breakpoints.isCompact(context);
    final pad = compact ? 16.0 : 28.0;
    final t = Theme.of(context).textTheme;
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: (compact ? t.titleLarge : t.headlineSmall)?.copyWith(fontWeight: FontWeight.w700)),
        if (subtitle != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(subtitle!, style: t.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ),
      ],
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(pad, compact ? 16 : 24, pad, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            runSpacing: 12,
            spacing: 12,
            children: [
              Row(mainAxisSize: MainAxisSize.min, children: [
                if (leading != null) ...[leading!, const SizedBox(width: 8)],
                Flexible(child: heading),
              ]),
              if (actions.isNotEmpty) Wrap(spacing: 8, runSpacing: 8, children: actions),
            ],
          ),
          if (toolbar != null) ...[const SizedBox(height: 18), toolbar!],
          SizedBox(height: compact ? 12 : 18),
          Expanded(child: body),
        ],
      ),
    );
  }
}

class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.hint, required this.onChanged, this.width = 320});
  final String hint;
  final ValueChanged<String> onChanged;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: Breakpoints.isCompact(context) ? double.infinity : width,
        child: TextField(
          decoration: InputDecoration(prefixIcon: const Icon(Icons.search, size: 20), hintText: hint),
          onChanged: onChanged,
        ),
      );
}

/// Compact dropdown used in filter toolbars.
class FilterDropdown<T> extends StatelessWidget {
  const FilterDropdown({
    super.key,
    required this.label,
    required this.value,
    required this.items,
    required this.onChanged,
    this.width = 190,
  });
  final String label;
  final T? value;
  final List<DropdownMenuItem<T?>> items;
  final ValueChanged<T?> onChanged;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: Breakpoints.isCompact(context) ? double.infinity : width,
        child: DropdownButtonFormField<T?>(
          key: ValueKey(value), // re-sync when the value is changed in code
          initialValue: value,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: items,
          onChanged: onChanged,
        ),
      );
}

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.active, this.activeLabel = 'Active', this.inactiveLabel = 'Inactive'});
  final bool active;
  final String activeLabel;
  final String inactiveLabel;

  @override
  Widget build(BuildContext context) {
    final color = active ? const Color(0xFF1E9E61) : Theme.of(context).colorScheme.outline;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        active ? activeLabel : inactiveLabel,
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({super.key, required this.icon, required this.title, this.message, this.action});
  final IconData icon;
  final String title;
  final String? message;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(color: cs.surfaceContainer, shape: BoxShape.circle),
              child: Icon(icon, size: 34, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600), textAlign: TextAlign.center),
            if (message != null) ...[
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Text(message!, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 18), action!],
          ],
        ),
      ),
    );
  }
}

/// Shows loading / error states for a live list before rendering [child].
class LiveListGate extends StatelessWidget {
  const LiveListGate({super.key, required this.loading, required this.error, required this.child});
  final bool loading;
  final Object? error;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: 'Could not load data',
        message: error.toString(),
      );
    }
    if (loading) return const Center(child: CircularProgressIndicator());
    return child;
  }
}

class ColumnSpec<T> {
  const ColumnSpec(this.label, this.cell, {this.flex = 2, this.numeric = false});
  final String label;
  final Widget Function(T row) cell;
  final int flex;
  final bool numeric;
}

/// A lazily-built table on wide screens that becomes a card list on phones.
class DataList<T> extends StatelessWidget {
  const DataList({
    super.key,
    required this.rows,
    required this.columns,
    required this.mobileCard,
    this.onTap,
    this.trailing,
  });

  final List<T> rows;
  final List<ColumnSpec<T>> columns;
  final Widget Function(T row) mobileCard;
  final void Function(T row)? onTap;
  final Widget Function(T row)? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (Breakpoints.isCompact(context)) {
      return ListView.separated(
        padding: const EdgeInsets.only(bottom: 24),
        itemCount: rows.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => Card(
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap == null ? null : () => onTap!(rows[i]),
            child: Padding(padding: const EdgeInsets.all(14), child: mobileCard(rows[i])),
          ),
        ),
      );
    }

    Widget cells(List<Widget> children) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18),
          child: Row(children: [
            for (var i = 0; i < columns.length; i++)
              Expanded(
                flex: columns[i].flex,
                child: Align(
                  alignment: columns[i].numeric ? Alignment.centerRight : Alignment.centerLeft,
                  child: Padding(
                    padding: EdgeInsets.only(
                      left: i == 0 ? 0 : 10,
                      right: i == columns.length - 1 ? 0 : (columns[i].numeric ? 18 : 10),
                    ),
                    child: children[i],
                  ),
                ),
              ),
            if (trailing != null) const SizedBox(width: 48),
          ]),
        );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        Container(
          color: cs.surfaceContainerLow,
          height: 44,
          child: cells([
            for (final c in columns)
              Text(c.label.toUpperCase(),
                  style: TextStyle(fontSize: 11.5, letterSpacing: 0.6, fontWeight: FontWeight.w600, color: cs.onSurfaceVariant)),
          ]),
        ),
        const Divider(),
        Expanded(
          child: ListView.separated(
            itemCount: rows.length,
            separatorBuilder: (_, _) => const Divider(),
            itemBuilder: (_, i) {
              final row = rows[i];
              return InkWell(
                onTap: onTap == null ? null : () => onTap!(row),
                child: SizedBox(
                  height: 58,
                  child: Stack(alignment: Alignment.centerRight, children: [
                    cells([for (final c in columns) c.cell(row)]),
                    if (trailing != null) Padding(padding: const EdgeInsets.only(right: 8), child: trailing!(row)),
                  ]),
                ),
              );
            },
          ),
        ),
      ]),
    );
  }
}

class StatCard extends StatelessWidget {
  const StatCard({super.key, required this.label, required this.value, required this.icon, this.color, this.caption});
  final String label;
  final String value;
  final IconData icon;
  final Color? color;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color ?? cs.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icon, color: c),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
              const SizedBox(height: 2),
              Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              if (caption != null) Text(caption!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// Opens [child] as a centred dialog on wide screens, full-screen on phones.
Future<T?> showAppDialog<T>(BuildContext context, Widget child, {double maxWidth = 640}) {
  final compact = Breakpoints.isCompact(context);
  return showDialog<T>(
    context: context,
    barrierDismissible: false,
    builder: (_) => compact
        ? Dialog.fullscreen(child: child)
        : Dialog(
            insetPadding: const EdgeInsets.all(24),
            child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth, maxHeight: 760), child: child),
          ),
  );
}

/// Title bar + scrollable body + action row, for use inside [showAppDialog].
class DialogFrame extends StatelessWidget {
  const DialogFrame({super.key, required this.title, required this.body, required this.actions});
  final String title;
  final Widget body;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 8, 8),
            child: Row(children: [
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700))),
              IconButton(icon: const Icon(Icons.close), tooltip: 'Close', onPressed: () => Navigator.pop(context)),
            ]),
          ),
          const Divider(),
          Flexible(child: SingleChildScrollView(padding: const EdgeInsets.all(24), child: body)),
          const Divider(),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
            child: Wrap(alignment: WrapAlignment.end, spacing: 10, runSpacing: 10, children: actions),
          ),
        ],
      );
}

/// Two fields side by side on wide dialogs, stacked on phones.
class FieldRow extends StatelessWidget {
  const FieldRow({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (Breakpoints.isCompact(context)) {
      return Column(children: [
        for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(height: 14), children[i]],
      ]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (var i = 0; i < children.length; i++) ...[if (i > 0) const SizedBox(width: 14), Expanded(child: children[i])],
    ]);
  }
}

Future<bool> confirmAction(BuildContext context, {required String title, required String message, String confirm = 'Confirm'}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(confirm)),
      ],
    ),
  );
  return ok ?? false;
}

void showMessage(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    ));
}

/// Turns any exception into a message suitable for the user.
String friendlyError(Object e) {
  if (e is AppException) return e.message;
  final s = e.toString();
  if (s.contains('permission-denied')) return 'You do not have permission to do that.';
  if (s.contains('unavailable') || s.contains('network')) return 'Network error. Check your internet connection.';
  return s.replaceFirst(RegExp(r'^\[.*?\]\s*'), '');
}

/// Runs [task], showing a snackbar on failure. Returns true on success.
Future<bool> runGuarded(BuildContext context, Future<void> Function() task, {String? success}) async {
  try {
    await task();
    if (success != null && context.mounted) showMessage(context, success);
    return true;
  } catch (e) {
    if (context.mounted) showMessage(context, friendlyError(e), error: true);
    return false;
  }
}
