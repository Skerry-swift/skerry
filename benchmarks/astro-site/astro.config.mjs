// @ts-check
import { defineConfig } from 'astro/config';
import { satteri } from '@astrojs/markdown-satteri';

// BENCH_ASTRO_DEFAULTS=1 keeps Astro 7's Markdown defaults: the Sätteri processor with GFM
// and smart punctuation, and Shiki highlighting. Without it, smart punctuation and
// highlighting are off so the Markdown output matches cmark-gfm on the swift-astro side.
const defaults = process.env.BENCH_ASTRO_DEFAULTS === '1';
// Tuning knobs for the follow-up benchmark (all off unless set):
//   BENCH_ASTRO_CONCURRENCY=N   build.concurrency (default 1)
//   BENCH_ASTRO_PARALLEL=1      experimental.parallelPrerender (worker threads)
//   BENCH_ASTRO_WORKERS=N       its worker count
//   BENCH_ASTRO_INCREMENTAL=1   experimental.incrementalBuild
const env = process.env;
const concurrency = env.BENCH_ASTRO_CONCURRENCY ? Number(env.BENCH_ASTRO_CONCURRENCY) : undefined;
const parallelPrerender = env.BENCH_ASTRO_PARALLEL === '1'
  ? (env.BENCH_ASTRO_WORKERS ? { workers: Number(env.BENCH_ASTRO_WORKERS) } : true)
  : undefined;
const incrementalBuild = env.BENCH_ASTRO_INCREMENTAL === '1' ? true : undefined;

export default defineConfig({
  site: 'https://fieldnotes.example',
  trailingSlash: 'always',
  // Outputs and caches live in *.noindex folders so Spotlight does not re-index them
  // during the benchmark (the swift-astro side does the same).
  outDir: './dist.noindex',
  cacheDir: './cache.noindex',
  vite: { cacheDir: './cache.noindex/vite' },
  build: {
    format: 'directory',
    // swift-astro links styles.css as a hashed file; do the same instead of inlining it.
    inlineStylesheets: 'never',
    ...(concurrency ? { concurrency } : {}),
  },
  experimental: {
    ...(parallelPrerender ? { parallelPrerender } : {}),
    ...(incrementalBuild ? { incrementalBuild } : {}),
  },
  markdown: defaults
    ? {}
    : { syntaxHighlight: false, processor: satteri({ features: { gfm: true, smartPunctuation: false } }) },
});
