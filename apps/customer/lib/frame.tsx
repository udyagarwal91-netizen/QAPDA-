import Link from 'next/link';
import type { ReactNode } from 'react';

export function Frame({ title, children }: { title?: string; children: ReactNode }) {
  return (
    <div className="mx-auto flex min-h-screen max-w-xl flex-col gap-4 px-4 pb-16 pt-4">
      <header className="flex items-center justify-between">
        <Link href="/shop" className="flex items-center gap-2"><span className="rounded-md bg-primary px-2 py-1 text-sm font-extrabold text-primary-foreground">QAPDA</span><span className="font-semibold">{title ?? 'Shops near you'}</span></Link>
        <nav className="flex gap-3 text-sm"><Link href="/cart" className="underline-offset-4 hover:underline">Cart</Link><Link href="/orders" className="underline-offset-4 hover:underline">My orders</Link><Link href="/whatsapp" className="underline-offset-4 hover:underline">WhatsApp</Link></nav>
      </header>
      {children}
    </div>
  );
}
