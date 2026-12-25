export type ToastKind = 'loading' | 'success' | 'info' | 'warning' | 'error';

export interface ToastOptions {
  id?: string;
  kind: ToastKind;
  title: string;
  description?: string;
  duration?: number;
}

const TOAST_BASE =
  'group pointer-events-auto relative flex w-full items-start gap-3 overflow-hidden rounded-2xl border border-white/10 bg-[rgba(19,26,36,0.94)] px-4 pt-3.5 pb-4 text-[var(--text)] shadow-[0_18px_50px_rgba(0,0,0,0.5)] backdrop-blur-xl animate-toast-in';
const TOAST_ICON_BASE =
  'mt-px grid size-[26px] shrink-0 place-items-center rounded-full [&_svg]:size-[18px]';

const TOAST_ICONS: Record<ToastKind, string> = {
  loading:
    '<span class="inline-block size-[18px] animate-spin rounded-full border-2 border-current border-r-transparent" aria-hidden="true"></span>',
  success:
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 12.5l4.2 4.2L19 7.5"/></svg>',
  info: '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="M12 11v5"/><path d="M12 7.5h.01"/></svg>',
  warning:
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M12 3.5 2.5 20h19L12 3.5Z"/><path d="M12 9.5v4.5"/><path d="M12 17h.01"/></svg>',
  error:
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="9"/><path d="m9 9 6 6"/><path d="m15 9-6 6"/></svg>',
};

const TOAST_COLORS: Record<ToastKind, { icon: string; bar: string }> = {
  loading: {
    icon: 'bg-[rgba(255,107,26,0.14)] text-[var(--orange-2)]',
    bar: 'bg-[var(--orange-2)]',
  },
  success: {
    icon: 'bg-[rgba(34,224,107,0.14)] text-[var(--green)]',
    bar: 'bg-[var(--green)]',
  },
  info: {
    icon: 'bg-[rgba(61,169,255,0.14)] text-[var(--blue)]',
    bar: 'bg-[var(--blue)]',
  },
  warning: {
    icon: 'bg-[rgba(255,210,63,0.14)] text-[var(--yellow)]',
    bar: 'bg-[var(--yellow)]',
  },
  error: {
    icon: 'bg-[rgba(255,107,107,0.14)] text-[#ff7b72]',
    bar: 'bg-[#ff7b72]',
  },
};

let toastRoot: HTMLElement | null = null;

function getToastRoot(): HTMLElement {
  if (toastRoot) return toastRoot;
  const root = document.createElement('div');
  root.id = 'toast-root';
  root.className =
    'pointer-events-none fixed right-5 bottom-5 z-[2000] flex w-[min(380px,calc(100vw-32px))] flex-col gap-2.5 max-[560px]:inset-x-4 max-[560px]:bottom-4 max-[560px]:w-auto';
  root.setAttribute('role', 'region');
  root.setAttribute('aria-label', 'Notifications');
  root.setAttribute('aria-live', 'polite');
  document.body.appendChild(root);
  toastRoot = root;
  return root;
}

function dismissToast(el: HTMLElement): void {
  if (el.dataset.leaving) return;
  el.dataset.leaving = 'true';
  el.classList.remove('animate-toast-in');
  el.classList.add('animate-toast-out');
  el.addEventListener(
    'animationend',
    (event) => {
      if (event.target === el) el.remove();
    },
    { once: true }
  );
  window.setTimeout(() => el.remove(), 400);
}

function dismissToastById(id: string): void {
  const el = getToastRoot().querySelector<HTMLElement>(`[data-toast-id="${id}"]`);
  if (el) dismissToast(el);
}

export function showToast(opts: ToastOptions): HTMLElement {
  if (opts.id) dismissToastById(opts.id);
  const root = getToastRoot();
  const palette = TOAST_COLORS[opts.kind];
  const el = document.createElement('div');
  el.className = TOAST_BASE;
  el.setAttribute('role', opts.kind === 'error' ? 'alert' : 'status');
  if (opts.id) el.dataset.toastId = opts.id;

  const icon = document.createElement('div');
  icon.className = `${TOAST_ICON_BASE} ${palette.icon}`;
  icon.innerHTML = TOAST_ICONS[opts.kind];

  const body = document.createElement('div');
  body.className = 'min-w-0 flex-1';
  const title = document.createElement('div');
  title.className = 'text-[0.95rem] leading-[1.35] font-bold';
  title.textContent = opts.title;
  body.appendChild(title);
  if (opts.description) {
    const desc = document.createElement('div');
    desc.className = 'mt-[3px] text-[0.84rem] leading-[1.45] text-[var(--muted)]';
    desc.textContent = opts.description;
    body.appendChild(desc);
  }

  const close = document.createElement('button');
  close.type = 'button';
  close.className =
    'grid size-6 shrink-0 place-items-center rounded-full text-[var(--muted)] transition-colors hover:bg-white/10 hover:text-[var(--text)] [&_svg]:size-3.5';
  close.setAttribute('aria-label', 'Dismiss notification');
  close.innerHTML =
    '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" aria-hidden="true"><path d="m7 7 10 10"/><path d="m17 7-10 10"/></svg>';
  close.addEventListener('click', () => dismissToast(el));

  el.append(icon, body, close);

  if (opts.duration && opts.duration > 0) {
    const bar = document.createElement('div');
    bar.className = `absolute bottom-0 left-0 h-0.5 w-full origin-left animate-toast-progress group-hover:[animation-play-state:paused] ${palette.bar}`;
    bar.style.animationDuration = `${opts.duration}ms`;
    el.appendChild(bar);
    window.setTimeout(() => dismissToast(el), opts.duration);
  }

  root.appendChild(el);
  return el;
}
