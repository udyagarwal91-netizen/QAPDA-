import { notFound, redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { CATALOG_SWITCHES } from '@qapda/catalog';
import { Notice } from '@qapda/ui';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../../lib/shell';
import { ProductEditor } from '../_editor/editor';
import { editorOptions, loadProduct } from '../_editor/load';

export const dynamic = 'force-dynamic';

export default async function EditProduct({ params, searchParams }: { params: Promise<{ id: string }>; searchParams: Promise<{ saved?: string; live?: string; unlisted?: string }> }) {
  const { id } = await params;
  const flags = await searchParams;
  const ctx = await brandContext(`/products/${id}`);
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'products')) redirect('/');
  if (!(await screenOn(CATALOG_SWITCHES.listing))) return <BrandShell ctx={ctx} active="/products"><SwitchedOff name="Products" /></BrandShell>;
  const product = await loadProduct(ctx.brand.org_id, id);
  if (!product) notFound();
  const options = await editorOptions(ctx.brand.org_id, ctx.brand.org_name, id);
  return (
    <BrandShell ctx={ctx} active="/products">
      <div className="flex flex-col gap-4">
        {flags.saved && <Notice tone="success">Saved. {Object.values(product.grid).some((g) => g.status === 'pending') ? 'New or changed MRPs are with QAPDA for approval.' : ''}</Notice>}
        {flags.live && <Notice tone="success">Live. Approved franchisees can now see and order this product.</Notice>}
        {flags.unlisted && <Notice>Taken off the catalogue. Franchisees no longer see it.</Notice>}
        <ProductEditor key={JSON.stringify(flags)} initial={product} options={options} />
      </div>
    </BrandShell>
  );
}
