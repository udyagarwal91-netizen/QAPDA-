import { redirect } from 'next/navigation';
import { canSeeBrandScreen } from '@qapda/auth';
import { CATALOG_SWITCHES } from '@qapda/catalog';
import { BrandShell, brandContext, screenOn, SwitchedOff } from '../../../lib/shell';
import { ProductEditor } from '../_editor/editor';
import { EMPTY, editorOptions } from '../_editor/load';

export const dynamic = 'force-dynamic';

export default async function NewProduct() {
  const ctx = await brandContext('/products/new');
  if (!ctx.brand || !canSeeBrandScreen([ctx.brand.role], 'products') || ctx.brand.status !== 'approved') redirect('/products');
  if (!(await screenOn(CATALOG_SWITCHES.listing))) return <BrandShell ctx={ctx} active="/products"><SwitchedOff name="Products" /></BrandShell>;
  const options = await editorOptions(ctx.brand.org_id, ctx.brand.org_name);
  return <BrandShell ctx={ctx} active="/products"><ProductEditor initial={EMPTY} options={options} /></BrandShell>;
}
