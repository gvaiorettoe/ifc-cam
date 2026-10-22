import { FilmFrame } from '@/components/FilmFrame';
import { Rise } from '@/components/RevealText';
import { SectionHeading } from '@/components/SectionHeading';

const SHOTS = [
  { src: '/photos/seaside-dusk.jpg', stock: 'HARBOR 400', no: '07A', alt: '雾蓝色调的海边黄昏与帆船' },
  { src: '/photos/street-evening.jpg', stock: 'ROSE 200', no: '12A', alt: '灰粉暮色下的街角与自行车' },
  { src: '/photos/mountain-mist.jpg', stock: 'TEAL 800', no: '03A', alt: '青色晨雾中层叠的山脊' },
  { src: '/photos/window-still.jpg', stock: 'ROSE 200', no: '19A', alt: '奶油色晨光里的窗台与绿植' },
  { src: '/photos/portrait-back.jpg', stock: 'HARBOR 400', no: '21A', alt: '灰蓝海边伫立的背影' },
  { src: '/photos/night-lights.jpg', stock: 'NAVY 1600', no: '36A', alt: '深蓝夜色里港湾的灯火' },
];

export function Gallery() {
  return (
    <section id="gallery" className="border-t border-foreground/10">
      <div className="mx-auto max-w-[1400px] px-5 py-20 md:px-10 md:py-28">
        <div className="flex flex-wrap items-end justify-between gap-6">
          <SectionHeading en="GALLERY" zh="样片" />
          <p className="max-w-xs text-sm leading-relaxed text-muted-foreground">
            每一张都从胶卷里冲扫出来，带着画格编号回到柜子里。
          </p>
        </div>

        <div className="mt-14 grid grid-cols-1 gap-x-8 gap-y-12 sm:grid-cols-2 lg:grid-cols-3">
          {SHOTS.map((s, i) => (
            <Rise key={s.no} delay={(i % 3) * 80}>
              <FilmFrame src={s.src} stock={s.stock} frameNo={s.no} alt={s.alt} />
            </Rise>
          ))}
        </div>
      </div>
    </section>
  );
}
