// @ts-check
import { defineConfig } from 'astro/config';

import sitemap from '@astrojs/sitemap';
import tailwindcss from '@tailwindcss/vite';

export default defineConfig({
  site: 'https://senpwai.com',
  trailingSlash: 'never',
  // Emit page.html, not page/index.html, so GitHub Pages serves /page
  // directly instead of redirecting to /page/ away from the canonical URL.
  build: { format: 'file' },
  integrations: [sitemap()],
  vite: {
    plugins: [tailwindcss()]
  }
});
