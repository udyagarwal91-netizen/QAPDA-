import { LoginFlow } from '@qapda/auth-ui';

export default async function Login({ searchParams }: { searchParams: Promise<{ next?: string; step?: string }> }) {
  const { next, step } = await searchParams;
  return <LoginFlow appName="Brand Panel" next={next ?? '/'} {...(step === 'mfa' ? { startAt: 'mfa' as const } : {})} />;
}
