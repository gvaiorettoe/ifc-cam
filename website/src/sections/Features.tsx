import { Rise } from '@/components/RevealText';
import { SectionHeading } from '@/components/SectionHeading';

const FEATURES = [
  {
    no: '01',
    en: 'FILM STOCKS',
    zh: '胶卷系统',
    body: '原创胶卷配方持续上新：从细腻的 HARBOR 400 到高感的 NAVY 1600。每卷 24 张，张张算数。',
    accent: '#607796',
    onAccent: '#ece6d8',
    dim: 'rgba(236,230,216,0.75)',
  },
  {
    no: '02',
    en: 'SHOOT WITH INTENT',
    zh: '认真拍摄',
    body: '对焦、变焦与曝光补偿都在取景器里完成，所见即所得。每按一次快门，计数器就少一格。',
    accent: '#b98b7c',
    onAccent: '#26211b',
    dim: 'rgba(38,33,27,0.7)',
  },
  {
    no: '03',
    en: 'DEVELOPING',
    zh: '冲扫仪式',
    body: '拍完封卷，送进暗房。冲扫需要时间——等待，本来就是胶片的一部分。',
    accent: '#577d7e',
    onAccent: '#ece6d8',
    dim: 'rgba(236,230,216,0.75)',
  },
  {
    no: '04',
    en: 'THE CABINET',
    zh: '收藏柜',
    body: '胶卷架上码着你的每一卷：在拍摄的在机上，冲好的带着片头标签，随时可以回放。',
    accent: '#304266',
    onAccent: '#ece6d8',
    dim: 'rgba(236,230,216,0.72)',
  },
];

export function Features() {
  return (
    <section id="features" className="border-t border-foreground/10">
      <div className="mx-auto max-w-[1400px] px-5 py-20 md:px-10 md:py-28">
        <SectionHeading en="FEATURES" zh="功能" />

        <div className="mt-14 border-t border-foreground/15">
          {FEATURES.map((f, i) => (
            <Rise key={f.no} delay={i * 60}>
              <div
                className="feature-row grid cursor-default grid-cols-[auto_1fr] items-baseline gap-x-6 gap-y-3 border-b border-foreground/15 py-8 md:grid-cols-[80px_1fr_1.2fr_48px] md:py-10"
                style={
                  {
                    '--row-accent': f.accent,
                    '--row-on-accent': f.onAccent,
                    '--row-on-accent-dim': f.dim,
                  } as React.CSSProperties
                }
              >
                <span className="row-dim font-display text-sm text-muted-foreground md:px-4">
                  {f.no}
                </span>
                <div className="md:px-4">
                  <div className="font-display text-xl font-bold uppercase tracking-[-0.01em] md:text-2xl">
                    {f.en}
                  </div>
                  <div className="row-dim mt-1 text-sm text-muted-foreground">{f.zh}</div>
                </div>
                <p className="row-dim col-span-2 max-w-xl leading-relaxed text-muted-foreground md:col-span-1 md:px-4">
                  {f.body}
                </p>
                <svg
                  className="row-arrow hidden justify-self-end md:block md:pr-4"
                  width="26"
                  height="26"
                  viewBox="0 0 24 24"
                  fill="none"
                  stroke="currentColor"
                  strokeWidth="1.6"
                  strokeLinecap="round"
                  strokeLinejoin="round"
                >
                  <path d="M6 18 18 6M9 6h9v9" />
                </svg>
              </div>
            </Rise>
          ))}
        </div>
      </div>
    </section>
  );
}
