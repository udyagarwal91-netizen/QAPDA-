/**
 * B2B cart (specs/orders; PRD 15.3, 18.1; decision 0010). The franchisee fills boxes from several brands; the cart
 * shows the value at MRP against his limit. The first order must be 95%–105% of the limit. Box checks mirror the
 * database function catalog.box_problem, which checks again when the order is placed.
 */
import type { Paise } from '../../ledger/src/index';
import type { RpcClient } from '../../auth/src/index';

export type ColourRule = 'buyer_picks_one' | 'brand_locks_set' | 'buyer_picks_several' | 'none';
export type SizeRule = 'brand_locks_ratio' | 'buyer_splits_total' | 'any_size_moq';
export interface CartSku { id: string; code: string; colour: string | null; size: string; mrp_paise: number; stock: number }
export interface CartUnit {
  id: string; code: string; name: string | null; product_id: string; product_name: string; brand_id: string; brand_name: string;
  has_colours: boolean; colour_rule: ColourRule; size_rule: SizeRule; pieces_per_box: number;
  rule_detail: { locked_colours?: string[]; min_colours?: number; ratio?: Record<string, number>; per_colour?: number; moq?: number };
}
export interface BoxItem { sku_id: string; qty: number }
export interface CartLine { key: string; unit: CartUnit; boxes: number; contents: BoxItem[] }

export const FIRST_ORDER_MIN_BPS = 9500;   // decision 0010
export const FIRST_ORDER_MAX_BPS = 10500;

/** Same rules and words as catalog.box_problem. null = the box is fine. */
export function boxProblem(u: CartUnit, skus: CartSku[], contents: BoxItem[]): string | null {
  const cr = u.has_colours ? u.colour_rule : 'none';
  if (!contents.length) return 'The box is empty';
  const buckets = new Map<string, Map<string, number>>();
  let total = 0;
  for (const c of contents) {
    if (!Number.isInteger(c.qty) || c.qty <= 0) return 'Quantities must be whole numbers above zero';
    const k = skus.find((s) => s.id === c.sku_id);
    if (!k) return 'A size or colour in this box is not available';
    const b = cr === 'none' ? '-' : k.colour ?? '-';
    const m = buckets.get(b) ?? new Map<string, number>();
    m.set(k.size, (m.get(k.size) ?? 0) + c.qty);
    buckets.set(b, m);
    total += c.qty;
  }
  const colours = [...buckets.keys()];
  const locked = u.rule_detail.locked_colours ?? [];
  const min = u.rule_detail.min_colours ?? 2;
  if (cr === 'buyer_picks_one' && colours.length !== 1) return 'Choose exactly one colour for this box';
  if (cr === 'buyer_picks_several' && colours.length < min) return `Choose at least ${min} colours`;
  if (cr === 'brand_locks_set' && u.size_rule !== 'any_size_moq' && !(colours.every((c) => locked.includes(c)) && locked.every((c) => colours.includes(c)))) {
    return "This box holds exactly the brand's colour set";
  }
  if (cr === 'brand_locks_set' && u.size_rule === 'any_size_moq' && !colours.every((c) => locked.includes(c))) return "This box holds only the brand's colours";
  if (u.size_rule === 'any_size_moq') return total === u.pieces_per_box ? null : `This box holds exactly ${u.pieces_per_box} pieces`;
  for (const [, sizes] of buckets) {
    if (u.size_rule === 'brand_locks_ratio') {
      const ratio = u.rule_detail.ratio ?? {};
      for (const [s, want] of Object.entries(ratio)) if ((sizes.get(s) ?? 0) !== want) return `Sizes must follow the brand's ratio (${s} × ${want})`;
      for (const s of sizes.keys()) if (!(ratio[s] ?? 0)) return "A size outside the brand's ratio is in the box";
    } else {
      const got = [...sizes.values()].reduce((a, b) => a + b, 0);
      if (got !== (u.rule_detail.per_colour ?? 0)) return `Allocate exactly ${u.rule_detail.per_colour ?? 0} pieces in each colour`;
    }
  }
  return null;
}

