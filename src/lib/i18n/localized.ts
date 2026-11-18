import { z } from "zod";

/** A localized string map: { en: "...", ar: "...", ru: "..." } (partial allowed). */
export const localizedText = z.record(z.string().regex(/^[a-z]{2}(-[A-Z]{2})?$/), z.string().max(5000));
export type LocalizedText = z.infer<typeof localizedText>;

/**
 * Resolve a localized value. Order: requested locale → fallback locale → any
 * non-empty value. Returns `missing: true` so the UI/admin can flag gaps.
 */
export function pickLocalized(
  value: LocalizedText | null | undefined,
  locale: string,
  fallback = "en",
): { text: string; missing: boolean } {
  if (!value) return { text: "", missing: true };
  const direct = value[locale]?.trim();
  if (direct) return { text: direct, missing: false };
  const fb = value[fallback]?.trim();
  if (fb) return { text: fb, missing: true };
  const any = Object.values(value).find((v) => v?.trim());
  return { text: any ?? "", missing: true };
}

export const t = (value: LocalizedText | null | undefined, locale: string, fallback = "en") =>
  pickLocalized(value, locale, fallback).text;

/** Share of locales that have a non-empty value (for completeness indicators). */
export function completeness(value: LocalizedText | null | undefined, locales: readonly string[]): number {
  if (!locales.length) return 1;
  const filled = locales.filter((l) => value?.[l]?.trim()).length;
  return filled / locales.length;
}
