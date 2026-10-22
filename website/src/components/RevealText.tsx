import { useEffect, useRef, useState, type ReactNode } from 'react';

/** 进入视口时给容器加 .in，驱动 CSS 过渡 */
export function useInView<T extends HTMLElement>() {
  const ref = useRef<T>(null);
  const [inView, setInView] = useState(false);
  useEffect(() => {
    const el = ref.current;
    if (!el) return;
    const io = new IntersectionObserver(
      (entries) => {
        for (const e of entries) {
          if (e.isIntersecting) {
            setInView(true);
            io.disconnect();
          }
        }
      },
      { threshold: 0.25 }
    );
    io.observe(el);
    return () => io.disconnect();
  }, []);
  return { ref, inView };
}

/** 逐字符浮现的标题文字（中英混排按字符拆分，空格保留） */
export function RevealText({
  text,
  className = '',
  step = 45,
  as: Tag = 'span',
}: {
  text: string;
  className?: string;
  step?: number;
  as?: 'span' | 'h1' | 'h2' | 'h3' | 'div';
}) {
  const { ref, inView } = useInView<HTMLSpanElement>();
  const chars = Array.from(text);
  return (
    <Tag
      ref={ref as never}
      className={`char-reveal ${inView ? 'in' : ''} ${className}`}
      aria-label={text}
    >
      {chars.map((c, i) =>
        c === ' ' ? (
          <span key={i} className="char" style={{ transitionDelay: `${i * step}ms` }}>
            &nbsp;
          </span>
        ) : (
          <span key={i} className="char" style={{ transitionDelay: `${i * step}ms` }} aria-hidden>
            {c}
          </span>
        )
      )}
    </Tag>
  );
}

/** 滚动进入视口后整体淡入上移 */
export function Rise({
  children,
  className = '',
  delay = 0,
}: {
  children: ReactNode;
  className?: string;
  delay?: number;
}) {
  const { ref, inView } = useInView<HTMLDivElement>();
  return (
    <div
      ref={ref}
      className={`rise ${inView ? 'in' : ''} ${className}`}
      style={{ transitionDelay: `${delay}ms` }}
    >
      {children}
    </div>
  );
}
