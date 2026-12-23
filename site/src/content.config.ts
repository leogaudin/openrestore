import { defineCollection } from "astro:content";
import { glob } from "astro/loaders";
import { z } from "astro/zod";

// A post is an MDX file in src/content/posts; its file name is its address (/blog/<name>/).
export const collections = {
  posts: defineCollection({
    loader: glob({ pattern: "*.mdx", base: "./src/content/posts" }),
    schema: z.object({
      title: z.string(),
      /** For search results and link cards: about 150 characters. */
      description: z.string().max(200),
      date: z.coerce.date(),
      /** When the post last changed in substance, if it has since it was published. */
      updated: z.coerce.date().optional(),
      author: z.string(),
      /** Left out of the site unless the build sets DRAFTS=1. */
      draft: z.boolean().default(false),
      tags: z.array(z.string()).default([]),
    }),
  }),
};
