export const LAST_UPDATED = '2026-12-25';
export const DEFAULT_CONTACT_EMAIL = 'hello@highlightmoment.app';
export const DEFAULT_SITE_URL = 'https://highlightmoment.vercel.app';

export interface Faq {
  q: string;
  a: string;
}

export interface Shot {
  id: string;
  cat: 'all' | 'fixed' | 'dynamic';
  tag: string;
  title: string;
  desc: string;
  meta: string;
  img: string;
  widths?: number[];
  width: number;
  height: number;
  alt: string;
}

export interface Benchmark {
  id: string;
  label: string;
  fps: number;
  time: string;
  frames: string;
  speed: string;
}

export interface Step {
  n: string;
  title: string;
  desc: string;
}

export interface Fact {
  label: string;
  value: string;
}

export const FAQS: Faq[] = [
  {
    q: 'Does this basketball highlights app upload my videos to the cloud?',
    a: 'No. By default, rim detection, made-basket clipping, and player grouping run 100% locally on your Mac using Apple Silicon and CoreML. No account is required and your raw game film never leaves your computer.',
  },
  {
    q: 'How fast does this basketball video editor process a full game?',
    a: 'On Apple Silicon, a verified 74-minute 1080p full game (87,339 frames) finished in 13 minutes 13 seconds at 110 FPS. A typical one-hour 1080p run completes in about 12 to 15 minutes.',
  },
  {
    q: 'Is there a basketball highlights app for Mac?',
    a: 'Yes. HighlightMoment is a native macOS basketball highlights app and AI video editor. It runs fully offline on Apple Silicon, needs no account, and includes a free trial plus a one-time buyout instead of a subscription.',
  },
  {
    q: 'How do I make basketball highlight reels?',
    a: 'Drop a full game into HighlightMoment, lock the hoop, and let on-device AI detect every made basket. Group clips by player, then export individual makes, a full-game mixtape, or one hoop-centered 9:16 reel per teammate—ready for Instagram Reels, TikTok, and YouTube Shorts.',
  },
  {
    q: 'Which cameras and angles work with HighlightMoment?',
    a: 'Any standard MP4 or MOV footage from iPhone, DJI Action, GoPro, or camcorders. Fixed mode locks onto the rim automatically on tripods or magnetic pole mounts, Dynamic mode tracks handheld or panning footage frame-by-frame, and manual rim marking handles steep side angles. Upside-down 180-degree mounts are flipped losslessly without re-encoding.',
  },
  {
    q: 'How does player grouping and clip review work?',
    a: 'HighlightMoment clusters made baskets by scorer on-device using Person Cutout, Mask Tracking, or Light vs. Dark jersey separation. In the keyboard-first Review Desk, you can fly through every clip using keys 1 through 9 to assign players, X to exclude a miss, M to merge players, and Command+E to export.',
  },
  {
    q: 'What is included in Early Access and what will pricing be?',
    a: 'Joining Early Access puts you first in line for the notarized macOS build and early-bird pricing. Planned pricing is a simple one-time purchase ($29 early-bird Personal, $79 Coach/Team Pack for up to 5 Macs) with a free trial first and zero recurring monthly subscriptions.',
  },
  {
    q: 'What are the Mac system requirements?',
    a: 'HighlightMoment requires macOS 15.0 or later. Apple Silicon Macs (M1, M2, M3, or M4 series) are recommended for fast CoreML inference. Both English and Simplified Chinese interfaces are built in.',
  },
  {
    q: 'What is optional AI Verify (BYOK)?',
    a: 'For distant courts or heavily angled footage where you want an extra confirmation pass, you can optionally plug in your own Google Gemini or OpenAI-compatible API key. It is off by default, and when enabled it sends only short, muted cropped clips around candidate shots—never your full game video.',
  },
];