/** A locked box (brand decides everything) has one possible content; build it for the buyer. */
export function lockedContents(u: CartUnit, skus: CartSku[], colour?: string): BoxItem[] | null {
  const cr = u.has_colours ? u.colour_rule : 'none';
  if (u.size_rule !== 'brand_locks_ratio') return null;
  const colours = cr === 'brand_locks_set' ? (u.rule_detail.locked_colours ?? []) : cr === 'buyer_picks_one' && colour ? [colour] : cr === 'none' ? [null] : null;
  if (!colours) return null;
  const out: BoxItem[] = [];
  for (const c of colours) for (const [size, qty] of Object.entries(u.rule_detail.ratio ?? {})) {
    if (!qty) continue;
    const k = skus.find((s) => s.size === size && (c === null ? true : s.colour === c));
    if (!k) return null;
    out.push({ sku_id: k.id, qty });
  }
  return out;
}

export const boxMrp = (skus: CartSku[], contents: BoxItem[]): Paise =>
  contents.reduce((a, c) => a + c.qty * (skus.find((s) => s.id === c.sku_id)?.mrp_paise ?? 0), 0);

/** Most boxes of this content the brand's stock allows, counting what the cart already holds. */
export function maxBoxes(skus: CartSku[], contents: BoxItem[], alreadyInCart: Record<string, number> = {}): number {
  let max = Infinity;
  for (const c of contents) {
    const k = skus.find((s) => s.id === c.sku_id);
    if (!k) return 0;
    max = Math.min(max, Math.floor((k.stock - (alreadyInCart[c.sku_id] ?? 0)) / c.qty));
  }
  return Number.isFinite(max) ? Math.max(0, max) : 0;
}

export interface CartCheck { total: Paise; min: Paise; max: Paise; ok: boolean; message: string }
/** First order window: 95%–105% of the limit at MRP (decision 0010). Amounts in whole rupees in messages. */
export function firstOrderCheck(total: Paise, limit: Paise): CartCheck {
  const min = Math.ceil((limit * FIRST_ORDER_MIN_BPS) / 10000);
  const max = Math.floor((limit * FIRST_ORDER_MAX_BPS) / 10000);
  const r = (p: number) => `₹${Math.ceil(p / 100).toLocaleString('en-IN')}`;
  if (limit <= 0) return { total, min, max, ok: false, message: 'Pay the franchisee fee first' };
  if (total < min) return { total, min, max, ok: false, message: `Add goods worth ${r(min - total)} more at MRP (first order: at least 95% of your limit)` };
  if (total > max) return { total, min, max, ok: false, message: `Remove goods worth ${r(total - max)} at MRP (first order: at most 105% of your limit)` };
  return { total, min, max, ok: true, message: 'Ready to place' };
}

export const cartTotal = (lines: Array<{ boxes: number; box_mrp_paise: number }>): Paise => lines.reduce((a, l) => a + l.boxes * l.box_mrp_paise, 0);

async function call<T>(c: RpcClient, schema: string, fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await c.schema(schema).rpc(fn, args);
  if (error) throw new Error(error.message.replace(/^(ERROR:\s*)?(P0001:\s*)?/, ''));
  return data as T;
}
export const placeFirstOrder = (c: RpcClient, franchiseeId: string, lines: CartLine[]) =>
  call<string>(c, 'orders', 'place_first_order', { franchisee: franchiseeId, lines: lines.map((l) => ({ unit_id: l.unit.id, boxes: l.boxes, contents: l.contents })) });
export const cancelMyOrder = (c: RpcClient, orderId: string, reason: string) => call<void>(c, 'orders', 'cancel_my_order', { ord: orderId, reason });
export const cancelSubOrder = (c: RpcClient, subId: string, reason: string) => call<void>(c, 'orders', 'cancel_sub_order', { sub: subId, reason });
export const startPacking = (c: RpcClient, subId: string) => call<void>(c, 'orders', 'start_packing', { sub: subId });
export const ORDER_SWITCHES = { cart: 'orders.b2b_cart' } as const;

