import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describe, it } from 'node:test';
import {
  CalcError, LineItem, balanceDue, computeLine, computeReturn, computeTotals, documentNumber, financialYear, netLineValues, paymentStatus,
} from '../src/calc';

// build/test/calc.test.js → ../../../test/billing_vectors.json
const V = JSON.parse(readFileSync(join(__dirname, '..', '..', '..', 'test', 'billing_vectors.json'), 'utf8'));

describe('computeLine', () => {
  for (const c of V.lines) {
    it(c.name, () => {
      const p = V.products[c.product];
      const rules = { ...c.rules, allowInactive: new Set<string>(c.rules.allowInactive ?? []) };
      if (c.error) {
        assert.throws(() => computeLine(p, { productId: p.id, ...c.input }, c.rateType, rules),
          (e: unknown) => e instanceof CalcError && e.message.includes(c.error));
      } else {
        const line = computeLine(p, { productId: p.id, ...c.input }, c.rateType, rules);
        assert.deepEqual(line, { productId: p.id, code: p.code, name: p.name, unit: p.unit, ...c.expect });
      }
    });
  }
});

describe('computeTotals', () => {
  for (const c of V.totals) {
    it(c.name, () => {
      const lines = c.lines.map(([gross, disc]: [number, number]) => ({ grossPaise: gross, discountPaise: disc }) as LineItem);
      if (c.error) {
        assert.throws(() => computeTotals(lines, c.extraDiscountPaise, c.additionalChargesPaise),
          (e: unknown) => e instanceof CalcError && e.message.includes(c.error));
      } else {
        assert.deepEqual(computeTotals(lines, c.extraDiscountPaise, c.additionalChargesPaise), c.expect);
      }
    });
  }
});

describe('helpers', () => {
  it('paymentStatus', () => {
    for (const c of V.paymentStatus) assert.equal(paymentStatus(c.grand, c.paid), c.expect);
  });
  it('financialYear (IST, April start)', () => {
    for (const c of V.financialYear) assert.equal(financialYear(new Date(c.utc)), c.expect, c.utc);
  });
  it('documentNumber', () => {
    for (const c of V.documentNumber) assert.equal(documentNumber(c.prefix, c.fy, c.seq), c.expect);
  });
});

describe('computeReturn', () => {
  const line = (productId: string, qty: number, lineTotalPaise: number): LineItem => ({
    productId, code: productId.toUpperCase(), name: productId, unit: 'Piece', qty, ratePaise: 0,
    discountPercent: 0, grossPaise: lineTotalPaise, discountPaise: 0, lineTotalPaise,
  });
  const items = [line('a', 3, 1000), line('b', 2.5, 2001)];

  it('spreads the bill discount and prices partial returns', () => {
    assert.deepEqual(netLineValues(items, 300), [900, 1801]);
    const r = computeReturn({ items, extraDiscountPaise: 300, returned: {}, creditedPaise: 0, inputs: [{ line: 1, qty: 1 }, { line: 0, qty: 1 }] });
    assert.deepEqual(r.lines.map((l) => [l.line, l.amountPaise, l.ratePaise]), [[0, 300, 300], [1, 720, 720]]);
    assert.equal(r.totalPaise, 1020);
  });

  it('never credits more than sold or than the lines were worth', () => {
    assert.throws(() => computeReturn({ items, extraDiscountPaise: 0, returned: { 0: 2.5 }, creditedPaise: 0, inputs: [{ line: 0, qty: 1 }] }),
      (e: unknown) => e instanceof CalcError && e.message.includes('Only 0.5 Piece'));
    assert.throws(() => computeReturn({ items, extraDiscountPaise: 0, returned: {}, creditedPaise: 0, inputs: [{ line: 2, qty: 1 }] }), CalcError);
    assert.throws(() => computeReturn({ items, extraDiscountPaise: 0, returned: {}, creditedPaise: 0, inputs: [{ line: 0, qty: 1 }, { line: 0, qty: 1 }] }), CalcError);
    assert.throws(() => computeReturn({ items, extraDiscountPaise: 0, returned: {}, creditedPaise: 0, inputs: [{ line: 0, qty: 0.0001 }] }), CalcError);
    const r = computeReturn({ items, extraDiscountPaise: 0, returned: { 0: 2 }, creditedPaise: 2999, inputs: [{ line: 0, qty: 1 }] });
    assert.equal(r.totalPaise, 2); // capped: 3001 worth − 2999 already credited
  });

  it('works out balance due after credits', () => {
    assert.equal(balanceDue(1000, 300, 200), 500);
    assert.equal(balanceDue(1000, 900, 200), 0);
  });
});
