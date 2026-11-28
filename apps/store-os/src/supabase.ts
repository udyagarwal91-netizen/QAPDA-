import AsyncStorage from '@react-native-async-storage/async-storage';
import { createClient, type SupabaseClient } from '@supabase/supabase-js';
import Constants from 'expo-constants';
import { Platform } from 'react-native';
import type { RpcClient } from '@qapda/auth';

const extra = (Constants.expoConfig?.extra ?? {}) as { supabaseUrl?: string; supabaseAnonKey?: string };
export const supabaseUrl = extra.supabaseUrl ?? '';
export const configured = !!(extra.supabaseUrl && extra.supabaseAnonKey);

/** Logged-in user's client (public key only; the database decides what the shop sees). */
export const supabase: SupabaseClient = createClient(extra.supabaseUrl || 'http://localhost', extra.supabaseAnonKey || 'not-set', {
  auth: {
    storage: Platform.OS === 'web' ? (typeof window === 'undefined' ? undefined : window.localStorage) : AsyncStorage,
    autoRefreshToken: true, persistSession: true, detectSessionInUrl: false,
  },
});
export const rpc = (): RpcClient => supabase as unknown as RpcClient;
