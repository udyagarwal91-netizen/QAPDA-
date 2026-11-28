// Razorpay gateway (decisions 0041, 0042). Runs on Supabase's servers; the secrets live only here, as function secrets:
//   RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET      — API keys (test keys on QA, live keys on production only)
//   RAZORPAY_WEBHOOK_SECRET                   — the secret set on the Razorpay webhook (Dashboard → Webhooks)
//   QAPDA_SWEEP_SECRET                        — shared with the database scheduler (Vault 'razorpay_sweep_secret')
//   QAPDA_ENV                                 — 'production' on production; anything else is a test project
//   SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY  — provided by Supabase
// Apps never hold a secret. Money is recorded only after Razorpay itself says the payment is captured for exactly the
// right order, amount and currency — then payments.capture_gateway posts the ledger with Razorpay's real fee (0067).
//
//   POST { action: 'order',  payment }                         (logged-in payer) → { key_id, order_id, amount, currency }
//   POST { action: 'verify', payment, razorpay_order_id, razorpay_payment_id, razorpay_signature } (logged-in payer)
//   POST  Razorpay webhook (header X-Razorpay-Signature)       payment.captured / order.paid / payment.authorized / refund.*
//   POST { action: 'sweep' } (header x-qapda-sweep)            every 15 min: open payments checked, queued refunds sent
// Deployed with verify_jwt off (Razorpay and the scheduler carry no Supabase login); every route checks its own caller.
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const KEY_ID = Deno.env.get('RAZORPAY_KEY_ID') ?? '';
const KEY_SECRET = Deno.env.get('RAZORPAY_KEY_SECRET') ?? '';
const WEBHOOK_SECRET = Deno.env.get('RAZORPAY_WEBHOOK_SECRET') ?? '';
const SWEEP_SECRET = Deno.env.get('QAPDA_SWEEP_SECRET') ?? '';
const PRODUCTION = (Deno.env.get('QAPDA_ENV') ?? '') === 'production';
const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
const pays = () => admin.schema('payments');
const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
// Every Razorpay call gives up after 15 s (review of 0071, W2), so one slow answer cannot carry the sweep past its budget.
// Safe everywhere: a refund POST that timed out stays 'sending' and is looked up before any resend; a capture is read back.
const rzp = (path: string, init?: RequestInit) =>
  fetch(`https://api.razorpay.com/v1${path}`, { ...init, signal: AbortSignal.timeout(15_000), headers: { Authorization: 'Basic ' + btoa(`${KEY_ID}:${KEY_SECRET}`), 'Content-Type': 'application/json' } });
// An answer counts only with a readable body (review of 0072, X1): a body cut off by the timeout is "no answer", never
// "no refunds" or "no payments".
const rzpJson = async (path: string, init?: RequestInit) => { try { const r = await rzp(path, init); const body = await r.json().catch(() => null); return { ok: r.ok && body !== null && typeof body === 'object', body }; } catch { return { ok: false, body: null }; } };

