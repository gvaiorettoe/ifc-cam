import { ThemeToggle } from '@/components/ThemeToggle';
import type { Theme } from '@/hooks/useTheme';

const LINKS = [
  { href: '#stocks', zh: '胶卷' },
  { href: '#features', zh: '功能' },
  { href: '#process', zh: '冲扫' },
  { href: '#gallery', zh: '样片' },
];

export function Nav({ theme, onToggle }: { theme: Theme; onToggle: () => void }) {
  return (
    <header className="fixed inset-x-0 top-0 z-50 border-b border-foreground/10 bg-background/85 backdrop-blur-md">
      <div className="mx-auto flex h-14 max-w-[1400px] items-center justify-between px-5 md:px-10">
        <a href="#top" className="flex items-center gap-2.5">
          {/* 迷你胶卷罐标记 */}
          <svg width="18" height="24" viewBox="0 0 18 24" aria-hidden>
            <rect x="4" y="0.5" width="10" height="2.5" rx="1" className="fill-foreground" />
            <rect x="1.5" y="3" width="15" height="20" rx="2" className="fill-foreground" />
            <rect x="1.5" y="7.5" width="15" height="9" fill="#607796" />
            <rect x="13" y="3" width="3.5" height="20" className="fill-foreground" opacity="0.25" />
          </svg>
          <span className="font-display text-sm font-bold tracking-[0.12em]">IFC Cam</span>
        </a>

        <nav className="hidden items-center gap-7 md:flex">
          {LINKS.map((l) => (
            <a
              key={l.href}
              href={l.href}
              className="text-sm text-muted-foreground transition-colors hover:text-foreground"
            >
              {l.zh}
            </a>
          ))}
        </nav>

        <div className="flex items-center gap-3">
          <ThemeToggle theme={theme} onToggle={onToggle} />
          <a
            href="#download"
            className="rounded-full bg-foreground px-4 py-1.5 text-sm text-background transition-opacity hover:opacity-80"
          >
            下载
          </a>
        </div>
      </div>
    </header>
  );
}
