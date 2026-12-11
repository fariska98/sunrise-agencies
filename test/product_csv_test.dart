import 'package:flutter_test/flutter_test.dart';
import 'package:sunrise/services/product_csv.dart';

void main() {
  test('template parses back without errors', () {
    final r = ProductCsv.parse(ProductCsv.template());
    expect(r.errors, isEmpty);
    expect(r.drafts, hasLength(1));
    final d = r.drafts.single;
    expect(d.code, 'PVC-100');
    expect(d.sellingRate, 5500);
    expect(d.wholesaleRate, 5000);
    expect(d.purchaseRate, 4200);
    expect(d.minSellingRate, 4800);
    expect(d.unit, 'Meter');
    expect(d.stockQty, 200);
    expect(d.category, 'Pipes & Fittings');
  });

  test('accepts header aliases, BOM, Excel semicolons and normalises codes', () {
    const text = '﻿Item Name;Item Code;MRP;Brand Name;UOM\r\n'
        'Door Hinge 4";dh-4;"1,250.50";Godrej;box\r\n';
    final r = ProductCsv.parse(text);
    expect(r.errors, isEmpty);
    final d = r.drafts.single;
    expect(d.name, 'Door Hinge 4"');
    expect(d.code, 'DH-4');
    expect(d.sellingRate, 125050);
    expect(d.wholesaleRate, 125050, reason: 'wholesale defaults to selling');
    expect(d.brand, 'Godrej');
    expect(d.unit, 'Box');
  });

  test('reports missing required columns', () {
    final r = ProductCsv.parse('Name,Category\nScrew,Fasteners\n');
    expect(r.drafts, isEmpty);
    expect(r.errors.single, contains('Code'));
    expect(r.errors.single, contains('Selling Rate'));
  });

  test('skips invalid rows with line numbers and keeps valid ones', () {
    const text = 'Name,Code,Selling Rate,Stock\n'
        'Nail 2in,N-2,10,50\n'
        ',N-3,10,\n'
        'Nail 4in,N-2,12,\n'
        'Bolt,B-1,abc,\n'
        'Washer,W-1,1.234,\n'
        'Nut,NU-1,5,lots\n'
        '\n'
        'Screw,S-1,3.5,\n';
    final r = ProductCsv.parse(text);
    expect(r.drafts.map((d) => d.code), ['N-2', 'S-1']);
    expect(r.errors, hasLength(5));
    expect(r.errors[0], startsWith('Row 3:'));
    expect(r.errors[1], contains('more than once'));
    expect(r.errors[2], contains('"abc"'));
    expect(r.errors[3], contains('"1.234"'));
    expect(r.errors[4], contains('stock'));
  });

  test('optional Status column sets active / inactive', () {
    const text = 'Name,Code,Selling Rate,Status\n'
        'A,A-1,0,Inactive\n'
        'B,B-1,5,active\n'
        'C,C-1,5,\n'
        'D,D-1,5,maybe\n';
    final r = ProductCsv.parse(text);
    expect(r.drafts.map((d) => d.active), [false, true, null]);
    expect(r.drafts.first.sellingRate, 0, reason: 'zero selling rate is allowed');
    expect(r.errors.single, contains('Active or Inactive'));
  });

  test('empty file', () {
    expect(ProductCsv.parse('').errors.single, 'The file is empty.');
  });
}
