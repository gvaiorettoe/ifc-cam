import { FilmRoll } from '@/components/FilmRoll';
import { Rise } from '@/components/RevealText';
import { SectionHeading } from '@/components/SectionHeading';

const STOCKS = [
  {
    color: '#607796',
    name: 'HARBOR 400',
    zh: '雾港',
    body: '雾蓝基调，颗粒细腻。日常、海边与阴天的稳妥选择。',
  },
  {
    color: '#b98b7c',
    name: 'ROSE 200',
    zh: '蔷薇',
    body: '灰粉肤色，低反差。黄昏与人像的温柔答案。',
  },
  {
    color: '#577d7e',
    name: 'TEAL 800',
    zh: '山海',
    body: '青色层次通透，装得下山雾，也装得下绿荫。',
  },
  {
    color: '#304266',
    name: 'NAVY 1600',
    zh: '夜航',
    body: '高感深蓝，灯火带一点光晕。夜晚交给它。',
  },
];

export function FilmStocks() {
  return (
    <section id="stocks" className="border-t border-foreground/10">
      <div className="mx-auto max-w-[1400px] px-5 py-20 md:px-10 md:py-28">
        <div className="flex flex-wrap items-end justify-between gap-6">
          <SectionHeading en="FILM STOCKS" zh="胶卷" />
          <p className="max-w-xs text-sm leading-relaxed text-muted-foreground">
            原创配方，不复刻任何真实胶卷品牌。每一卷 24 张，拍完即止。
          </p>
        </div>

        <div className="mt-14 grid grid-cols-2 gap-x-6 gap-y-12 md:grid-cols-4">
          {STOCKS.map((s, i) => (
            <Rise key={s.name} delay={i * 80}>
              <div className="stock-card group cursor-default">
                <div className="flex h-40 items-end justify-center border-b border-foreground/15 pb-0 md:h-48">
                  <FilmRoll color={s.color} name={s.name} />
                </div>
                <div className="mt-4">
                  <div className="font-display text-base font-bold tracking-[0.06em]">
                    {s.name}
                  </div>
                  <div className="mt-0.5 text-sm text-muted-foreground">{s.zh}</div>
                  <p className="mt-2 text-sm leading-relaxed text-muted-foreground">{s.body}</p>
                </div>
              </div>
            </Rise>
          ))}
        </div>
      </div>
    </section>
  );
}
