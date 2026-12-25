import { BENCHMARKS } from '../data/content';

export function initReveal(): void {
  document.documentElement.classList.add('js');
  const revealEls = Array.from(document.querySelectorAll<HTMLElement>('.rv'));
  if (!('IntersectionObserver' in window)) {
    revealEls.forEach((el) => el.classList.add('in'));
    return;
  }
  const observer = new IntersectionObserver(
    (entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          (entry.target as HTMLElement).classList.add('in');
          observer.unobserve(entry.target);
        }
      });
    },
    { threshold: 0.1, rootMargin: '0px 0px -24px 0px' }
  );
  revealEls.forEach((el) => observer.observe(el));
}

export function initShowcaseFilter(): void {
  const filterBtns = Array.from(document.querySelectorAll<HTMLButtonElement>('.chip[data-f]'));
  const cards = Array.from(document.querySelectorAll<HTMLElement>('.wcard'));
  filterBtns.forEach((btn) => {
    btn.addEventListener('click', () => {
      const filter = btn.dataset.f || 'all';
      filterBtns.forEach((b) => b.setAttribute('aria-pressed', String(b === btn)));
      cards.forEach((card) => {
        card.classList.toggle('hide', filter !== 'all' && card.dataset.cat !== filter);
      });
    });
  });
}

export function initBenchmarks(): void {
  const barsEl = document.getElementById('bars');
  const rLabel = document.getElementById('rLabel');
  const rFps = document.getElementById('rFps');
  const rTime = document.getElementById('rTime');
  if (!barsEl) return;

  let selected = 2;
  const render = (): void => {
    const max = Math.max(...BENCHMARKS.map((b) => b.fps));
    barsEl.innerHTML = '';
    BENCHMARKS.forEach((benchmark, index) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'bar';
      btn.setAttribute('aria-pressed', String(index === selected));
      btn.setAttribute('aria-label', `${benchmark.label}: ${benchmark.fps} FPS, ${benchmark.time}`);
      btn.innerHTML = `<i style="height:0"></i><span>${benchmark.label}</span>`;
      btn.addEventListener('click', () => {
        selected = index;
        render();
      });
      barsEl.appendChild(btn);
      const height = Math.max(10, Math.round((benchmark.fps / max) * 190));
      requestAnimationFrame(() =>
        requestAnimationFrame(() => {
          const bar = btn.firstElementChild as HTMLElement | null;
          if (bar) bar.style.height = `${height}px`;
        })
      );
    });
    const current = BENCHMARKS[selected];
    if (rLabel) rLabel.textContent = current.label;
    if (rFps) rFps.textContent = String(current.fps);
    if (rTime) rTime.textContent = current.time;
  };

  render();
}

export function initRecallRing(): void {
  const circumference = 2 * Math.PI * 80;
  const ring = document.getElementById('goalRing');
  if (!ring) return;
  ring.style.strokeDasharray = String(circumference);
  requestAnimationFrame(() => {
    ring.style.strokeDashoffset = String(circumference * (1 - 94 / 100));
  });
}
