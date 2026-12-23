import type { APIRoute } from "astro";
import { card, png } from "../../lib/card";
import { BLOG } from "../../lib/posts";

export const GET: APIRoute = async () => png(await card(BLOG.title, "openrestore.app/blog"));
