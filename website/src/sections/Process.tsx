import { useEffect, useRef, useState } from 'react';
import { Rise } from '@/components/RevealText';

const STEPS = [
  {
    no: '01',
    zh: '拍完封卷',
    en: 'SEAL',
    body: '最后一张快门落下，摇柄回卷，咔哒一声——这卷拍完了。',
  },
  {
    no: '02',
    zh: '等待冲扫',
    en: 'DEVELOP',
    body: '暗房开始工作。几个小时后，照片才会慢慢显影。',
  },
  {
    no: '03',
    zh: '开卷成片',
    en: 'SCAN',
    body: '通知响起，开卷。二十四张，一张不少，也一张不多。',
  },
];

/** 暗房区块：片基黑底在黑白两套主题下保持一致（硬切，像走进暗房） */
export function Process() {
  const imgRef = useRef<HTMLDivElement>(null);
  const [developed, setDeveloped] = useState(false);

  useEffect(() => {
    const el = imgRef.current;
    if (!el) return;
    const io = new IntersectionObserver(
      (entries) => {
        for (const e of entries) {
          if (e.isIntersecting) {
            setDeveloped(true);
            io.disconnect();
          }
        }
      },
      { threshold: 0.45 }
    );
    io.observe(el);
    return () => io.disconnect();
  }, []);

  return (
    <section id="process" className="bg-ifc-film text-ifc-bone">
      <div className="mx-auto max-w-[1400px] px-5 py-20 md:px-10 md:py-28">
        <div className="grid grid-cols-1 gap-12 md:grid-cols-[1fr_1.1fr] md:gap-16">
          <div>
            <h2 className="font-display text-[11vw] font-bold uppercase leading-[0.95] tracking-[-0.02em] md:text-[4.5vw]">
              DARKROOM
            </h2>
            <div className="mt-3 flex items-center gap-3">
              <span className="h-px w-10 bg-[#ece6d8]/40" />
              <span className="text-sm tracking-[0.3em] text-[#ece6d8]/60 md:text-base">
                冲扫流程
              </span>
            </div>

            <div className="mt-12 space-y-0">
              {STEPS.map((s, i) => (
                <Rise key={s.no} delay={i * 90}>
                  <div className="flex gap-6 border-t border-[#ece6d8]/15 py-7 last:border-b">
                    <span className="font-display text-sm text-[#ece6d8]/45">{s.no}</span>
                    <div>
                      <div className="flex items-baseline gap-3">
                        <span className="text-lg font-medium">{s.zh}</span>
                        <span className="font-display text-xs tracking-[0.25em] text-[#ece6d8]/45">
                          {s.en}
                        </span>
                      </div>
                      <p className="mt-2 max-w-sm text-sm leading-relaxed text-[#ece6d8]/60">
                        {s.body}
                      </p>
                    </div>
                  </div>
                </Rise>
              ))}
            </div>
          </div>

          {/* 显影演示：滚动到此处，照片从潜影慢慢显影 */}
          <Rise delay={200} className="self-center">
            <div ref={imgRef}>
              <div className="film-frame-strip">
                <div className="bg-black px-4 py-3">
                  <div className="overflow-hidden">
                    <img
                      src="/photos/seaside-dusk.jpg"
                      alt="一张正在显影的胶片照片：雾蓝色的海边黄昏"
                      loading="lazy"
                      className={`develop-img aspect-[3/2] w-full object-cover ${
                        developed ? 'developed' : ''
                      }`}
                    />
                  </div>
                </div>
              </div>
              <div className="mt-3 flex items-baseline justify-between font-display text-[11px] uppercase tracking-[0.18em] text-[#ece6d8]/55">
                <span>{developed ? '显影完成' : '显影中…'}</span>
                <span>HARBOR 400 · 07A</span>
              </div>
            </div>
          </Rise>
        </div>
      </div>
    </section>
  );
}
