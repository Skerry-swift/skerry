import { SITE } from '../site';

export function GET() {
  return new Response(`User-agent: *\nDisallow:\n\nSitemap: ${SITE.url}/sitemap.xml\n`);
}
