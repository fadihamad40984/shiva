import "server-only";
import { cache } from "react";
import { createSupabasePublicClient } from "@/lib/supabase/server";

export type ToolCard = {
  id: string;
  slug: string;
  platforms: string[];
  name: string;
  shortDescription: string | null;
  version: string | null;
  categoryName: Record<string, string> | null;
};

function pickTranslation<T extends { locale: string }>(rows: T[] | null | undefined, locale: string, fallback = "en") {
  if (!rows?.length) return undefined;
  return rows.find((r) => r.locale === locale) ?? rows.find((r) => r.locale === fallback) ?? rows[0];
}

export const getFeaturedTools = cache(async (locale: string, limit: number, featuredOnly: boolean): Promise<ToolCard[]> => {
  const sb = createSupabasePublicClient();
  if (!sb) return [];
  let q = sb
    .from("tools")
    .select("id, slug, platforms, tool_translations(locale, name, short_description), tool_versions(version, is_latest), categories(name)")
    .order("sort_order")
    .limit(limit);
  if (featuredOnly) q = q.eq("is_featured", true);
  const { data } = await q;
  return (data ?? []).map((row) => {
    const tr = pickTranslation(row.tool_translations, locale);
    const latest = row.tool_versions?.find((v) => v.is_latest);
    const cat = row.categories as unknown as { name: Record<string, string> } | null;
    return {
      id: row.id,
      slug: row.slug,
      platforms: row.platforms ?? [],
      name: tr?.name ?? row.slug,
      shortDescription: tr?.short_description ?? null,
      version: latest?.version ?? null,
      categoryName: cat?.name ?? null,
    };
  });
});

export const getLatestResearch = cache(async (locale: string, limit: number) => {
  const sb = createSupabasePublicClient();
  if (!sb) return [];
  const { data } = await sb
    .from("research_articles")
    .select("id, slug, kind, published_at, reading_minutes, research_translations(locale, title, excerpt)")
    .order("published_at", { ascending: false })
    .limit(limit);
  return (data ?? []).map((r) => {
    const tr = pickTranslation(r.research_translations, locale);
    return { id: r.id, slug: r.slug, kind: r.kind, publishedAt: r.published_at, readingMinutes: r.reading_minutes, title: tr?.title ?? r.slug, excerpt: tr?.excerpt ?? null };
  });
});

export const getFeaturedProjects = cache(async (locale: string, limit: number, featuredOnly: boolean) => {
  const sb = createSupabasePublicClient();
  if (!sb) return [];
  let q = sb
    .from("projects")
    .select("id, slug, project_status, tech_stack, project_translations(locale, name, summary)")
    .order("sort_order")
    .limit(limit);
  if (featuredOnly) q = q.eq("is_featured", true);
  const { data } = await q;
  return (data ?? []).map((p) => {
    const tr = pickTranslation(p.project_translations, locale);
    return { id: p.id, slug: p.slug, status: p.project_status, techStack: p.tech_stack ?? [], name: tr?.name ?? p.slug, summary: tr?.summary ?? null };
  });
});
