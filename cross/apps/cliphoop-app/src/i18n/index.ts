import enMessages from './locales/en.json';
import zhCnMessages from './locales/zh-CN.json';

export type Locale = 'en' | 'zh-CN';

type MessageTree = Record<string, unknown>;

export const LOCALES: Record<Locale, MessageTree> = {
  en: enMessages as MessageTree,
  'zh-CN': zhCnMessages as MessageTree,
};

export const LOCALE_STORAGE_KEY = 'cliphoop.locale';

/**
 * Non-Chinese system locales default to English ('en').
 * Any zh / zh-CN / zh-Hans / zh-Hant / zh-TW / zh-HK language resolves to 'zh-CN'.
 */
export function detectDefaultLocale(
  systemLanguages?: readonly string[] | string | null
): Locale {
  const candidates: string[] = [];

  if (typeof systemLanguages === 'string') {
    candidates.push(systemLanguages);
  } else if (Array.isArray(systemLanguages)) {
    candidates.push(...systemLanguages);
  } else if (typeof navigator !== 'undefined') {
    if (Array.isArray(navigator.languages) && navigator.languages.length > 0) {
      candidates.push(...navigator.languages);
    }
    if (navigator.language) {
      candidates.push(navigator.language);
    }
  }

  const primary = (candidates[0] ?? '').trim().toLowerCase();
  if (primary.startsWith('zh')) {
    return 'zh-CN';
  }
  return 'en';
}

export function lookupKey(tree: MessageTree, keyPath: string): string | undefined {
  const segments = keyPath.split('.');
  let current: unknown = tree;
  for (const seg of segments) {
    if (current && typeof current === 'object' && seg in (current as Record<string, unknown>)) {
      current = (current as Record<string, unknown>)[seg];
    } else {
      return undefined;
    }
  }
  return typeof current === 'string' ? current : undefined;
}

export function formatMessage(
  template: string,
  args: Array<string | number> = []
): string {
  if (args.length === 0) {
    return template.replace(/%%/g, '%');
  }

  let argIdx = 0;
  let formatted = template.replace(
    /%%|%(\.(\d+))?([@df])/g,
    (match, _dotGroup, precision, spec) => {
      if (match === '%%') return '%';
      const val = args[argIdx++];
      if (val === undefined) return match;
      if (spec === 'f') {
        const num = Number(val);
        if (!Number.isFinite(num)) return String(val);
        return precision ? num.toFixed(Number(precision)) : String(num);
      }
      if (spec === 'd') {
        const num = Number(val);
        return Number.isFinite(num) ? String(Math.trunc(num)) : String(val);
      }
      return String(val);
    }
  );

  formatted = formatted.replace(/\{(\d+)\}/g, (match, idxStr) => {
    const val = args[Number(idxStr)];
    return val === undefined ? match : String(val);
  });

  return formatted;
}

export function translate(
  locale: Locale,
  keyPath: string,
  ...args: Array<string | number>
): string {
  const value =
    lookupKey(LOCALES[locale], keyPath) ??
    lookupKey(LOCALES.en, keyPath) ??
    keyPath;
  return formatMessage(value, args);
}

export function flattenKeys(
  obj: MessageTree,
  prefix = ''
): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [k, v] of Object.entries(obj)) {
    const nextKey = prefix ? `${prefix}.${k}` : k;
    if (typeof v === 'string') {
      out[nextKey] = v;
    } else if (v && typeof v === 'object') {
      Object.assign(out, flattenKeys(v as MessageTree, nextKey));
    }
  }
  return out;
}
