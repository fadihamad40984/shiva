import { redirect } from "next/navigation";
import { cookies } from "next/headers";
import { getLocales } from "@/lib/content/settings";
import { routing } from "@/i18n/routing";

/**
 * "/" → the visitor's saved language if still enabled, otherwise the default
 * language chosen in Admin OS (Workflow H).
 */
export default async function Entry() {
  const [locales, jar] = await Promise.all([getLocales(), cookies()]);
  const enabled = (locales ?? []).filter((l) => l.enabled).map((l) => l.code);
  const saved = jar.get("NEXT_LOCALE")?.value;
  const dbDefault = locales?.find((l) => l.is_default)?.code;
  const target =
    (saved && enabled.includes(saved) && saved) ||
    (dbDefault && (routing.locales as readonly string[]).includes(dbDefault) && dbDefault) ||
    routing.defaultLocale;
  redirect(`/${target}`);
}