// Packing station (migration 0015).
export const sealBox = (c: RpcClient, subId: string, lineId: string, boxSerial: string, serials: string[]) =>
  call<number>(c, 'orders', 'seal_box', { sub: subId, line: lineId, box: boxSerial, serials });
export const dispatchSubOrder = (c: RpcClient, subId: string) => call<void>(c, 'orders', 'dispatch_sub_order', { sub: subId });

// Receive by box at the shop (migration 0016).
export interface BoxPieceView { serial: string; status: string; sku: { id: string; code: string; product: string; colour: string | null; size: string; mrp_paise: Paise } }
export type BoxLookup =
  | { ok: false; reason: string }
  | { ok: true; box: string; box_no: number; box_count: number; brand: string; sub_order: string; order_ref: string; pieces: BoxPieceView[] };
export interface Receipt { received: string[]; missing: string[]; skipped: Array<{ serial: string; status: string }>; boxes_left: number }
export const boxForReceiving = (c: RpcClient, shopId: string, boxSerial: string) =>
  call<BoxLookup>(c, 'orders', 'box_for_receiving', { shop: shopId, box: boxSerial });
export const receiveDelivery = (c: RpcClient, shopId: string, boxSerial: string, missing: string[] = []) =>
  call<Receipt>(c, 'orders', 'receive_box', { shop: shopId, box: boxSerial, missing });
export const reportBoxesNotReceived = (c: RpcClient, shopId: string, subId: string, note?: string) =>
  call<number>(c, 'orders', 'report_boxes_not_received', { shop: shopId, sub: subId, note: note ?? null });

/** Pieces of a box grouped by SKU for the shop's screen: "Polo Tee · White · M × 2". */
export function boxSummary(pieces: Array<Pick<BoxPieceView, 'serial' | 'sku'>>): Array<{ sku_id: string; label: string; serials: string[] }> {
  const groups = new Map<string, { sku_id: string; label: string; serials: string[] }>();
  for (const p of pieces) {
    const g = groups.get(p.sku.id) ?? { sku_id: p.sku.id, label: [p.sku.product, p.sku.colour, p.sku.size].filter(Boolean).join(' · '), serials: [] };
    g.serials.push(p.serial);
    groups.set(p.sku.id, g);
  }
  return [...groups.values()];
}
export const RECEIVE_SWITCH = 'inventory.receive_by_box';

/** Receiving problems, in plain words, for every app. QAPDA decides each within 7 days (PRD 20). */
export const PROBLEM_LABEL: Record<string, string> = {
  missing_pieces: 'Pieces missing from a box',
  boxes_not_received: 'Boxes not received',
  wrong_shop: 'Box scanned at the wrong shop (possible misdelivery)',
  return_missing: 'Pieces missing from a return box',
};

// Refill (migration 0020): any product, total at MRP within the free limit; pay by gateway or balance.
export interface RefillRoom { limit_paise: Paise; stock_paise: Paise; on_the_way_paise: Paise; free_paise: Paise; balance_paise: Paise; first_done: boolean; upgrade_due_paise?: Paise }
export interface RefillPrice { mrp_paise: Paise; brand_rate_paise: Paise; margin_bps: number; margin_scope: string; refill_price_paise: Paise }
export type RefillMethod = 'upi' | 'card' | 'balance';
export interface RefillResult { order: string; status: 'placed' | 'awaiting_payment'; pay_paise: Paise; total_mrp_paise: Paise;
  payment?: { id: string; method: 'upi' | 'card'; test_mode: boolean; gateway_order_id: string } }
export const refillRoom = (c: RpcClient, shopId: string) => call<RefillRoom>(c, 'orders', 'refill_room', { shop: shopId });
export const refillPrices = (c: RpcClient, shopId: string, skuIds: string[]) =>
  call<Record<string, RefillPrice>>(c, 'orders', 'refill_prices', { shop: shopId, skus: skuIds });
