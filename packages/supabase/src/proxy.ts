import { createServerClient } from '@supabase/ssr';
import { NextResponse, type NextRequest } from 'next/server';
import { publicSupabaseEnv } from './env';

/**
 * Runs before every page (Next.js proxy): keeps the login session fresh and sends logged-out visitors to /login.
 * Only the public key is used; the database still decides what each user sees.
 */
export async function refreshSession(request: NextRequest, publicPaths: string[] = ['/login']): Promise<NextResponse> {
  let response = NextResponse.next({ request });
  const env = publicSupabaseEnv();
  if (!env) return response; // not set up yet: pages show their own notice
  const supabase = createServerClient(env.url, env.anonKey, {
    cookies: {
      getAll: () => request.cookies.getAll(),
      setAll: (list) => {
        for (const { name, value } of list) request.cookies.set(name, value);
        response = NextResponse.next({ request });
        for (const { name, value, options } of list) response.cookies.set(name, value, options);
      },
    },
  });
  const { data } = await supabase.auth.getUser();
  const path = request.nextUrl.pathname;
  if (!data.user && !publicPaths.some((p) => path === p || path.startsWith(p + '/'))) {
    const url = request.nextUrl.clone();
    url.pathname = '/login';
    url.search = path === '/' ? '' : `?next=${encodeURIComponent(path)}`;
    return NextResponse.redirect(url);
  }
  return response;
}
