# @qapda/supabase

Database client for the web apps. Browser: `browserSupabase()`; server: `serverSupabase()` from `@qapda/supabase/server`;
feature switches: `switchOn(client, key)`. Uses only the public anon key — row-level security decides what each user sees.
Never add the service key here (a test enforces this).
