import type { NextConfig } from 'next';

const config: NextConfig = {
  // Shared packages are TypeScript source; Next compiles them with the app.
  transpilePackages: ['@qapda/ui', '@qapda/supabase', '@qapda/auth', '@qapda/auth-ui', '@qapda/b2c', '@qapda/ledger', '@qapda/pos', '@qapda/inventory-qr', '@qapda/engage', '@qapda/payments'],
  // Public settings only. The service key is never passed to an app.
  env: {
    SUPABASE_URL: process.env.SUPABASE_URL ?? '',
    SUPABASE_ANON_KEY: process.env.SUPABASE_ANON_KEY ?? '',
  },
  poweredByHeader: false,
};

export default config;
