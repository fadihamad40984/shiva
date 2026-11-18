import { z } from "zod";
import { localizedText } from "@/lib/i18n/localized";
import { isSafeHref } from "@/lib/safe-url";

/**
 * Page-builder block schemas. Every block config is validated with these
 * before it is written (admin) AND before it is rendered (public), so a
 * malformed or malicious JSONB row can never reach the DOM unvalidated.
 * No block accepts raw HTML or script.
 */
const safeHref = z.string().refine(isSafeHref, "Unsafe or invalid link");

const button = z.object({
  label: localizedText,
  href: safeHref,
  variant: z.enum(["primary", "secondary", "ghost"]).default("primary"),
});

const heading = localizedText.optional();
const limit = z.number().int().min(1).max(24).default(6);

export const blockSchemas = {
  hero: z.object({
    heading: localizedText,
    tagline: localizedText.optional(),
    description: localizedText.optional(),
    buttons: z.array(button).max(3).default([]),
    showTerminal: z.boolean().default(true),
    backgroundMediaId: z.uuid().optional(),
  }),
  heading: z.object({ text: localizedText, level: z.union([z.literal(2), z.literal(3)]).default(2) }),
  paragraph: z.object({ text: localizedText }),
  founder_intro: z.object({ heading }),
  tool_showcase: z.object({ heading, limit, featuredOnly: z.boolean().default(true) }),
  research_showcase: z.object({ heading, limit }),
  project_showcase: z.object({ heading, limit, featuredOnly: z.boolean().default(true) }),
  statistics: z.object({ heading }),
  cta: z.object({ heading: localizedText, description: localizedText.optional(), button }),
  divider: z.object({}),
  spacer: z.object({ size: z.enum(["sm", "md", "lg"]).default("md") }),
  code_snippet: z.object({ code: z.string().max(20000), language: z.string().max(30).default("text") }),
  announcement: z.object({ text: localizedText, href: safeHref.optional() }),
} as const;

export type BlockType = keyof typeof blockSchemas;
export type BlockConfig<T extends BlockType> = z.infer<(typeof blockSchemas)[T]>;

export type ParsedBlock = {
  [K in BlockType]: { id: string; type: K; config: BlockConfig<K> };
}[BlockType];

export const isBlockType = (t: string): t is BlockType => Object.hasOwn(blockSchemas, t);

/** Parse raw revision blocks; invalid/unknown blocks are dropped (and reported). */
export function parseBlocks(raw: unknown): { blocks: ParsedBlock[]; errors: string[] } {
  const errors: string[] = [];
  const blocks: ParsedBlock[] = [];
  if (!Array.isArray(raw)) return { blocks, errors: ["Revision blocks are not an array"] };
  for (const item of raw) {
    const id = typeof item?.id === "string" ? item.id : "unknown";
    const type = typeof item?.type === "string" ? item.type : "";
    if (!isBlockType(type)) {
      errors.push(`Unknown block type "${type}" (${id})`);
      continue;
    }
    const res = blockSchemas[type].safeParse(item.config ?? {});
    if (!res.success) {
      errors.push(`Invalid ${type} block (${id}): ${res.error.issues[0]?.message}`);
      continue;
    }
    blocks.push({ id, type, config: res.data } as ParsedBlock);
  }
  return { blocks, errors };
}
