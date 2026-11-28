-- 0031 The WhatsApp bot answers people who are not logged in (the provider's webhook and the test chat). Additive.
-- Anonymous callers can run only engage.bot_reply — every other engage function and table stays closed to them.
grant usage on schema engage to anon;
