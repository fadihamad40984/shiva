import "@fontsource-variable/inter";
import "@fontsource/ibm-plex-sans-arabic/400.css";
import "@fontsource/ibm-plex-sans-arabic/600.css";
import "@fontsource-variable/jetbrains-mono";
import "../globals.css";

import type { Metadata } from "next";
import { notFound } from "next/navigation";
import { hasLocale, NextIntlClientProvider } from "next-intl";
import { getTranslations, setRequestLocale } from "next-intl/server";
import { routing, dirFor } from "@/i18n/routing";
import { themeToCss } from "@/lib/theme";
import { t as tr } from "@/lib/i18n/localized";
import { getLocales, getMenu, getPublicSettings, getSocialLinks } from "@/lib/content/settings";
import { SiteHeader } from "@/components/site/header";
import { SiteFooter } from "@/components/site/footer";
import { SetupNotice } from "@/components/site/setup-notice";
import { publicEnv } from "@/lib/env";

export const revalidate = 300; // plus on-demand revalidation when admins publish

export function generateStaticParams() {
  return routing.locales.map((locale) => ({ locale }));
}

export async function generateMetadata({ params }: { params: Promise<{ locale: string }> }): Promise<Metadata> {
  const { locale } = await params;
  const settings = await getPublicSettings();
  const name = settings?.branding.siteName ?? "SH!VA";
  const description = tr(settings?.branding.subtitle, locale);
  return {
    metadataBase: new URL(publicEnv.NEXT_PUBLIC_SITE_URL),
    title: { default: `${name} — ${tr(settings?.branding.tagline, locale)}`, template: `%s · ${name}` },
    description,
    icons: settings?.branding.favicon ? { icon: settings.branding.favicon } : undefined,
    openGraph: { siteName: name, locale, type: "website", images: settings?.branding.ogImage ? [settings.branding.ogImage] : undefined },
    alternates: {
      canonical: `/${locale}`,
      languages: Object.fromEntries(routing.locales.map((l) => [l, `/${l}`])),
    },
  };
}

export default async function LocaleLayout({ children, params }: { children: React.ReactNode; params: Promise<{ locale: string }> }) {
  const { locale } = await params;
  if (!hasLocale(routing.locales, locale)) notFound();
  setRequestLocale(locale);

  const [settings, locales] = await Promise.all([getPublicSettings(), getLocales()]);
  // Admin-disabled languages are not served.
  if (locales && !locales.find((l) => l.code === locale)?.enabled) notFound();
  const fallback = locales?.find((l) => l.is_fallback)?.code ?? "en";
  const t = await getTranslations("common");

  const [header, quick, legal, social] = settings
    ? await Promise.all([getMenu("header"), getMenu("footer_quick"), getMenu("footer_legal"), getSocialLinks("footer")])
    : [[], [], [], []];

  return (
    <html lang={locale} dir={dirFor(locale)} suppressHydrationWarning>
      <head>
        {/* Validated design tokens only (see lib/theme.ts) — never raw admin CSS. */}
        <style id="shiva-theme" dangerouslySetInnerHTML={{ __html: themeToCss(settings?.theme) }} />
      </head>
      <body className="min-h-dvh">
        <NextIntlClientProvider>
          <a href="#main" className="sr-only focus:not-sr-only focus:fixed focus:start-4 focus:top-4 focus:z-50 focus:rounded focus:bg-primary focus:px-4 focus:py-2 focus:text-bg">
            {t("skipToContent")}
          </a>
          {settings ? (
            <>
              {settings.maintenance?.enabled && (
                <div role="status" className="bg-warning/20 py-2 text-center text-sm text-warning">
                  {tr(settings.maintenance.message, locale, fallback)}
                </div>
              )}
              <SiteHeader locale={locale} fallback={fallback} branding={settings.branding} nav={header} locales={locales ?? []} />
              <main id="main">{children}</main>
              <SiteFooter locale={locale} fallback={fallback} branding={settings.branding} quick={quick} legal={legal} social={social} />
            </>
          ) : (
            <main id="main">
              <SetupNotice title={t("setupTitle")} body={t("setupBody")} />
            </main>
          )}
        </NextIntlClientProvider>
      </body>
    </html>
  );
}
