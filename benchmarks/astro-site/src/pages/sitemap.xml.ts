import { getCollection } from 'astro:content';
import { SITE, isoDay } from '../site';

// The same single sitemap.xml swift-astro writes (home, then every post with lastmod),
// rather than @astrojs/sitemap's sitemap-index.xml + sitemap-0.xml.
export async function GET() {
  const posts = await getCollection('posts');
  const urls = [`  <url><loc>${SITE.url}/</loc></url>`].concat(
    posts.map((p) => `  <url><loc>${SITE.url}/posts/${p.id}/</loc><lastmod>${isoDay(p.data.date)}</lastmod></url>`),
  );
  return new Response(
    `<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n${urls.join('\n')}\n</urlset>\n`,
    { headers: { 'Content-Type': 'application/xml' } },
  );
}