async function hmacHex(secret: string, text: string): Promise<string> {
  const k = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', k, new TextEncoder().encode(text));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, '0')).join('');
}
const NOT_RECORDED = 'Your payment reached Razorpay but QAPDA could not record it yet. Do not pay again; ask QAPDA to check this payment.';
function sameText(a: string, b: string) { if (a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0; }
const PAY_ID = /^pay_[A-Za-z0-9]{6,40}$/, ORDER_ID = /^order_[A-Za-z0-9]{6,40}$/, UUID = /^[0-9a-f-]{36}$/i;

// Q3 (decision 0042): production refuses Razorpay test keys; a test project refuses live keys.
function keysProblem(): string | null {
  if (!KEY_ID || !KEY_SECRET) return 'Razorpay is not connected yet';
  if (PRODUCTION && !KEY_ID.startsWith('rzp_live_')) return 'Razorpay is set up with test keys on production — payments are switched off';
  if (!PRODUCTION && KEY_ID.startsWith('rzp_live_')) return 'Live Razorpay keys are not allowed on a test project';
  return null;
}

type Pay = { id: string; order_id: string; amount: number; currency: string; status: string; fee?: number | null; tax?: number | null };
type Row = { id: string; gateway_order_id: string; amount_paise: number; status: string };
const fetchPay = async (pid: string): Promise<Pay | null> => { const r = await rzpJson(`/payments/${pid}`); return r.ok ? r.body as Pay : null; };

// Bring a Razorpay payment for this QAPDA payment to 'captured' and record it. Razorpay's own record is the only truth.
// Returns 'captured' | 'already' | 'unmatched' | 'released' (authorised on a closed payment: not captured, bank releases it)
//         | 'mismatch' | 'pending' (not captured yet) | 'unknown' (could not reach Razorpay or the database — try again).
async function settle(p: Row, pid: string): Promise<string> {
  let pay = await fetchPay(pid);
  if (!pay) return 'unknown';
  if (pay.order_id !== p.gateway_order_id || Number(pay.amount) !== Number(p.amount_paise) || pay.currency !== 'INR') return 'mismatch';
  if (pay.status === 'authorized') {
    if (p.status !== 'created') return 'released';
    await rzp(`/payments/${pid}/capture`, { method: 'POST', body: JSON.stringify({ amount: p.amount_paise, currency: 'INR' }) }).catch(() => null);
    pay = await fetchPay(pid);   // read it back: someone else may have captured it first
    if (!pay) return 'unknown';
  }
  if (pay.status !== 'captured' || pay.order_id !== p.gateway_order_id || Number(pay.amount) !== Number(p.amount_paise)) return 'pending';
  // Lock clashes with a cancel at the same moment are retried; once the cancel commits, the money is listed and refunded.
  const transient = new Set(['40P01', '40001', '55P03', '57014']);
  // Only a real integer from Razorpay counts (Number(null) is 0, which would book no fee); otherwise the configured rate.
  const whole = (x: unknown) => (typeof x === 'number' && Number.isInteger(x) && x >= 0 ? x : null);
  const fee = whole(pay.fee), tax = whole(pay.tax);
  let done: unknown = null, error: { code?: string; message: string } | null = null;
  for (let attempt = 0; attempt < 4; attempt++) {
    if (attempt) await new Promise((r) => setTimeout(r, 150 * attempt));
    ({ data: done, error } = await pays().rpc('capture_gateway', { payment: p.id, gateway_payment: pid, order_id: p.gateway_order_id, amount: Number(pay.amount), fee, tax }));
    if (!error || !transient.has(error.code ?? '')) break;
  }
  return error ? 'unknown' : String(done);
}

// ---- Webhook -------------------------------------------------------------------------------------------------------
async function webhook(req: Request): Promise<Response> {
  if (!WEBHOOK_SECRET) return reply(503, { error: 'Webhook secret not set' });
  const raw = await req.text();   // the signature is over the raw body: check before parsing
  const sig = req.headers.get('x-razorpay-signature') ?? '';
  if (!/^[0-9a-f]{64}$/.test(sig) || !sameText(await hmacHex(WEBHOOK_SECRET, raw), sig)) return reply(400, { error: 'Bad signature' });
  let ev: { event?: string; payload?: Record<string, { entity?: Record<string, unknown> }> };
  try { ev = JSON.parse(raw); } catch { return reply(400, { error: 'Bad body' }); }
  const event = ev.event ?? '';
  if (event === 'payment.captured' || event === 'payment.authorized' || event === 'order.paid') {
    const pay = ev.payload?.payment?.entity ?? {};
    const pid = String(pay.id ?? ''), oid = String(pay.order_id ?? '');
    if (!PAY_ID.test(pid) || !ORDER_ID.test(oid)) return reply(200, { ignored: 'no payment' });
    const { data: p, error } = await pays().from('payments').select('id, gateway_order_id, amount_paise, status, gateway').eq('gateway_order_id', oid).maybeSingle();
    if (error) return reply(500, { error: 'Try again' });
    if (!p || p.gateway !== 'razorpay') return reply(200, { ignored: 'not a QAPDA order' });
    const r = await settle(p as Row, pid);
    return r === 'unknown' ? reply(500, { error: 'Try again' }) : reply(200, { result: r });
  }
  if (event === 'refund.processed' || event === 'refund.failed') {
    const f = ev.payload?.refund?.entity ?? {};
    const id = String((f.notes as Record<string, unknown> | undefined)?.qapda_refund ?? ''), rid = String(f.id ?? '');
    if (!UUID.test(id) || !/^rfnd_[A-Za-z0-9]{6,40}$/.test(rid)) return reply(200, { ignored: 'not a QAPDA refund' });
    const { error } = await pays().rpc('refund_result', { refund: id, gateway_refund: rid, result: event === 'refund.processed' ? 'processed' : 'failed', err: event });
    return error ? reply(500, { error: 'Try again' }) : reply(200, { ok: true });
  }
  return reply(200, { ignored: event });
}

// ---- Sweep (every 15 minutes) ------------------------------------------------------------------------------------------
async function sendRefund(f: { id: string; gateway_payment_id: string; amount_paise: number }): Promise<string> {
  if (!PAY_ID.test(f.gateway_payment_id)) { await pays().rpc('refund_result', { refund: f.id, gateway_refund: null, result: 'failed', err: 'Bad Razorpay payment id' }); return 'failed'; }
  const status = (s: string) => (s === 'processed' ? 'processed' : s === 'failed' ? 'failed' : 'sent');
  // Never refund twice: if an earlier attempt reached Razorpay, record that one instead of sending again.
  const list = await rzpJson(`/payments/${f.gateway_payment_id}/refunds?count=100`);
  if (!list.ok || !Array.isArray(list.body?.items)) return 'unknown';   // stays 'sending'; looked up again on the next run (X1)
  const earlier = (list.body.items as { id: string; status: string; notes?: Record<string, unknown> }[]).find((x) => x?.notes?.qapda_refund === f.id);
  if (earlier) { await pays().rpc('refund_result', { refund: f.id, gateway_refund: earlier.id, result: status(earlier.status) }); return status(earlier.status); }
  const sent = await rzpJson(`/payments/${f.gateway_payment_id}/refund`, { method: 'POST',
    body: JSON.stringify({ amount: f.amount_paise, speed: 'normal', receipt: f.id.slice(0, 40), notes: { qapda_refund: f.id } }) });
  if (sent.ok && sent.body?.id) { await pays().rpc('refund_result', { refund: f.id, gateway_refund: sent.body.id, result: status(sent.body.status) }); return status(sent.body.status); }
  if (sent.body?.error) {   // Razorpay answered with a refusal: record it; it is retried later, at most 5 times
    await pays().rpc('refund_result', { refund: f.id, gateway_refund: null, result: 'failed', err: String(sent.body.error.description ?? 'Refused') });
    return 'failed';
  }
  return 'unknown';         // no answer: stays 'sending' and is looked up before any resend
}

async function sweep(): Promise<Response> {
  const out = { payments: {} as Record<string, number>, refunds: {} as Record<string, number> };
  const count = (o: Record<string, number>, k: string) => { o[k] = (o[k] ?? 0) + 1; };
  // Stop starting new Razorpay calls after 100 s, well inside the Edge Function's limit (review of 0069, V2). Work not
  // reached waits for the next run: a claimed refund is looked up at Razorpay before any resend, a payment is asked again.
  const deadline = Date.now() + 100_000, late = () => Date.now() > deadline;
  // Money going back first, so a busy run never starves refunds (V2).
  const { data: due } = await pays().rpc('refunds_to_send', { max_rows: 20 });
  for (const f of (due ?? []) as { id: string; gateway_payment_id: string; amount_paise: number }[]) {
    if (late()) { count(out.refunds, 'deferred'); continue; }
    count(out.refunds, await sendRefund(f));
  }
  // Refunds Razorpay accepted but has not finished: ask again (so nothing depends on the webhook alone).
  const { data: sent } = late() ? { data: [] } : await pays().from('refunds').select('id, gateway_refund_id').eq('status', 'sent')
    .lt('updated_at', new Date(Date.now() - 5 * 60_000).toISOString()).order('updated_at').limit(20);
  for (const f of (sent ?? []) as { id: string; gateway_refund_id: string }[]) {
    if (late()) break;
    if (!/^rfnd_[A-Za-z0-9]{6,40}$/.test(f.gateway_refund_id ?? '')) continue;
    const r = await rzpJson(`/refunds/${f.gateway_refund_id}`);
    if (!r.ok || !r.body?.status) { count(out.refunds, 'unknown'); continue; }
    if (r.body.status === 'processed' || r.body.status === 'failed') {
      const { error } = await pays().rpc('refund_result', { refund: f.id, gateway_refund: f.gateway_refund_id, result: r.body.status });
      count(out.refunds, error ? 'unknown' : r.body.status);
    } else {   // touch it so the next run asks about the next 20 (normal refunds take days)
      await pays().rpc('refund_result', { refund: f.id, gateway_refund: f.gateway_refund_id, result: 'sent' });
      count(out.refunds, 'still_pending');
    }
  }
  // Payments a list handed out but the run did not reach are handed back, so they come first next run (W1).
  const notAsked: string[] = [];
  const { data: open } = late() ? { data: [] } : await pays().rpc('open_gateway_payments');
  const openRows = (open ?? []) as Row[];
  for (const [i, p] of openRows.entries()) {
    if (late()) { notAsked.push(...openRows.slice(i).map((q) => q.id)); break; }
    const r = await rzpJson(`/orders/${p.gateway_order_id}/payments`);
    if (!r.ok) { count(out.payments, 'unknown'); continue; }
    const items = ((r.body?.items ?? []) as Pay[]).filter((x) => PAY_ID.test(x?.id ?? ''));
    // Every captured payment is recorded or listed (V3: the first may already be listed); an authorised one is
    // captured only when none was captured, so QAPDA never takes a second payment itself.
    const captured = items.filter((x) => x.status === 'captured');
    const tryThese = captured.length ? captured : items.filter((x) => x.status === 'authorized').slice(0, 1);
    if (!tryThese.length) { count(out.payments, 'not_paid'); continue; }
    for (const x of tryThese) count(out.payments, await settle({ ...p, status: 'created' }, x.id));
  }
  // Closed or paid payments: any other money Razorpay took on their orders is listed and refunded (0070/0071, U8).
  const { data: closed } = late() ? { data: [] } : await pays().rpc('closed_gateway_payments');
  const closedRows = (closed ?? []) as (Row & { gateway_payment_id: string | null })[];
  for (const [i, p] of closedRows.entries()) {
    if (late()) { notAsked.push(...closedRows.slice(i).map((q) => q.id)); break; }
    const r = await rzpJson(`/orders/${p.gateway_order_id}/payments`);
    if (!r.ok) { count(out.payments, 'unknown'); notAsked.push(p.id); continue; }   // not answered: keep its place (W1)
    for (const x of (r.body?.items ?? []) as Pay[]) {
      if (x.status !== 'captured' || !PAY_ID.test(x.id) || x.id === p.gateway_payment_id) continue;
      count(out.payments, 'late_' + await settle(p, x.id));
    }
  }
  if (notAsked.length) {
    const { error } = await pays().rpc('gateway_not_checked', { ids: notAsked });
    out.payments[error ? 'not_reached_unknown' : 'not_reached'] = notAsked.length;
  }
  return reply(200, out);
}

// ---- Router ------------------------------------------------------------------------------------------------------------
Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply(405, { error: 'POST only' });
  const problem = keysProblem();
  if (problem) return reply(503, { error: problem });
  if (req.headers.get('x-razorpay-signature') !== null) return webhook(req);
  const sweepHeader = req.headers.get('x-qapda-sweep');
  if (sweepHeader !== null) {
    if (!SWEEP_SECRET || !sameText(sweepHeader, SWEEP_SECRET)) return reply(401, { error: 'Not allowed' });
    return sweep();
  }

  // Who is asking: the logged-in user (the person who started the payment).
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
  const { data: who } = await admin.auth.getUser(token);
  if (!who?.user) return reply(401, { error: 'Log in again' });
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return reply(400, { error: 'Bad request' }); }
  const str = (k: string) => (typeof body?.[k] === 'string' ? (body[k] as string) : '');
  if (!UUID.test(str('payment'))) return reply(404, { error: 'Payment not found' });
  const { data: p } = await pays().from('payments').select('*').eq('id', str('payment')).maybeSingle();
  if (!p || p.created_by !== who.user.id) return reply(404, { error: 'Payment not found' });
  if (p.gateway !== 'razorpay') return reply(409, { error: 'This payment is not a Razorpay payment' });

  if (body.action === 'order') {
    if (p.status !== 'created') return reply(409, { error: `This payment is already ${p.status}` });
    let orderId: string = p.gateway_order_id;
    if (orderId.startsWith('order_pending_')) {
      const r = await rzp('/orders', { method: 'POST', body: JSON.stringify({ amount: p.amount_paise, currency: 'INR', receipt: String(p.id).slice(0, 40),
        notes: { qapda_payment: p.id, purpose: p.purpose } }) });
      const o = await r.json();
      if (!r.ok || !o.id) return reply(502, { error: 'Razorpay did not create the order', detail: o?.error?.description ?? null });
      const { error } = await pays().rpc('attach_order', { payment: p.id, order_id: o.id });
      if (error) return reply(409, { error: error.message });
      orderId = o.id;
    }
    return reply(200, { key_id: KEY_ID, order_id: orderId, amount: p.amount_paise, currency: 'INR' });
  }

  if (body.action === 'verify') {
    const oid = str('razorpay_order_id'), pid = str('razorpay_payment_id'), sig = str('razorpay_signature');
    if (oid !== p.gateway_order_id || !PAY_ID.test(pid) || !/^[0-9a-f]{64}$/.test(sig))
      return reply(400, { error: 'This payment answer is not for this order' });
    if (!sameText(await hmacHex(KEY_SECRET, `${oid}|${pid}`), sig)) return reply(400, { error: 'Payment signature does not match' });
    const r = await settle(p as Row, pid);
    if (r === 'captured' || r === 'already') return reply(200, { ok: true });
    if (r === 'unmatched') return reply(409, { error: 'This payment was already closed or paid. Your money will be refunded in full automatically — do not pay again.' });
    if (r === 'released') return reply(409, { error: `This payment is already ${p.status} — your money was not taken and will be released by your bank` });
    if (r === 'mismatch') return reply(400, { error: 'Payment does not match the order' });
    if (r === 'pending') return reply(402, { error: 'Payment is not complete' });
    return reply(503, { error: NOT_RECORDED });
  }
  return reply(400, { error: 'Unknown action' });
});
