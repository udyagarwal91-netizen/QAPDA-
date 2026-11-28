// Public interface of core/payments (decision 0041). Opens Razorpay Checkout for a payment the database already started
// (payments.start) and hands Checkout's signed answer to the Razorpay server function, which checks it with Razorpay and
// records the money. Apps never hold a secret: only the public key id comes back from the server.

export interface FunctionsClient {
  functions: { invoke: (name: string, opts: { body: unknown }) => Promise<{ data: unknown; error: { message: string; context?: unknown } | null }> };
}
export interface CheckoutPrefill { name?: string; contact?: string; email?: string }
export type CheckoutResult = { ok: true } | { ok: false; reason: 'closed' | 'failed'; message: string };

const SCRIPT = 'https://checkout.razorpay.com/v1/checkout.js';
let loading: Promise<void> | null = null;
function loadScript(): Promise<void> {
  if (typeof window === 'undefined') return Promise.reject(new Error('Razorpay Checkout needs a browser'));
  if ((window as unknown as { Razorpay?: unknown }).Razorpay) return Promise.resolve();
  loading ??= new Promise((ok, fail) => {
    const s = document.createElement('script'); s.src = SCRIPT; s.async = true;
    s.onload = () => ok(); s.onerror = () => { loading = null; fail(new Error('Could not load Razorpay — check the internet')); };
    document.head.appendChild(s);
  });
  return loading;
}

async function call<T>(c: FunctionsClient, body: unknown): Promise<T> {
  const { data, error } = await c.functions.invoke('razorpay', { body });
  if (error) {
    let msg = error.message;
    try { const r = (error.context as Response | undefined); if (r && typeof r.json === 'function') { const j = await r.json(); if (j?.error) msg = j.error; } } catch { /* keep message */ }
    throw new Error(msg);
  }
  return data as T;
}

/** Pay a started payment through Razorpay. Resolves when the money is recorded, or when the customer closes / fails. */
export async function payWithRazorpay(c: FunctionsClient, paymentId: string, label: string, prefill: CheckoutPrefill = {}): Promise<CheckoutResult> {
  await loadScript();
  const o = await call<{ key_id: string; order_id: string; amount: number; currency: string }>(c, { action: 'order', payment: paymentId });
  return new Promise((resolve) => {
    const Rzp = (window as unknown as { Razorpay: new (opts: unknown) => { open: () => void; on: (e: string, f: (r: { error?: { description?: string } }) => void) => void } }).Razorpay;
    const rz = new Rzp({
      key: o.key_id, order_id: o.order_id, amount: o.amount, currency: o.currency, name: 'QAPDA', description: label, prefill,
      theme: { color: '#1d4ed8' },
      handler: (r: { razorpay_order_id: string; razorpay_payment_id: string; razorpay_signature: string }) => {
        void call<{ ok: true }>(c, { action: 'verify', payment: paymentId, ...r })
          .then(() => resolve({ ok: true }))
          .catch((e: Error) => resolve({ ok: false, reason: 'failed', message: e.message }));
      },
      modal: { ondismiss: () => resolve({ ok: false, reason: 'closed', message: 'Payment window closed. If money already left your account, do not pay again; check with QAPDA first' }) },
    });
    rz.on('payment.failed', (r) => resolve({ ok: false, reason: 'failed', message: r.error?.description ?? 'Payment failed' }));
    rz.open();
  });
}
