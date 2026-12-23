import rss from "@astrojs/rss";
import { BLOG, posts } from "../../lib/posts";

export async function GET() {
  return rss({
    title: BLOG.name,
    description: BLOG.description,
    site: "https://openrestore.app/blog/",
    items: (await posts()).map((post) => ({
      title: post.data.title,
      description: post.data.description,
      pubDate: post.data.date,
      link: `/blog/${post.id}/`,
      categories: post.data.tags,
    })),
  });
}
