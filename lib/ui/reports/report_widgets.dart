import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/download.dart';
import '../../core/money.dart';
import '../../core/reports.dart';
import '../../providers/session_provider.dart';
import '../../services/report_service.dart';
import '../widgets/common.dart';

// ---------------------------------------------------------------- period

/// Preset chips (Today … This year) plus a custom date range.
class PeriodPicker extends StatelessWidget {
  const PeriodPicker({super.key, required this.period, required this.span, required this.onChanged, this.allowAllTime = false});

  /// Null with [allowAllTime]: no date limit.
  final Period? period;
  final DateSpan? span;
  final void Function(Period? period, DateSpan? span) onChanged;
  final bool allowAllTime;

  Future<void> _custom(BuildContext context) async {
    final now = DateTime.now();
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: span == null
          ? null
          : DateTimeRange(start: span!.from, end: span!.lastDay.isAfter(now) ? now : span!.lastDay),
    );
    if (r == null) return;
    onChanged(Period.custom, DateSpan(r.start, DateTime(r.end.year, r.end.month, r.end.day + 1)));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    String name(Period p) => p == Period.thisYear ? 'This year (Apr–Mar)' : p.label;
    if (Breakpoints.isCompact(context)) {
      // Phones: one dropdown instead of three rows of chips. -1 stands for "All time".
      return Row(children: [
        SizedBox(
          width: 190,
          child: DropdownButtonFormField<int>(
            key: ValueKey(period),
            initialValue: period?.index ?? -1,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Period', isDense: true),
            items: [
              if (allowAllTime) const DropdownMenuItem(value: -1, child: Text('All time')),
              for (final p in Period.values) DropdownMenuItem(value: p.index, child: Text(name(p))),
            ],
            onChanged: (i) {
              if (i == null) return;
              if (i == -1) return onChanged(null, null);
              final p = Period.values[i];
              p == Period.custom ? _custom(context) : onChanged(p, spanFor(p, DateTime.now()));
            },
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(span?.label ?? 'All dates', style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w500)),
        ),
      ]);
    }
    return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (allowAllTime)
        ChoiceChip(label: const Text('All time'), selected: period == null, onSelected: (_) => onChanged(null, null)),
      for (final p in Period.values)
        ChoiceChip(
          label: Text(name(p)),
          selected: period == p,
          onSelected: (_) => p == Period.custom ? _custom(context) : onChanged(p, spanFor(p, DateTime.now())),
        ),
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: Text(span?.label ?? 'All dates', style: TextStyle(color: cs.onSurfaceVariant, fontWeight: FontWeight.w500)),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- live data

/// Subscribes to [ReportService.watch] for [span] (re-subscribing when the span
/// or the signed-in user changes) and builds with the latest data.
class ReportBuilder extends StatefulWidget {
  const ReportBuilder({super.key, required this.span, required this.builder});
  final DateSpan span;
  final Widget Function(BuildContext context, ReportData data, bool refreshing) builder;

  @override
  State<ReportBuilder> createState() => _ReportBuilderState();
}

class _ReportBuilderState extends State<ReportBuilder> {
  Stream<ReportData>? _stream;
  String? _key;

  @override
  Widget build(BuildContext context) {
    final user = context.watch<SessionProvider>().user;
    if (user == null) return const SizedBox.shrink();
    final key = '${user.uid}|${widget.span.from}|${widget.span.to}';
    if (key != _key) {
      _key = key;
      _stream = context.read<ReportService>().watch(user, widget.span);
    }
    return StreamBuilder<ReportData>(
      stream: _stream,
      builder: (context, snap) {
        if (snap.hasError && !snap.hasData) {
          return EmptyState(icon: Icons.error_outline, title: 'Could not load', message: friendlyError(snap.error!));
        }
        if (!snap.hasData) return const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()));
        final data = snap.data!;
        return widget.builder(context, data, data.span != widget.span);
      },
    );
  }
}

// ---------------------------------------------------------------- money

/// ₹ in Indian short form for axes and tight spaces: ₹950, ₹12.5K, ₹3.2L, ₹1.1Cr.
String compactInr(int paise) {
  final r = paise / 100;
  String trim(double v) => v >= 100 ? v.toStringAsFixed(0) : v.toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  if (r.abs() >= 1e7) return '₹${trim(r / 1e7)}Cr';
  if (r.abs() >= 1e5) return '₹${trim(r / 1e5)}L';
  if (r.abs() >= 1e3) return '₹${trim(r / 1e3)}K';
  return '₹${r.round()}';
}

