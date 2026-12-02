// schema.org data that Google reads for rich results. Layout emits the
// site-wide nodes on every page; pages add their own through `structuredData`.
type Node = Record<string, unknown>;

const site = 'https://senpwai.com';
const repository = 'https://github.com/SenZmaKi/Senpwai';
const organizationId = `${site}/#organization`;

const community = [
  repository,
  'https://discord.gg/invite/e9UxkuyDX2',
  'https://www.reddit.com/r/Senpwai',
];

export const siteNodes: Node[] = [
  {
    '@type': 'Organization',
    '@id': organizationId,
    name: 'Senpwai',
    url: site,
    logo: `${site}/images/senpwai-icon.webp`,
    sameAs: community,
  },
  {
    '@type': 'WebSite',
    '@id': `${site}/#website`,
    name: 'Senpwai',
    url: site,
    publisher: { '@id': organizationId },
  },
];

export function softwareApplication(version?: string): Node {
  return {
    '@type': 'SoftwareApplication',
    '@id': `${site}/#app`,
    name: 'Senpwai',
    description:
      'Open-source app for tracking anime and batch downloading episodes from extensions you install.',
    applicationCategory: 'MultimediaApplication',
    operatingSystem: 'Windows, macOS, Linux, Android',
    isAccessibleForFree: true,
    offers: { '@type': 'Offer', price: '0', priceCurrency: 'USD' },
    downloadUrl: `${site}/download`,
    installUrl: `${site}/download`,
    codeRepository: repository,
    publisher: { '@id': organizationId },
    sameAs: community,
    ...(version && { softwareVersion: version }),
  };
}

export function breadcrumb(name: string, path: string): Node {
  return {
    '@type': 'BreadcrumbList',
    itemListElement: [
      { '@type': 'ListItem', position: 1, name: 'Home', item: site },
      { '@type': 'ListItem', position: 2, name, item: `${site}${path}` },
    ],
  };
}

export function faqPage(faqs: { question: string; answer: string }[]): Node {
  return {
    '@type': 'FAQPage',
    mainEntity: faqs.map(({ question, answer }) => ({
      '@type': 'Question',
      name: question,
      acceptedAnswer: { '@type': 'Answer', text: answer },
    })),
  };
}
