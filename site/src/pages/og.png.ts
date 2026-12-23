import type { APIRoute } from "astro";
import { card, png } from "../lib/card";

export const GET: APIRoute = async () =>
  png(await card("Restore and enlarge old photos on your Mac", "Nothing is uploaded"));
