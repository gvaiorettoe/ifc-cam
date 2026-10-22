import { useTheme } from '@/hooks/useTheme';
import { Nav } from '@/sections/Nav';
import { Hero } from '@/sections/Hero';
import { Manifesto } from '@/sections/Manifesto';
import { Features } from '@/sections/Features';
import { FilmStocks } from '@/sections/FilmStocks';
import { Process } from '@/sections/Process';
import { Gallery } from '@/sections/Gallery';
import { Download } from '@/sections/Download';
import { Footer } from '@/sections/Footer';

export default function Home() {
  const { theme, toggle } = useTheme();

  return (
    <div className="min-h-screen bg-background text-foreground">
      <Nav theme={theme} onToggle={toggle} />
      <main>
        <Hero />
        <Manifesto />
        <Features />
        <FilmStocks />
        <Process />
        <Gallery />
        <Download />
      </main>
      <Footer />
    </div>
  );
}
