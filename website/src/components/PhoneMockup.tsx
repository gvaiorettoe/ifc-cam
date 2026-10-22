import { FilmRoll } from './FilmRoll';

/**
 * 纯 CSS 手机样机：屏幕内是 IFC Cam 的两个界面——
 * 取景器（带样片、对焦框、EV）与胶卷柜，每 12 秒交叉淡入切换。
 */
export function PhoneMockup({ photo }: { photo: string }) {
  return (
    <div className="relative mx-auto w-[240px] select-none md:w-[272px]">
      {/* 机身 */}
      <div className="rounded-[44px] border border-foreground/20 bg-ifc-film p-[10px] shadow-[0_30px_60px_-20px_rgba(0,0,0,0.5)]">
        {/* 屏幕 */}
        <div className="relative aspect-[9/19] overflow-hidden rounded-[34px] bg-black">
          {/* 灵动岛 */}
          <div className="absolute left-1/2 top-[10px] z-20 h-[18px] w-[76px] -translate-x-1/2 rounded-full bg-black" />

          {/* 界面 A：取景器 */}
          <div className="screen-a absolute inset-0 z-10">
            <div className="absolute inset-0 overflow-hidden">
              <img src={photo} alt="" className="kenburns h-full w-full object-cover opacity-90" />
            </div>
            {/* 顶部栏 */}
            <div className="absolute inset-x-0 top-0 flex items-center justify-between px-5 pt-9 text-[9px] font-display tracking-[0.2em] text-white/90">
              <span>IFC CAM</span>
              <span>HARBOR 400</span>
            </div>
            {/* 取景框角标 */}
            <div className="absolute inset-x-6 top-16 bottom-24 opacity-80">
              <Corner className="left-0 top-0 border-l border-t" />
              <Corner className="right-0 top-0 border-r border-t" />
              <Corner className="bottom-0 left-0 border-b border-l" />
              <Corner className="bottom-0 right-0 border-b border-r" />
              {/* 对焦框 */}
              <div className="absolute left-1/2 top-[42%] h-9 w-9 -translate-x-1/2 -translate-y-1/2 border border-[#ece6d8]/90" />
              <div className="absolute left-1/2 top-[42%] mt-5 -translate-x-1/2 text-[7px] font-display tracking-[0.25em] text-white/80">
                AF
              </div>
            </div>
            {/* EV 指示 */}
            <div className="absolute right-3 top-1/2 flex -translate-y-1/2 flex-col items-center gap-1 text-white/80">
              <span className="text-[7px]">+</span>
              <div className="h-14 w-px bg-white/40" />
              <div className="h-1.5 w-1.5 rounded-full bg-[#ece6d8]" />
              <div className="h-14 w-px bg-white/40" />
              <span className="text-[7px]">−</span>
            </div>
            {/* 底部：快门与计数器 */}
            <div className="absolute inset-x-0 bottom-0 flex items-center justify-between px-6 pb-6 pt-3">
              <span className="font-display text-[10px] tracking-[0.3em] text-[#ece6d8]">18/24</span>
              <div className="h-11 w-11 rounded-full border-2 border-[#ece6d8] p-[3px]">
                <div className="h-full w-full rounded-full bg-[#ece6d8]" />
              </div>
              <span className="text-[8px] font-display tracking-[0.2em] text-white/70">EV 0.0</span>
            </div>
          </div>

          {/* 界面 B：胶卷柜 */}
          <div className="screen-b absolute inset-0 z-0 bg-[#111009]">
            <div className="px-5 pt-10 text-[9px] font-display tracking-[0.2em] text-[#ece6d8]">
              胶卷柜 · CABINET
            </div>
            <div className="mt-4 space-y-4 px-5">
              {[
                { c: '#607796', n: 'HARBOR 400', d: '2026 · 夏' },
                { c: '#b98b7c', n: 'ROSE 200', d: '2026 · 春' },
                { c: '#577d7e', n: 'TEAL 800', d: '2025 · 冬' },
              ].map((r) => (
                <div
                  key={r.n}
                  className="flex items-center gap-3 border-b border-white/10 pb-3"
                >
                  <FilmRoll color={r.c} name={r.n} size="sm" />
                  <div>
                    <div className="font-display text-[9px] tracking-[0.15em] text-[#ece6d8]">
                      {r.n}
                    </div>
                    <div className="mt-0.5 text-[8px] text-white/45">{r.d}</div>
                  </div>
                  <div className="ml-auto text-[8px] font-display tracking-[0.2em] text-white/40">
                    已冲扫
                  </div>
                </div>
              ))}
            </div>
            <div className="absolute inset-x-5 bottom-6 text-center text-[8px] tracking-[0.3em] text-white/30">
              共 3 卷 · 72 帧
            </div>
          </div>
        </div>
      </div>
    </div>
  );
}

function Corner({ className }: { className: string }) {
  return <div className={`absolute h-4 w-4 border-[#ece6d8] ${className}`} />;
}
