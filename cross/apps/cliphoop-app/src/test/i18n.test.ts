import { describe, expect, it } from 'vitest';
import {
  detectDefaultLocale,
  flattenKeys,
  formatMessage,
  LOCALES,
  translate,
} from '../i18n';

describe('ClipHoop i18n integrity', () => {
  const enFlat = flattenKeys(LOCALES.en);
  const zhFlat = flattenKeys(LOCALES['zh-CN']);

  it('keeps identical key trees and non-empty strings across en.json and zh-CN.json', () => {
    const enKeys = Object.keys(enFlat).sort();
    const zhKeys = Object.keys(zhFlat).sort();

    expect(enKeys.length).toBeGreaterThanOrEqual(500);
    expect(enKeys).toEqual(zhKeys);

    for (const key of enKeys) {
      expect(enFlat[key].trim().length, `empty en key: ${key}`).toBeGreaterThan(0);
      expect(zhFlat[key].trim().length, `empty zh-CN key: ${key}`).toBeGreaterThan(0);
    }
  });

  it('enforces ClipHoop branding and removes BYOK / paywall / macOS-only leftovers', () => {
    expect(translate('en', 'common.app_name')).toBe('ClipHoop');
    expect(translate('zh-CN', 'common.app_name')).toBe('ClipHoop');
    expect(translate('en', 'settings.app_title')).toBe('ClipHoop');
    expect(translate('zh-CN', 'settings.app_title')).toBe('ClipHoop');

    const forbidden =
      /HighlightMoment|Highlight Moment|BYOK|API Key|Gemini|OpenAI|Apple Silicon|Reveal in Finder|在 Finder 中显示|付费|订阅|密钥/i;

    for (const [key, val] of Object.entries(enFlat)) {
      expect(val, `forbidden token in en.${key}`).not.toMatch(forbidden);
    }
    for (const [key, val] of Object.entries(zhFlat)) {
      expect(val, `forbidden token in zh-CN.${key}`).not.toMatch(forbidden);
    }
  });

  it('defaults non-Chinese locales to English and Chinese locales to zh-CN', () => {
    expect(detectDefaultLocale('en-US')).toBe('en');
    expect(detectDefaultLocale('ja-JP')).toBe('en');
    expect(detectDefaultLocale('fr-FR')).toBe('en');
    expect(detectDefaultLocale('de-DE')).toBe('en');
    expect(detectDefaultLocale('')).toBe('en');
    expect(detectDefaultLocale(['es-ES', 'en-US'])).toBe('en');

    expect(detectDefaultLocale('zh-CN')).toBe('zh-CN');
    expect(detectDefaultLocale('zh-Hans-CN')).toBe('zh-CN');
    expect(detectDefaultLocale('zh-TW')).toBe('zh-CN');
    expect(detectDefaultLocale(['zh-HK', 'en-US'])).toBe('zh-CN');
  });

  it('formats printf-style and positional placeholders cleanly', () => {
    expect(formatMessage('Processed %d video(s) and %d clip(s)', [2, 7])).toBe(
      'Processed 2 video(s) and 7 clip(s)'
    );
    expect(formatMessage('Lead %.1fs · %@ · %d%%', [4, 'SWISH', 96])).toBe(
      'Lead 4.0s · SWISH · 96%'
    );
    expect(formatMessage('Hello {0}', ['ClipHoop'])).toBe('Hello ClipHoop');
  });
});
