import { defineRouting } from "next-intl/routing";

/**
 * The set of locales the app is BUILT for. Which of these are currently
 * enabled, and which is the default, is controlled from Admin OS
 * (public.locales) and enforced in the [locale] layout and entry redirect.
 */
export const routing = defineRouting({
  locales: ["en", "ar", "ru"],
  defaultLocale: "en",
  localePrefix: "always",
  localeDetection: false, // default comes from the database, see app/(entry)/page.tsx
});

export type AppLocale = (typeof routing.locales)[number];

export const RTL_LOCALES: ReadonlySet<string> = new Set(["ar"]);
export const dirFor = (locale: string) => (RTL_LOCALES.has(locale) ? "rtl" : "ltr");
