import { redirect } from 'next/navigation';
import { BrandShell, brandContext } from '../../lib/shell';
import { RegisterForm } from './register-form';

export const dynamic = 'force-dynamic';

export default async function Register() {
  const ctx = await brandContext('/register');
  if (ctx.brand) redirect('/');
  return (
    <BrandShell ctx={ctx} active="/register">
      <div className="flex max-w-2xl flex-col gap-6">
        <div>
          <h1 className="text-2xl font-semibold">Register your brand</h1>
          <p className="mt-1 text-muted-foreground">QAPDA checks these details and your documents before your brand can trade.</p>
        </div>
        <RegisterForm />
      </div>
    </BrandShell>
  );
}