// ---------------------------------------------------------------- chart

/// Single-series column chart of sales per day or month, with a hover/tap
/// tooltip per column. Colours validated for light and dark surfaces.
class SalesTrendChart extends StatefulWidget {
  const SalesTrendChart(this.points, {super.key, this.height = 200});
  final List<TrendPoint> points;
  final double height;

  @override
  State<SalesTrendChart> createState() => _SalesTrendChartState();
}

class _SalesTrendChartState extends State<SalesTrendChart> {
  int? _hover;

  /// A "nice" axis maximum: 1, 2, 2.5 or 5 × 10ⁿ rupees at or above [maxPaise].
  static int _niceMax(int maxPaise) {
    if (maxPaise <= 0) return 100000; // ₹1,000 placeholder scale
    final rupees = maxPaise / 100;
    final mag = math.pow(10, (math.log(rupees) / math.ln10).floor()).toDouble();
    for (final m in [1.0, 2.0, 2.5, 5.0, 10.0]) {
      if (m * mag >= rupees) return (m * mag * 100).round();
    }
    return (10 * mag * 100).round();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bar = dark ? const Color(0xFF5A8FEA) : const Color(0xFF2F6FDE);
    final muted = TextStyle(fontSize: 11, color: cs.onSurfaceVariant);
    final pts = widget.points;
    final maxV = pts.fold<int>(0, (m, p) => math.max(m, p.salesPaise));
    final top = _niceMax(maxV);
    final empty = maxV == 0;
    const axisW = 52.0;

    return LayoutBuilder(builder: (context, box) {
      final plotW = box.maxWidth - axisW;
      final slot = pts.isEmpty ? plotW : plotW / pts.length;
      final barW = math.max(2.0, math.min(24.0, slot - 2));
      final every = math.max(1, (36 / slot).ceil());
      final h = widget.height;

      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          height: h,
          child: Stack(clipBehavior: Clip.none, children: [
            // Recessive grid with y labels at 0, half and the top.
            for (final f in [0.0, 0.5, 1.0])
              Positioned(
                left: 0,
                right: 0,
                bottom: f * (h - 8) - 7, // centre the label row on the line
                child: Row(children: [
                  SizedBox(
                    width: axisW - 6,
                    child: Text(compactInr((top * f).round()), textAlign: TextAlign.right, style: muted),
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Container(height: 1, color: cs.outlineVariant.withValues(alpha: f == 0 ? 0.9 : 0.45))),
                ]),
              ),
            Positioned(
              left: axisW,
              right: 0,
              top: 8,
              bottom: 0,
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < pts.length; i++)
                  Expanded(
                    child: MouseRegion(
                      onEnter: (_) => setState(() => _hover = i),
                      onExit: (_) => setState(() => _hover = null),
                      child: Tooltip(
                        triggerMode: TooltipTriggerMode.tap,
                        waitDuration: Duration.zero,
                        message: '${pts[i].longLabel}\n'
                            'Sales ${Money.format(pts[i].salesPaise)} · ${pts[i].invoices} '
                            '${pts[i].invoices == 1 ? 'invoice' : 'invoices'}\n'
                            'Collected ${Money.format(pts[i].collectedPaise)}',
                        child: Container(
                          color: _hover == i ? cs.onSurface.withValues(alpha: 0.04) : Colors.transparent,
                          alignment: Alignment.bottomCenter,
                          child: pts[i].salesPaise == 0
                              ? null
                              : Container(
                                  width: barW,
                                  height: math.max(2, (h - 8) * pts[i].salesPaise / top),
                                  decoration: BoxDecoration(
                                    color: _hover == null || _hover == i ? bar : bar.withValues(alpha: 0.55),
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                  ),
                                ),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
            if (empty)
              Positioned.fill(
                left: axisW,
                child: Center(child: Text('No sales in this period', style: TextStyle(color: cs.onSurfaceVariant))),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Padding(
          padding: const EdgeInsets.only(left: axisW),
          child: Row(children: [
            for (var i = 0; i < pts.length; i++)
              Expanded(
                child: i % every == 0
                    ? Text(pts[i].label, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.visible, softWrap: false, style: muted)
                    : const SizedBox.shrink(),
              ),
          ]),
        ),
      ]);
    });
  }
}

// ---------------------------------------------------------------- tables

class ReportColumn {
  const ReportColumn(this.label, {this.numeric = false});
  final String label;
  final bool numeric;
}

class ReportRow {
  const ReportRow(this.cells, {this.csv, this.onTap, this.highlight = false});
  final List<String> cells;

  /// Raw values for the CSV (numbers unformatted); defaults to [cells].
  final List<Object?>? csv;
  final VoidCallback? onTap;
  final bool highlight;
}

/// A titled, horizontally scrollable table with an "Export CSV" button.
/// "Export" menu: Excel (.xlsx) or CSV. [rows] is built only when chosen;
/// its first row is the header.
class ExportButton extends StatelessWidget {
  const ExportButton({super.key, required this.fileName, required this.rows, this.enabled = true, this.sheet});
  final String fileName;
  final List<List<Object?>> Function() rows;
  final bool enabled;
  final String? sheet;

  @override
  Widget build(BuildContext context) => PopupMenuButton<bool>(
        enabled: enabled,
        tooltip: 'Export',
        onSelected: (excel) => downloadTable(fileName, rows(), excel: excel, sheet: sheet),
        itemBuilder: (_) => const [
          PopupMenuItem(value: true, child: ListTile(leading: Icon(Icons.grid_on_outlined), title: Text('Excel (.xlsx)'))),
          PopupMenuItem(value: false, child: ListTile(leading: Icon(Icons.description_outlined), title: Text('CSV'))),
        ],
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.download_outlined, size: 18, color: enabled ? Theme.of(context).colorScheme.primary : Theme.of(context).disabledColor),
            const SizedBox(width: 6),
            Text('Export',
                style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: enabled ? Theme.of(context).colorScheme.primary : Theme.of(context).disabledColor)),
          ]),
        ),
      );
}

