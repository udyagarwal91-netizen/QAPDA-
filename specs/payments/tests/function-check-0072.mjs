// Check for the money review of 0072 (X1). Plain English: when QAPDA asks Razorpay "was this refund already sent?" and the
// answer is cut off (15 s timeout), garbled or has no list in it, the refund is NOT sent again; it waits for the next run.
// Runs the real supabase/functions/razorpay/index.ts with Razorpay and the database stubbed (nothing is called).
// Run: node specs/payments/tests/function-check-0072.mjs   (exit 0 = all ok)
import fs from 'node:fs'; import os from 'node:os'; import path from 'node:path'; import { createRequire } from 'node:module'; import { fileURLToPath, pathToFileURL } from 'node:url';
const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../..');
const src = process.argv[2] ?? path.join(repo, 'supabase/functions/razorpay/index.ts');
const ts = createRequire(path.join(repo, 'package.json'))('typescript');
let code = fs.readFileSync(src, 'utf8').replace(/^import \{ createClient \}.*$/m, 'const createClient = globalThis.__createClient;');
code = code.replace(/Deno\.serve\(/, 'globalThis.__serve = (');
code += '\nglobalThis.__sendRefund = sendRefund; globalThis.__sweep = sweep;\n';
const js = ts.transpileModule(code, { compilerOptions: { target: 99, module: 99 } }).outputText;
const rpcs = []; let posts = 0; let scenario;
globalThis.Deno = { env: { get: (k) => ({ RAZORPAY_KEY_ID: 'rzp_test_x', RAZORPAY_KEY_SECRET: 's', SUPABASE_URL: 'http://x', SUPABASE_SERVICE_ROLE_KEY: 'k' })[k] } };
globalThis.__createClient = () => ({ schema: () => ({ rpc: async (n, a) => { rpcs.push([n, a]); return scenario.rpc?.(n, a) ?? { data: null, error: null }; },
  from: () => { const q = { select: () => q, eq: () => q, lt: () => q, order: () => q, limit: async () => ({ data: [] }) }; return q; } }), auth: {} });
globalThis.fetch = async (url, init) => {
  if (init?.method === 'POST' && url.endsWith('/refund')) { posts++; return new Response(JSON.stringify({ id: 'rfnd_NEW0001', status: 'pending' })); }
  return scenario.get(url);
};
const tmp = path.join(fs.mkdtempSync(path.join(os.tmpdir(), 'qapda-rzp-')), 'mod.mjs'); fs.writeFileSync(tmp, js); await import(pathToFileURL(tmp).href);
const f = { id: '11111111-1111-1111-1111-111111111111', gateway_payment_id: 'pay_ABCDEF123', amount_paise: 50000 };
const cut = () => new Response(new ReadableStream({ start(c) { c.enqueue(new TextEncoder().encode('{"items":[')); c.error(new DOMException('timed out', 'TimeoutError')); } }));
const cases = {
  'list body cut off by timeout': () => cut(),
  'list body not JSON': () => new Response('<html>502</html>', { status: 200 }),
  'list without items': () => new Response('{"entity":"collection"}'),
};
let bad = 0;
for (const [name, get] of Object.entries(cases)) {
  posts = 0; rpcs.length = 0; scenario = { get };
  const r = await globalThis.__sendRefund(f);
  const ok = posts === 0 && r === 'unknown';
  if (!ok) bad++;
  console.log(`${ok ? 'ok  ' : 'FAIL'} ${name}: result=${r}, refund POSTs=${posts}`);
}
// The earlier refund is found and recorded, never resent.
posts = 0; rpcs.length = 0; scenario = { get: () => new Response(JSON.stringify({ items: [{ id: 'rfnd_OLD0001', status: 'processed', notes: { qapda_refund: f.id } }] })) };
let r = await globalThis.__sendRefund(f);
console.log(`${posts === 0 && r === 'processed' ? 'ok  ' : (bad++, 'FAIL')} earlier refund found: result=${r}, POSTs=${posts}`);
// A readable empty list still sends once.
posts = 0; scenario = { get: () => new Response('{"items":[]}') };
r = await globalThis.__sendRefund(f);
console.log(`${posts === 1 && r === 'sent' ? 'ok  ' : (bad++, 'FAIL')} no earlier refund: sends once (result=${r}, POSTs=${posts})`);
// Closed sweep: an order look-up whose body was cut off is handed back.
rpcs.length = 0; scenario = { get: () => cut(), rpc: (n) => n === 'closed_gateway_payments' ? { data: [{ id: 'c1', gateway_order_id: 'order_AAAAAA1', amount_paise: 1, status: 'captured', gateway_payment_id: 'pay_AAAAAA1' }] } : { data: [], error: null } };
await globalThis.__sweep();
const back = rpcs.find(([n]) => n === 'gateway_not_checked');
console.log(`${back && back[1].ids.includes('c1') ? 'ok  ' : (bad++, 'FAIL')} closed look-up cut off: handed back`);
process.exit(bad ? 1 : 0);