export const placeRefill = (c: RpcClient, shopId: string, lines: CartLine[], method: RefillMethod) =>
  call<RefillResult>(c, 'orders', 'place_refill', { franchisee: shopId, lines: lines.map((l) => ({ unit_id: l.unit.id, boxes: l.boxes, contents: l.contents })), pay_method: method });

/** What the shop pays for a cart at its refill prices (same rounding as the database). */
export function refillPay(lines: Array<{ boxes: number; contents: BoxItem[] }>, prices: Record<string, { refill_price_paise: Paise }>): Paise | null {
  let pay = 0;
  for (const l of lines) for (const c of l.contents) {
    const p = prices[c.sku_id];
    if (!p) return null;
    pay += p.refill_price_paise * c.qty * l.boxes;
  }
  return pay;
}

/** A refill fits when its value at MRP is within the free limit (limit − stock on the shelf − goods on the way). */
export function refillCheck(total: Paise, free: Paise): { ok: boolean; message: string } {
  const r = (p: number) => `₹${Math.ceil(p / 100).toLocaleString('en-IN')}`;
  if (total <= 0) return { ok: false, message: 'Add boxes from the catalogue' };
  if (total > free) return { ok: false, message: `Remove goods worth ${r(total - free)} at MRP — you have ${r(free)} free in your limit` };
  return { ok: true, message: 'Ready to order' };
}
export const REFILL_SWITCH = 'orders.refill';

// Returns to the brand (migration 0021): Replace (credit, no money) or Refund on exit (half MRP from the fee).
export type ReturnPurpose = 'replace' | 'exit';
export type ReturnCheck = { ok: false; reason: string } | { ok: true; serial: string; brand_id: string; brand: string;
  sku: { id: string; code: string; product: string; colour: string | null; size: string; mrp_paise: Paise } };
export interface PackedReturn { return: string; box: string; brand: string; pieces: number; mrp_paise: Paise }
export const checkReturnPiece = (c: RpcClient, shopId: string, piece: string) => call<ReturnCheck>(c, 'orders', 'check_return_piece', { shop: shopId, piece });
export const packReturns = (c: RpcClient, shopId: string, pieces: string[], purpose: ReturnPurpose) =>
  call<PackedReturn[]>(c, 'orders', 'pack_returns', { shop: shopId, pieces, why: purpose });
export const cancelReturn = (c: RpcClient, returnId: string) => call<void>(c, 'orders', 'cancel_return', { ret: returnId });
export const sendReturn = (c: RpcClient, returnId: string) => call<void>(c, 'orders', 'send_return', { ret: returnId });
export const inspectReturn = (c: RpcClient, returnId: string, found: string[]) =>
  call<{ found: string[]; missing: string[]; found_mrp: Paise; refund_paise: Paise; purpose: ReturnPurpose }>(c, 'orders', 'inspect_return', { ret: returnId, found_pieces: found });
export const replaceCredit = (c: RpcClient, shopId: string) => call<Paise>(c, 'orders', 'replace_credit', { shop: shopId });
export const placeReplace = (c: RpcClient, shopId: string, lines: CartLine[]) =>
  call<string>(c, 'orders', 'place_replace', { franchisee: shopId, lines: lines.map((l) => ({ unit_id: l.unit.id, boxes: l.boxes, contents: l.contents })) });
export const RETURN_PURPOSE_LABEL: Record<ReturnPurpose, string> = { replace: 'Replace (swap for faster sellers)', exit: 'Refund (leaving QAPDA)' };
export const RETURNS_SWITCH = 'orders.returns';

// QAPDA decides a receiving / return problem (migration 0024): pieces go to the shop, back to the brand, or are written off.
export type ProblemOutcome = 'to_shop' | 'to_brand' | 'write_off' | 'no_change';
export const OUTCOME_LABEL: Record<ProblemOutcome, string> = {
  to_shop: 'Shop has them — add to the shop\'s stock', to_brand: 'Brand has them — back to the brand\'s stock',
  write_off: 'Lost — write the pieces off', no_change: 'No change (box-level or resolved outside)',
};
export const decideDiscrepancy = (c: RpcClient, id: string, outcome: ProblemOutcome, reason: string) =>
  call<void>(c, 'orders', 'decide_discrepancy', { d: id, decision: outcome, reason_text: reason });