class ReportTable extends StatelessWidget {
  const ReportTable({
    super.key,
    required this.title,
    required this.columns,
    required this.rows,
    required this.fileName,
    this.empty = 'Nothing in this period.',
    this.footer,
    this.subtitle,
  });
  final String title;
  final String? subtitle;
  final List<ReportColumn> columns;
  final List<ReportRow> rows;
  final String fileName;
  final String empty;

  /// Totals row, shown bold and included in the CSV.
  final ReportRow? footer;

  List<List<Object?>> _data() => [
        [for (final c in columns) c.label],
        for (final r in rows) r.csv ?? r.cells,
        if (footer != null) footer!.csv ?? footer!.cells,
      ];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    DataCell cell(String s, ReportColumn c, {bool bold = false}) => DataCell(Text(
          s,
          textAlign: c.numeric ? TextAlign.right : TextAlign.left,
          style: bold ? const TextStyle(fontWeight: FontWeight.w700) : null,
        ));
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                if (subtitle != null) Text(subtitle!, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12.5)),
              ]),
            ),
            ExportButton(enabled: rows.isNotEmpty, fileName: fileName, sheet: title, rows: _data),
          ]),
          const SizedBox(height: 6),
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 28),
              child: Center(child: Text(empty, style: TextStyle(color: cs.onSurfaceVariant))),
            )
          else
            LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: box.maxWidth),
                  child: DataTable(
                    showCheckboxColumn: false,
                    columnSpacing: 22,
                    horizontalMargin: 4,
                    headingRowHeight: 40,
                    dataRowMinHeight: 42,
                    dataRowMaxHeight: 58,
                    headingTextStyle: TextStyle(fontWeight: FontWeight.w600, color: cs.onSurfaceVariant, fontSize: 12.5),
                    columns: [for (final c in columns) DataColumn(label: Text(c.label), numeric: c.numeric)],
                    rows: [
                      for (final r in rows)
                        DataRow(
                          color: r.highlight ? WidgetStatePropertyAll(cs.errorContainer.withValues(alpha: 0.35)) : null,
                          onSelectChanged: r.onTap == null ? null : (_) => r.onTap!(),
                          cells: [for (var i = 0; i < columns.length; i++) cell(r.cells[i], columns[i])],
                        ),
                      if (footer != null)
                        DataRow(cells: [
                          for (var i = 0; i < columns.length; i++) cell(footer!.cells[i], columns[i], bold: true),
                        ]),
                    ],
                  ),
                ),
              ),
            ),
        ]),
      ),
    );
  }
}

/// Responsive grid of stat cards (1–4 per row).
class StatGrid extends StatelessWidget {
  const StatGrid(this.cards, {super.key});
  final List<Widget> cards;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final cols = c.maxWidth >= 1000 ? 4 : (c.maxWidth >= 560 ? 2 : 1);
        const gap = 16.0;
        final w = (c.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(spacing: gap, runSpacing: gap, children: [for (final card in cards) SizedBox(width: w, child: card)]);
      });
}
