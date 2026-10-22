import { Rise, RevealText } from '@/components/RevealText';

export function Download() {
  return (
    <section id="download" className="border-t border-foreground/10">
      <div className="mx-auto max-w-[1400px] px-5 py-24 text-center md:px-10 md:py-36">
        <RevealText
          as="h2"
          text="Slow down."
          step={80}
          className="font-serif text-[13vw] italic leading-none md:text-[7vw]"
        />
        <Rise delay={200}>
          <p className="mx-auto mt-8 max-w-md text-lg leading-relaxed md:text-xl">
            IFC Cam 即将登陆 App Store。
            <br />
            把 iPhone 变成一台真正的胶片相机。
          </p>
        </Rise>
        <Rise delay={320}>
          <div className="mt-10 flex flex-col items-center justify-center gap-4 sm:flex-row">
            <span className="inline-flex cursor-not-allowed items-center gap-2.5 rounded-full border border-foreground/25 px-7 py-3.5 text-sm text-muted-foreground">
              <svg width="17" height="17" viewBox="0 0 24 24" fill="currentColor" aria-hidden>
                <path d="M17.05 12.54c-.03-2.89 2.36-4.27 2.47-4.34-1.35-1.97-3.44-2.24-4.18-2.27-1.78-.18-3.47 1.05-4.37 1.05-.9 0-2.29-1.02-3.76-1-1.93.03-3.72 1.13-4.71 2.86-2.01 3.48-.51 8.63 1.44 11.46.96 1.38 2.1 2.93 3.6 2.87 1.44-.06 1.99-.93 3.73-.93s2.23.93 3.76.9c1.55-.03 2.54-1.4 3.49-2.79 1.1-1.6 1.55-3.16 1.58-3.24-.04-.02-3.03-1.16-3.05-4.57ZM14.16 4.06c.79-.96 1.32-2.29 1.18-3.62-1.14.05-2.52.76-3.33 1.72-.73.83-1.37 2.15-1.2 3.42 1.27.1 2.56-.65 3.35-1.52Z" />
              </svg>
              App Store 即将推出
            </span>
            <a
              href="mailto:hello@ifccam.top"
              className="rounded-full bg-foreground px-7 py-3.5 text-sm text-background transition-opacity hover:opacity-80"
            >
              上线时通知我 →
            </a>
          </div>
        </Rise>
        <Rise delay={420}>
          <p className="mt-8 text-xs tracking-[0.25em] text-muted-foreground">IFCCAM.TOP</p>
        </Rise>
      </div>
    </section>
  );
}
