// What the pages, the feed, the cards and the Markdown copies all say about a post.
import { type CollectionEntry, getCollection } from "astro:content";

export type Post = CollectionEntry<"posts">;

export const BLOG = {
  name: "OpenRestore blog",
  title: "Old photos, new pixels",
  description: "How to bring old photos back, and what we measured while building an app that does it.",
};

/** Every post, newest first; the drafts too only when the build sets DRAFTS=1. */
export async function posts(): Promise<Post[]> {
  const drafts = process.env.DRAFTS === "1";
  return (await getCollection("posts", (post) => drafts || !post.data.draft)).sort(
    (a, b) => b.data.date.valueOf() - a.data.date.valueOf(),
  );
}

export const isoDay = (d: Date): string => d.toISOString().slice(0, 10);

export const day = (d: Date): string =>
  d.toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric", timeZone: "UTC" });

/** The post as plain Markdown, each picture replaced by what it shows, for readers that want the text alone. */
export function markdown(post: Post): string {
  const body = (post.body ?? "")
    .replace(/^import .*\n/gm, "")
    .replace(/<p class="lede">([\s\S]*?)<\/p>/g, "$1")
    .replace(/!\[([^\]]*)\]\([^)]*\)/g, "*[Picture on the web page: $1]*")
    .trim();
  const { title, description, author, date } = post.data;
  return `# ${title}\n\n${description}\n\n${author}, ${day(date)}. On the web: https://openrestore.app/blog/${post.id}/\n\n${body}\n`;
}

/** Minutes to read, at 230 words a minute. */
export const minutes = (post: Post): number => Math.max(1, Math.round(markdown(post).split(/\s+/).length / 230));
