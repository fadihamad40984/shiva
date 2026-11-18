/**
 * URL safety for admin-configured links (nav, buttons, ads).
 * Allowed: locale-less internal paths ("/arsenal") and absolute https URLs.
 * Rejected: javascript:, data:, protocol-relative ("//evil"), admin routes.
 */
const INTERNAL = /^\/(?!\/)[A-Za-z0-9/_\-]*(?:[?#][A-Za-z0-9=&_\-#%.]*)?$/;

export function isSafeHref(href: string): boolean {
  if (typeof href !== "string" || href.length > 2048) return false;
  if (INTERNAL.test(href)) return !/^\/admin(\/|$)/i.test(href);
  try {
    const u = new URL(href);
    return u.protocol === "https:" || u.protocol === "mailto:";
  } catch {
    return false;
  }
}

export const isInternalHref = (href: string) => INTERNAL.test(href);

/** Post-login redirect targets must stay inside /admin on this origin. */
export function safeAdminRedirect(target: string | null | undefined): string {
  if (!target || !/^\/admin(\/[A-Za-z0-9/_\-]*)?$/.test(target) || target.startsWith("/admin/login")) {
    return "/admin/dashboard";
  }
  return target;
}
