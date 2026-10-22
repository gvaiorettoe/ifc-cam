/** 纯 CSS 绘制的 35mm 胶卷罐：罐体 + 标签色带 + 出片口片头 */
export function FilmRoll({
  color,
  name,
  size = 'md',
  className = '',
  style,
}: {
  color: string;
  name: string;
  size?: 'sm' | 'md';
  className?: string;
  style?: React.CSSProperties;
}) {
  const dims = size === 'sm' ? 'h-16 w-11' : 'h-24 w-16';
  return (
    <div className={`flex items-end ${className}`} style={style} aria-label={name} role="img">
      <div className="relative">
        {/* 罐顶盖 */}
        <div
          className={`mx-auto w-[62%] rounded-t-[3px] bg-[#3a352c] ${
            size === 'sm' ? 'h-1.5' : 'h-2'
          }`}
        />
        {/* 罐体 */}
        <div
          className={`${dims} relative overflow-hidden rounded-[4px] shadow-[inset_0_-6px_10px_rgba(0,0,0,0.35)]`}
          style={{ background: '#2e2a22' }}
        >
          {/* 标签色带 */}
          <div
            className="absolute inset-x-0 top-[18%] bottom-[18%] flex items-center justify-center"
            style={{ background: color }}
          >
            <span
              className={`font-display font-bold uppercase leading-none tracking-[0.08em] text-[#26211b] ${
                size === 'sm' ? 'text-[5px]' : 'text-[7px]'
              }`}
              style={{ writingMode: 'vertical-rl' }}
            >
              {name}
            </span>
          </div>
        </div>
        {/* 罐底 */}
        <div
          className={`mx-auto w-[78%] rounded-b-[3px] bg-[#1d1a14] ${
            size === 'sm' ? 'h-1' : 'h-1.5'
          }`}
        />
      </div>
      {/* 片头（出片口抽出的一段胶片） */}
      <div
        className={`roll-leader relative ml-[-2px] overflow-hidden ${
          size === 'sm' ? 'mb-[34px] h-3 w-8' : 'mb-[52px] h-5 w-10'
        }`}
      >
        <div className="h-full w-full bg-[#1d1a14]">
          <div className="h-full w-full opacity-70 [background-image:repeating-linear-gradient(90deg,#ece6d8_0_3px,transparent_3px_9px)] [background-size:9px_3px] [background-position:2px_2px] [background-repeat:repeat-x]" />
        </div>
      </div>
    </div>
  );
}
