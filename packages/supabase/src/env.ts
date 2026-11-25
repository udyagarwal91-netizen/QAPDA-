/**
 * Public Supabase settings for web apps. Names come from `.env.example`; Param sets the real values in
 * Vercel. Only the URL and the anon (public) key are ever read here — the anon key is safe in a browser
 * because row-level security decides what each logged-in user sees.
 * The service key bypasses row-level security, so it must never be read by app or browser code
 * (CLAUDE.md rule 5); a test fails the build if it appears in apps/ or packages/.
 */
export interface PublicSupabaseEnv {
  url: string;
  anonKey: string;
}

/**
 * The settings as built into the app. Each name is written out in full on purpose: Next.js copies a setting into
 * the browser version of the app only where `process.env.NAME` appears literally.
 */
function builtInEnv(): Record<string, string | undefined> {
  return { SUPABASE_URL: process.env.SUPABASE_URL, SUPABASE_ANON_KEY: process.env.SUPABASE_ANON_KEY };
}

/** Returns the settings, or null while they are not set up yet (the apps show a notice instead of failing). */
export function publicSupabaseEnv(source: Record<string, string | undefined> = builtInEnv()): PublicSupabaseEnv | null {
  const url = source.SUPABASE_URL?.trim();
  const anonKey = source.SUPABASE_ANON_KEY?.trim();
  if (!url || !anonKey) return null;
  if (!/^https:\/\/[a-z0-9-]+\.supabase\.co$|^http:\/\/(127\.0\.0\.1|localhost):\d+$/.test(url)) {
    throw new Error('SUPABASE_URL must be the project address, e.g. https://abcd.supabase.co');
  }
  return { url, anonKey };
}

export function requirePublicSupabaseEnv(): PublicSupabaseEnv {
  const env = publicSupabaseEnv();
  if (!env) throw new Error('Supabase is not set up: add SUPABASE_URL and SUPABASE_ANON_KEY in Vercel');
  return env;
}
