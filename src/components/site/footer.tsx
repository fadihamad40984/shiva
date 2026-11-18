import { getTranslations } from "next-intl/server";
import { Link } from "@/i18n/navigation";
import { t as tr } from "@/lib/i18n/localized";
import { isSafeHref } from "@/lib/safe-url";
import type { Branding, NavItem } from "@/lib/content/settings";

type Social = { id: string; platform: string; value: string; label: Record<string, string> | null };

export async function SiteFooter({
  locale,
  fallback,
  branding,
  quick,
  legal,
  social,
}: {
  locale: string;
  fallback: string;
  branding: Branding;
  quick: NavItem[];
  legal: NavItem[];
  social: Social[];
}) {
  const t = await getTranslations("footer");
  const linkList = (items: NavItem[]) =>
    items
      .filter((i) => isSafeHref(i.href))
      .map((i) => (
        <li key={i.id}>
          {i.link_type === "external" ? (
            <a href={i.href} rel="noopener noreferrer" className="text-sm text-muted hover:text-fg">{tr(i.label, locale, fallback)}</a>
          ) : (
            <Link href={i.href} className="text-sm text-muted hover:text-fg">{tr(i.label, locale, fallback)}</Link>
          )}
        </li>
      ));

  return (
    <footer className="mt-24 border-t border-line bg-bg-2">
      <div className="mx-auto grid max-w-7xl gap-10 px-4 py-12 sm:px-6 md:grid-cols-4">
        <div className="md:col-span-2">
          <p className="ltr-island inline-block font-mono text-lg font-bold">{branding.siteName}</p>
          <p className="mt-2 max-w-sm text-sm text-muted">{tr(branding.subtitle, locale, fallback)}</p>
          {social.length > 0 && (
            <ul aria-label={t("social")} className="mt-4 flex flex-wrap gap-3">
              {social.filter((s) => isSafeHref(s.value)).map((s) => (
                <li key={s.id}>
                  <a href={s.value} rel="noopener noreferrer me" target="_blank" className="text-sm capitalize text-muted hover:text-primary">
                    {tr(s.label, locale, fallback) || s.platform}
                  </a>
                </li>
              ))}
            </ul>
          )}
        </div>
        <div>
          <h2 className="mb-3 text-sm font-semibold">{t("quickLinks")}</h2>
          <ul className="space-y-2">{linkList(quick)}</ul>
        </div>
        <div>
          <h2 className="mb-3 text-sm font-semibold">{t("legal")}</h2>
          <ul className="space-y-2">{linkList(legal)}</ul>
        </div>
      </div>
      <div className="border-t border-line/60 py-4 text-center text-xs text-muted">{tr(branding.copyright, locale, fallback)}</div>
    </footer>
  );
}
