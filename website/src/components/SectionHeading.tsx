import { RevealText } from './RevealText';

/** 双语区块标题：大号英文 + 小号中文（参考编辑排版） */
export function SectionHeading({
  en,
  zh,
  className = '',
}: {
  en: string;
  zh: string;
  className?: string;
}) {
  return (
    <div className={className}>
      <RevealText
        as="h2"
        text={en}
        className="font-display text-[11vw] font-bold uppercase leading-[0.95] tracking-[-0.02em] md:text-[5.5vw]"
      />
      <div className="mt-3 flex items-center gap-3">
        <span className="h-px w-10 bg-foreground/40" />
        <span className="text-sm tracking-[0.3em] text-muted-foreground md:text-base">{zh}</span>
      </div>
    </div>
  );
}
