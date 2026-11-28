// Razorpay gateway (decision 0041). Runs on Supabase's servers; the key secret and the service key live only here, as
// function secrets (RAZORPAY_KEY_ID, RAZORPAY_KEY_SECRET; SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY are provided).
// Apps never hold a secret: they call this function with the user's login, open Razorpay Checkout with the order id it
// returns, then send Checkout's signed answer back here. Money is recorded only after the signature checks out AND
// Razorpay itself says the payment is captured for exactly the right amount — then payments.capture posts the ledger.
//
//   POST { action: 'order',  payment }                                   → { key_id, order_id, amount, currency }
//   POST { action: 'verify', payment, razorpay_order_id, razorpay_payment_id, razorpay_signature } → { ok: true }
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.45.4';

const KEY_ID = Deno.env.get('RAZORPAY_KEY_ID') ?? '';
const KEY_SECRET = Deno.env.get('RAZORPAY_KEY_SECRET') ?? '';
const admin = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
const cors = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type, x-client-info', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
const rzp = (path: string, init?: RequestInit) =>
  fetch(`https://api.razorpay.com/v1${path}`, { ...init, headers: { Authorization: 'Basic ' + btoa(`${KEY_ID}:${KEY_SECRET}`), 'Content-Type': 'application/json' } });

async function hmacHex(secret: string, text: string): Promise<string> {
  const k = await crypto.subtle.importKey('raw', new TextEncoder().encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', k, new TextEncoder().encode(text));
  return [...new Uint8Array(sig)].map((b) => b.toString(16).padStart(2, '0')).join('');
}
const NOT_RECORDED = 'Your payment reached Razorpay but QAPDA could not record it yet. Do not pay again; ask QAPDA to check this payment.';
function sameText(a: string, b: string) { if (a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0; }

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply(405, { error: 'POST only' });
  if (!KEY_ID || !KEY_SECRET) return reply(503, { error: 'Razorpay is not connected yet' });
  // Who is asking: the logged-in user (the person who started the payment).
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
  const { data: who } = await admin.auth.getUser(token);
  if (!who?.user) return reply(401, { error: 'Log in again' });
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return reply(400, { error: 'Bad request' }); }
  const str = (k: string) => (typeof body?.[k] === 'string' ? (body[k] as string) : '');
  if (!/^[0-9a-f-]{36}$/i.test(str('payment'))) return reply(404, { error: 'Payment not found' });
  const { data: p } = await admin.schema('payments').from('payments').select('*').eq('id', str('payment')).maybeSingle();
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
      const { error } = await admin.schema('payments').rpc('attach_order', { payment: p.id, order_id: o.id });
      if (error) return reply(409, { error: error.message });
      orderId = o.id;
    }
    return reply(200, { key_id: KEY_ID, order_id: orderId, amount: p.amount_paise, currency: 'INR' });
  }

  if (body.action === 'verify') {
    const oid = str('razorpay_order_id'), pid = str('razorpay_payment_id'), sig = str('razorpay_signature');
    if (oid !== p.gateway_order_id || !/^pay_[A-Za-z0-9]{6,40}$/.test(pid) || !/^[0-9a-f]{64}$/.test(sig))
      return reply(400, { error: 'This payment answer is not for this order' });
    if (!sameText(await hmacHex(KEY_SECRET, `${oid}|${pid}`), sig)) return reply(400, { error: 'Payment signature does not match' });
    // Ask Razorpay itself: right order, right amount, INR, and captured.
    const fetchPay = async () => { try { const r = await rzp(`/payments/${pid}`); return r.ok ? await r.json() : null; } catch { return null; } };
    let pay = await fetchPay();
    if (!pay) return reply(503, { error: NOT_RECORDED });   // Razorpay did not answer: the money may already be taken (T2)
    if (pay?.order_id !== oid || Number(pay?.amount) !== Number(p.amount_paise) || pay?.currency !== 'INR') return reply(400, { error: 'Payment does not match the order' });
    if (pay.status === 'authorized') {
      // Capture only while QAPDA's payment is still open; an uncaptured authorisation is released by Razorpay on its own.
      if (p.status !== 'created') return reply(409, { error: `This payment is already ${p.status} — your money was not taken and will be released by your bank` });
      await rzp(`/payments/${pid}/capture`, { method: 'POST', body: JSON.stringify({ amount: p.amount_paise, currency: 'INR' }) }).catch(() => null);
      pay = await fetchPay();   // read it back: a second verify running at the same time may have captured it first
      // Could not read it back: the capture may have gone through, so never say "not complete" (review of 0066, T2).
      if (!pay) return reply(503, { error: NOT_RECORDED });
    }
    if (pay?.status !== 'captured' || pay?.order_id !== oid || Number(pay?.amount) !== Number(p.amount_paise))
      return reply(402, { error: `Payment is ${pay?.status ?? 'not complete'}` });
    // Open-check and capture happen under one row lock in the database (0065). A closed or already-paid payment is listed
    // for QAPDA staff (payments.unmatched) instead of being forgotten.
    // Razorpay's own amount goes to the database, which checks it again against the payment (0066, S2). A lock clash with a
    // cancel at the same moment (0066, S1) is retried: once the cancel has committed, the retry lists the money for staff.
    // 57014 (statement timeout / cancel) is passed back by the database for a retry too (0066), so it is retried here (T1).
    const transient = new Set(['40P01', '40001', '55P03', '57014']);
    let done: unknown = null, error: { code?: string; message: string } | null = null;
    for (let attempt = 0; attempt < 4; attempt++) {
      if (attempt) await new Promise((r) => setTimeout(r, 150 * attempt));
      ({ data: done, error } = await admin.schema('payments').rpc('capture_gateway', { payment: p.id, gateway_payment: pid, order_id: oid, amount: Number(pay.amount) }));
      if (!error || !transient.has(error.code ?? '')) break;
    }
    // Razorpay holds the money by now. Any failure to record it (lock clash after all retries, network or database error)
    // tells the customer not to pay again, never a bare error the app would show as "failed" (review of 0066, T2).
    if (error) return reply(503, { error: NOT_RECORDED });
    if (done === 'unmatched') return reply(409, { error: 'This payment was already closed or paid. QAPDA has a record of the money you paid — do not pay again.' });
    return reply(200, { ok: true });
  }
  return reply(400, { error: 'Unknown action' });
});
