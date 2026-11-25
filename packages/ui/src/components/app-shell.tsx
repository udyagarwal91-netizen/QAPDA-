import type { ReactNode } from 'react';
import { cn } from '../cn';
import { Badge } from './badge';

export interface NavItem {
  label: string;
  href: string;
  /** Shown as a "Step n" badge and not clickable until the screen is built. */
  comingIn?: string;
}

export interface AppShellProps {
  appName: string;
  nav: NavItem[];
  activeHref?: string;
  /** Right side of the top bar, e.g. who is logged in and a log-out button. */
  headerRight?: ReactNode;
  children: ReactNode;
}

/** Page frame shared by the web apps: top bar with the app name, side navigation, content. */
export function AppShell({ appName, nav, activeHref = '/', headerRight, children }: AppShellProps) {
  return (
    <div className="min-h-dvh">
      <header className="sticky top-0 z-10 border-b border-border bg-card/90 backdrop-blur">
        <div className="mx-auto flex h-14 max-w-7xl items-center gap-3 px-4">
          <span className="rounded-md bg-primary px-2 py-1 text-sm font-bold tracking-wide text-primary-foreground">QAPDA</span>
          <span className="font-semibold">{appName}</span>
          {headerRight && <div className="ml-auto flex items-center gap-2 text-sm">{headerRight}</div>}
        </div>
      </header>
      <div className="mx-auto flex max-w-7xl flex-col gap-6 px-4 py-6 md:flex-row">
        <nav aria-label="Main" className="md:w-60 md:shrink-0">
          <ul className="flex gap-1 overflow-x-auto md:flex-col md:overflow-visible">
            {nav.map((item) => {
              const active = item.href === activeHref;
              const base = 'flex items-center justify-between gap-2 rounded-md px-3 py-2 text-sm whitespace-nowrap';
              return (
                <li key={item.href}>
                  {item.comingIn ? (
                    <span className={cn(base, 'text-muted-foreground')} aria-disabled="true">
                      {item.label}
                      <Badge>{item.comingIn}</Badge>
                    </span>
                  ) : (
                    <a href={item.href} className={cn(base, active ? 'bg-accent font-medium text-accent-foreground' : 'hover:bg-muted')}>
                      {item.label}
                    </a>
                  )}
                </li>
              );
            })}
          </ul>
        </nav>
        <main className="min-w-0 flex-1">{children}</main>
      </div>
    </div>
  );
}
