// Billing arithmetic. All money is integer paise. Quantities are converted to
// thousandths (qtyMilli) so decimal quantities (kg, metre) stay exact.
// This file is mirrored by lib/core/billing_calc.dart in the app (live preview);
// both are tested against test/billing_vectors.json. The server's result is final.

export class CalcError extends Error {}

export type RateType = 'selling' | 'wholesale';

export interface ProductInfo {
  id: string;
  code: string;
  name: string;
  unit: string;
  sellingRatePaise: number;
  wholesaleRatePaise: number;
  minSellingRatePaise: number | null;
  active: boolean;
}

export interface LineInput {
  productId: string;
  qty: number;
  discountPercent?: number;
  /** Admin-only manual rate (paise). */
  ratePaise?: number | null;
}

export interface LineItem {
  productId: string;
  code: string;
  name: string;
  unit: string;
  qty: number;
  ratePaise: number;
  discountPercent: number;
  grossPaise: number;
  discountPaise: number;
  lineTotalPaise: number;
}

export interface PricingRules {
  isAdmin: boolean;
  maxDiscountPercent: number;
  /** Products already on the document being edited may be inactive. */
  allowInactive?: Set<string>;
}

export const LIMITS = { maxQty: 10000, maxRatePaise: 100_000_000, maxLinePaise: 1_000_000_000, maxLines: 200 };

const isInt = (n: unknown): n is number => typeof n === 'number' && Number.isInteger(n);

export function computeLine(p: ProductInfo, input: LineInput, rateType: RateType, rules: PricingRules): LineItem {
  const label = `${p.code} ${p.name}`;
  if (!p.active && !rules.allowInactive?.has(p.id)) throw new CalcError(`${label} is inactive.`);

  const qty = Number(input.qty);
  const qtyMilli = Math.round(qty * 1000);
  if (!Number.isFinite(qty) || qtyMilli <= 0) throw new CalcError(`Enter a quantity for ${label}.`);
  if (qty > LIMITS.maxQty) throw new CalcError(`Quantity for ${label} is too large.`);
  if (Math.abs(qty * 1000 - qtyMilli) > 1e-6) throw new CalcError(`Quantity for ${label} can have at most 3 decimals.`);

  let rate = rateType === 'wholesale' ? p.wholesaleRatePaise : p.sellingRatePaise;
  if (input.ratePaise != null) {
    if (!rules.isAdmin) throw new CalcError('Only an admin can change the rate.');
    rate = input.ratePaise;
  }
  if (!isInt(rate) || rate < 0 || rate > LIMITS.maxRatePaise) throw new CalcError(`Invalid rate for ${label}.`);
  if (rate === 0 && !rules.isAdmin) throw new CalcError(`${label} has no price set.`);

  const pct = Number(input.discountPercent ?? 0);
  const pctBp = Math.round(pct * 100); // basis points
  if (!Number.isFinite(pct) || pctBp < 0 || pctBp > 10000 || Math.abs(pct * 100 - pctBp) > 1e-6) {
    throw new CalcError(`Discount for ${label} must be 0–100% with at most 2 decimals.`);
  }
  if (!rules.isAdmin) {
    if (pctBp > Math.round(rules.maxDiscountPercent * 100)) {
      throw new CalcError(`Discount for ${label} exceeds the allowed ${rules.maxDiscountPercent}%.`);
    }
    if (p.minSellingRatePaise != null && rate * (10000 - pctBp) < p.minSellingRatePaise * 10000) {
      throw new CalcError(`${label} cannot be sold below its minimum rate.`);
    }
  }

  const gross = Math.round((qtyMilli * rate) / 1000);
  if (gross > LIMITS.maxLinePaise) throw new CalcError(`Line amount for ${label} is too large.`);
  const discount = Math.round((gross * pctBp) / 10000);

  return {
    productId: p.id,
    code: p.code,
    name: p.name,
    unit: p.unit,
    qty: qtyMilli / 1000,
    ratePaise: rate,
    discountPercent: pctBp / 100,
    grossPaise: gross,
    discountPaise: discount,
    lineTotalPaise: gross - discount,
  };
}

export interface Totals {
  subtotalPaise: number;
  itemDiscountPaise: number;
  extraDiscountPaise: number;
  discountPaise: number;
  additionalChargesPaise: number;
  grandTotalPaise: number;
}

/** Grand Total = Subtotal − Discount + Additional Charges (FRD §4.7). */
export function computeTotals(lines: LineItem[], extraDiscountPaise = 0, additionalChargesPaise = 0): Totals {
  if (!isInt(extraDiscountPaise) || extraDiscountPaise < 0) throw new CalcError('Invalid discount.');
  if (!isInt(additionalChargesPaise) || additionalChargesPaise < 0 || additionalChargesPaise > LIMITS.maxLinePaise) {
    throw new CalcError('Invalid additional charges.');
  }
  const subtotal = lines.reduce((s, l) => s + l.grossPaise, 0);
  const itemDiscount = lines.reduce((s, l) => s + l.discountPaise, 0);
  if (extraDiscountPaise > subtotal - itemDiscount) throw new CalcError('Discount cannot exceed the bill amount.');
  const discount = itemDiscount + extraDiscountPaise;
  return {
    subtotalPaise: subtotal,
    itemDiscountPaise: itemDiscount,
    extraDiscountPaise,
    discountPaise: discount,
    additionalChargesPaise,
    grandTotalPaise: subtotal - discount + additionalChargesPaise,
  };
}

