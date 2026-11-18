import { z } from "zod";

/**
 * Public (browser-safe) configuration. Supabase is required for the app to be
 * functional; when missing, the UI renders an explicit "setup required" state
 * instead of crashing or showing fake data.
 */
const publicSchema = z.object({
  NEXT_PUBLIC_SUPABASE_URL: z.url().optional(),
  NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: z.string().min(20).optional(),
  NEXT_PUBLIC_SITE_URL: z.url().default("http://localhost:3000"),
  NEXT_PUBLIC_TURNSTILE_SITE_KEY: z.string().optional(),
});

export const publicEnv = publicSchema.parse({
  NEXT_PUBLIC_SUPABASE_URL: process.env.NEXT_PUBLIC_SUPABASE_URL || undefined,
  NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY:
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY ||
    // Legacy name still accepted.
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY ||
    undefined,
  NEXT_PUBLIC_SITE_URL: process.env.NEXT_PUBLIC_SITE_URL || undefined,
  NEXT_PUBLIC_TURNSTILE_SITE_KEY: process.env.NEXT_PUBLIC_TURNSTILE_SITE_KEY || undefined,
});

export function isSupabaseConfigured(): boolean {
  return Boolean(publicEnv.NEXT_PUBLIC_SUPABASE_URL && publicEnv.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY);
}

/** Optional integrations — each feature checks its own key and degrades gracefully. */
export const integrations = {
  resend: () => Boolean(process.env.RESEND_API_KEY),
  turnstile: () => Boolean(process.env.TURNSTILE_SECRET_KEY && publicEnv.NEXT_PUBLIC_TURNSTILE_SITE_KEY),
  sentry: () => Boolean(process.env.SENTRY_DSN),
  github: () => Boolean(process.env.GITHUB_TOKEN),
} as const;
