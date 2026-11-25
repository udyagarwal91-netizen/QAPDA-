'use client';
/**
 * The five-tab product editor (PRD 15.2), modelled on docs/reference/product-creation-admin.html:
 * Setup · Images · SKUs · Selling units · Buyer view, with a live side panel. Rate, MRP and stock are typed once per
 * child SKU; box size, value and availability are calculated (decision 0008: no pack discount).
 */
import { useMemo, useRef, useState } from 'react';
import {
  baseCode as makeBase, boxesAvailable, boxValueAtMrp, colourCodeFor, COLOUR_RULE_LABEL, DEFAULT_COLOURS, DEFAULT_SIZES, draftProblems,
  percentToBps, piecesPerBox, ruleText, rupeesTextToPaise, SIZE_RULE_LABEL, skuCode, tradeType,
  type CodeStyle, type Colour, type ColourRule, type CompetitorRef, type RuleDetail, type SizeRule, type SkuLine,
} from '@qapda/catalog';
import { DEFAULT_REFILL_MARGIN_BPS, formatINR, pctOf } from '@qapda/ledger';
import { browserSupabase } from '@qapda/supabase';
import { Badge, Button, Card, CardContent, Field, Input, Notice, Select, cn } from '@qapda/ui';

export interface Category { name: string; returnable: boolean; try_and_buy_allowed: boolean; note: string | null }
export interface EditorUnit { id?: string; name: string; code: string; colour_rule: ColourRule; size_rule: SizeRule; rule_detail: RuleDetail; pack_image: string | null }
export interface EditorImage { path: string; colour_tag: string }
export interface GridCell { code: string; mrp: string; rate: string; stock: string; status?: string; note?: string | null }
export interface EditorState {
  id?: string; status: string; name: string; code_style: CodeStyle; custom_base: string; brand_prefix: boolean; sub_brand: string;
  collection: string; tags: string[]; category: string; description: string; hsn: string; gst: string; try_and_buy: boolean;
  has_colours: boolean; sizes: string[]; colours: Colour[]; grid: Record<string, GridCell>; images: EditorImage[];
  units: EditorUnit[]; refs: CompetitorRef[];
}
export interface EditorOptions {
  orgId: string; brandName: string; categories: Category[]; collections: string[]; tags: string[]; subBrands: string[]; colours: Colour[];
  supabaseUrl: string; blockers: string[];
}

const TABS = ['Setup', 'Images', 'SKUs', 'Selling units', 'Buyer view'] as const;
const key = (colour: string | null, size: string) => `${colour ?? '-'}|${size}`;
const rupeesText = (p: number) => (p ? (p % 100 ? (p / 100).toFixed(2) : String(p / 100)) : '');
const chip = (on: boolean) => cn('inline-flex items-center gap-1.5 rounded-full border px-3 py-1.5 text-sm', on ? 'border-primary bg-accent font-medium text-accent-foreground' : 'border-border bg-card hover:bg-muted');

