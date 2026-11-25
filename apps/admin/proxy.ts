import type { NextRequest } from 'next/server';
import { refreshSession } from '@qapda/supabase/proxy';

export function proxy(request: NextRequest) {
  return refreshSession(request, ['/login']);
}

export const config = { matcher: ['/((?!_next/static|_next/image|favicon.ico).*)'] };
