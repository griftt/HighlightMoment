import { FAQS, STEPS } from '../data/content';

export interface SiteSchemaContext {
  siteUrl: string;
  contactEmail: string;
  lastUpdated: string;
}

export function buildBreadcrumbSchema(
  siteUrl: string,
  items: { name: string; path: string }[]
): Record<string, unknown> {
  return {
    '@context': 'https://schema.org',
    '@type': 'BreadcrumbList',
    itemListElement: items.map((item, index) => ({
      '@type': 'ListItem',
      position: index + 1,
      name: item.name,
      item: `${siteUrl}${item.path}`,
    })),
  };
}

export function buildSiteSchemas({
  siteUrl,
  contactEmail,
  lastUpdated,
}: SiteSchemaContext): Record<string, unknown>[] {
  const softwareSchema = {
    '@context': 'https://schema.org',
    '@type': 'SoftwareApplication',
    '@id': `${siteUrl}/#software`,
    name: 'HighlightMoment',
    alternateName: 'HighlightMoment — Basketball Highlights App for Mac',
    applicationCategory: 'MultimediaApplication',
    applicationSubCategory: 'Basketball Video Editor',
    operatingSystem: 'macOS 15.0+',
    url: siteUrl,
    description:
      'Offline AI basketball video editor and highlights app for Mac. Automatically detects made baskets, groups clips by player, and exports hoop-centered 9:16 vertical reels with zero cloud uploads.',
    image: `${siteUrl}/images/og-review-desk.jpg`,
    screenshot: `${siteUrl}/images/og-review-desk.jpg`,
    softwareRequirements: 'macOS 15.0+; Apple Silicon recommended',
    featureList: [
      '100% offline local CoreML processing on Apple Silicon',
      'Automatic rim and net tracking for fixed and handheld cameras',
      'Lossless made-basket clipping without re-encoding',
      'On-device player grouping and keyboard-first review desk',
      'Hoop-centered 9:16 vertical export for Instagram Reels, TikTok, and YouTube Shorts',
    ],
    dateModified: lastUpdated,
    offers: [
      {
        '@type': 'Offer',
        name: 'Free trial',
        price: '0',
        priceCurrency: 'USD',
        availability: 'https://schema.org/InStock',
        url: `${siteUrl}/#pricing`,
      },
      {
        '@type': 'Offer',
        name: 'Personal (Early bird)',
        price: '29',
        priceCurrency: 'USD',
        availability: 'https://schema.org/PreOrder',
        url: `${siteUrl}/#pricing`,
      },
      {
        '@type': 'Offer',
        name: 'Coach / Team Pack (Early bird)',
        price: '79',
        priceCurrency: 'USD',
        availability: 'https://schema.org/PreOrder',
        url: `${siteUrl}/#pricing`,
      },
    ],
  };

  const productSchema = {
    '@context': 'https://schema.org',
    '@type': 'Product',
    '@id': `${siteUrl}/#product`,
    name: 'HighlightMoment — Offline AI Basketball Video Editor & Highlights App for Mac',
    description:
      'Basketball video editor for Mac that finds every made basket in a full game, groups clips by player, and exports 9:16 reels — 100% offline with no subscriptions.',
    brand: { '@type': 'Brand', name: 'HighlightMoment' },
    category: 'Video Editing Software',
    image: [`${siteUrl}/images/og-review-desk.jpg`],
    url: siteUrl,
    offers: [
      {
        '@type': 'Offer',
        name: 'Free trial',
        price: '0',
        priceCurrency: 'USD',
        availability: 'https://schema.org/InStock',
        url: `${siteUrl}/#pricing`,
      },
      {
        '@type': 'Offer',
        name: 'Personal',
        description: 'One-time purchase for 1 Mac, all future updates, hoop-centered 9:16 export.',
        price: '29',
        priceCurrency: 'USD',
        availability: 'https://schema.org/PreOrder',
        url: `${siteUrl}/#pricing`,
      },
      {
        '@type': 'Offer',
        name: 'Coach / Team',
        description: 'One-time purchase for up to 5 Macs, one reel per teammate, priority support.',
        price: '79',
        priceCurrency: 'USD',
        availability: 'https://schema.org/PreOrder',
        url: `${siteUrl}/#pricing`,
      },
    ],
  };

  const organizationSchema = {
    '@context': 'https://schema.org',
    '@type': 'Organization',
    '@id': `${siteUrl}/#organization`,
    name: 'HighlightMoment',
    url: siteUrl,
    logo: `${siteUrl}/images/app-icon.png`,
    email: contactEmail,
    description:
      'Maker of HighlightMoment, an offline AI basketball video editor and highlights app for macOS that runs locally on Apple Silicon.',
    contactPoint: {
      '@type': 'ContactPoint',
      email: contactEmail,
      contactType: 'customer support',
    },
  };

  const webPageSchema = {
    '@context': 'https://schema.org',
    '@type': 'WebPage',
    '@id': `${siteUrl}/#webpage`,
    url: siteUrl,
    name: 'HighlightMoment — AI Basketball Video Editor for Mac, Offline',
    description:
      'Offline basketball highlights app for Mac. Drop in a game: AI finds every make, groups clips by player, and exports 9:16 reels — no cloud, no subscriptions.',
    inLanguage: ['en', 'zh-CN'],
    dateModified: lastUpdated,
    about: { '@id': `${siteUrl}/#software` },
    publisher: { '@id': `${siteUrl}/#organization` },
  };

  const faqSchema = {
    '@context': 'https://schema.org',
    '@type': 'FAQPage',
    mainEntity: FAQS.map((item) => ({
      '@type': 'Question',
      name: item.q,
      acceptedAnswer: {
        '@type': 'Answer',
        text: item.a,
      },
    })),
  };

  const howToSchema = {
    '@context': 'https://schema.org',
    '@type': 'HowTo',
    name: 'How to make basketball highlights in 4 steps with HighlightMoment',
    description:
      'HighlightMoment is an offline basketball video editor for macOS: import game film, lock the hoop, let on-device AI group made baskets by scorer, then export 9:16 reels.',
    url: `${siteUrl}/#workflow`,
    tool: { '@type': 'HowToTool', name: 'HighlightMoment for macOS 15.0+' },
    step: STEPS.map((step, index) => ({
      '@type': 'HowToStep',
      position: index + 1,
      name: step.title,
      text: step.desc,
      url: `${siteUrl}/#workflow`,
    })),
  };

  return [softwareSchema, productSchema, howToSchema, faqSchema, organizationSchema, webPageSchema];
}
