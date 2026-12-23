// /blog/<post>.md: the post as plain Markdown, which the page names in its head.
import type { APIRoute, GetStaticPaths } from "astro";
import { markdown, type Post, posts } from "../../lib/posts";

export const getStaticPaths = (async () =>
  (await posts()).map((post) => ({ params: { slug: post.id }, props: { post } }))) satisfies GetStaticPaths;

export const GET: APIRoute<{ post: Post }> = ({ props: { post } }) =>
  new Response(markdown(post), { headers: { "Content-Type": "text/markdown; charset=utf-8" } });
