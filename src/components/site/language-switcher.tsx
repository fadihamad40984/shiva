"use client";

import { useLocale, useTranslations } from "next-intl";
import { usePathname, useRouter } from "@/i18n/navigation";
import { Languages } from "lucide-react";
import { useTransition } from "react";

/** Keeps the visitor on the same page when switching languages. */
export function LanguageSwitcher({ locales }: { locales: { code: string; native_name: string }[] }) {
  const t = useTranslations("common");
  const locale = useLocale();
  const pathname = usePathname();
  const router = useRouter();
  const [pending, start] = useTransition();
  if (locales.length < 2) return null;

  return (
    <label className="relative inline-flex items-center gap-1.5 text-sm text-muted">
      <Languages aria-hidden className="size-4" />
      <span className="sr-only">{t("language")}</span>
      <select
        className="cursor-pointer appearance-none rounded-md border border-line bg-bg-2 py-1 ps-2 pe-6 text-fg"
        value={locale}
        disabled={pending}
        onChange={(e) => {
          const next = e.target.value;
          document.cookie = `NEXT_LOCALE=${next}; path=/; max-age=31536000; samesite=lax`;
          start(() => router.replace(pathname, { locale: next }));
        }}
      >
        {locales.map((l) => (
          <option key={l.code} value={l.code} lang={l.code}>
            {l.native_name}
          </option>
        ))}
      </select>
    </label>
  );
}
