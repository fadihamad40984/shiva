import { getRequestConfig } from "next-intl/server";
import { hasLocale } from "next-intl";
import { routing } from "./routing";
import { getPublishedUiStrings } from "@/lib/content/settings";

type Messages = Record<string, Record<string, string>>;

/**
 * Bundled messages are the baseline; published overrides edited in the Admin
 * Translation Manager (public.content_translations) are merged on top.
 */
export default getRequestConfig(async ({ requestLocale }) => {
  const requested = await requestLocale;
  const locale = hasLocale(routing.locales, requested) ? requested : routing.defaultLocale;
  const base = (await import(`../../messages/${locale}.json`)).default as Messages;

  const overrides = await getPublishedUiStrings(locale);
  const messages: Messages = structuredClone(base);
  for (const { namespace, key, value } of overrides) {
    messages[namespace] ??= {};
    messages[namespace][key] = value;
  }
  return { locale, messages };
});
