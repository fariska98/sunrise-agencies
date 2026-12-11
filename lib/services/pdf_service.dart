import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/amount_words.dart';
import '../core/billing_calc.dart';
import '../core/download.dart';
import '../core/money.dart';
import '../core/reports.dart';
import '../models/billing.dart';
import '../models/customer.dart';

const _navy = PdfColor.fromInt(0xFF0F2A44);
const _orange = PdfColor.fromInt(0xFFFF7A1A);
const _muted = PdfColor.fromInt(0xFF5B6B7C);
const _line = PdfColor.fromInt(0xFFDDE3EA);
const _tint = PdfColor.fromInt(0xFFF3F6F9);
const _red = PdfColor.fromInt(0xFFC62828);

final _d = DateFormat('d MMM yyyy');

/// Builds invoice and receipt PDFs (A4) and prints / downloads / shares them.
/// Fonts are bundled (Roboto, which has the ₹ sign) so PDFs work offline.
class PdfService {
  PdfService._();
  static final instance = PdfService._();

  pw.ThemeData? _theme;
  pw.MemoryImage? _logo;

  Future<void> _init() async {
    if (_theme != null) return;
    final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Roboto-Bold.ttf'));
    _theme = pw.ThemeData.withFont(base: regular, bold: bold);
    _logo = pw.MemoryImage((await rootBundle.load('assets/brand/logo-mark-512.png')).buffer.asUint8List());
  }

  // ------------------------------------------------------------ invoice

