/** 带齿孔边框与画格编号的一帧胶片照片 */
export function FilmFrame({
  src,
  stock,
  frameNo,
  alt,
  className = '',
}: {
  src: string;
  stock: string;
  frameNo: string;
  alt: string;
  className?: string;
}) {
  return (
    <figure className={`group ${className}`}>
      <div className="film-frame-strip bg-ifc-film">
        <div className="bg-ifc-film px-3 py-2">
          <div className="overflow-hidden">
            <img
              src={src}
              alt={alt}
              loading="lazy"
              className="aspect-[3/2] w-full object-cover transition-transform duration-700 ease-out group-hover:scale-[1.03]"
            />
          </div>
        </div>
      </div>
      <figcaption className="mt-3 flex items-baseline justify-between font-display text-[11px] tracking-[0.18em] uppercase">
        <span>{stock}</span>
        <span className="text-muted-foreground">{frameNo}</span>
      </figcaption>
    </figure>
  );
}
