import { describe, expect, it } from "vitest";
import { pickLocalized, completeness } from "@/lib/i18n/localized";
import { isSafeHref, safeAdminRedirect } from "@/lib/safe-url";
import { themeToCss, contrastRatio, DEFAULT_THEME } from "@/lib/theme";
import { dirFor } from "@/i18n/routing";
import { resolveCommand } from "@/lib/terminal";
import en from "../../messages/en.json";
import ar from "../../messages/ar.json";
import ru from "../../messages/ru.json";

describe("localized text", () => {
  it("prefers the requested locale, then fallback, flagging missing", () => {
    expect(pickLocalized({ en: "Hi", ar: "مرحبا" }, "ar")).toEqual({ text: "مرحبا", missing: false });
    expect(pickLocalized({ en: "Hi" }, "ru")).toEqual({ text: "Hi", missing: true });
    expect(pickLocalized({ ar: "مرحبا" }, "ru", "en")).toEqual({ text: "مرحبا", missing: true });
    expect(pickLocalized(null, "en").text).toBe("");
  });
  it("computes translation completeness", () => {
    expect(completeness({ en: "a", ar: "b", ru: " " }, ["en", "ar", "ru"])).toBeCloseTo(2 / 3);
  });
});

describe("text direction", () => {
  it("Arabic is RTL, English and Russian LTR", () => {
    expect(dirFor("ar")).toBe("rtl");
    expect(dirFor("en")).toBe("ltr");
    expect(dirFor("ru")).toBe("ltr");
  });
});

describe("bundled UI messages", () => {
  const keys = (o: Record<string, Record<string, string>>) => Object.entries(o).flatMap(([ns, v]) => Object.keys(v).map((k) => `${ns}.${k}`)).sort();
  it("ar and ru define exactly the same keys as en", () => {
    expect(keys(ar)).toEqual(keys(en));
    expect(keys(ru)).toEqual(keys(en));
  });
});

describe("safe links", () => {
  it.each([
    ["/arsenal", true], ["/", true], ["https://github.com/x", true], ["mailto:a@b.co", true],
    ["javascript:alert(1)", false], ["//evil.com", false], ["/admin", false], ["/admin/users", false],
    ["http://insecure.example", false], ["data:text/html,x", false],
  ])("%s → %s", (href, ok) => expect(isSafeHref(href)).toBe(ok));

  it("post-login redirect stays inside /admin", () => {
    expect(safeAdminRedirect("/admin/requests")).toBe("/admin/requests");
    expect(safeAdminRedirect("https://evil.com")).toBe("/admin/dashboard");
    expect(safeAdminRedirect("//evil.com")).toBe("/admin/dashboard");
    expect(safeAdminRedirect("/admin/login")).toBe("/admin/dashboard");
    expect(safeAdminRedirect(null)).toBe("/admin/dashboard");
  });
});

describe("theme tokens", () => {
  it("emits CSS variables for a valid theme", () => {
    const css = themeToCss(DEFAULT_THEME);
    expect(css).toContain("--shiva-primary:#00D5E9");
    expect(css).toContain("--shiva-radius:10px");
  });
  it("refuses CSS injection and falls back to defaults", () => {
    const evil = { ...DEFAULT_THEME, colors: { ...DEFAULT_THEME.colors, primary: "red;}body{display:none" } };
    const css = themeToCss(evil);
    expect(css).not.toContain("display:none");
    expect(css).toContain("--shiva-primary:#00D5E9");
  });
  it("default text/background contrast meets WCAG AA", () => {
    expect(contrastRatio(DEFAULT_THEME.colors.text, DEFAULT_THEME.colors.background)).toBeGreaterThan(4.5);
    expect(contrastRatio(DEFAULT_THEME.colors.textMuted, DEFAULT_THEME.colors.background)).toBeGreaterThan(4.5);
  });
});

describe("terminal commands", () => {
  it("only resolves allowlisted commands", () => {
    expect(resolveCommand("help").kind).toBe("help");
    expect(resolveCommand(" TOOLS ")).toEqual({ kind: "route", arg: "/arsenal" });
    expect(resolveCommand("rm -rf /").kind).toBe("unknown");
    expect(resolveCommand("constructor").kind).toBe("unknown");
    expect(resolveCommand("").kind).toBe("empty");
  });
});
