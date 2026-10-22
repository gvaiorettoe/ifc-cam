export function Footer() {
  return (
    <footer className="border-t border-foreground/10">
      <div className="mx-auto flex max-w-[1400px] flex-col items-start justify-between gap-4 px-5 py-10 text-sm text-muted-foreground md:flex-row md:items-center md:px-10">
        <div>
          <span className="font-display font-bold tracking-[0.12em] text-foreground">IFC Cam</span>
          <span className="mx-2.5">·</span>
          Instant Film Cabinet
        </div>
        <div className="flex items-center gap-6">
          <span>用胶片，慢慢来。</span>
          <span>© 2026 IFC Cam · ifccam.top</span>
        </div>
      </div>
    </footer>
  );
}
