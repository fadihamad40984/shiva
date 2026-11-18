import "server-only";
import { cache } from "react";
import { createSupabasePublicClient } from "@/lib/supabase/server";
import type { LocalizedText } from "@/lib/i18n/localized";
import { parseBlocks, type ParsedBlock } from "@/lib/blocks/schema";

/**
 * Public, read-only content access. Everything here runs as the anon role,
 * so RLS guarantees only published data is returned. When Supabase is not
 * configured these return `null`/empty and the UI shows a setup state —
 * never invented content.
 */

export type Branding = {
  siteName: string;
  tagline?: LocalizedText;
  subtitle?: LocalizedText;
  copyright?: LocalizedText;
  logo?: string | null;
  logoDark?: string | null;
  favicon?: string | null;
  ogImage?: string | null;
};

export type Founder = {
  name: string;
  title?: LocalizedText;
  education?: LocalizedText;
  bio?: LocalizedText;
  interests?: string[];
  avatar?: string | null;
  cv?: string | null;
};

export type PublicSettings = {
  branding: Branding;
  founder: Founder | null;
  theme: unknown;
  maintenance: { enabled: boolean; message?: LocalizedText } | null;
  features: Record<string, boolean>;
};

export type LocaleRow = {
  code: string;
  native_name: string;
  direction: "ltr" | "rtl";
  enabled: boolean;
  is_default: boolean;
  is_fallback: boolean;
};

export type NavItem = {
  id: string;
  label: LocalizedText;
  link_type: "internal" | "external";
  href: string;
  open_in_new_tab: boolean;
  parent_id: string | null;
};

export const getPublicSettings = cache(async (): Promise<PublicSettings | null> => {
  const sb = createSupabasePublicClient();
  if (!sb) return null;
  const { data, error } = await sb.from("site_settings").select("key, value").eq("is_public", true);
  if (error || !data) {
    console.error("[settings] failed to load", error?.message);
    return null;
  }
  const map = Object.fromEntries(data.map((r) => [r.key, r.value]));
  return {
    branding: (map.branding as Branding) ?? { siteName: "SH!VA" },
    founder: (map.founder as Founder) ?? null,
    theme: map.theme,
    maintenance: (map.maintenance as PublicSettings["maintenance"]) ?? null,
    features: (map.features as Record<string, boolean>) ?? {},
  };
});

export const getLocales = cache(async (): Promise<LocaleRow[] | null> => {
  const sb = createSupabasePublicClient();
  if (!sb) return null;
  const { data, error } = await sb
    .from("locales")
    .select("code, native_name, direction, enabled, is_default, is_fallback")
    .order("sort_order");
  if (error) return null;
  return data as LocaleRow[];
});

export const getMenu = cache(async (menuKey: string): Promise<NavItem[]> => {
  const sb = createSupabasePublicClient();
  if (!sb) return [];
  const { data } = await sb
    .from("navigation_items")
    .select("id, label, link_type, href, open_in_new_tab, parent_id, navigation_menus!inner(key)")
    .eq("navigation_menus.key", menuKey)
    .order("sort_order");
  return (data ?? []).map((row) => {
    const { navigation_menus, ...rest } = row;
    void navigation_menus;
    return rest as NavItem;
  });
});

export const getSocialLinks = cache(async (placement: string) => {
  const sb = createSupabasePublicClient();
  if (!sb) return [];
  const { data } = await sb
    .from("social_links")
    .select("id, platform, value, label")
    .contains("placements", [placement])
    .order("sort_order");
  return (data ?? []) as { id: string; platform: string; value: string; label: LocalizedText | null }[];
});

export async function getPublishedUiStrings(locale: string) {
  const sb = createSupabasePublicClient();
  if (!sb) return [];
  const { data } = await sb.from("published_ui_strings").select("namespace, key, value").eq("locale", locale);
  return (data ?? []) as { namespace: string; key: string; value: string }[];
}

export type PublishedPage = {
  key: string;
  translations: { locale: string; title: string; slug: string; seo_title: string | null; seo_description: string | null; noindex: boolean }[];
  blocks: ParsedBlock[];
};

export const getPublishedPage = cache(async (key: string): Promise<PublishedPage | null> => {
  const sb = createSupabasePublicClient();
  if (!sb) return null;
  const { data: page } = await sb
    .from("pages")
    .select("key, published_revision_id, page_translations(locale, title, slug, seo_title, seo_description, noindex)")
    .eq("key", key)
    .maybeSingle();
  if (!page?.published_revision_id) return null;
  const { data: rev } = await sb.from("page_revisions").select("blocks").eq("id", page.published_revision_id).single();
  const { blocks, errors } = parseBlocks(rev?.blocks);
  if (errors.length) console.warn(`[page:${key}] skipped invalid blocks`, errors);
  return { key: page.key, translations: page.page_translations ?? [], blocks };
});

/** Real counts only — computed from published rows. */
export const getPublicStats = cache(async () => {
  const sb = createSupabasePublicClient();
  if (!sb) return null;
  const head = { count: "exact" as const, head: true };
  const [tools, research, writeups, projects] = await Promise.all([
    sb.from("tools").select("id", head),
    sb.from("research_articles").select("id", head),
    sb.from("research_articles").select("id", head).eq("kind", "writeup"),
    sb.from("projects").select("id", head).in("project_status", ["completed", "maintained"]),
  ]).then((rs) => rs.map((r) => r.count ?? 0));
  const { data: dl } = await sb.from("tools").select("download_count");
  const downloads = (dl ?? []).reduce((s, r) => s + Number(r.download_count ?? 0), 0);
  return { tools, research, writeups, projects, downloads };
});
