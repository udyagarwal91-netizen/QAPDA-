import { describe, it, expect } from 'vitest';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { publicSupabaseEnv, switchOn } from './src';

describe('public Supabase settings', () => {
  it('are null until Param sets them up', () => {
    expect(publicSupabaseEnv({})).toBeNull();
    expect(publicSupabaseEnv({ SUPABASE_URL: 'https://abcd.supabase.co' })).toBeNull();
  });
  it('accept the project address and refuse anything else', () => {
    expect(publicSupabaseEnv({ SUPABASE_URL: 'https://abcd.supabase.co', SUPABASE_ANON_KEY: 'k' })).toEqual({ url: 'https://abcd.supabase.co', anonKey: 'k' });
    expect(publicSupabaseEnv({ SUPABASE_URL: 'http://127.0.0.1:54321', SUPABASE_ANON_KEY: 'k' })).not.toBeNull();
    expect(() => publicSupabaseEnv({ SUPABASE_URL: 'https://evil.example.com', SUPABASE_ANON_KEY: 'k' })).toThrow();
  });
});

describe('browser build', () => {
  it('reads each setting by its literal name, so Next.js can copy it into the browser bundle', () => {
    const src = readFileSync(join(__dirname, 'src', 'env.ts'), 'utf8');
    expect(src).toContain('process.env.SUPABASE_URL');
    expect(src).toContain('process.env.SUPABASE_ANON_KEY');
    expect(src).not.toMatch(/=\s*process\.env\)/);
  });
});

describe('feature switches', () => {
  const client = (result: unknown) => ({ schema: () => ({ rpc: async () => result }) }) as never;
  it('on only when the database says yes; any error counts as off', async () => {
    expect(await switchOn(client({ data: true, error: null }), 'x')).toBe(true);
    expect(await switchOn(client({ data: false, error: null }), 'x')).toBe(false);
    expect(await switchOn(client({ data: null, error: { message: 'not logged in' } }), 'x')).toBe(false);
    const broken = { schema: () => ({ rpc: async () => { throw new Error('offline'); } }) } as never;
    expect(await switchOn(broken, 'x')).toBe(false);
  });
});

describe('service key never reaches app or browser code (CLAUDE.md rule 5)', () => {
  const root = join(__dirname, '..', '..');
  const files = (dir: string): string[] =>
    readdirSync(dir).flatMap((name) => {
      if (['node_modules', '.next', 'dist'].includes(name)) return [];
      const p = join(dir, name);
      return statSync(p).isDirectory() ? files(p) : /\.(ts|tsx|js|mjs|cjs|json)$/.test(name) ? [p] : [];
    });
  it('no file in apps/ or packages/ mentions it', () => {
    const offenders = ['apps', 'packages']
      .flatMap((d) => files(join(root, d)))
      .filter((f) => !f.endsWith('supabase.test.ts'))
      .filter((f) => /SERVICE_ROLE|service_role|serviceRole/.test(readFileSync(f, 'utf8')));
    expect(offenders).toEqual([]);
  });
});
