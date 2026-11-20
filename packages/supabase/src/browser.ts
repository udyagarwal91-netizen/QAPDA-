import { createBrowserClient } from '@supabase/ssr';
import type { SupabaseClient } from '@supabase/supabase-js';
import { requirePublicSupabaseEnv } from './env';

let client: SupabaseClient | undefined;

/** Supabase client for code running in the browser. One per page. */
export function browserSupabase(): SupabaseClient {
  if (!client) {
    const { url, anonKey } = requirePublicSupabaseEnv();
    client = createBrowserClient(url, anonKey);
  }
  return client;
}
