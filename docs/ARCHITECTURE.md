# Architecture

## One app, two interfaces

A single Next.js application serves:

- **Public site** at `/[locale]/…` (`en`, `ar`, `ru`). Statically generated per locale with ISR (`revalidate = 300`). Reads use a **cookie-less anon Supabase client**, so RLS guarantees only published data can ever be rendered.
- **Admin OS** at `/admin/…`. Locale-independent, always dynamic, `noindex` + `Cache-Control: private, no-store`. Uses the **cookie-bound user client**: every query runs under the signed-in user's JWT and RLS.

The **service-role client** (`lib/supabase/admin.ts`, `server-only`) is reserved for server code that must act on behalf of anonymous visitors after validation: form intake, signed download URLs, and scheduled publishing.

## Request flow

```
request ─▶ proxy.ts
            ├─ "/"          → pass through → (entry)/page.tsx redirects to saved/DB-default locale
            ├─ "/admin/*"   → refresh Supabase session cookie; no session → /admin/login?next=…
            └─ everything else → next-intl locale routing
         ─▶ [locale]/layout.tsx
            ├─ 404 if locale disabled in public.locales
            ├─ theme: site_settings.theme → Zod → CSS variables (<style>)
            ├─ header/footer: navigation_items (validated hrefs)
         ─▶ [locale]/page.tsx
            └─ pages.published_revision_id → page_revisions.blocks → Zod parse → BlockRenderer
```

The proxy redirect is only a UX shortcut. **Authorization is enforced twice more**: `requireStaff()` verifies the JWT (`getClaims()`) and loads roles from `user_roles` on every admin render, and Postgres RLS evaluates `has_permission()` on every row.

## Content model: draft vs published

Unpublished content never shares a row with published content that anonymous users can read:

| Thing | Draft lives in | Live lives in | Publish via |
|---|---|---|---|
| Site settings (branding, theme, founder…) | `site_setting_drafts` | `site_settings` | `publish_setting(key)` + revision |
| Pages | `page_blocks` (staff-only) | `page_revisions` row referenced by `pages.published_revision_id` | `publish_page(id)` |
| UI strings | `translation_drafts` | `content_translations` | `publish_translation(key, locale)`; machine output must be reviewed |
| Tools / research / projects / … | rows with `status <> 'published'` | `status = 'published'` and `published_at <= now()` | status change gated by `<module>.publish` |

## Rendering rules

- No block accepts raw HTML/JS. Every block config is Zod-validated on write (Admin, M2) **and** on render; invalid blocks are dropped and logged.
- Links from the CMS pass `isSafeHref` (internal paths, `https:`, `mailto:` only; never `/admin`). The database enforces the same rule with CHECK constraints.
- Theme values are 6-digit hex/enums only, emitted as CSS variables. Tailwind utilities (`bg-primary`, `text-muted`, …) map to those variables, so a theme publish re-skins the whole site.
- Technical content (`code`, `pre`, terminal) is wrapped in LTR isolation inside RTL pages.

## Internationalization

Bundled `messages/*.json` are the baseline; published overrides from the Translation Manager are merged at request time (`i18n/request.ts`). Localized content fields are either per-locale translation tables (`tool_translations`, `page_translations`, …) or validated `{en, ar, ru}` JSON maps for short labels. Resolution order: requested locale → admin-configured fallback → any value, flagging gaps for completeness indicators.

## Freshness

Public pages use ISR (5 minutes). Milestone 2's publish actions will call `revalidatePath` so changes appear immediately after the owner clicks **Publish**.
