-- Checks for migration 0064: only the server attaches a Razorpay order, once, to a Razorpay payment still open.
reset role;
do $$ declare p uuid; m uuid; begin
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id)
    values ('10000000-0000-0000-0000-00000000000f', 'refill', gen_random_uuid(), 10000, 'upi', 'razorpay', 'order_pending_t64') returning id into p;
  insert into payments.payments (org_id, purpose, ref_id, amount_paise, method, gateway, gateway_order_id)
    values ('10000000-0000-0000-0000-00000000000f', 'refill', gen_random_uuid(), 10000, 'upi', 'mock', 'order_test_t64') returning id into m;
  perform payments.attach_order(p, 'order_T64abcdef1');
  perform payments.attach_order(p, 'order_T64abcdef1');                                  -- repeat: no error
  begin perform payments.attach_order(p, 'order_T64other99'); raise exception 'FAIL: replaced an order';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform payments.attach_order(m, 'order_T64abcdef2'); raise exception 'FAIL: order on a test payment';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  begin perform payments.attach_order(p, 'drop table x'); raise exception 'FAIL: bad id accepted';
  exception when raise_exception then if sqlerrm like 'FAIL:%' then raise; end if; end;
  assert not has_function_privilege('authenticated', 'payments.attach_order(uuid, text)', 'execute'), 'apps cannot attach';
  assert not has_function_privilege('anon', 'payments.attach_order(uuid, text)', 'execute'), 'public cannot attach';
  delete from payments.payments where id in (p, m);
  raise notice 'ok: only the server records a Razorpay order, once, on an open Razorpay payment';
end $$;