  Future<Uint8List> invoice(CompanySettings co, Invoice inv) async {
    await _init();
    final doc = pw.Document(title: 'Invoice ${inv.number}', author: co.name);
    final c = inv.customer;
    doc.addPage(pw.MultiPage(
      theme: _theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
      header: (ctx) => ctx.pageNumber == 1 ? _header(co, 'INVOICE', inv.number, [
            ('Date', _d.format(inv.date.toLocal())),
            if (inv.orderNumber != null) ('Order', inv.orderNumber!),
            ('Salesman', inv.salesmanName),
          ]) : pw.Text('${co.name} · Invoice ${inv.number} (continued)', style: const pw.TextStyle(color: _muted, fontSize: 9)),
      footer: (ctx) => _footer(ctx, co),
      build: (ctx) => [
        if (inv.cancelled) _banner('CANCELLED${inv.cancelReason.isEmpty ? '' : ' — ${inv.cancelReason}'}'),
        pw.SizedBox(height: 14),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: _box('BILL TO', [
              pw.Text(c.name, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
              if (c.owner.isNotEmpty) pw.Text(c.owner),
              if (c.address.isNotEmpty) pw.Text(c.address),
              if (c.place.isNotEmpty) pw.Text(c.place),
              if (c.phone.isNotEmpty) pw.Text('Phone: ${c.phone}'),
              pw.Text('Shop code: ${c.code}', style: const pw.TextStyle(color: _muted)),
            ]),
          ),
          pw.SizedBox(width: 14),
          pw.SizedBox(
            width: 190,
            child: _box('PAYMENT', [
              _kv('Status', inv.cancelled ? 'Cancelled' : inv.paymentStatus.label, bold: true),
              _kv('Paid', Money.format(inv.amountPaidPaise)),
              _kv('Balance due', Money.format(inv.cancelled ? 0 : inv.balanceDuePaise), bold: true),
              _kv('Price list', inv.rateType.label),
            ]),
          ),
        ]),
        pw.SizedBox(height: 16),
        _itemsTable(inv.items),
        pw.SizedBox(height: 12),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('Amount in words', style: const pw.TextStyle(color: _muted, fontSize: 9)),
              pw.SizedBox(height: 2),
              pw.Text(amountInWords(inv.grandTotalPaise), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              if (inv.notes.isNotEmpty) ...[
                pw.SizedBox(height: 10),
                pw.Text('Notes', style: const pw.TextStyle(color: _muted, fontSize: 9)),
                pw.Text(inv.notes),
              ],
            ]),
          ),
          pw.SizedBox(width: 20),
          pw.SizedBox(
            width: 220,
            child: pw.Column(children: [
              _total('Subtotal', inv.subtotalPaise),
              if (inv.itemDiscountPaise > 0) _total('Item discounts', -inv.itemDiscountPaise),
              if (inv.extraDiscountPaise > 0) _total('Bill discount', -inv.extraDiscountPaise),
              if (inv.additionalChargesPaise > 0)
                _total(inv.chargesNote.isEmpty ? 'Additional charges' : inv.chargesNote, inv.additionalChargesPaise),
              pw.Container(
                margin: const pw.EdgeInsets.only(top: 6),
                padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                color: _navy,
                child: pw.Row(children: [
                  pw.Expanded(child: pw.Text('Grand Total', style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold))),
                  pw.Text(Money.format(inv.grandTotalPaise),
                      style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 12)),
                ]),
              ),
            ]),
          ),
        ]),
        pw.SizedBox(height: 22),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Expanded(child: _bankAndTerms(co)),
          pw.SizedBox(width: 20),
          pw.Column(children: [
            pw.SizedBox(height: 36),
            pw.Container(width: 160, height: 0.6, color: _muted),
            pw.SizedBox(height: 4),
            pw.Text('For ${co.name}', style: const pw.TextStyle(fontSize: 9)),
            pw.Text('Authorised signatory', style: const pw.TextStyle(fontSize: 8, color: _muted)),
          ]),
        ]),
      ],
    ));
    return doc.save();
  }

  // ------------------------------------------------------------ statement

  /// A shop's account statement (ledger) for [span], or all time.
  Future<Uint8List> statement(CompanySettings co, Customer c, Ledger l, {DateSpan? span}) async {
    await _init();
    final doc = pw.Document(title: 'Statement ${c.code}', author: co.name);
    const head = pw.TextStyle(fontSize: 8.5, color: PdfColors.white);
    const r = pw.TextAlign.right;
    pw.Widget cell(String s, {pw.TextAlign align = pw.TextAlign.left, pw.TextStyle? style}) =>
        pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4), child: pw.Text(s, textAlign: align, style: style));
    String bal(int p) => '${Money.format(p.abs())} ${p < 0 ? 'Cr' : 'Dr'}';

    doc.addPage(pw.MultiPage(
      theme: _theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
      header: (ctx) => ctx.pageNumber == 1
          ? _header(co, 'ACCOUNT STATEMENT', c.code, [
              ('Period', span?.label ?? 'All time'),
              ('Printed', _d.format(DateTime.now())),
            ])
          : pw.Text('${co.name} · Statement for ${c.shopName} (continued)', style: const pw.TextStyle(color: _muted, fontSize: 9)),
      footer: (ctx) => _footer(ctx, co, doc: 'statement'),
      build: (ctx) => [
        pw.SizedBox(height: 14),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: _box('ACCOUNT OF', [
              pw.Text(c.shopName, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
              if (c.ownerName.isNotEmpty) pw.Text(c.ownerName),
              if (c.address.isNotEmpty) pw.Text(c.address),
              if (c.place.isNotEmpty) pw.Text(c.place),
              if (c.phone.isNotEmpty) pw.Text('Phone: ${c.phone}'),
            ]),
          ),
          pw.SizedBox(width: 14),
          pw.SizedBox(
            width: 200,
            child: _box('SUMMARY', [
              _kv(span == null ? 'Opening balance' : 'Brought forward', bal(l.openingPaise)),
              _kv('Invoiced', Money.format(l.debitPaise)),
              _kv(l.entries.any((e) => e.kind == LedgerKind.credit) ? 'Received & returns' : 'Received', Money.format(l.creditPaise)),
              _kv('Closing balance', bal(l.closingPaise), bold: true),
            ]),
          ),
        ]),
        pw.SizedBox(height: 16),
        pw.Table(
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.6), bottom: pw.BorderSide(color: _line)),
          columnWidths: const {
            0: pw.FixedColumnWidth(72),
            1: pw.FlexColumnWidth(4),
            2: pw.FlexColumnWidth(2),
            3: pw.FlexColumnWidth(1.6),
            4: pw.FlexColumnWidth(1.6),
            5: pw.FlexColumnWidth(1.9),
          },
          children: [
            pw.TableRow(decoration: const pw.BoxDecoration(color: _navy), children: [
              cell('DATE', style: head),
              cell('PARTICULARS', style: head),
              cell('REF.', style: head),
              cell('DEBIT', align: r, style: head),
              cell('CREDIT', align: r, style: head),
              cell('BALANCE', align: r, style: head),
            ]),
            for (var i = 0; i < l.entries.length; i++)
              pw.TableRow(
                decoration: i.isOdd ? const pw.BoxDecoration(color: _tint) : null,
                children: [
                  cell(l.entries[i].date == null ? '' : _d.format(l.entries[i].date!.toLocal()), style: const pw.TextStyle(fontSize: 9)),
                  cell(l.entries[i].particulars),
                  cell(l.entries[i].reference, style: const pw.TextStyle(fontSize: 8.5)),
                  cell(l.entries[i].debitPaise == 0 ? '' : Money.format(l.entries[i].debitPaise), align: r),
                  cell(l.entries[i].creditPaise == 0 ? '' : Money.format(l.entries[i].creditPaise), align: r),
                  cell(bal(l.entries[i].balancePaise), align: r, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                ],
              ),
          ],
        ),
        pw.SizedBox(height: 10),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            color: _navy,
            child: pw.Text(
              '${l.closingPaise < 0 ? 'Advance with us' : 'Balance due'}: ${Money.format(l.closingPaise.abs())}',
              style: pw.TextStyle(color: PdfColors.white, fontWeight: pw.FontWeight.bold, fontSize: 12),
            ),
          ),
        ),
        pw.SizedBox(height: 18),
        _bankAndTerms(co),
      ],
    ));
    return doc.save();
  }

  // ------------------------------------------------------------ receipt

  Future<Uint8List> receipt(CompanySettings co, Payment p, {int? shopBalancePaise}) async {
    await _init();
    final doc = pw.Document(title: 'Receipt ${p.number}', author: co.name);
    doc.addPage(pw.Page(
      theme: _theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
      build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        _header(co, 'PAYMENT RECEIPT', p.number, [
          ('Date', _d.format(p.date.toLocal())),
          ('Collected by', p.collectedByName),
        ]),
        if (p.voided) _banner('VOID${p.voidReason.isEmpty ? '' : ' — ${p.voidReason}'}'),
        pw.SizedBox(height: 20),
        pw.Text('Received with thanks from', style: const pw.TextStyle(color: _muted)),
        pw.SizedBox(height: 4),
        pw.Text('${p.customerName} (${p.customerCode})${p.customerPlace.isEmpty ? '' : ', ${p.customerPlace}'}',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
        pw.SizedBox(height: 16),
        pw.Container(
          padding: const pw.EdgeInsets.all(14),
          decoration: pw.BoxDecoration(color: _tint, border: pw.Border.all(color: _line)),
          child: pw.Row(children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                pw.Text('The sum of', style: const pw.TextStyle(color: _muted, fontSize: 9)),
                pw.Text(amountInWords(p.amountPaise), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              ]),
            ),
            pw.SizedBox(width: 16),
            pw.Text(Money.format(p.amountPaise), style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold, color: _navy)),
          ]),
        ),
        pw.SizedBox(height: 16),
        _kv('Payment method', p.method.label),
        if (p.reference.isNotEmpty) _kv('Reference', p.reference),
        _kv('Against', p.invoiceNumber == null ? 'On account (shop balance)' : 'Invoice ${p.invoiceNumber}'),
        if (p.remarks.isNotEmpty) _kv('Remarks', p.remarks),
        if (shopBalancePaise != null) _kv('Shop balance after this receipt', Money.format(shopBalancePaise), bold: true),
        pw.Spacer(),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Expanded(child: pw.Text(co.invoiceFooter, style: const pw.TextStyle(color: _muted))),
          pw.Column(children: [
            pw.Container(width: 160, height: 0.6, color: _muted),
            pw.SizedBox(height: 4),
            pw.Text('For ${co.name}', style: const pw.TextStyle(fontSize: 9)),
          ]),
        ]),
        pw.SizedBox(height: 8),
        pw.Text('This is a computer-generated receipt.', style: const pw.TextStyle(color: _muted, fontSize: 8)),
      ]),
    ));
    return doc.save();
  }

  // ------------------------------------------------------------ credit note

  Future<Uint8List> creditNote(CompanySettings co, CreditNote cn, {int? shopBalancePaise}) async {
    await _init();
    final doc = pw.Document(title: 'Credit note ${cn.number}', author: co.name);
    const head = pw.TextStyle(fontSize: 8.5, color: PdfColors.white);
    pw.Widget cell(String s, {pw.TextAlign align = pw.TextAlign.left, pw.TextStyle? style}) =>
        pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5), child: pw.Text(s, textAlign: align, style: style));
    const r = pw.TextAlign.right;
    doc.addPage(pw.MultiPage(
      theme: _theme,
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(36, 32, 36, 32),
      footer: (ctx) => _footer(ctx, co, doc: 'credit note'),
      build: (ctx) => [
        _header(co, 'CREDIT NOTE', cn.number, [
          ('Date', _d.format(cn.date.toLocal())),
          ('Against invoice', cn.invoiceNumber),
        ]),
        if (cn.cancelled) _banner('CANCELLED${cn.cancelReason.isEmpty ? '' : ' — ${cn.cancelReason}'}'),
        pw.SizedBox(height: 16),
        _box('Credited to', [
          pw.Text(cn.customer.name, style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 12)),
          if (cn.customer.address.isNotEmpty) pw.Text(cn.customer.address),
          if (cn.customer.place.isNotEmpty) pw.Text(cn.customer.place),
          if (cn.customer.phone.isNotEmpty) pw.Text('Phone: ${cn.customer.phone}'),
          pw.Text('Shop code: ${cn.customer.code}', style: const pw.TextStyle(color: _muted)),
        ]),
        pw.SizedBox(height: 14),
        pw.Table(
          border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.6), bottom: pw.BorderSide(color: _line)),
          columnWidths: const {
            0: pw.FixedColumnWidth(22),
            1: pw.FlexColumnWidth(5),
            2: pw.FlexColumnWidth(1.6),
            3: pw.FlexColumnWidth(1.6),
            4: pw.FlexColumnWidth(1.9),
          },
          children: [
            pw.TableRow(decoration: const pw.BoxDecoration(color: _navy), children: [
              cell('#', style: head),
              cell('ITEM RETURNED', style: head),
              cell('QTY', align: r, style: head),
              cell('NET RATE', align: r, style: head),
              cell('AMOUNT', align: r, style: head),
            ]),
            for (var i = 0; i < cn.lines.length; i++)
              pw.TableRow(decoration: i.isOdd ? const pw.BoxDecoration(color: _tint) : null, children: [
                cell('${i + 1}', style: const pw.TextStyle(color: _muted)),
                pw.Padding(
                  padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                  child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                    pw.Text(cn.lines[i].name),
                    pw.Text(cn.lines[i].code, style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
                  ]),
                ),
                cell('${formatQty(cn.lines[i].qty)} ${cn.lines[i].unit}', align: r),
                cell(Money.format(cn.lines[i].ratePaise), align: r),
                cell(Money.format(cn.lines[i].amountPaise), align: r, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              ]),
          ],
        ),
        pw.SizedBox(height: 12),
        pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Expanded(
            child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
              pw.Text('Amount in words', style: const pw.TextStyle(color: _muted, fontSize: 9)),
              pw.Text(amountInWords(cn.totalPaise), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 8),
              pw.Text('Reason: ${cn.reason}'),
              if (cn.restocked) pw.Text('Goods received back into stock.', style: const pw.TextStyle(color: _muted)),
            ]),
          ),
          pw.SizedBox(width: 20),
          pw.SizedBox(
            width: 210,
            child: pw.Column(children: [
              _total('Total credit', cn.totalPaise),
              if (shopBalancePaise != null) _kv('Shop balance now', Money.format(shopBalancePaise), bold: true),
            ]),
          ),
        ]),
        pw.SizedBox(height: 24),
        pw.Text('The amount above has been credited to your account and adjusted against your balance.',
            style: const pw.TextStyle(color: _muted)),
      ],
    ));
    return doc.save();
  }

  // ------------------------------------------------------------ pieces

  pw.Widget _header(CompanySettings co, String docTitle, String number, List<(String, String)> meta) {
    return pw.Column(children: [
      pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Image(_logo!, width: 46, height: 46),
        pw.SizedBox(width: 12),
        pw.Expanded(
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Text(co.name, style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: _navy)),
            if (co.tagline.isNotEmpty) pw.Text(co.tagline, style: const pw.TextStyle(color: _orange)),
            if (co.address.isNotEmpty) pw.Text(co.address, style: const pw.TextStyle(color: _muted, fontSize: 9)),
            if (co.phone.isNotEmpty || co.email.isNotEmpty)
              pw.Text([if (co.phone.isNotEmpty) 'Ph: ${co.phone}', if (co.email.isNotEmpty) co.email].join('  ·  '),
                  style: const pw.TextStyle(color: _muted, fontSize: 9)),
          ]),
        ),
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
          pw.Text(docTitle, style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold, color: _orange, letterSpacing: 1)),
          pw.SizedBox(height: 2),
          pw.Text(number, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          pw.SizedBox(height: 4),
          for (final (k, v) in meta) pw.Text('$k: $v', style: const pw.TextStyle(fontSize: 9, color: _muted)),
        ]),
      ]),
      pw.SizedBox(height: 10),
      pw.Container(height: 2, color: _orange),
    ]);
  }

  pw.Widget _footer(pw.Context ctx, CompanySettings co, {String doc = 'invoice'}) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 10),
        child: pw.Row(children: [
          pw.Expanded(
            child: pw.Text(
              co.invoiceFooter.isEmpty ? 'This is a computer-generated $doc.' : '${co.invoiceFooter}  ·  This is a computer-generated $doc.',
              style: const pw.TextStyle(fontSize: 8, color: _muted),
            ),
          ),
          pw.Text('Page ${ctx.pageNumber} of ${ctx.pagesCount}', style: const pw.TextStyle(fontSize: 8, color: _muted)),
        ]),
      );

  pw.Widget _banner(String text) => pw.Container(
        margin: const pw.EdgeInsets.only(top: 10),
        padding: const pw.EdgeInsets.symmetric(vertical: 6),
        alignment: pw.Alignment.center,
        decoration: pw.BoxDecoration(border: pw.Border.all(color: _red, width: 1.5)),
        child: pw.Text(text, style: pw.TextStyle(color: _red, fontWeight: pw.FontWeight.bold, letterSpacing: 1)),
      );

  pw.Widget _box(String title, List<pw.Widget> children) => pw.Container(
        padding: const pw.EdgeInsets.all(10),
        decoration: pw.BoxDecoration(color: _tint, border: pw.Border.all(color: _line)),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          pw.Text(title, style: pw.TextStyle(fontSize: 8, color: _muted, fontWeight: pw.FontWeight.bold, letterSpacing: 0.8)),
          pw.SizedBox(height: 4),
          ...children,
        ]),
      );

  pw.Widget _kv(String k, String v, {bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(k, style: const pw.TextStyle(color: _muted))),
          pw.Text(v, style: bold ? pw.TextStyle(fontWeight: pw.FontWeight.bold) : null),
        ]),
      );

  pw.Widget _total(String label, int paise) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
        child: pw.Row(children: [
          pw.Expanded(child: pw.Text(label)),
          pw.Text(paise < 0 ? '− ${Money.format(-paise)}' : Money.format(paise)),
        ]),
      );

  pw.Widget _itemsTable(List<LineItem> items) {
    const head = pw.TextStyle(fontSize: 8.5, color: PdfColors.white);
    final hasDisc = items.any((l) => l.discountPercent > 0);
    pw.Widget cell(String s, {pw.TextAlign align = pw.TextAlign.left, pw.TextStyle? style}) =>
        pw.Padding(padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 5), child: pw.Text(s, textAlign: align, style: style));
    const r = pw.TextAlign.right;
    return pw.Table(
      border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: _line, width: 0.6), bottom: pw.BorderSide(color: _line)),
      columnWidths: {
        0: const pw.FixedColumnWidth(22),
        1: const pw.FlexColumnWidth(5),
        2: const pw.FlexColumnWidth(1.6),
        3: const pw.FlexColumnWidth(1.6),
        if (hasDisc) 4: const pw.FlexColumnWidth(1.1),
        (hasDisc ? 5 : 4): const pw.FlexColumnWidth(1.9),
      },
      children: [
        pw.TableRow(decoration: const pw.BoxDecoration(color: _navy), children: [
          cell('#', style: head),
          cell('ITEM', style: head),
          cell('QTY', align: r, style: head),
          cell('RATE', align: r, style: head),
          if (hasDisc) cell('DISC.', align: r, style: head),
          cell('AMOUNT', align: r, style: head),
        ]),
        for (var i = 0; i < items.length; i++)
          pw.TableRow(
            decoration: i.isOdd ? const pw.BoxDecoration(color: _tint) : null,
            children: [
              cell('${i + 1}', style: const pw.TextStyle(color: _muted)),
              pw.Padding(
                padding: const pw.EdgeInsets.symmetric(horizontal: 5, vertical: 4),
                child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                  pw.Text(items[i].name),
                  pw.Text(items[i].code, style: const pw.TextStyle(fontSize: 7.5, color: _muted)),
                ]),
              ),
              cell('${formatQty(items[i].qty)} ${items[i].unit}', align: r),
              cell(Money.format(items[i].ratePaise), align: r),
              if (hasDisc) cell(items[i].discountPercent > 0 ? '${formatQty(items[i].discountPercent)}%' : '—', align: r),
              cell(Money.format(items[i].lineTotalPaise), align: r, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            ],
          ),
      ],
    );
  }

  pw.Widget _bankAndTerms(CompanySettings co) {
    final lines = <pw.Widget>[];
    if (co.hasBankDetails) {
      lines.add(pw.Text('Payment details', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9)));
      if (co.bankAccount.isNotEmpty) {
        lines.add(pw.Text(
          [if (co.bankName.isNotEmpty) co.bankName, 'A/c ${co.bankAccount}', if (co.bankIfsc.isNotEmpty) 'IFSC ${co.bankIfsc}'].join('  ·  '),
          style: const pw.TextStyle(fontSize: 9),
        ));
      }
      if (co.upiId.isNotEmpty) lines.add(pw.Text('UPI: ${co.upiId}', style: const pw.TextStyle(fontSize: 9)));
    }
    if (co.terms.isNotEmpty) {
      if (lines.isNotEmpty) lines.add(pw.SizedBox(height: 8));
      lines.add(pw.Text('Terms', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 9)));
      lines.add(pw.Text(co.terms, style: const pw.TextStyle(fontSize: 8.5, color: _muted)));
    }
    return pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: lines);
  }

  // ------------------------------------------------------------ actions

  static String fileName(String number) => '${number.replaceAll('/', '-')}.pdf';

  Future<void> printPdf(Uint8List bytes, String name) => Printing.layoutPdf(onLayout: (_) async => bytes, name: name);

  void download(Uint8List bytes, String number) => downloadBytes(fileName(number), bytes);

  /// Shares the PDF with the phone's share sheet (WhatsApp, etc.). Where the
  /// browser can't share files (most desktops), downloads the PDF and opens a
  /// WhatsApp chat with [phone] pre-filled with [message] instead.
  /// Returns true when the native share sheet was used.
  Future<bool> share(Uint8List bytes, String number, {required String message, String? phone}) async {
    try {
      final r = await SharePlus.instance.share(ShareParams(
        files: [XFile.fromData(bytes, mimeType: 'application/pdf', name: fileName(number))],
        fileNameOverrides: [fileName(number)],
        text: message,
        downloadFallbackEnabled: false,
      ));
      return r.status != ShareResultStatus.unavailable;
    } catch (_) {
      download(bytes, number);
      await launchUrl(whatsAppLink(phone, message), webOnlyWindowName: '_blank');
      return false;
    }
  }

  /// wa.me link; 10-digit Indian numbers get the 91 country code.
  static Uri whatsAppLink(String? phone, String message) {
    var digits = (phone ?? '').replaceAll(RegExp(r'\D'), '');
    if (digits.length == 10) digits = '91$digits';
    if (digits.length == 11 && digits.startsWith('0')) digits = '91${digits.substring(1)}';
    return Uri.parse('https://wa.me/$digits?text=${Uri.encodeComponent(message)}');
  }
}
