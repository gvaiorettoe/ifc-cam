import { Rise, RevealText } from '@/components/RevealText';

const BLOCKS = [
  {
    en: 'INSTANT',
    zh: '即影',
    body: '按下快门的瞬间，画面就定在了片基上——没有连拍一百张，没有事后挑图。',
    bg: '#607796',
    fg: '#ece6d8',
    dim: 'rgba(236,230,216,0.75)',
  },
  {
    en: 'FILM',
    zh: '胶片',
    body: '每一卷都有自己的性格：颗粒、反差与色调，从装入相机那一刻起，就决定了照片的气质。',
    bg: '#b98b7c',
    fg: '#26211b',
    dim: 'rgba(38,33,27,0.72)',
  },
  {
    en: 'CABINET',
    zh: '收藏柜',
    body: '冲扫完成的胶卷会回到你的柜子里，一格一格，码放你拍过的年月。',
    bg: '#e6d8be',
    fg: '#26211b',
    dim: 'rgba(38,33,27,0.7)',
  },
];

/** Instant / Film / Cabinet —— 三段式品牌宣言，色块取自胶卷包装 */
export function Manifesto() {
  return (
    <section aria-label="Instant Film Cabinet">
      {BLOCKS.map((b, i) => (
        <div
          key={b.en}
          className="border-t"
          style={{ background: b.bg, color: b.fg, borderColor: 'rgba(0,0,0,0.2)' }}
        >
          <div className="mx-auto grid max-w-[1400px] grid-cols-1 items-end gap-6 px-5 py-14 md:grid-cols-[auto_1fr] md:px-10 md:py-20">
            <div className="flex items-baseline gap-5">
              <span className="font-display text-sm" style={{ color: b.dim }}>
                {String(i + 1).padStart(2, '0')}
              </span>
              <RevealText
                as="h3"
                text={b.en}
                className="font-display text-[13vw] font-bold uppercase leading-[0.9] tracking-[-0.03em] md:text-[7.5vw]"
              />
              <span className="text-lg tracking-[0.3em] md:text-xl" style={{ color: b.dim }}>
                {b.zh}
              </span>
            </div>
            <Rise delay={120}>
              <p
                className="max-w-md text-base leading-relaxed md:justify-self-end md:text-lg"
                style={{ color: b.dim }}
              >
                {b.body}
              </p>
            </Rise>
          </div>
        </div>
      ))}
    </section>
  );
}
