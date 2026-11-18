# Database

Migrations live in `supabase/migrations/` and are applied in order:

| File | Contents |
|---|---|
| `…0001_core.sql` | enums, helpers, profiles, permissions/roles, audit log, locales, settings (+drafts/revisions), theme presets, navigation/footer, pages/blocks/revisions, UI translations (+drafts), media library, notifications |
| `…0002_content_modules.sql` | categories/tags, Arsenal (tools, translations, versions, files, screenshots, download events), research (+translations, revisions, references), projects, services, client requests (+attachments, notes, events), contact inbox, social links, ZeroTrace team, lab, intelligence (sources, items, sync logs), announcements, advertisements, integration settings, scheduled publications, publish gates |
| `…0003_storage.sql` | buckets `public-media`, `private-files`, `quarantine`, `releases` with MIME/size limits and policies |
| `…0004_defaults.sql` | permission catalogue, role matrix, locales, default settings, nav menus, published homepage, tool categories, disabled intelligence sources |

## Conventions

- UUID primary keys (identity bigint for append-only logs), FKs everywhere, `created_at`/`updated_at` triggers.
- Publishable entities share `status`, `published_at`, `is_featured`, `sort_order`, `created_by`, `deleted_at` (soft delete).
- RLS on **every** table. Policies call `SECURITY DEFINER` helpers (`has_permission`, `is_staff`, `is_owner`) with `search_path = ''`.
- Three policy templates are applied by helper functions: **publishable** (public reads published rows), **child** (inherits parent's visibility) and **private** (staff only).
- JSONB only for page-builder block configs, theme tokens, settings values and short localized label maps.

## Roles and permissions

Permissions are `module.action` keys in `permissions`; `role_permissions` maps them to roles.

| Role | Gets |
|---|---|
| owner | everything, including `roles.manage` |
| admin | everything except `roles.manage` |
| editor | pages, translations, navigation, taxonomy, media (no delete), tools (no approval), research (incl. others'), projects, services, team, lab, ads, publishing: write **and publish** |
| research_contributor | create/edit **own** research drafts, media upload; cannot publish |
| tool_maintainer | create/edit tools and upload releases; cannot publish or approve files |
| viewer | read drafts + analytics |

Key invariants enforced in the database (all covered by `supabase/tests/rls.test.sql`):

- Roles come only from `user_roles`; only `roles.manage` holders can write it; only an owner can grant `owner`; the last owner cannot be removed.
- `bootstrap_owner()` is executable only by the service role and only while no owner exists.
- Moving content to `published`/`scheduled` requires `<module>.publish`.
- Release files are public only when `approved` (requires `tools.approve`), on a visible version of a published tool.
- Media referenced by a release cannot be deleted.
- Client requests and contact messages have **no anon INSERT policy**; intake goes through the validated server API.
- Ads/announcements are public only inside their `starts_at`/`ends_at` window; sponsored ads must name the sponsor.
- At least one language stays enabled; the default must be enabled.
- `integration_settings.config` rejects anything that looks like a secret.
- Audit log is append-only (written by triggers, no API delete/update).

## Local testing

`npm run test:db` creates a disposable PostgreSQL, loads `supabase/tests/00_supabase_shim.sql` (the `anon`/`authenticated`/`service_role` roles, `auth.users`, `auth.uid()` from JWT claims, storage tables), applies all migrations, mirrors Supabase's default grants, and runs the suite as each role.
