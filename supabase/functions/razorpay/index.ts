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
function sameText(a: string, b: string) { if (a.length !== b.length) return false; let d = 0; for (let i = 0; i < a.length; i++) d |= a.charCodeAt(i) ^ b.charCodeAt(i); return d === 0; }

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply(405, { error: 'POST only' });
  if (!KEY_ID || !KEY_SECRET) return reply(503, { error: 'Razorpay is not connected yet' });
  // Who is asking: the logged-in user (the person who started the payment).
  const token = (req.headers.get('Authorization') ?? '').replace(/^Bearer /, '');
  const { data: who } = await admin.auth.getUser(token);
  if (!who?.user) return reply(401, { error: 'Log in again' });
  let body: Record<string, string>;
  try { body = await req.json(); } catch { return reply(400, { error: 'Bad request' }); }
  const { data: p } = await admin.schema('payments').from('payments').select('*').eq('id', body.payment ?? '').maybeSingle();
  if (!p || p.created_by !== who.user.id) return reply(404, { error: 'Payment not found' });
  if (p.gateway !== 'razorpay') return reply(409, { error: 'This payment is not a Razorpay payment' });
  if (p.status !== 'created') return reply(409, { error: `This payment is already ${p.status}` });

  if (body.action === 'order') {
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
    const { razorpay_order_id: oid, razorpay_payment_id: pid, razorpay_signature: sig } = body;
    if (!oid || !pid || !sig || oid !== p.gateway_order_id) return reply(400, { error: 'This payment answer is not for this order' });
    if (!sameText(await hmacHex(KEY_SECRET, `${oid}|${pid}`), sig)) return reply(400, { error: 'Payment signature does not match' });
    // Ask Razorpay itself: right order, right amount, and captured (capture it if only authorised).
    let pay = await (await rzp(`/payments/${pid}`)).json();
    if (pay?.order_id !== oid || Number(pay?.amount) !== Number(p.amount_paise) || pay?.currency !== 'INR') return reply(400, { error: 'Payment does not match the order' });
    if (pay.status === 'authorized') {
      const c = await rzp(`/payments/${pid}/capture`, { method: 'POST', body: JSON.stringify({ amount: p.amount_paise, currency: 'INR' }) });
      pay = await c.json();
    }
    if (pay?.status !== 'captured') return reply(402, { error: `Payment is ${pay?.status ?? 'not complete'}` });
    const { error } = await admin.schema('payments').rpc('capture', { payment: p.id, gateway_payment: pid });
    if (error) return reply(409, { error: error.message });
    return reply(200, { ok: true });
  }
  return reply(400, { error: 'Unknown action' });
});