export type PaymentStatus = 'paid' | 'partial' | 'unpaid';

export function paymentStatus(grandTotalPaise: number, paidPaise: number): PaymentStatus {
  if (paidPaise >= grandTotalPaise) return 'paid';
  return paidPaise === 0 ? 'unpaid' : 'partial';
}

/** Indian financial year (April–March) of [date], evaluated in IST, e.g. "26-27". */
export function financialYear(date: Date): string {
  const ist = new Date(date.getTime() + 330 * 60 * 1000);
  const y = ist.getUTCFullYear();
  const start = ist.getUTCMonth() + 1 >= 4 ? y : y - 1;
  const yy = (n: number) => String(n % 100).padStart(2, '0');
  return `${yy(start)}-${yy(start + 1)}`;
}

export function documentNumber(prefix: string, fy: string, seq: number): string {
  return `${prefix}/${fy}/${String(seq).padStart(4, '0')}`;
}

// ---------------------------------------------------------------- stock & returns (Phase 4)
// Mirrors lib/core/stock_calc.dart.

export const roundQty = (q: number) => Math.round(q * 1000) / 1000;
const milli = (q: number) => Math.round(q * 1000);

/** Total quantity per product on a bill, in thousandths. */
export function qtyMilliByProduct(items: Array<{ productId: string; qty: number }>): Map<string, number> {
  const m = new Map<string, number>();
  for (const l of items) m.set(l.productId, (m.get(l.productId) ?? 0) + milli(l.qty));
  return m;
}

/** Amount still due on an invoice after payments and credit notes. */
export function balanceDue(grandTotalPaise: number, paidPaise: number, creditedPaise: number): number {
  return Math.max(0, grandTotalPaise - paidPaise - creditedPaise);
}

export interface ReturnInput { line: number; qty: number }

export interface CreditLine {
  line: number; productId: string; code: string; name: string; unit: string;
  qty: number; ratePaise: number; amountPaise: number;
}

/** What the shop paid for each line: line total less its share of the bill discount. */
export function netLineValues(items: LineItem[], extraDiscountPaise: number): number[] {
  const sum = items.reduce((s, l) => s + l.lineTotalPaise, 0);
  if (sum <= 0) return items.map(() => 0);
  let allocated = 0;
  return items.map((l, i) => {
    const share = i === items.length - 1 ? extraDiscountPaise - allocated : Math.round((extraDiscountPaise * l.lineTotalPaise) / sum);
    allocated += share;
    return l.lineTotalPaise - share;
  });
}

const fmtQty = (v: number) => String(v);

/** Prices a return against an invoice (see computeReturn in stock_calc.dart). */
export function computeReturn(args: {
  items: LineItem[]; extraDiscountPaise: number; returned: Record<string, number>; creditedPaise: number; inputs: ReturnInput[];
}): { lines: CreditLine[]; totalPaise: number } {
  const { items, extraDiscountPaise, returned, creditedPaise, inputs } = args;
  if (!inputs.length) throw new CalcError('Enter the quantity returned for at least one item.');
  const net = netLineValues(items, extraDiscountPaise);
  const seen = new Set<number>();
  const lines: CreditLine[] = [];
  for (const r of inputs) {
    if (!Number.isInteger(r.line) || r.line < 0 || r.line >= items.length) throw new CalcError('That item is not on this invoice.');
    if (seen.has(r.line)) throw new CalcError('An item is listed twice.');
    seen.add(r.line);
    const l = items[r.line];
    const label = `${l.code} ${l.name}`;
    const q = Number(r.qty);
    if (!Number.isFinite(q)) throw new CalcError(`Enter the quantity returned for ${label}.`);
    const qMilli = milli(q);
    if (qMilli <= 0) throw new CalcError(`Enter the quantity returned for ${label}.`);
    if (Math.abs(q * 1000 - qMilli) > 1e-6) throw new CalcError(`Quantity for ${label} can have at most 3 decimals.`);
    const soldMilli = milli(l.qty);
    const doneMilli = milli(returned[String(r.line)] ?? 0);
    if (qMilli > soldMilli - doneMilli) {
      throw new CalcError(`Only ${fmtQty((soldMilli - doneMilli) / 1000)} ${l.unit} of ${label} can still be returned.`);
    }
    lines.push({
      line: r.line, productId: l.productId, code: l.code, name: l.name, unit: l.unit,
      qty: qMilli / 1000,
      ratePaise: Math.round((net[r.line] * 1000) / soldMilli),
      amountPaise: Math.round((net[r.line] * qMilli) / soldMilli),
    });
  }
  lines.sort((a, b) => a.line - b.line);
  const cap = net.reduce((s, v) => s + v, 0) - creditedPaise;
  let total = lines.reduce((s, l) => s + l.amountPaise, 0);
  if (total > cap) {
    const last = lines[lines.length - 1];
    last.amountPaise = Math.max(0, last.amountPaise - (total - cap));
    total = lines.reduce((s, l) => s + l.amountPaise, 0);
  }
  if (total <= 0) throw new CalcError('Nothing left to credit on this invoice.');
  return { lines, totalPaise: total };
}
