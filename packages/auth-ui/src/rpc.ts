import type { RpcClient } from '@qapda/auth';
import type { SupabaseClient } from '@supabase/supabase-js';

/** The Supabase client, seen through the small interface core/auth needs. */
export const rpc = (c: SupabaseClient): RpcClient => c as unknown as RpcClient;
