import { FilmStrip } from '@/components/FilmStrip';
import { PhoneMockup } from '@/components/PhoneMockup';
import { FilmRoll } from '@/components/FilmRoll';
import { RevealText, Rise } from '@/components/RevealText';

const STRIP = [
  '/photos/seaside-dusk.jpg',
  '/photos/mountain-mist.jpg',
  '/photos/street-evening.jpg',
  '/photos/portrait-back.jpg',
  '/photos/night-lights.jpg',
  '/photos/window-still.jpg',
];

export function Hero() {
  return (
    <section id="top" className="overflow-hidden pt-14">
      <div className="mx-auto max-w-[1400px] px-5 md:px-10">
        {/* 巨型标题 */}
        <div className="pt-10 md:pt-16">
          <RevealText
            as="h1"
            text="IFC CAM"
            step={70}
            className="whitespace-nowrap font-display text-[16.5vw] font-bold uppercase leading-[0.88] tracking-[-0.035em] md:text-[13.5vw]"
          />
        </div>

        <div className="mt-6 grid grid-cols-1 gap-10 pb-16 md:mt-10 md:grid-cols-[1.2fr_1fr] md:pb-24">
          {/* 左：文案 */}
          <div className="flex flex-col justify-between">
            <div>
              <Rise delay={150}>
                <p className="font-serif text-2xl italic md:text-4xl">Instant Film Cabinet.</p>
              </Rise>
              <Rise delay={260}>
                <p className="mt-5 max-w-md text-lg leading-relaxed md:text-xl">
                  一台把快门还给时间的相机。装入胶卷，认真拍完每一帧，封卷、冲扫——然后等待开卷那一刻的惊喜。
                </p>
              </Rise>
            </div>
            <Rise delay={380} className="mt-10">
              <div className="flex flex-wrap items-center gap-4">
                <a
                  href="#stocks"
                  className="rounded-full bg-foreground px-6 py-3 text-sm text-background transition-opacity hover:opacity-80"
                >
                  看看胶卷
                </a>
                <a
                  href="#gallery"
                  className="rounded-full border border-foreground/30 px-6 py-3 text-sm transition-colors hover:bg-foreground hover:text-background"
                >
                  浏览样片
                </a>
              </div>
              <p className="mt-5 text-xs tracking-[0.25em] text-muted-foreground">
                iOS App · 即将登陆 APP STORE
              </p>
            </Rise>
          </div>

          {/* 右：手机样机 + 悬浮胶卷 */}
          <Rise delay={300} className="relative">
            <div className="relative py-6">
              <FilmRoll
                color="#607796"
                name="HARBOR 400"
                className="floaty absolute -left-2 top-2 z-10 hidden md:block"
                style={{ ['--rot' as never]: '-18deg' }}
              />
              <FilmRoll
                color="#b98b7c"
                name="ROSE 200"
                className="floaty absolute -right-4 bottom-10 z-10 hidden md:block"
                style={{ ['--rot' as never]: '22deg', animationDelay: '-3s' }}
              />
              <PhoneMockup photo="/photos/night-lights.jpg" />
            </div>
          </Rise>
        </div>
      </div>

      {/* 底部胶片带（全宽） */}
      <FilmStrip photos={STRIP} />
    </section>
  );
}
