'use client';
/** Location and cart live on the phone (localStorage); the database decides prices and stock. */
import { TEST_LOCATION } from '@qapda/b2c';

export interface Spot { lat: number; lng: number; label: string }
export interface CartItem { sku_id: string; qty: number; label: string; price_paise: number; product_id: string; own_item_id?: string; shop?: string }
const read = <T,>(k: string, d: T): T => { try { const v = localStorage.getItem(k); return v ? (JSON.parse(v) as T) : d; } catch { return d; } };
const write = (k: string, v: unknown) => { try { localStorage.setItem(k, JSON.stringify(v)); } catch { /* storage blocked: lasts this visit */ } };
export const getSpot = (): Spot | null => read<Spot | null>('qapda.spot', null);
export const setSpot = (s: Spot) => write('qapda.spot', s);
export const getCart = (): CartItem[] => read<CartItem[]>('qapda.cart', []);
export const setCart = (c: CartItem[]) => write('qapda.cart', c);
export const testSpot = (): Spot => ({ ...TEST_LOCATION });
export function locate(): Promise<Spot> {
  return new Promise((ok, fail) => {
    if (!navigator.geolocation) return fail(new Error('This browser cannot share location'));
    navigator.geolocation.getCurrentPosition((p) => ok({ lat: p.coords.latitude, lng: p.coords.longitude, label: 'My location' }),
      () => fail(new Error('Location was not shared. Allow location, or use the test location.')), { timeout: 10000 });
  });
}
export function imageUrl(path: string | null): string | null {
  const base = process.env.SUPABASE_URL;
  return path && base ? `${base}/storage/v1/object/public/product-images/${path}` : null;
}
