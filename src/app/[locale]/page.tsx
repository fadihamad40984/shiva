import type { Metadata } from "next";
import { setRequestLocale } from "next-intl/server";
import { getLocales, getPublicSettings, getPublishedPage } from "@/lib/content/settings";
import { BlockRenderer } from "@/components/blocks/render";

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const page = await getPublishedPage("home");
  const tr = page?.translations.find((t) => t.locale === locale);
  return {
    description: tr?.seo_description ?? undefined,
    robots: tr?.noindex ? { index: false } : undefined,
  };
}

export default async function HomePage({ params }: { params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  setRequestLocale(locale);
  const [page, settings, locales] = await Promise.all([getPublishedPage("home"), getPublicSettings(), getLocales()]);
  if (!page || !settings) return null; // layout renders the setup notice
  const fallback = locales?.find((l) => l.is_fallback)?.code ?? "en";
  return <BlockRenderer blocks={page.blocks} ctx={{ locale, fallback, branding: settings.branding, founder: settings.founder }} />;
}
