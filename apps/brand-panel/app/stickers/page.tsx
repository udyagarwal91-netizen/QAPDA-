import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { INVENTORY_SWITCHES } from '@qapda/inventory-qr';
import { serverSupabase } from '@qapda/supabase/server';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../lib/shell';
import { StickerPrinter, type StickerProduct } from './sticker-printer';

export const dynamic = 'force-dynamic';

export default async function Stickers() {
  const ctx = await brandContext('/stickers');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'stickers')) redirect('/');
  if (!(await screenOn(INVENTORY_SWITCHES.qrStickers))) return <BrandShell ctx={ctx} active="/stickers"><SwitchedOff name="Stickers" /></BrandShell>;
  const sb = await serverSupabase();
  const { data } = await sb.schema('catalog').from('products').select('id, name, base_code, skus(id, code, colour, size, mrp_paise, mrp_status)').eq('org_id', ctx.brand.org_id).order('name');
  const products = ((data ?? []) as StickerProduct[]).map((p) => ({ ...p, skus: p.skus.filter((k) => k.mrp_status === 'approved').sort((a, b) => a.code.localeCompare(b.code)) })).filter((p) => p.skus.length);
  return (
    <BrandShell ctx={ctx} active="/stickers">
      <div className="flex max-w-3xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Stickers</h1>
          <p className="mt-1 text-muted-foreground">Print the MRP sticker with each piece’s own QR and serial (PRD 16.1). Every sticker is a new serial, never reused. Only SKUs with a QAPDA-approved MRP can be printed.</p>
        </div>
        <StickerPrinter products={products} />
      </div>
    </BrandShell>
  );
}
