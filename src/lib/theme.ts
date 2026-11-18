import { z } from "zod";

/**
 * Design tokens stored in site_settings.theme. Only validated values become
 * CSS custom properties — no free-form CSS ever reaches the page.
 */
const hex = z.string().regex(/^#[0-9a-fA-F]{6}$/, "Use a 6-digit hex colour");

export const themeSchema = z.object({
  colors: z.object({
    background: hex,
    backgroundSecondary: hex,
    surface: hex,
    primary: hex,
    secondary: hex,
    success: hex,
    warning: hex,
    danger: hex,
    text: hex,
    textMuted: hex,
    border: hex,
  }),
  radius: z.enum(["none", "sm", "md", "lg", "xl"]).default("md"),
  motion: z.enum(["none", "reduced", "standard", "expressive"]).default("standard"),
  heroVariant: z.enum(["terminal", "centered", "split"]).default("terminal"),
  allowLightMode: z.boolean().default(false),
});
export type Theme = z.infer<typeof themeSchema>;

export const DEFAULT_THEME: Theme = {
  colors: {
    background: "#080D16",
    backgroundSecondary: "#101827",
    surface: "#172338",
    primary: "#00D5E9",
    secondary: "#8B5CF6",
    success: "#22C55E",
    warning: "#F59E0B",
    danger: "#EF4444",
    text: "#F1F7FF",
    textMuted: "#9CAFC4",
    border: "#22324A",
  },
  radius: "md",
  motion: "standard",
  heroVariant: "terminal",
  allowLightMode: false,
};

const RADIUS: Record<Theme["radius"], string> = { none: "0px", sm: "4px", md: "10px", lg: "16px", xl: "24px" };
const kebab = (s: string) => s.replace(/[A-Z]/g, (m) => `-${m.toLowerCase()}`);

/** Validated theme → CSS declaration string for :root. Falls back to defaults. */
export function themeToCss(input: unknown): string {
  const parsed = themeSchema.safeParse(input);
  const theme = parsed.success ? parsed.data : DEFAULT_THEME;
  const vars = Object.entries(theme.colors).map(([k, v]) => `--shiva-${kebab(k)}:${v}`);
  vars.push(`--shiva-radius:${RADIUS[theme.radius]}`);
  vars.push(`--shiva-motion-scale:${theme.motion === "none" ? 0 : theme.motion === "reduced" ? 0.5 : theme.motion === "expressive" ? 1.4 : 1}`);
  return `:root{${vars.join(";")}}`;
}

/** WCAG relative-luminance contrast ratio, used to warn in Appearance Studio. */
export function contrastRatio(a: string, b: string): number {
  const lum = (h: string) => {
    const [r, g, bl] = [1, 3, 5].map((i) => {
      const c = parseInt(h.slice(i, i + 2), 16) / 255;
      return c <= 0.03928 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * r + 0.7152 * g + 0.0722 * bl;
  };
  const [l1, l2] = [lum(a), lum(b)].sort((x, y) => y - x);
  return (l1 + 0.05) / (l2 + 0.05);
}
