# Milestone report

## Milestone 1 — Foundation ✅

### Implemented
- Next.js 16.4 App Router, TypeScript strict, Tailwind v4 bound to admin-controlled theme variables, shadcn-style primitives, self-hosted fonts for Latin, Arabic and monospace.
- Supabase SSR integration (`@supabase/ssr`, `getClaims()`), with three clients: user (RLS), public anon (cacheable reads) and service role (`server-only`).
- `proxy.ts`: session refresh, optimistic admin redirect, next-intl routing.
- i18n: `/en`, `/ar` (RTL), `/ru`; default language and enabled languages are read from the DB; the language switcher keeps the current page; bundled strings can be overridden by published DB strings.
- Complete database: 4 migrations, around 60 tables, RLS everywhere, permission matrix for six roles, publish/revision functions, audit triggers, storage buckets.
- Public homepage built entirely from a published page revision: hero with safe terminal, founder intro, tool/research/project showcases, real statistics, CTA. Header, footer, branding, theme and maintenance banner all come from settings.
- Admin OS: login/logout (server actions), server-verified staff gate, permission-filtered sidebar (unbuilt modules are visibly disabled, never fake links), dashboard with live counts, notifications, audit activity and integration health, plus an MFA warning.
- Owner bootstrap script and DB function.
- Planned public sections show an honest "being built" page (noindex) instead of broken links.

### Verified (actually run)
| Check | Result |
|---|---|
| `tsc --noEmit` (strict) | ✅ pass |
| ESLint | ✅ pass |
| Vitest unit tests | ✅ 25/25 |
| RLS/authorization suite on PostgreSQL 16 (`npm run test:db`) | ✅ 70/70 |
| `next build` without Supabase env (setup state) | ✅ |
| `next build` + `next start` against Postgres + PostgREST (Supabase's REST layer) | ✅ |
| Playwright E2E, desktop + mobile, Chrome | ✅ 15 passed, 1 skipped by design (mobile select test) |
| Admin-control data path: publish hero text ×3 languages, theme colour, default language → ar, disable ru; site reflects all of it | ✅ |

### Not verified in this environment
- **Supabase Auth (GoTrue) and Storage were not run.** No Docker daemon was available, so login, `getClaims()`, and storage policies against the real Storage API still need a run on a Supabase project or `supabase start`. The SQL-level storage policies are tested via the shim.
- Lighthouse / axe accessibility audit (planned for Milestone 7).

### Security notes
See [SECURITY.md](SECURITY.md) "Known gaps". The most important open items are MFA enforcement, a nonce-based CSP and rate limiting on login.

## Next: Milestone 2 — CMS & Admin foundation
1. Admin publish actions with `revalidatePath` (instant public updates).
2. Branding & Identity editor with media upload (Workflow A).
3. Page Builder: block list, drag-reorder, per-locale editing, responsive preview, publish/rollback (Workflow B).
4. Navigation & footer builder; social links.
5. Media library (upload → `media_assets`, references, safe delete).
6. Translation Manager with completeness indicators.
7. Appearance Studio with live preview and contrast warnings (Workflow F).
8. Language settings (Workflow H) and password reset.
