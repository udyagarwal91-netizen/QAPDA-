/** The cart lives on the device until the order is placed. */
import AsyncStorage from '@react-native-async-storage/async-storage';
import type { BoxItem, CartUnit } from '@qapda/orders';

export interface StoredLine { key: string; unit: CartUnit; boxes: number; contents: BoxItem[]; box_mrp_paise: number; label: string; image: string | null }
const KEY = 'qapda.cart.v1';

export async function readCart(): Promise<StoredLine[]> {
  try { return JSON.parse((await AsyncStorage.getItem(KEY)) ?? '[]') as StoredLine[]; } catch { return []; }
}
export async function writeCart(lines: StoredLine[]): Promise<void> {
  try { await AsyncStorage.setItem(KEY, JSON.stringify(lines)); } catch { /* storage unavailable: the cart lasts this visit */ }
}
export async function addToCart(line: StoredLine): Promise<void> {
  const lines = await readCart();
  const same = lines.find((l) => l.key === line.key);
  if (same) same.boxes += line.boxes; else lines.push(line);
  await writeCart(lines);
}
export async function clearCart(): Promise<void> { await writeCart([]); }

/** Pieces of each SKU already in the cart (to cap boxes by stock). */
export function cartSkuQty(lines: StoredLine[]): Record<string, number> {
  const out: Record<string, number> = {};
  for (const l of lines) for (const c of l.contents) out[c.sku_id] = (out[c.sku_id] ?? 0) + c.qty * l.boxes;
  return out;
}
