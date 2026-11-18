# SH!VA — Cybersecurity Ecosystem

**Explore. Research. Secure.**

A database-driven cybersecurity platform: a multilingual public site (Arabic RTL · English · Russian) and a private Admin OS, built on Next.js 16 (App Router) and Supabase.

> **Status: Milestone 1 (Foundation) complete.** See [docs/MILESTONES.md](docs/MILESTONES.md) for exactly what works today, what is verified, and what is next.

## Stack

| Layer | Choice |
|---|---|
| Framework | Next.js 16.4 (App Router, `proxy.ts`), React 19, TypeScript strict |
| UI | Tailwind CSS v4 (theme tokens → CSS variables), Radix Slot + CVA (shadcn-style), Lucide |
| i18n | next-intl 4, locale-prefixed routes `/en` `/ar` `/ru`, RTL for Arabic |
| Data | Supabase Postgres + RLS, Auth (`@supabase/ssr` with `getClaims()`), Storage |
| Validation | Zod 4 (env, block configs, theme tokens, forms) |
| Fonts | Self-hosted via Fontsource (Inter, IBM Plex Sans Arabic, JetBrains Mono) |
| Tests | Vitest (unit), SQL RLS suite on real Postgres, Playwright (E2E) |

## Quick start

```bash
npm install
cp .env.example .env.local          # fill in Supabase URL + keys

# 1. Apply the database (Supabase CLI, linked to your project)
npx supabase link --project-ref <ref>
npx supabase db push                 # applies supabase/migrations/*

# 2. Create the owner account in Supabase Auth (Dashboard → Authentication → Add user),
#    confirm the email, then grant it the owner role (works exactly once):
OWNER_EMAIL=you@example.com npm run bootstrap:owner

# 3. Run
npm run dev                          # http://localhost:3000 → redirects to default language
                                     # http://localhost:3000/admin → Admin OS login
```

Without Supabase configured the app still builds and runs, and shows an explicit "setup required" state instead of fake content.

## Commands

| Command | What it does |
|---|---|
| `npm run dev` / `build` / `start` | Develop / production build / serve |
| `npm run typecheck` | `tsc --noEmit` (strict) |
| `npm run lint` | ESLint (Next core-web-vitals + TS) |
| `npm test` | Vitest unit tests |
| `npm run test:db` | Spins up a throwaway PostgreSQL, applies a Supabase shim + all migrations, runs the RLS/authorization suite (`supabase/tests/rls.test.sql`). Needs PostgreSQL 15+ binaries locally. |
| `npx playwright test` | E2E against `E2E_BASE_URL` (default `http://localhost:3000`). **Never point at production.** |
| `npm run check` | typecheck + lint + unit + db tests |
| `npm run bootstrap:owner` | One-time owner role grant (service-role key required) |

## Project layout

```
src/
  app/
    (entry)/page.tsx          "/" → saved or admin-configured default language
    [locale]/                 public site (layout sets lang/dir, theme, nav, footer)
    admin/                    Admin OS (locale-independent, noindex, no-store)
      login/                  email/password sign-in (server action)
      (console)/              requireStaff() gate + sidebar; dashboard
  components/
    blocks/render.tsx         page-builder block renderer
    site/                     header, footer, language switcher, terminal, mobile nav
  i18n/                       routing, request config (bundled + DB-published strings)
  lib/
    auth.ts                   server-side staff/permission check (authoritative)
    blocks/schema.ts          Zod schema for every page-builder block
    content/                  public read layer (anon role → published data only)
    supabase/                 server, public (anon) and service-role clients
    theme.ts                  validated design tokens → CSS variables
    safe-url.ts               link allowlist (internal paths, https, mailto)
  proxy.ts                    session refresh + optimistic /admin redirect + locale routing
supabase/
  migrations/                 0001 core · 0002 content modules · 0003 storage · 0004 defaults
  tests/                      Supabase shim + RLS test suite
messages/                     bundled UI strings (en/ar/ru); overridable from Admin OS
tests/unit, tests/e2e         Vitest and Playwright
docs/                         ARCHITECTURE, DATABASE, SECURITY, MILESTONES
```

## Documentation

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): how content flows from Admin OS to the public site
- [docs/DATABASE.md](docs/DATABASE.md): schema, publishing model, permissions matrix
- [docs/SECURITY.md](docs/SECURITY.md): threat model, controls, known gaps
- [docs/MILESTONES.md](docs/MILESTONES.md): progress report and next steps

Admin, content, translation, deployment, testing and API guides are written alongside the features they describe (Milestones 2–8).
