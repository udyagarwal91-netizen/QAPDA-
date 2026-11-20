import { createServerClient } from '@supabase/ssr';
import type { SupabaseClient } from '@supabase/supabase-js';
import { cookies } from 'next/headers';
import { requirePublicSupabaseEnv } from './env';

/**
 * Supabase client for server components, server actions and route handlers. Acts as the logged-in user
 * (their session cookie), so row-level security still applies. It never uses the service key.
 */
export async function serverSupabase(): Promise<SupabaseClient> {
  const { url, anonKey } = requirePublicSupabaseEnv();
  const store = await cookies();
  return createServerClient(url, anonKey, {
    cookies: {
      getAll: () => store.getAll(),
      setAll: (list) => {
        try {
          for (const { name, value, options } of list) store.set(name, value, options);
        } catch {
          // Called from a server component, where cookies are read-only. Session refresh comes with login (step 2).
        }
      },
    },
  });
}
