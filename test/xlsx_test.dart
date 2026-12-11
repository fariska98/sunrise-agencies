import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/core/xlsx.dart';

void main() {
  test('builds a valid workbook with numbers, text and escaping', () {
    final bytes = buildXlsx([
      ['Shop', 'Amount', 'Note'],
      ['Kumar & Sons <Kochi>', 1234.5, null],
      ['Big "B" Depot', -20, 'ok'],
    ], sheetName: 'Sales: May/June');
    final zip = ZipDecoder().decodeBytes(bytes);
    final names = zip.files.map((f) => f.name).toSet();
    expect(names, containsAll(['[Content_Types].xml', '_rels/.rels', 'xl/workbook.xml', 'xl/worksheets/sheet1.xml', 'xl/styles.xml']));
    String text(String n) => utf8.decode(zip.findFile(n)!.content);
    final sheet = text('xl/worksheets/sheet1.xml');
    expect(sheet, contains('<c r="B2"><v>1234.5</v></c>'));
    expect(sheet, contains('<c r="B3"><v>-20</v></c>'));
    expect(sheet, contains('Kumar &amp; Sons &lt;Kochi&gt;'));
    expect(sheet, contains('Big &quot;B&quot; Depot'));
    expect(sheet, isNot(contains('r="C2"')));
    expect(sheet, contains('<c r="A1" t="inlineStr" s="1">'));
    expect(text('xl/workbook.xml'), contains('name="Sales  May June"'));
  });
}