export function ProductEditor({ initial, options }: { initial: EditorState; options: EditorOptions }) {
  const [s, setS] = useState<EditorState>(initial);
  const [tab, setTab] = useState(0);
  const [colour, setColour] = useState<string | null>(initial.colours[0]?.name ?? null);
  const [sel, setSel] = useState(0);
  const [adding, setAdding] = useState<null | 'collection' | 'tag' | 'size' | 'colour' | 'sub_brand'>(null);
  const [newVal, setNewVal] = useState('');
  const [newHex, setNewHex] = useState('#c9ccc7');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'success' | 'danger' | 'warning'; text: string } | null>(null);
  const [blockers, setBlockers] = useState<string[]>(options.blockers);
  const set = (patch: Partial<EditorState>) => setS((x) => ({ ...x, ...patch }));

  const base = makeBase(s.name, s.code_style, s.custom_base, options.brandName, s.brand_prefix);
  const palette = useMemo(() => {
    const all = [...DEFAULT_COLOURS];
    for (const c of [...options.colours, ...s.colours]) if (!all.some((x) => x.name.toLowerCase() === c.name.toLowerCase())) all.push(c);
    return all;
  }, [options.colours, s.colours]);
  const sizesAll = useMemo(() => [...new Set([...DEFAULT_SIZES, ...s.sizes])], [s.sizes]);
  const colourList: Array<Colour | null> = s.has_colours ? s.colours : [null];
  const colourNames = s.colours.map((c) => c.name);

  // Child SKUs from the grid (colour × size).
  const skus = colourList.flatMap((c) => s.sizes.map((size) => {
    const cell = s.grid[key(c?.name ?? null, size)] ?? { code: '', mrp: '', rate: '', stock: '' };
    return {
      code: (cell.code || skuCode(base, c?.code ?? null, size)).toUpperCase(),
      colour: c?.name ?? null, size,
      mrp_paise: rupeesTextToPaise(cell.mrp) ?? 0, brand_rate_paise: rupeesTextToPaise(cell.rate) ?? 0,
      stock: /^\d+$/.test(cell.stock) ? Number(cell.stock) : 0, status: cell.status, note: cell.note,
    };
  }));
  const lines: SkuLine[] = skus;
  const unitCode = (u: EditorUnit) => (u.code || `${base}-${tradeType(u, s.has_colours).code}`).toUpperCase();
  const problems = draftProblems({
    name: s.name, base_code: base, category: s.category || null, hsn: s.hsn, gst_bps: percentToBps(s.gst) ?? 0, has_colours: s.has_colours,
    sizes: s.sizes, colours: s.colours, skus, units: s.units.map((u) => ({ ...u, code: unitCode(u) })), images: s.images,
  });
  const stockTotal = skus.reduce((a, k) => a + k.stock, 0);
  const category = options.categories.find((c) => c.name === s.category);
  const imgUrl = (path: string) => `${options.supabaseUrl}/storage/v1/object/public/product-images/${path}`;

  function setCell(c: string | null, size: string, patch: Partial<GridCell>) {
    setS((x) => {
      const k = key(c, size);
      const old = x.grid[k] ?? { code: '', mrp: '', rate: '', stock: '' };
      return { ...x, grid: { ...x.grid, [k]: { ...old, ...patch } } };
    });
  }

  function addNew() {
    const v = newVal.trim();
    if (v) {
      if (adding === 'collection') set({ collection: v });
      if (adding === 'sub_brand') set({ sub_brand: v });
      if (adding === 'tag' && !s.tags.includes(v)) set({ tags: [...s.tags, v] });
      if (adding === 'size') { const z = v.toUpperCase(); if (!s.sizes.includes(z)) set({ sizes: [...s.sizes, z] }); }
      if (adding === 'colour' && !s.colours.some((c) => c.name.toLowerCase() === v.toLowerCase())) {
        const known = palette.find((c) => c.name.toLowerCase() === v.toLowerCase());
        const c = known ?? { name: v, hex: newHex, code: colourCodeFor(v, palette.map((x) => x.code)) };
        set({ colours: [...s.colours, c] });
        if (!colour) setColour(c.name);
      }
    }
    setAdding(null);
    setNewVal('');
  }

  const AddRow = ({ kind, placeholder }: { kind: NonNullable<typeof adding>; placeholder: string }) => adding === kind ? (
    <div className="mt-2 flex flex-wrap items-center gap-2">
      <Input autoFocus className="h-9 max-w-60" placeholder={placeholder} value={newVal} onChange={(e) => setNewVal(e.target.value)}
        onKeyDown={(e) => { if (e.key === 'Enter') { e.preventDefault(); addNew(); } }} aria-label={placeholder} />
      {kind === 'colour' && <input type="color" value={newHex} onChange={(e) => setNewHex(e.target.value)} aria-label="Swatch" className="h-9 w-10" />}
      <Button size="sm" type="button" onClick={addNew}>Add</Button>
      <Button size="sm" type="button" variant="ghost" onClick={() => setAdding(null)}>Cancel</Button>
    </div>
  ) : null;
  const Plus = ({ kind, label }: { kind: NonNullable<typeof adding>; label: string }) => (
    <button type="button" className={chip(false)} onClick={() => { setAdding(kind); setNewVal(''); }} aria-label={label}>+</button>
  );

  async function upload(files: FileList | null, onDone: (path: string) => void) {
    if (!files?.length) return;
    setBusy(true); setMsg(null);
    try {
      const sb = browserSupabase();
      for (const f of Array.from(files)) {
        if (!/^image\/(jpeg|png|webp)$/.test(f.type)) throw new Error(`${f.name}: use JPG, PNG or WebP`);
        if (f.size > 10 * 1024 * 1024) throw new Error(`${f.name}: larger than 10 MB`);
        const path = `${options.orgId}/${s.id ?? 'new'}/${Date.now()}-${f.name.replace(/[^A-Za-z0-9._-]/g, '_')}`;
        const { error } = await sb.storage.from('product-images').upload(path, f, { contentType: f.type });
        if (error) throw new Error(`${f.name}: ${error.message}`);
        onDone(path);
      }
    } catch (e) {
      setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Upload failed' });
    } finally { setBusy(false); }
  }

  function payload() {
    return {
      ...(s.id ? { id: s.id } : {}), org_id: options.orgId, name: s.name.trim(), base_code: base, code_style: s.code_style,
      brand_prefix: s.brand_prefix, sub_brand: s.sub_brand, collection: s.collection, tags: s.tags, category: s.category || null,
      description: s.description, hsn: s.hsn.trim(), gst_bps: percentToBps(s.gst) ?? 0, try_and_buy: s.try_and_buy,
      has_colours: s.has_colours, sizes: s.sizes, colours: s.has_colours ? s.colours : [], competitor_refs: s.refs.filter((r) => r.brand.trim()),
      skus: skus.map(({ code, colour, size, mrp_paise, brand_rate_paise, stock }) => ({ code, colour, size, mrp_paise, brand_rate_paise, stock })),
      units: s.units.map((u, i) => ({
        ...(u.id ? { id: u.id } : {}), code: unitCode(u), name: u.name || tradeType(u, s.has_colours).name,
        colour_rule: s.has_colours ? u.colour_rule : 'none', size_rule: u.size_rule, rule_detail: u.rule_detail,
        pieces_per_box: piecesPerBox(u, s.has_colours, s.sizes, colourNames), pack_image: u.pack_image, position: i,
      })),
      images: s.images,
    };
  }

  async function save(): Promise<string | null> {
    if (problems.blocking.length) { setMsg({ tone: 'danger', text: problems.blocking[0]! }); return null; }
    setBusy(true); setMsg(null);
    try {
      const sb = browserSupabase();
      const { data, error } = await sb.schema('catalog').rpc('save_product', { prod: payload(), mode: 'replace' });
      if (error) throw new Error(error.message);
      const id = data as string;
      const b = await sb.schema('catalog').rpc('publish_blockers', { pid: id });
      setBlockers((b.data as string[]) ?? []);
      if (!s.id) { window.location.assign(`/products/${id}?saved=1`); return id; }
      // Reload saved state (MRP approval status may have changed).
      window.location.assign(`/products/${id}?saved=1`);
      return id;
    } catch (e) {
      setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Save failed' });
      return null;
    } finally { setBusy(false); }
  }

  async function setLive(live: boolean) {
    if (!s.id) return;
    setBusy(true); setMsg(null);
    try {
      const { error } = await browserSupabase().schema('catalog').rpc('set_product_live', { pid: s.id, live });
      if (error) throw new Error(error.message);
      window.location.assign(`/products/${s.id}?${live ? 'live' : 'unlisted'}=1`);
    } catch (e) {
      setMsg({ tone: 'danger', text: e instanceof Error ? e.message : 'Something went wrong' });
      setBusy(false);
    }
  }

  // ------------------------------------------------------------------ tabs
  const setup = (
    <div className="flex flex-col gap-5">
      <Card><CardContent className="grid gap-4 pt-5 sm:grid-cols-2">
        <Field label="Sub-brand" hint={`Under ${options.brandName}, e.g. Colin, Loria`}>
          <Select value={s.sub_brand} onChange={(e) => e.target.value === '+' ? setAdding('sub_brand') : set({ sub_brand: e.target.value })}>
            <option value="">{options.brandName}</option>
            {[...new Set([...options.subBrands, s.sub_brand].filter(Boolean))].map((b) => <option key={b}>{b}</option>)}
            <option value="+">+ Add a sub-brand</option>
          </Select>
        </Field>
        <Field label="Collection">
          <Select value={s.collection} onChange={(e) => e.target.value === '+' ? setAdding('collection') : set({ collection: e.target.value })}>
            <option value="">None</option>
            {[...new Set([...options.collections, s.collection].filter(Boolean))].map((c) => <option key={c}>{c}</option>)}
            <option value="+">+ Add a collection</option>
          </Select>
        </Field>
        <div className="sm:col-span-2"><AddRow kind="sub_brand" placeholder="New sub-brand" /><AddRow kind="collection" placeholder="New collection" /></div>
        <Field label="Category" hint={category ? category.note ?? undefined : 'Sets return rules (PRD 13.2) and margins'}>
          <Select value={s.category} onChange={(e) => set({ category: e.target.value })}>
            <option value="">Choose…</option>
            {options.categories.map((c) => <option key={c.name}>{c.name}</option>)}
          </Select>
        </Field>
        <div className="flex flex-col gap-1.5 text-sm">
          <span className="font-medium">Customer returns</span>
          {category ? (category.returnable
            ? <label className="flex items-center gap-2"><input type="checkbox" checked={s.try_and_buy} onChange={(e) => set({ try_and_buy: e.target.checked })} /> Offer Try and Buy at the door</label>
            : <Badge tone="warning">Non-returnable · no Try and Buy</Badge>) : <span className="text-muted-foreground">Choose a category</span>}
        </div>
        <div className="sm:col-span-2">
          <span className="text-sm font-medium">Tags</span>
          <div className="mt-1.5 flex flex-wrap gap-2">
            {[...new Set([...options.tags, ...s.tags])].map((t) => (
              <button type="button" key={t} aria-pressed={s.tags.includes(t)} className={chip(s.tags.includes(t))}
                onClick={() => set({ tags: s.tags.includes(t) ? s.tags.filter((x) => x !== t) : [...s.tags, t] })}>{t}</button>
            ))}
            <Plus kind="tag" label="Add a tag" />
          </div>
          <AddRow kind="tag" placeholder="New tag" />
        </div>
        <div className="sm:col-span-2"><Field label="Description"><Input value={s.description} onChange={(e) => set({ description: e.target.value })} placeholder="Soft cotton trunk with a comfortable waistband" /></Field></div>
      </CardContent></Card>

      <Card><CardContent className="flex flex-col gap-4 pt-5">
        <span className="text-sm font-medium">SKU codes are built from the product name</span>
        <div className="flex flex-wrap gap-2" role="group" aria-label="Code style">
          {(['initials', 'short', 'custom'] as CodeStyle[]).map((st) => (
            <button type="button" key={st} aria-pressed={s.code_style === st} className={chip(s.code_style === st)} onClick={() => set({ code_style: st })}>
              {st === 'initials' ? 'Initials' : st === 'short' ? 'Short words' : 'Custom code'}
            </button>
          ))}
        </div>
        {s.code_style === 'custom' && <Field label="Custom base code"><Input value={s.custom_base} onChange={(e) => set({ custom_base: e.target.value.toUpperCase() })} placeholder="CLN-TRK" /></Field>}
        <label className="flex items-start gap-2 text-sm">
          <input type="checkbox" className="mt-1" checked={s.brand_prefix} onChange={(e) => set({ brand_prefix: e.target.checked })} />
          <span>Start every code with the brand <span className="block text-muted-foreground">Useful if several brands share a warehouse.</span></span>
        </label>
        <div className="rounded-md bg-muted p-3 text-sm">
          <p className="text-muted-foreground">Every SKU will look like this</p>
          <p className="font-mono font-semibold">{skus[0]?.code ?? skuCode(base, s.has_colours ? 'WHT' : null, 'M')}</p>
        </div>
      </CardContent></Card>

      <Card><CardContent className="flex flex-col gap-4 pt-5">
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <p className="text-sm font-medium">Does this style come in colours?</p>
            <p className="text-sm text-muted-foreground">{s.has_colours ? 'SKU is name, colour and size.' : 'SKU is name and size only.'}</p>
          </div>
          <div className="flex gap-2">
            <button type="button" className={chip(s.has_colours)} aria-pressed={s.has_colours} onClick={() => set({ has_colours: true })}>Yes</button>
            <button type="button" className={chip(!s.has_colours)} aria-pressed={!s.has_colours} onClick={() => set({ has_colours: false })}>No</button>
          </div>
        </div>
        <div>
          <span className="text-sm font-medium">Sizes carried</span>
          <div className="mt-1.5 flex flex-wrap gap-2">
            {sizesAll.map((z) => (
              <button type="button" key={z} aria-pressed={s.sizes.includes(z)} className={chip(s.sizes.includes(z))}
                onClick={() => set({ sizes: s.sizes.includes(z) ? s.sizes.filter((x) => x !== z) : sizesAll.filter((x) => s.sizes.includes(x) || x === z) })}>{z}</button>
            ))}
            <Plus kind="size" label="Add a size" />
          </div>
          <AddRow kind="size" placeholder="Free Size, 6XL, 85 cm" />
        </div>
        {s.has_colours && (
          <div>
            <span className="text-sm font-medium">Colours carried</span>
            <div className="mt-1.5 flex flex-wrap gap-2">
              {palette.map((c) => {
                const on = s.colours.some((x) => x.name === c.name);
                return (
                  <button type="button" key={c.name} aria-pressed={on} className={chip(on)}
                    onClick={() => { set({ colours: on ? s.colours.filter((x) => x.name !== c.name) : [...s.colours, c] }); if (!on && !colour) setColour(c.name); }}>
                    <span className="size-3.5 rounded-full border border-border" style={{ background: c.hex }} />{c.name} <span className="font-mono text-xs text-muted-foreground">{c.code}</span>
                  </button>
                );
              })}
              <Plus kind="colour" label="Add a colour" />
            </div>
            <AddRow kind="colour" placeholder="Colour name" />
          </div>
        )}
      </CardContent></Card>

      <Card><CardContent className="grid gap-4 pt-5 sm:grid-cols-2">
        <Field label="HSN code" hint="4 to 8 digits"><Input inputMode="numeric" value={s.hsn} onChange={(e) => set({ hsn: e.target.value.replace(/\D/g, '') })} /></Field>
        <Field label="GST %"><Input inputMode="decimal" value={s.gst} onChange={(e) => set({ gst: e.target.value })} /></Field>
        <p className="text-sm text-muted-foreground sm:col-span-2">Both sit on the product, not the SKU. Every invoice line takes them from here.</p>
      </CardContent></Card>
    </div>
  );

  const fileRef = useRef<HTMLInputElement>(null);
  const missingImg = s.has_colours ? s.colours.filter((c) => !s.images.some((i) => i.colour_tag === c.name)).map((c) => c.name) : [];
  const images = (
    <Card><CardContent className="flex flex-col gap-4 pt-5">
      <button type="button" onClick={() => fileRef.current?.click()} disabled={busy}
        className="rounded-lg border-2 border-dashed border-border p-8 text-center hover:bg-muted"
        onDragOver={(e) => e.preventDefault()}
        onDrop={(e) => { e.preventDefault(); void upload(e.dataTransfer.files, (path) => setS((x) => ({ ...x, images: [...x.images, { path, colour_tag: 'All' }] }))); }}>
        <span className="block font-medium">Drop product images here</span>
        <span className="text-sm text-muted-foreground">or click to choose · JPG, PNG or WebP, square, 1000 px and above, up to 10 MB</span>
      </button>
      <input ref={fileRef} type="file" accept="image/jpeg,image/png,image/webp" multiple hidden aria-label="Choose product images"
        onChange={(e) => void upload(e.target.files, (path) => setS((x) => ({ ...x, images: [...x.images, { path, colour_tag: 'All' }] })))} />
      <p className="text-sm text-muted-foreground">Tag each image to a colour so a buyer sees the shade they pick. The first image is the primary and covers anything untagged.</p>
      {s.images.length ? (
        <div className="grid grid-cols-2 gap-3 sm:grid-cols-4">
          {s.images.map((im, i) => (
            <div key={im.path} className="flex flex-col gap-1.5">
              <div className="relative">
                <img src={imgUrl(im.path)} alt={`Product image ${i + 1}`} className="aspect-square w-full rounded-md object-cover" />
                <button type="button" aria-label={`Remove image ${i + 1}`} className="absolute top-1 right-1 rounded-full bg-card px-2 text-sm shadow"
                  onClick={() => set({ images: s.images.filter((_, j) => j !== i) })}>×</button>
              </div>
              <Select aria-label={`Colour for image ${i + 1}`} className="h-9 text-sm" value={im.colour_tag}
                onChange={(e) => set({ images: s.images.map((x, j) => (j === i ? { ...x, colour_tag: e.target.value } : x)) })}>
                {['All', ...colourNames].map((t) => <option key={t}>{t}</option>)}
              </Select>
              {i === 0 ? <span className="text-xs text-muted-foreground">Primary image</span>
                : <button type="button" className="text-left text-xs underline" onClick={() => set({ images: [im, ...s.images.filter((_, j) => j !== i)] })}>Make primary</button>}
            </div>
          ))}
        </div>
      ) : <p className="text-sm text-muted-foreground">No images yet. A pack without a photograph does not sell on a phone.</p>}
      {missingImg.length > 0 && s.images.length > 0 && <Notice tone="warning">No image tagged for {missingImg.join(', ')}. Those colours fall back to the primary image.</Notice>}
    </CardContent></Card>
  );

  const [bandFrom, setBandFrom] = useState('2XL');
  const [bandAdd, setBandAdd] = useState('12');
  const shownColour = s.has_colours ? (colourNames.includes(colour ?? '') ? colour : colourNames[0] ?? null) : null;
  const shown = skus.filter((k) => k.colour === shownColour);
  const skuTab = (
    <div className="flex flex-col gap-5">
      <Card><CardContent className="flex flex-col gap-4 pt-5">
        {s.has_colours && (
          <div className="flex flex-wrap gap-2" role="group" aria-label="Editing colour">
            {s.colours.map((c) => (
              <button type="button" key={c.name} aria-pressed={c.name === shownColour} className={chip(c.name === shownColour)} onClick={() => setColour(c.name)}>
                <span className="size-3.5 rounded-full border border-border" style={{ background: c.hex }} />{c.name}
              </button>
            ))}
          </div>
        )}
        {s.sizes.length === 0 ? <p className="text-sm text-muted-foreground">Choose sizes on the Setup tab.</p> : (
          <div className="overflow-x-auto">
            <table className="w-full min-w-[52rem] text-sm">
              <thead className="text-left text-muted-foreground">
                <tr><th className="py-1 pr-2 font-medium">Size</th><th className="py-1 pr-2 font-medium">SKU code</th><th className="py-1 pr-2 font-medium">MRP ₹</th><th className="py-1 pr-2 font-medium">Your rate ₹</th><th className="py-1 pr-2 font-medium">Stock</th><th className="py-1 font-medium">MRP status</th></tr>
              </thead>
              <tbody>
                {shown.map((k) => {
                  const cell = s.grid[key(k.colour, k.size)] ?? { code: '', mrp: '', rate: '', stock: '' };
                  const dup = skus.filter((x) => x.code === k.code).length > 1;
                  const over = k.mrp_paise > 0 && k.brand_rate_paise * 2 > k.mrp_paise;
                  return (
                    <tr key={k.size} className="border-t border-border align-top">
                      <td className="py-2 pr-2 font-medium">{k.size}</td>
                      <td className="min-w-56 py-2 pr-2">
                        <Input className={cn('h-9 font-mono text-sm', dup && 'border-danger')} value={cell.code} placeholder={skuCode(base, s.colours.find((c) => c.name === k.colour)?.code ?? null, k.size)}
                          aria-label={`SKU code ${k.size}`} onChange={(e) => setCell(k.colour, k.size, { code: e.target.value.toUpperCase() })} />
                        {dup && <span className="text-xs text-danger">Duplicate code</span>}
                      </td>
                      <td className="py-2 pr-2"><Input className="h-9" inputMode="decimal" value={cell.mrp} aria-label={`MRP ${k.size}`} onChange={(e) => setCell(k.colour, k.size, { mrp: e.target.value })} /></td>
                      <td className="py-2 pr-2">
                        <Input className={cn('h-9', over && 'border-danger')} inputMode="decimal" value={cell.rate} aria-label={`Rate ${k.size}`} onChange={(e) => setCell(k.colour, k.size, { rate: e.target.value })} />
                        {over && <span className="text-xs text-danger">Max {formatINR(Math.floor(k.mrp_paise / 2))} (50% of MRP)</span>}
                      </td>
                      <td className="py-2 pr-2"><Input className="h-9" inputMode="numeric" value={cell.stock} aria-label={`Stock ${k.size}`} onChange={(e) => setCell(k.colour, k.size, { stock: e.target.value.replace(/\D/g, '') })} /></td>
                      <td className="py-2">
                        {k.status === 'approved' ? <Badge tone="success">Approved</Badge> : k.status === 'rejected' ? <Badge tone="danger">Rejected</Badge> : k.status ? <Badge tone="warning">Awaiting QAPDA</Badge> : <Badge>New</Badge>}
                        {k.note && <span className="mt-1 block text-xs text-muted-foreground">QAPDA: {k.note}</span>}
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
        <div className="flex flex-wrap items-center gap-2 border-t border-border pt-4 text-sm">
          <span className="font-medium">Size band uplift:</span>
          <Select aria-label="Uplift from size" className="h-9 w-24" value={bandFrom} onChange={(e) => setBandFrom(e.target.value)}>{s.sizes.map((z) => <option key={z}>{z}</option>)}</Select>
          <span>and above, add ₹</span>
          <Input aria-label="Uplift amount" className="h-9 w-20" inputMode="decimal" value={bandAdd} onChange={(e) => setBandAdd(e.target.value)} />
          <span>to MRP and rate</span>
          <Button size="sm" variant="outline" type="button" onClick={() => {
            const add = rupeesTextToPaise(bandAdd) ?? 0; const from = s.sizes.indexOf(bandFrom); if (from < 0) return;
            setS((x) => { const grid = { ...x.grid };
              for (const c of colourList) for (const [j, z] of x.sizes.entries()) if (j >= from) {
                const g = grid[key(c?.name ?? null, z)] ?? { code: '', mrp: '', rate: '', stock: '' };
                const mrp = rupeesTextToPaise(g.mrp); const rate = rupeesTextToPaise(g.rate);
                grid[key(c?.name ?? null, z)] = { ...g, mrp: mrp ? rupeesText(mrp + add) : g.mrp, rate: rate ? rupeesText(rate + add) : g.rate };
              } return { ...x, grid }; });
          }}>Apply uplift</Button>
          {s.has_colours && shownColour && <Button size="sm" variant="outline" type="button" onClick={() => setS((x) => {
            const grid = { ...x.grid };
            for (const c of x.colours) if (c.name !== shownColour) for (const z of x.sizes) {
              const from = grid[key(shownColour, z)] ?? { code: '', mrp: '', rate: '', stock: '' };
              const g = grid[key(c.name, z)] ?? { code: '', mrp: '', rate: '', stock: '' };
              grid[key(c.name, z)] = { ...g, mrp: from.mrp, rate: from.rate };
            } return { ...x, grid }; })}>Copy {shownColour} MRP and rates to all colours</Button>}
        </div>
      </CardContent></Card>
      <div className="grid gap-3 sm:grid-cols-2">
        <Card><CardContent className="pt-5"><p className="text-sm text-muted-foreground">Stock on hand</p><p className="text-xl font-semibold">{stockTotal.toLocaleString('en-IN')} pcs</p></CardContent></Card>
        <Card><CardContent className="pt-5"><p className="text-sm text-muted-foreground">Stock value at MRP</p><p className="text-xl font-semibold">{formatINR(skus.reduce((a, k) => a + k.stock * k.mrp_paise, 0))}</p></CardContent></Card>
      </div>
      <Card><CardContent className="flex flex-col gap-3 pt-5">
        <p className="text-sm font-medium">Competitor prices (for QAPDA’s MRP check, PRD 14.1)</p>
        {s.refs.map((r, i) => (
          <div key={i} className="grid gap-2 sm:grid-cols-[1fr_1fr_8rem_auto]">
            <Input aria-label={`Competitor brand ${i + 1}`} placeholder="Brand, e.g. Jockey" value={r.brand} onChange={(e) => set({ refs: s.refs.map((x, j) => (j === i ? { ...x, brand: e.target.value } : x)) })} />
            <Input aria-label={`Competitor product ${i + 1}`} placeholder="Product" value={r.product ?? ''} onChange={(e) => set({ refs: s.refs.map((x, j) => (j === i ? { ...x, product: e.target.value } : x)) })} />
            <Input aria-label={`Competitor MRP ${i + 1}`} placeholder="MRP ₹" inputMode="decimal" value={r.mrp_paise ? rupeesText(r.mrp_paise) : ''}
              onChange={(e) => { const p = rupeesTextToPaise(e.target.value); set({ refs: s.refs.map((x, j) => (j === i ? { ...x, ...(p ? { mrp_paise: p } : { mrp_paise: undefined }) } : x)) }); }} />
            <Button size="sm" variant="ghost" type="button" onClick={() => set({ refs: s.refs.filter((_, j) => j !== i) })}>Remove</Button>
          </div>
        ))}
        <div><Button size="sm" variant="outline" type="button" onClick={() => set({ refs: [...s.refs, { brand: '' }] })}>Add a competitor price</Button></div>
        <p className="text-xs text-muted-foreground">QAPDA sets the final MRP after this check. A new or changed MRP waits for QAPDA before the product can go live.</p>
      </CardContent></Card>
    </div>
  );

  const unit = s.units[sel];
  const setUnit = (patch: Partial<EditorUnit>) => set({ units: s.units.map((u, i) => (i === sel ? { ...u, ...patch } : u)) });
  const setDetail = (patch: Partial<RuleDetail>) => unit && setUnit({ rule_detail: { ...unit.rule_detail, ...patch } });
  const unitsTab = (
    <div className="flex flex-col gap-5">
      <div className="grid gap-3 sm:grid-cols-2">
        {s.units.map((u, i) => (
          <button type="button" key={i} onClick={() => setSel(i)} aria-current={i === sel}
            className={cn('flex gap-3 rounded-lg border bg-card p-3 text-left', i === sel ? 'border-primary' : 'border-border hover:bg-muted')}>
            {u.pack_image ? <img src={imgUrl(u.pack_image)} alt="" className="size-14 rounded object-cover" /> : <div className="size-14 rounded bg-muted" />}
            <div className="min-w-0 text-sm">
              <p className="font-medium">{u.name || tradeType(u, s.has_colours).name}</p>
              <p className="font-mono text-xs text-muted-foreground">{unitCode(u)}</p>
              <p className="text-xs text-muted-foreground">{ruleText(u, s.has_colours)}</p>
              <p className="mt-1">{piecesPerBox(u, s.has_colours, s.sizes, colourNames)} pcs · {formatINR(boxValueAtMrp(u, s.has_colours, lines, s.sizes, colourNames).paise)} at MRP ·{' '}
                <span className={boxesAvailable(u, s.has_colours, lines, colourNames) > 0 ? 'text-success' : 'text-danger'}>{boxesAvailable(u, s.has_colours, lines, colourNames)} available</span></p>
            </div>
          </button>
        ))}
        <button type="button" className="rounded-lg border-2 border-dashed border-border p-4 text-sm hover:bg-muted"
          onClick={() => { set({ units: [...s.units, { name: '', code: '', colour_rule: s.has_colours ? 'buyer_picks_one' : 'none', size_rule: 'brand_locks_ratio', rule_detail: { ratio: Object.fromEntries(s.sizes.map((z) => [z, 1])) }, pack_image: null }] }); setSel(s.units.length); }}>
          + Add a selling unit
        </button>
      </div>
      {unit && (
        <Card><CardContent className="flex flex-col gap-5 pt-5">
          <div className="grid gap-4 sm:grid-cols-2">
            <Field label="Name"><Input value={unit.name} placeholder={tradeType(unit, s.has_colours).name} onChange={(e) => setUnit({ name: e.target.value })} /></Field>
            <Field label="Pack code"><Input className="font-mono" value={unit.code} placeholder={`${base}-${tradeType(unit, s.has_colours).code}`} onChange={(e) => setUnit({ code: e.target.value.toUpperCase() })} /></Field>
          </div>
          {s.has_colours && (
            <div className="flex flex-col gap-2">
              <span className="text-sm font-medium">Colour rule — who decides the colours</span>
              <div className="flex flex-wrap gap-2">
                {(['buyer_picks_one', 'brand_locks_set', 'buyer_picks_several'] as ColourRule[]).map((r) => (
                  <button type="button" key={r} aria-pressed={unit.colour_rule === r} className={chip(unit.colour_rule === r)} onClick={() => setUnit({ colour_rule: r })}>{COLOUR_RULE_LABEL[r]}</button>
                ))}
              </div>
              {unit.colour_rule === 'brand_locks_set' && (
                <div className="flex flex-wrap gap-2" role="group" aria-label="Colours in the set">
                  {s.colours.map((c) => { const on = (unit.rule_detail.locked_colours ?? []).includes(c.name); return (
                    <button type="button" key={c.name} aria-pressed={on} className={chip(on)} onClick={() => setDetail({ locked_colours: on ? (unit.rule_detail.locked_colours ?? []).filter((x) => x !== c.name) : [...(unit.rule_detail.locked_colours ?? []), c.name] })}>
                      <span className="size-3.5 rounded-full border border-border" style={{ background: c.hex }} />{c.name}
                    </button>); })}
                </div>
              )}
              {unit.colour_rule === 'buyer_picks_several' && (
                <label className="flex items-center gap-2 text-sm">Buyer must take at least
                  <Input className="h-9 w-16" inputMode="numeric" value={String(unit.rule_detail.min_colours ?? 2)} onChange={(e) => setDetail({ min_colours: Number(e.target.value.replace(/\D/g, '')) || 0 })} aria-label="Minimum colours" /> colours</label>
              )}
            </div>
          )}
          <div className="flex flex-col gap-2">
            <span className="text-sm font-medium">Size rule — who decides the sizes</span>
            <div className="flex flex-wrap gap-2">
              {(['brand_locks_ratio', 'buyer_splits_total', 'any_size_moq'] as SizeRule[]).map((r) => (
                <button type="button" key={r} aria-pressed={unit.size_rule === r} className={chip(unit.size_rule === r)} onClick={() => setUnit({ size_rule: r })}>{SIZE_RULE_LABEL[r]}</button>
              ))}
            </div>
            {unit.size_rule === 'brand_locks_ratio' && (
              <div className="flex flex-wrap gap-2">
                {s.sizes.map((z) => (
                  <div key={z} className="flex items-center gap-2 rounded-md border border-border px-2 py-1 text-sm">
                    <span className="w-10">{z}</span>
                    <Button size="sm" variant="ghost" type="button" aria-label={`Fewer ${z}`} onClick={() => setDetail({ ratio: { ...unit.rule_detail.ratio, [z]: Math.max(0, (unit.rule_detail.ratio?.[z] ?? 0) - 1) } })}>−</Button>
                    <b className="w-5 text-center">{unit.rule_detail.ratio?.[z] ?? 0}</b>
                    <Button size="sm" variant="ghost" type="button" aria-label={`More ${z}`} onClick={() => setDetail({ ratio: { ...unit.rule_detail.ratio, [z]: (unit.rule_detail.ratio?.[z] ?? 0) + 1 } })}>+</Button>
                  </div>
                ))}
              </div>
            )}
            {unit.size_rule === 'buyer_splits_total' && (
              <label className="flex items-center gap-2 text-sm">Buyer allocates
                <Input className="h-9 w-16" inputMode="numeric" value={String(unit.rule_detail.per_colour ?? 12)} onChange={(e) => setDetail({ per_colour: Number(e.target.value.replace(/\D/g, '')) || 0 })} aria-label="Pieces per colour" /> pcs {s.has_colours ? 'in each colour' : ''}</label>
            )}
            {unit.size_rule === 'any_size_moq' && (
              <label className="flex items-center gap-2 text-sm">Minimum order
                <Input className="h-9 w-16" inputMode="numeric" value={String(unit.rule_detail.moq ?? 24)} onChange={(e) => setDetail({ moq: Number(e.target.value.replace(/\D/g, '')) || 0 })} aria-label="Minimum order" /> pcs</label>
            )}
          </div>
          <div className="flex flex-col gap-2 text-sm">
            <span className="font-medium">Pack image</span>
            <label className="flex w-fit cursor-pointer items-center gap-3 rounded-md border border-dashed border-border p-2 hover:bg-muted">
              {unit.pack_image ? <img src={imgUrl(unit.pack_image)} alt="" className="size-16 rounded object-cover" /> : <span className="px-2 text-muted-foreground">Choose a photo of the assortment</span>}
              <input type="file" hidden accept="image/jpeg,image/png,image/webp" onChange={(e) => void upload(e.target.files, (path) => setUnit({ pack_image: path }))} />
            </label>
            <span className="text-muted-foreground">A set sells on a photograph of the assortment. Without one, the colour image is used. There is no pack discount: QAPDA sets prices and offers.</span>
          </div>
          <div className="flex flex-wrap items-center justify-between gap-2 border-t border-border pt-4 text-sm">
            <span>{piecesPerBox(unit, s.has_colours, s.sizes, colourNames)} pcs · {boxValueAtMrp(unit, s.has_colours, lines, s.sizes, colourNames).exact ? '' : '≈ '}{formatINR(boxValueAtMrp(unit, s.has_colours, lines, s.sizes, colourNames).paise)} at MRP · {boxesAvailable(unit, s.has_colours, lines, colourNames)} boxes can ship from current stock</span>
            <Button size="sm" variant="ghost" type="button" onClick={() => { set({ units: s.units.filter((_, i) => i !== sel) }); setSel(0); }}>Remove this unit</Button>
          </div>
        </CardContent></Card>
      )}
    </div>
  );

  return (
    <div className="flex flex-col gap-5">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div className="min-w-0 flex-1">
          <a href="/products" className="text-sm text-muted-foreground hover:underline">← Products</a>
          <input aria-label="Product name" className="mt-1 w-full bg-transparent text-2xl font-semibold outline-none" placeholder="Product name"
            value={s.name} onChange={(e) => set({ name: e.target.value })} />
          <p className="font-mono text-sm text-muted-foreground">{base}</p>
        </div>
        <div className="flex gap-2 text-sm">
          <Badge>{skus.length} SKUs</Badge><Badge>{s.units.length} selling units</Badge>
          <Badge tone={s.status === 'live' ? 'success' : 'neutral'}>{s.status === 'live' ? 'Live' : 'Draft'}</Badge>
        </div>
      </div>
      <nav role="tablist" aria-label="Product steps" className="flex gap-1 overflow-x-auto border-b border-border">
        {TABS.map((t, i) => (
          <button key={t} role="tab" type="button" aria-selected={tab === i} onClick={() => setTab(i)}
            className={cn('whitespace-nowrap border-b-2 px-3 py-2 text-sm', tab === i ? 'border-primary font-medium' : 'border-transparent text-muted-foreground hover:text-foreground')}>{i + 1}. {t}</button>
        ))}
      </nav>
      <div className="grid gap-5 lg:grid-cols-[1fr_20rem]">
        <div className="min-w-0">{[setup, images, skuTab, unitsTab, <BuyerView key="b" s={s} sel={sel} setSel={setSel} lines={lines} colourNames={colourNames} imgUrl={imgUrl} unitCode={unitCode} />][tab]}</div>
        <aside className="flex flex-col gap-4">
          {tab === 3 ? <BuyerView compact s={s} sel={sel} setSel={setSel} lines={lines} colourNames={colourNames} imgUrl={imgUrl} unitCode={unitCode} /> : (
            <Card><CardContent className="flex flex-col gap-3 pt-5 text-sm">
              <p className="text-base font-semibold">{s.name || 'Untitled product'}</p>
              <p className="font-mono text-muted-foreground">{base}</p>
              <p className="text-muted-foreground">{s.sub_brand || options.brandName} · {s.collection || 'No collection'} · {s.category || 'No category'}</p>
              {s.tags.length > 0 && <div className="flex flex-wrap gap-1">{s.tags.map((t) => <Badge key={t}>{t}</Badge>)}</div>}
              <div className="grid grid-cols-3 gap-2 text-center">
                <div className="rounded-md bg-muted p-2"><p className="text-xs text-muted-foreground">SKUs</p><p className="font-semibold">{skus.length}</p></div>
                <div className="rounded-md bg-muted p-2"><p className="text-xs text-muted-foreground">Packs</p><p className="font-semibold">{s.units.length}</p></div>
                <div className="rounded-md bg-muted p-2"><p className="text-xs text-muted-foreground">Stock</p><p className="font-semibold">{stockTotal > 999 ? `${Math.round(stockTotal / 1000)}k` : stockTotal}</p></div>
              </div>
              {s.units.map((u, i) => { const a = boxesAvailable(u, s.has_colours, lines, colourNames); return (
                <div key={i} className="flex justify-between gap-2 border-t border-border pt-2">
                  <span><span className="block">{u.name || tradeType(u, s.has_colours).name}</span><span className="font-mono text-xs text-muted-foreground">{unitCode(u)}</span></span>
                  <span className="text-right"><span className="block">{formatINR(boxValueAtMrp(u, s.has_colours, lines, s.sizes, colourNames).paise)}</span><span className={cn('text-xs', a > 0 ? 'text-success' : 'text-danger')}>{a} avail</span></span>
                </div>); })}
              <p className="text-xs text-muted-foreground">Box value and availability are calculated from the SKU grid. Nothing is typed twice.</p>
            </CardContent></Card>
          )}
          <Card><CardContent className="flex flex-col gap-3 pt-5 text-sm">
            {problems.blocking.length > 0 && <Notice tone="danger">{problems.blocking.slice(0, 3).join(' · ')}</Notice>}
            {problems.warnings.length > 0 && <ul className="list-disc space-y-0.5 pl-4 text-muted-foreground">{problems.warnings.map((w) => <li key={w}>{w}</li>)}</ul>}
            {s.id && blockers.length > 0 && (
              <div><p className="font-medium">Before going live</p><ul className="list-disc pl-4 text-muted-foreground">{blockers.map((b) => <li key={b}>{b}</li>)}</ul></div>
            )}
            {msg && <Notice tone={msg.tone}>{msg.text}</Notice>}
            <Button type="button" disabled={busy || problems.blocking.length > 0} onClick={() => void save()}>{busy ? 'Saving…' : s.id ? 'Save changes' : 'Save draft'}</Button>
            {s.id && s.status !== 'live' && <Button type="button" variant="outline" disabled={busy || blockers.length > 0} onClick={() => void setLive(true)}>Go live</Button>}
            {s.id && s.status === 'live' && <Button type="button" variant="ghost" disabled={busy} onClick={() => void setLive(false)}>Take off the catalogue</Button>}
          </CardContent></Card>
        </aside>
      </div>
    </div>
  );
}

/** What a retailer sees (PRD 15.2 step 5), with the same checks he will meet when ordering. */
function BuyerView({ s, sel, setSel, lines, colourNames, imgUrl, unitCode, compact }: {
  s: EditorState; sel: number; setSel: (i: number) => void; lines: SkuLine[]; colourNames: string[];
  imgUrl: (p: string) => string; unitCode: (u: EditorUnit) => string; compact?: boolean;
}) {
  const [pick, setPick] = useState<string | null>(null);
  const [multi, setMulti] = useState<string[]>([]);
  const [alloc, setAlloc] = useState<Record<string, number>>({});
  const [result, setResult] = useState<{ ok: boolean; text: string } | null>(null);
  const u = s.units[sel];
  if (!u) return <Card><CardContent className="pt-5 text-sm text-muted-foreground">Add a selling unit first.</CardContent></Card>;
  const cr = s.has_colours ? u.colour_rule : 'none';
  const scope = cr === 'brand_locks_set' ? (u.rule_detail.locked_colours ?? []) : colourNames;
  const value = boxValueAtMrp(u, s.has_colours, lines, s.sizes, colourNames);
  const chosen = cr === 'buyer_picks_one' && pick ? [pick] : cr === 'buyer_picks_several' && multi.length ? multi : null;
  const exactValue = chosen && u.size_rule === 'brand_locks_ratio'
    ? chosen.reduce((a, c) => a + s.sizes.reduce((b, z) => b + (u.rule_detail.ratio?.[z] ?? 0) * (lines.find((k) => k.colour === c && k.size === z)?.mrp_paise ?? 0), 0), 0)
    : value.paise;
  const refill = exactValue - pctOf(exactValue, DEFAULT_REFILL_MARGIN_BPS);
  const avail = boxesAvailable(u, s.has_colours, lines, colourNames);
  const per = u.rule_detail.per_colour ?? 0;
  const allocated = Object.values(alloc).reduce((a, b) => a + b, 0);
  const img = (u.pack_image && imgUrl(u.pack_image)) || ((): string | null => {
    const tag = cr === 'buyer_picks_one' && pick ? pick : scope[0] ?? 'All';
    const im = s.images.find((i) => i.colour_tag === tag) ?? s.images.find((i) => i.colour_tag === 'All') ?? s.images[0];
    return im ? imgUrl(im.path) : null;
  })();

  function tryAdd() {
    let m = '';
    if (!s.name.trim()) m = 'Enter a product name first';
    else if (cr === 'buyer_picks_one' && !pick) m = 'Choose a colour';
    else if (cr === 'buyer_picks_several' && multi.length < (u!.rule_detail.min_colours ?? 2)) m = `Choose at least ${u!.rule_detail.min_colours ?? 2} colours`;
    else if (u!.size_rule === 'buyer_splits_total' && allocated !== per) m = `Allocate exactly ${per} pcs`;
    else if (avail < 1) m = 'This pack is out of stock';
    setResult(m ? { ok: false, text: m } : { ok: true, text: 'Added to order.' });
  }

  return (
    <Card><CardContent className="flex flex-col gap-3 pt-5 text-sm">
      {compact ? <p className="text-xs text-muted-foreground">What the retailer sees — updates as you edit</p> : (
        <div className="flex flex-wrap gap-2">{s.units.map((x, i) => (
          <button type="button" key={i} aria-pressed={i === sel} className={chip(i === sel)} onClick={() => { setSel(i); setPick(null); setMulti([]); setAlloc({}); setResult(null); }}>
            {tradeType(x, s.has_colours).name}</button>))}</div>
      )}
      {img ? <img src={img} alt="" className="aspect-square w-full rounded-md object-cover" /> : <div className="flex aspect-square items-center justify-center rounded-md bg-muted text-muted-foreground">No image yet</div>}
      <p className="text-base font-semibold">{s.name || 'Untitled product'}</p>
      <p className="font-mono text-xs text-muted-foreground">{unitCode(u)} · {u.name || tradeType(u, s.has_colours).name}</p>
      {cr === 'buyer_picks_one' && <div><p className="mb-1 font-medium">Choose your colour</p><div className="flex flex-wrap gap-2">{colourNames.map((c) => <button type="button" key={c} aria-pressed={pick === c} className={chip(pick === c)} onClick={() => setPick(c)}>{c}</button>)}</div></div>}
      {cr === 'brand_locks_set' && <p><span className="font-medium">Colours in this pack:</span> {scope.join(', ') || '—'}</p>}
      {cr === 'buyer_picks_several' && <div><p className="mb-1 font-medium">Choose at least {u.rule_detail.min_colours ?? 2} colours</p><div className="flex flex-wrap gap-2">{colourNames.map((c) => <button type="button" key={c} aria-pressed={multi.includes(c)} className={chip(multi.includes(c))} onClick={() => setMulti(multi.includes(c) ? multi.filter((x) => x !== c) : [...multi, c])}>{c}</button>)}</div></div>}
      {u.size_rule === 'brand_locks_ratio' && <p><span className="font-medium">Sizes in each colour:</span> {s.sizes.filter((z) => u.rule_detail.ratio?.[z]).map((z) => `${z} × ${u.rule_detail.ratio?.[z]}`).join(', ')}</p>}
      {u.size_rule === 'buyer_splits_total' && (
        <div><p className="mb-1 font-medium">Split {per} pcs across sizes</p>
          <div className="flex flex-wrap gap-2">{s.sizes.map((z) => (
            <span key={z} className="flex items-center gap-1 rounded-md border border-border px-2 py-0.5">{z}
              <button type="button" aria-label={`Fewer ${z}`} onClick={() => setAlloc({ ...alloc, [z]: Math.max(0, (alloc[z] ?? 0) - 1) })}>−</button>
              <b>{alloc[z] ?? 0}</b><button type="button" aria-label={`More ${z}`} onClick={() => setAlloc({ ...alloc, [z]: (alloc[z] ?? 0) + 1 })}>+</button></span>))}</div>
          <p className={allocated === per ? 'text-success' : 'text-muted-foreground'}>{allocated} of {per} allocated</p></div>
      )}
      {u.size_rule === 'any_size_moq' && <p className="font-medium">Any sizes, minimum {u.rule_detail.moq ?? 0} pcs</p>}
      <div className="rounded-md bg-muted p-3">
        <p>{piecesPerBox(u, s.has_colours, s.sizes, colourNames)} pcs per pack · {avail} in stock</p>
        <p className="text-lg font-semibold">{value.exact || chosen ? '' : '≈ '}{formatINR(exactValue)} <span className="text-sm font-normal">at MRP</span></p>
        <p className="text-muted-foreground">Retailer refills at about {formatINR(refill)} (at the default 40% margin — QAPDA sets his margin) · plus {s.gst || '0'}% GST · HSN {s.hsn || '—'}</p>
      </div>
      <Button type="button" variant="outline" onClick={tryAdd}>Try “Add to order”</Button>
      {result && <Notice tone={result.ok ? 'success' : 'danger'}>{result.text}</Notice>}
    </CardContent></Card>
  );
}
