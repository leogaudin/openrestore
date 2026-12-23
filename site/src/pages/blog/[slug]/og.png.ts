import type { APIRoute, GetStaticPaths } from "astro";
import { card, png } from "../../../lib/card";
import { day, minutes, type Post, posts } from "../../../lib/posts";

export const getStaticPaths = (async () =>
  (await posts()).map((post) => ({ params: { slug: post.id }, props: { post } }))) satisfies GetStaticPaths;

export const GET: APIRoute<{ post: Post }> = async ({ props: { post } }) =>
  png(await card(post.data.title, `${post.data.author} · ${day(post.data.date)} · ${minutes(post)} min read`));
