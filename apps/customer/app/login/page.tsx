import { LoginFlow } from '@qapda/auth-ui';

export default async function Login({ searchParams }: { searchParams: Promise<{ next?: string }> }) {
  const { next } = await searchParams;
  return <LoginFlow appName="QAPDA" next={next ?? '/shop'} />;
}
