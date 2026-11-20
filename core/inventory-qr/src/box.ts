/**
 * Packing check (PRD 16.2): a box cannot close while it is short, over, or holds a
 * piece of the wrong child SKU. `required` is the box's contents from the order line
 * (for buyer-decided packs, fixed when the retailer ordered).
 */
export interface PackingResult {
  ok: boolean;
  short: Record<string, number>;
  over: Record<string, number>;
  wrongSku: string[]; // serials whose SKU is not in this box
  duplicates: string[];
}

export function checkBox(
  required: Record<string, number>, // sku code → pieces
  scanned: Array<{ serial: string; sku: string }>,
): PackingResult {
  const seen = new Set<string>();
  const duplicates: string[] = [];
  const wrongSku: string[] = [];
  const count: Record<string, number> = {};
  for (const s of scanned) {
    if (seen.has(s.serial)) {
      duplicates.push(s.serial);
      continue;
    }
    seen.add(s.serial);
    if (!(s.sku in required)) {
      wrongSku.push(s.serial);
      continue;
    }
    count[s.sku] = (count[s.sku] ?? 0) + 1;
  }
  const short: Record<string, number> = {};
  const over: Record<string, number> = {};
  for (const [sku, need] of Object.entries(required)) {
    const got = count[sku] ?? 0;
    if (got < need) short[sku] = need - got;
    if (got > need) over[sku] = got - need;
  }
  const ok = !Object.keys(short).length && !Object.keys(over).length && !wrongSku.length && !duplicates.length;
  return { ok, short, over, wrongSku, duplicates };
}