export const SHOTS: Shot[] = [
  {
    id: 'hero',
    cat: 'all',
    tag: 'Hero',
    title: 'Clip every make',
    desc: 'Drop in a full game. Every made basket is detected, clipped, and grouped in one pass.',
    meta: '13 min · 74 min game · 110 FPS',
    img: '/images/review-desk',
    widths: [800, 1600],
    width: 1600,
    height: 1000,
    alt: 'HighlightMoment basketball video editor on macOS showing automatically clipped basketball highlights grouped by player',
  },
  {
    id: 'library',
    cat: 'fixed',
    tag: 'Library',
    title: 'Session library',
    desc: 'Multi-segment clips merge cleanly, and 180° mounts flip without re-encoding.',
    meta: 'Multi-part DJI · lossless flip',
    img: '/images/library',
    width: 800,
    height: 500,
    alt: 'HighlightMoment session library on macOS showing imported multi-part basketball game clips',
  },
  {
    id: 'group',
    cat: 'dynamic',
    tag: 'Grouping',
    title: 'Group by scorer',
    desc: 'On-device player clustering separates teammates automatically, keys 1–9 confirm scorers.',
    meta: 'Person Cutout · keys 1–9 · M merge',
    img: '/images/settings-grouping',
    width: 800,
    height: 186,
    alt: 'HighlightMoment player-grouping settings panel showing on-device clustering options',
  },
  {
    id: 'detect',
    cat: 'dynamic',
    tag: 'Detect',
    title: 'Lock the hoop',
    desc: 'An 18 MB CoreML model tracks rim and net to keep made baskets and skip bricks at 100+ FPS.',
    meta: '7 angles · 94% dynamic recall',
    img: '/images/indoor-shoot',
    width: 800,
    height: 450,
    alt: 'Indoor basketball court frame analyzed by HighlightMoment for rim and net detection',
  },
  {
    id: 'export',
    cat: 'fixed',
    tag: 'Export',
    title: 'Ship 9:16 reels',
    desc: 'Export individual makes, a full-game mixtape, or one reel per teammate—landscape or hoop-centered vertical.',
    meta: 'Command+E · 9:16 or landscape',
    img: '/images/street-night-hd',
    width: 800,
    height: 450,
    alt: 'Outdoor night basketball court frame tracked by HighlightMoment dynamic mode',
  },
  {
    id: 'dashboard',
    cat: 'fixed',
    tag: 'Import',
    title: 'Drop in raw film',
    desc: 'Import MP4 or MOV from iPhone, DJI Action, or GoPro—no account, no cloud upload.',
    meta: 'Fixed or Dynamic mode',
    img: '/images/dashboard',
    width: 800,
    height: 500,
    alt: 'HighlightMoment macOS import dashboard showing a basketball game film ready for analysis',
  },
];

export const BENCHMARKS: Benchmark[] = [
  { id: '19', label: '19 min run', fps: 110, time: '4m 19s', frames: '1080p', speed: '4.4x' },
  { id: '26', label: '26 min side', fps: 147, time: '4m 28s', frames: '1080p', speed: '147 FPS' },
  { id: '74', label: '74 min game', fps: 110, time: '13m 13s', frames: '1080p', speed: '110 FPS' },
  { id: '4k', label: '4K clip', fps: 51, time: '3m 03s', frames: '4K', speed: '51 FPS' },
];

export const STEPS: Step[] = [
  { n: '01', title: 'Drop in film', desc: 'Import MP4 or MOV from iPhone, GoPro, DJI Action, or any camcorder. Multi-part clips merge and 180° mounts flip losslessly.' },
  { n: '02', title: 'Lock the hoop', desc: 'Fixed mode auto-calibrates rim and net on a tripod or pole mount. Dynamic mode tracks handheld and panning footage frame-by-frame.' },
  { n: '03', title: 'Group + review', desc: 'On-device clustering sorts clips by scorer. Keys 1–9 assign, X excludes, M merges, Space plays—curate a whole game in minutes.' },
  { n: '04', title: 'Export reels', desc: 'One click exports individual makes, a full-game mixtape, or one hoop-centered 9:16 reel per teammate.' },
];

export const FACTS: Fact[] = [
  { label: 'Product', value: 'HighlightMoment — offline AI basketball video editor & highlights app for macOS' },
  { label: 'Platform', value: 'macOS 15.0+ (Apple Silicon recommended)' },
  { label: 'CoreML model', value: '18 MB on-device; no cloud uploads' },
  { label: 'Measured throughput', value: '110 FPS on a 74-minute 1080p game (13 min 13 s, Apple Silicon)' },
  { label: 'Make recall', value: '94% in dynamic mode (47 / 50 clips across 7 camera angles)' },
  { label: 'Privacy', value: '100% local processing, 0 GB uploaded, no account required' },
  { label: 'Pricing', value: 'Free trial; Personal $29 one-time; Coach / Team $79 one-time (up to 5 Macs)' },
  { label: 'Availability', value: 'Early Access — notarized macOS build' },
  { label: 'Languages', value: 'English, Simplified Chinese' },
  { label: 'Last updated', value: 'December 25, 2026' },
];
