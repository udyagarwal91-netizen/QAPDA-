import type { NextRequest } from 'next/server';
import { refreshSession } from '@qapda/supabase/proxy';

// Browsing and the cart are open to everyone; ordering, my orders and the rider screens need a login.
export function proxy(request: NextRequest) {
  return refreshSession(request, ['/login', '/shop', '/product', '/cart']);
}

export const config = { matcher: ['/((?!_next/static|_next/image|favicon.ico).*)'] };
