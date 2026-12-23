// The picture a link shows in a chat, a feed or a search result (og:image), drawn at build time.
import { readFile } from "node:fs/promises";
import satori from "satori";
import sharp from "sharp";

export const CARD = { width: 1200, height: 630 };

interface Node {
  type: string;
  props: { style?: Record<string, string | number>; src?: string; children?: (Node | string)[] };
}

const div = (style: Node["props"]["style"], ...children: (Node | string)[]): Node => ({
  type: "div",
  props: { style: { display: "flex", ...style }, children },
});

/** The card as PNG bytes: the app's name, a big line, and a small one under it. */
export async function card(title: string, footer: string): Promise<Uint8Array<ArrayBuffer>> {
  const [inter, icon] = await Promise.all([readFile("fonts/Inter.ttf"), readFile("public/icon-512.png")]);
  const tree = div(
    {
      ...CARD,
      boxSizing: "border-box",
      flexDirection: "column",
      justifyContent: "space-between",
      padding: "72px 80px",
      background: "#0c0c0e",
      color: "#f4f4f1",
      fontFamily: "Inter",
    },
    div(
      { alignItems: "center", gap: 22, fontSize: 40 },
      { type: "img", props: { src: `data:image/png;base64,${icon.toString("base64")}`, style: { width: 88, height: 88 } } },
      "OpenRestore",
    ),
    div({ fontSize: title.length > 50 ? 66 : 80, lineHeight: 1.1, letterSpacing: -2, width: "100%" }, title),
    div({ fontSize: 30, color: "#f05840" }, footer),
  );
  const svg = await satori(tree, { ...CARD, fonts: [{ name: "Inter", data: inter, weight: 400, style: "normal" }] });
  return Uint8Array.from(await sharp(Buffer.from(svg)).png().toBuffer());
}

export const png = (bytes: Uint8Array<ArrayBuffer>) => new Response(bytes, { headers: { "Content-Type": "image/png" } });
