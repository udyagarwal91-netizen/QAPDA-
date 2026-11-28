-- 0068 The Razorpay sweep (0067) asks Razorpay about each open payment and refund, which takes longer than pg_net's
-- default 5-second wait. Same job, with a 2-minute timeout. Additive; no money logic.
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') and exists (select 1 from pg_extension where extname = 'pg_net')
     and exists (select 1 from pg_extension where extname = 'supabase_vault') then
    perform cron.schedule('qapda-razorpay-sweep', '*/15 * * * *', $job$
      select net.http_post(url := u.decrypted_secret, headers := jsonb_build_object('Content-Type', 'application/json', 'x-qapda-sweep', s.decrypted_secret),
                           body := '{"action":"sweep"}'::jsonb, timeout_milliseconds := 120000)
        from vault.decrypted_secrets u, vault.decrypted_secrets s
       where u.name = 'razorpay_sweep_url' and s.name = 'razorpay_sweep_secret' $job$);
  end if;
end $$;
