import type { SupabaseClient } from '@supabase/supabase-js';

/**
 * Is a feature switch on for the logged-in user? (CLAUDE.md rule 7, `config.switch_on` in migration 0007.)
 * Any error — not logged in, no network, unknown switch — counts as off, so a feature never appears by accident.
 */
export async function switchOn(client: SupabaseClient, key: string): Promise<boolean> {
  try {
    const { data, error } = await client.schema('config').rpc('switch_on', { switch_key: key });
    return !error && data === true;
  } catch {
    return false;
  }
}
