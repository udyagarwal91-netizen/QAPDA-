import type { ExpoConfig } from 'expo/config';

// Public settings only (names from .env.example). The service key is never given to an app.
const config: ExpoConfig = {
  name: 'QAPDA Store',
  slug: 'qapda-store-os',
  scheme: 'qapda-store',
  version: '0.1.0',
  orientation: 'portrait',
  userInterfaceStyle: 'automatic',
  android: { package: 'in.qapda.store' },
  ios: { bundleIdentifier: 'in.qapda.store' },
  web: { bundler: 'metro', output: 'single', name: 'QAPDA Store' },
  plugins: ['expo-router'],
  extra: {
    supabaseUrl: process.env.SUPABASE_URL ?? '',
    supabaseAnonKey: process.env.SUPABASE_ANON_KEY ?? '',
  },
};
export default config;
