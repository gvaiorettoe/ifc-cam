/** 一条横向无限滚动的 35mm 胶片带：片基黑 + 米白齿孔 + 样片画格 */
export function FilmStrip({ photos, className = '' }: { photos: string[]; className?: string }) {
  const frames = [...photos, ...photos];
  return (
    <div className={`film-strip overflow-hidden py-[26px] ${className}`} aria-hidden>
      <div className="marquee-track flex w-max items-center gap-3 px-3">
        {frames.map((src, i) => (
          <div key={i} className="h-28 w-44 shrink-0 overflow-hidden bg-black/40 md:h-32 md:w-52">
            <img
              src={src}
              alt=""
              className="h-full w-full object-cover"
              loading="lazy"
              draggable={false}
            />
          </div>
        ))}
      </div>
    </div>
  );
}
