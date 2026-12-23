import mdx from "@astrojs/mdx";
import sitemap from "@astrojs/sitemap";
import { defineConfig } from "astro/config";

export default defineConfig({
  site: "https://openrestore.app",
  trailingSlash: "always",
  integrations: [mdx(), sitemap()],
  markdown: { shikiConfig: { theme: "github-dark-dimmed" } },
});
