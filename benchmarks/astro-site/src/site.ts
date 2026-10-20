// The same site identity, head and JSON-LD that swift-astro writes, so both builds do the
// same work per page.
export const SITE = {
  name: 'Field Notes',
  url: 'https://fieldnotes.example',
  description: 'A 5,000-post benchmark blog.',
  language: 'en-US',
  author: 'Ada Example',
};

const fmt = new Intl.DateTimeFormat('en-US', { year: 'numeric', month: 'long', day: 'numeric', timeZone: 'UTC' });
export const displayDate = (d: Date) => fmt.format(d);
export const isoDay = (d: Date) => d.toISOString().slice(0, 10);
export const isoTimestamp = (d: Date) => d.toISOString().replace(/\.\d{3}Z$/, 'Z');

/** JSON for a <script type="application/ld+json">, with the same escapes swift-astro uses. */
export function ldJSON(value: unknown): string {
  return JSON.stringify(value)
    .replace(/</g, '\\u003c').replace(/>/g, '\\u003e').replace(/&/g, '\\u0026')
    .replace(/\u2028/g, '\\u2028').replace(/\u2029/g, '\\u2029');
}

export const website = {
  '@type': 'WebSite', '@id': `${SITE.url}/#website`, url: `${SITE.url}/`, name: SITE.name,
  description: SITE.description, inLanguage: SITE.language, publisher: { '@id': `${SITE.url}/#publisher` },
};
export const publisher = { '@type': 'Person', '@id': `${SITE.url}/#publisher`, name: SITE.author, url: `${SITE.url}/` };

export function articleGraph(path: string, title: string, summary: string, date: Date) {
  const url = SITE.url + path;
  return {
    '@context': 'https://schema.org',
    '@graph': [
      website, publisher,
      { '@type': 'WebPage', '@id': `${url}#webpage`, url, name: title, description: summary,
        isPartOf: { '@id': `${SITE.url}/#website` }, inLanguage: SITE.language, mainEntity: { '@id': `${url}#article` } },
      { '@type': 'BlogPosting', '@id': `${url}#article`, headline: title, description: summary,
        datePublished: isoTimestamp(date), dateModified: isoTimestamp(date),
        author: { '@id': `${SITE.url}/#publisher` }, publisher: { '@id': `${SITE.url}/#publisher` },
        mainEntityOfPage: { '@id': `${url}#webpage` }, inLanguage: SITE.language },
    ],
  };
}

export function collectionGraph(items: { path: string; name: string }[]) {
  const url = `${SITE.url}/`;
  return {
    '@context': 'https://schema.org',
    '@graph': [
      website, publisher,
      { '@type': 'CollectionPage', '@id': `${url}#webpage`, url, name: SITE.name, description: SITE.description,
        isPartOf: { '@id': `${SITE.url}/#website` }, inLanguage: SITE.language,
        mainEntity: { '@type': 'ItemList', numberOfItems: items.length, itemListElement: items.map((item, i) => (
          { '@type': 'ListItem', position: i + 1, url: SITE.url + item.path, name: item.name })) } },
    ],
  };
}
