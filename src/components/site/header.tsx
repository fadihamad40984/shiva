import { getTranslations } from "next-intl/server";
import { Link } from "@/i18n/navigation";
import { t as tr } from "@/lib/i18n/localized";
import { isSafeHref } from "@/lib/safe-url";
import type { Branding, LocaleRow, NavItem } from "@/lib/content/settings";
import { LanguageSwitcher } from "./language-switcher";
import { MobileNav } from "./mobile-nav";

export async function SiteHeader({
  locale,
  branding,
  nav,
  locales,
  fallback,
}: {
  locale: string;
  branding: Branding;
  nav: NavItem[];
  locales: LocaleRow[];
  fallback: string;
}) {
  const t = await getTranslations("common");
  const items = nav
    .filter((i) => !i.parent_id && isSafeHref(i.href))
    .map((i) => ({ id: i.id, href: i.href, external: i.link_type === "external", newTab: i.open_in_new_tab, label: tr(i.label, locale, fallback) }));

  return (
    <header className="sticky top-0 z-40 border-b border-line/70 bg-bg/80 backdrop-blur-md">
      <div className="mx-auto flex h-16 max-w-7xl items-center justify-between gap-4 px-4 sm:px-6">
        <Link href="/" className="flex items-center gap-2 font-mono text-lg font-bold tracking-tight" aria-label={branding.siteName}>
          {branding.logo ? (
            // eslint-disable-next-line @next/next/no-img-element -- admin-managed asset from Supabase public storage
            <img src={branding.logo} alt={branding.siteName} className="h-8 w-auto" />
          ) : (
            <span className="ltr-island">
              <span className="text-primary">{branding.siteName.slice(0, 2)}</span>
              {branding.siteName.slice(2)}
            </span>
          )}
        </Link>

        <nav aria-label={t("mainNav")} className="hidden lg:block">
          <ul className="flex items-center gap-1">
            {items.map((i) => (
              <li key={i.id}>
                {i.external ? (
                  <a href={i.href} target={i.newTab ? "_blank" : undefined} rel="noopener noreferrer" className="rounded-md px-3 py-2 text-sm text-muted hover:text-fg">
                    {i.label}
                  </a>
                ) : (
                  <Link href={i.href} className="rounded-md px-3 py-2 text-sm text-muted transition-colors hover:text-fg">
                    {i.label}
                  </Link>
                )}
              </li>
            ))}
          </ul>
        </nav>

        <div className="flex items-center gap-3">
          <LanguageSwitcher locales={locales.filter((l) => l.enabled)} />
          <MobileNav items={items} labels={{ open: t("menu"), close: t("closeMenu"), nav: t("mainNav") }} />
        </div>
      </div>
    </header>
  );
}