// Tier upgrade (migration 0026): the compulsory upgrade order of 2 × the top-up, 95%–105%, no payment.
export const placeUpgrade = (c: RpcClient, shopId: string, lines: CartLine[]) =>
  call<string>(c, 'orders', 'place_upgrade', { franchisee: shopId, lines: lines.map((l) => ({ unit_id: l.unit.id, boxes: l.boxes, contents: l.contents })) });
/** The upgrade order must be 95%–105% of what is due (same band as the first order) and fit in the free limit. */
export function upgradeCheck(total: Paise, due: Paise, free: Paise): { ok: boolean; message: string } {
  const r = (p: number) => `₹${Math.ceil(p / 100).toLocaleString('en-IN')}`;
  const min = Math.ceil((due * 95) / 100), max = Math.floor((due * 105) / 100);
  if (total < min) return { ok: false, message: `Add goods worth ${r(min - total)} more at MRP (upgrade order: 95%–105% of ${r(due)})` };
  if (total > max) return { ok: false, message: `Remove goods worth ${r(total - max)} at MRP (upgrade order: at most 105% of ${r(due)})` };
  if (total > free) return { ok: false, message: `Only ${r(free)} free in your limit` };
  return { ok: true, message: 'Ready to place your upgrade order' };
}

// Negotiation and QAPDA offers (migration 0028).
export interface Negotiation { id: string; org_id: string; kind: 'refill_margin' | 'online_cut'; asked_bps: number; current_bps: number | null; reason: string | null;
  status: 'open' | 'accepted' | 'countered' | 'rejected' | 'withdrawn'; final_bps: number | null; note: string | null; created_at: string }
export interface PriceRule { id: string; name: string; scope: 'all' | 'category' | 'brand'; scope_ref: string; discount_bps: number; starts_at: string; ends_at: string | null; stopped_at: string | null }
export const askTerms = (c: RpcClient, shopId: string, kind: Negotiation['kind'], bps: number, reason: string) =>
  call<string>(c, 'orders', 'ask_terms', { shop: shopId, what: kind, bps, why: reason });
export const decideTerms = (c: RpcClient, id: string, decision: 'accept' | 'counter' | 'reject', finalBps: number | null, reason: string) =>
  call<void>(c, 'orders', 'decide_terms', { req: id, decision, final_bps: finalBps, reason_text: reason });
export const setPriceRule = (c: RpcClient, name: string, scope: PriceRule['scope'], ref: string, bps: number, starts: string | null, ends: string | null) =>
  call<string>(c, 'catalog', 'set_price_rule', { rule_name: name, rule_scope: scope, ref, bps, starts, ends });
export const stopPriceRule = (c: RpcClient, id: string) => call<void>(c, 'catalog', 'stop_price_rule', { rule: id });
export const setTerritory = (c: RpcClient, shopId: string, lat: number, lng: number, radiusM: number, cityType: 'metro' | 'tier2' | 'tier3') =>
  call<void>(c, 'b2c', 'set_territory', { shop: shopId, lat, lng, radius_m: radiusM, city_type: cityType });
export const TERMS_LABEL: Record<Negotiation['kind'], string> = { refill_margin: 'Refill margin', online_cut: 'QAPDA online cut' };
/** Default protected catchment by city type (PRD 19.6). */
export const TERRITORY_RADIUS_M: Record<'metro' | 'tier2' | 'tier3', number> = { metro: 2000, tier2: 3000, tier3: 5000 };

/** Refill suggestions (PRD 19.3, 19.6 step 5): sold or missed online in the last 14 days, less what is on the shelf. */
export interface RefillSuggestion { sku_id: string; label: string; sold: number; missed: number; in_stock: number; suggest: number }
export const refillSuggestions = (c: RpcClient, shopId: string, days = 14) => call<RefillSuggestion[]>(c, 'orders', 'refill_suggestions', { shop: shopId, days });
