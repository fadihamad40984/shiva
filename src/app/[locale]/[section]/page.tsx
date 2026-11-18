import { notFound } from "next/navigation";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { Construction } from "lucide-react";
import { routing } from "@/i18n/routing";

/**
 * Sections planned for later milestones. Rather than a broken link or a fake
 * page, visitors get an honest "being built" state. Each entry is removed from
 * this list when its real module ships (Milestones 3–6).
 */
const PLANNED = [
  "about", "arsenal", "research", "projects", "services", "request-project", "contact", "zerotrace",
  "intelligence", "lab", "writeups", "resources", "certifications", "timeline", "faq", "privacy", "terms",
] as const;

export const dynamicParams = false;

export function generateStaticParams() {
  return routing.locales.flatMap((locale) => PLANNED.map((section) => ({ locale, section })));
}

export async function generateMetadata() {
  return { robots: { index: false } };
}

export default async function PlannedSection({ params }: { params: Promise<{ locale: string; section: string }> }) {
  const { locale, section } = await params;
  if (!(PLANNED as readonly string[]).includes(section)) notFound();
  setRequestLocale(locale);
  const t = await getTranslations("common");
  return (
    <div className="mx-auto flex max-w-xl flex-col items-center px-4 py-32 text-center">
      <Construction className="size-10 text-warning" aria-hidden />
      <h1 className="mt-6 font-mono text-3xl font-bold capitalize ltr-island">{section.replace("-", " ")}</h1>
      <p className="mt-3 text-muted">{t("comingSoon")}</p>
    </div>
  );
}
