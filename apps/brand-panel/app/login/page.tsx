import { LoginFlow } from '@qapda/auth-ui';

export default async function Login({ searchParams }: { searchParams: Promise<{ next?: string; step?: string; owner?: string }> }) {
  const { next, step, owner } = await searchParams;
  return (
    <LoginFlow appName="Brand Panel" next={next ?? '/'} requireMfa={owner === '1'}
      {...(step === 'mfa' ? { startAt: 'mfa' as const } : {})} />
  );
}
