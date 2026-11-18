-- SH!VA: all migrations combined (run ONCE in Supabase SQL Editor on a fresh project)

-- ===== 20261118000001_core.sql =====
-- =============================================================================
-- SH!VA — Migration 0001: Core platform
-- Roles & permissions, profiles, locales, settings, navigation, pages/blocks,
-- UI translations, media, audit logs, notifications.
--
-- Security model summary
--  * Every table has RLS enabled. No table is writable by `anon`.
--  * Privileges come ONLY from public.user_roles, which only holders of the
--    `roles.manage` permission can change. Profile metadata never grants roles.
--  * Drafts and published content live in separate rows/tables so a public
--    policy can never leak an unpublished draft through column selection.
--  * Helper functions are SECURITY DEFINER with an empty search_path.
-- =============================================================================

create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- Enums
-- ---------------------------------------------------------------------------
create type public.app_role as enum (
  'owner', 'admin', 'editor', 'research_contributor', 'tool_maintainer', 'viewer'
);

create type public.publication_status as enum (
  'draft', 'in_review', 'scheduled', 'published', 'archived'
);

create type public.text_direction as enum ('ltr', 'rtl');

create type public.media_visibility as enum ('public', 'private', 'quarantine');

-- ---------------------------------------------------------------------------
-- Generic helpers
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- Localized text maps are stored as {"en": "...", "ar": "...", "ru": "..."}.
create or replace function public.is_localized_text(v jsonb)
returns boolean language sql immutable set search_path = '' as $$
  select v is null or (
    jsonb_typeof(v) = 'object'
    and not exists (
      select 1 from jsonb_each(v) e
      where e.key !~ '^[a-z]{2}(-[A-Z]{2})?$' or jsonb_typeof(e.value) <> 'string'
    )
  )
$$;

-- ---------------------------------------------------------------------------
-- Profiles (no authorization data lives here)
-- ---------------------------------------------------------------------------
create table public.profiles (
  id            uuid primary key references auth.users(id) on delete cascade,
  display_name  text check (char_length(display_name) <= 120),
  avatar_path   text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create trigger profiles_updated before update on public.profiles
  for each row execute function public.set_updated_at();

-- ---------------------------------------------------------------------------
-- Roles & permissions
-- ---------------------------------------------------------------------------
create table public.permissions (
  key          text primary key check (key ~ '^[a-z_]+\.[a-z_]+$'),
  description  text not null
);

create table public.role_permissions (
  role            public.app_role not null,
  permission_key  text not null references public.permissions(key) on delete cascade,
  primary key (role, permission_key)
);

create table public.user_roles (
  user_id     uuid not null references auth.users(id) on delete cascade,
  role        public.app_role not null,
  granted_by  uuid references auth.users(id) on delete set null,
  created_at  timestamptz not null default now(),
  primary key (user_id, role)
);
create index user_roles_role_idx on public.user_roles(role);

-- Does the current request's user hold `perm`?
create or replace function public.has_permission(perm text)
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1
    from public.user_roles ur
    join public.role_permissions rp on rp.role = ur.role
    where ur.user_id = (select auth.uid()) and rp.permission_key = perm
  )
$$;

create or replace function public.is_staff()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.user_roles where user_id = (select auth.uid()))
$$;

create or replace function public.is_owner()
returns boolean language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.user_roles where user_id = (select auth.uid()) and role = 'owner'
  )
$$;

-- Never allow the last owner to be removed or demoted.
create or replace function public.protect_last_owner()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if old.role = 'owner' and (tg_op = 'DELETE' or new.role <> 'owner') then
    if (select count(*) from public.user_roles where role = 'owner') <= 1 then
      raise exception 'Cannot remove the last owner' using errcode = 'P0001';
    end if;
  end if;
  return coalesce(new, old);
end $$;
create trigger user_roles_protect_owner before update or delete on public.user_roles
  for each row execute function public.protect_last_owner();

-- Only an owner may grant the owner role.
-- Deliberately NOT security definer: current_user must be the caller's role.
-- Direct API callers (anon/authenticated) need to already be an owner; the
-- service-role bootstrap and migrations run as privileged roles.
create or replace function public.guard_owner_grant()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.role = 'owner' and current_user in ('anon', 'authenticated') and not public.is_owner() then
    raise exception 'Only an owner can grant the owner role' using errcode = '42501';
  end if;
  new.granted_by := coalesce(new.granted_by, (select auth.uid()));
  return new;
end $$;
create trigger user_roles_guard_owner before insert or update on public.user_roles
  for each row execute function public.guard_owner_grant();

-- One-time owner bootstrap. Callable only with the service role (server-side
-- script); refuses to run once any owner exists.
create or replace function public.bootstrap_owner(owner_email text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
  uid uuid;
begin
  if exists (select 1 from public.user_roles where role = 'owner') then
    raise exception 'An owner already exists; bootstrap is disabled' using errcode = 'P0001';
  end if;
  select id into uid from auth.users where lower(email) = lower(owner_email);
  if uid is null then
    raise exception 'No auth user with that email. Create/sign up the account first.'
      using errcode = 'P0002';
  end if;
  insert into public.profiles (id) values (uid) on conflict (id) do nothing;
  insert into public.user_roles (user_id, role, granted_by) values (uid, 'owner', uid);
  return uid;
end $$;
revoke all on function public.bootstrap_owner(text) from public;
-- Supabase roles (exist on Supabase and in the local test harness)
do $$ begin
  if exists (select 1 from pg_roles where rolname = 'anon') then
    execute 'revoke all on function public.bootstrap_owner(text) from anon, authenticated';
    execute 'grant execute on function public.bootstrap_owner(text) to service_role';
  end if;
end $$;

-- Auto-create a profile row for new auth users (never assigns a role).
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id) values (new.id) on conflict (id) do nothing;
  return new;
end $$;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- Audit log (append-only)
-- ---------------------------------------------------------------------------
create table public.audit_logs (
  id           bigint generated always as identity primary key,
  actor_id     uuid,
  action       text not null,
  entity_type  text not null,
  entity_id    text,
  metadata     jsonb not null default '{}'::jsonb,
  created_at   timestamptz not null default now()
);
create index audit_logs_created_idx on public.audit_logs(created_at desc);
create index audit_logs_entity_idx on public.audit_logs(entity_type, entity_id);

create or replace function public.audit_row_change()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  rec jsonb := to_jsonb(coalesce(new, old));
begin
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, metadata)
  values (
    (select auth.uid()),
    lower(tg_op),
    tg_table_name,
    coalesce(rec->>'id', rec->>'key', rec->>'user_id'),
    -- Store only identifiers, never full row contents (may contain PII).
    jsonb_build_object('schema', tg_table_schema)
  );
  return coalesce(new, old);
end $$;

create trigger user_roles_audit after insert or update or delete on public.user_roles
  for each row execute function public.audit_row_change();

-- ---------------------------------------------------------------------------
-- Locales
-- ---------------------------------------------------------------------------
create table public.locales (
  code        text primary key check (code ~ '^[a-z]{2}$'),
  name        text not null,
  native_name text not null,
  direction   public.text_direction not null default 'ltr',
  enabled     boolean not null default true,
  is_default  boolean not null default false,
  is_fallback boolean not null default false,
  sort_order  int not null default 0
);
create unique index locales_one_default on public.locales(is_default) where is_default;
create unique index locales_one_fallback on public.locales(is_fallback) where is_fallback;

-- At least one language enabled, and the default must be enabled.
create or replace function public.check_locales()
returns trigger language plpgsql set search_path = '' as $$
begin
  if not exists (select 1 from public.locales where enabled) then
    raise exception 'At least one language must remain enabled' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.locales where is_default and not enabled) then
    raise exception 'The default language must be enabled' using errcode = 'P0001';
  end if;
  return null;
end $$;
create constraint trigger locales_integrity after insert or update or delete on public.locales
  deferrable initially deferred for each row execute function public.check_locales();

-- ---------------------------------------------------------------------------
-- Site settings: published values (public-readable when scope = public) and
-- drafts (staff only) in separate tables.
-- ---------------------------------------------------------------------------
create table public.site_settings (
  key           text primary key check (key ~ '^[a-z_]+(\.[a-z_]+)*$'),
  is_public     boolean not null default true,
  value         jsonb not null,
  published_at  timestamptz not null default now(),
  published_by  uuid references auth.users(id) on delete set null
);

create table public.site_setting_drafts (
  key         text primary key references public.site_settings(key) on delete cascade,
  value       jsonb not null,
  updated_at  timestamptz not null default now(),
  updated_by  uuid references auth.users(id) on delete set null
);

create table public.site_setting_revisions (
  id            bigint generated always as identity primary key,
  key           text not null references public.site_settings(key) on delete cascade,
  value         jsonb not null,
  published_at  timestamptz not null default now(),
  published_by  uuid references auth.users(id) on delete set null
);
create index site_setting_revisions_key_idx on public.site_setting_revisions(key, published_at desc);

-- Explicit publish action: copies the draft live and records a revision.
create or replace function public.publish_setting(setting_key text)
returns void language plpgsql security definer set search_path = '' as $$
declare d jsonb;
begin
  if not public.has_permission('settings.publish') then
    raise exception 'Not authorized' using errcode = '42501';
  end if;
  select value into d from public.site_setting_drafts where key = setting_key;
  if d is null then
    raise exception 'No draft for %', setting_key using errcode = 'P0002';
  end if;
  update public.site_settings
     set value = d, published_at = now(), published_by = (select auth.uid())
   where key = setting_key;
  insert into public.site_setting_revisions (key, value, published_by)
  values (setting_key, d, (select auth.uid()));
  delete from public.site_setting_drafts where key = setting_key;
end $$;

create trigger site_settings_audit after insert or update or delete on public.site_settings
  for each row execute function public.audit_row_change();

-- Theme presets (validated design tokens, never raw CSS)
create table public.theme_presets (
  id          uuid primary key default gen_random_uuid(),
  name        text not null unique,
  tokens      jsonb not null check (jsonb_typeof(tokens) = 'object'),
  is_builtin  boolean not null default false,
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Navigation & footer
-- ---------------------------------------------------------------------------
create table public.navigation_menus (
  id    uuid primary key default gen_random_uuid(),
  key   text not null unique check (key ~ '^[a-z_]+$'),  -- 'header', 'footer', ...
  name  text not null
);

create table public.navigation_items (
  id          uuid primary key default gen_random_uuid(),
  menu_id     uuid not null references public.navigation_menus(id) on delete cascade,
  parent_id   uuid references public.navigation_items(id) on delete cascade,
  label       jsonb not null check (public.is_localized_text(label)),
  link_type   text not null check (link_type in ('internal', 'external')),
  -- internal: locale-less path like '/arsenal'; external: absolute https URL
  href        text not null check (
    (link_type = 'internal' and href ~ '^/[A-Za-z0-9/_\-]*$' and href !~* '^/admin')
    or (link_type = 'external' and href ~* '^https://')
  ),
  open_in_new_tab boolean not null default false,
  is_visible  boolean not null default true,
  sort_order  int not null default 0,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create index navigation_items_menu_idx on public.navigation_items(menu_id, sort_order);
create trigger navigation_items_updated before update on public.navigation_items
  for each row execute function public.set_updated_at();

create table public.footer_sections (
  id          uuid primary key default gen_random_uuid(),
  title       jsonb not null check (public.is_localized_text(title)),
  menu_id     uuid references public.navigation_menus(id) on delete set null,
  body        jsonb check (public.is_localized_text(body)),
  is_visible  boolean not null default true,
  sort_order  int not null default 0
);

-- ---------------------------------------------------------------------------
-- Pages & page builder
--   page_blocks = the working draft (staff only)
--   page_revisions = immutable snapshots; pages.published_revision_id is live.
-- ---------------------------------------------------------------------------
create table public.pages (
  id                     uuid primary key default gen_random_uuid(),
  key                    text not null unique check (key ~ '^[a-z0-9_\-]+$'),  -- 'home', 'about'
  status                 public.publication_status not null default 'draft',
  published_revision_id  uuid,
  is_system              boolean not null default false,
  created_by             uuid references auth.users(id) on delete set null,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  deleted_at             timestamptz
);
create trigger pages_updated before update on public.pages
  for each row execute function public.set_updated_at();

create table public.page_translations (
  page_id          uuid not null references public.pages(id) on delete cascade,
  locale           text not null references public.locales(code) on update cascade,
  title            text not null check (char_length(title) between 1 and 200),
  slug             text not null check (slug ~ '^[a-z0-9\-]*$'),
  seo_title        text check (char_length(seo_title) <= 70),
  seo_description  text check (char_length(seo_description) <= 200),
  og_image_id      uuid,
  noindex          boolean not null default false,
  primary key (page_id, locale),
  unique (locale, slug)
);

create table public.page_blocks (
  id          uuid primary key default gen_random_uuid(),
  page_id     uuid not null references public.pages(id) on delete cascade,
  block_type  text not null check (block_type ~ '^[a-z_]+$'),
  -- Validated by Zod in the app before writes; localized strings inside.
  config      jsonb not null default '{}'::jsonb check (jsonb_typeof(config) = 'object'),
  is_visible  boolean not null default true,
  sort_order  int not null default 0,
  updated_at  timestamptz not null default now(),
  updated_by  uuid references auth.users(id) on delete set null
);
create index page_blocks_page_idx on public.page_blocks(page_id, sort_order);
create trigger page_blocks_updated before update on public.page_blocks
  for each row execute function public.set_updated_at();

create table public.page_revisions (
  id            uuid primary key default gen_random_uuid(),
  page_id       uuid not null references public.pages(id) on delete cascade,
  blocks        jsonb not null check (jsonb_typeof(blocks) = 'array'),
  note          text,
  created_at    timestamptz not null default now(),
  created_by    uuid references auth.users(id) on delete set null
);
create index page_revisions_page_idx on public.page_revisions(page_id, created_at desc);

alter table public.pages
  add constraint pages_published_revision_fk
  foreign key (published_revision_id) references public.page_revisions(id) on delete set null;

-- Snapshot visible draft blocks into a revision and make it live.
create or replace function public.publish_page(target_page uuid, revision_note text default null)
returns uuid language plpgsql security definer set search_path = '' as $$
declare rev uuid;
begin
  if not public.has_permission('pages.publish') then
    raise exception 'Not authorized' using errcode = '42501';
  end if;
  insert into public.page_revisions (page_id, blocks, note, created_by)
  select target_page,
         coalesce(jsonb_agg(jsonb_build_object(
           'id', b.id, 'type', b.block_type, 'config', b.config
         ) order by b.sort_order) filter (where b.is_visible), '[]'::jsonb),
         revision_note, (select auth.uid())
  from public.page_blocks b where b.page_id = target_page
  returning id into rev;
  update public.pages
     set published_revision_id = rev, status = 'published'
   where id = target_page;
  return rev;
end $$;

-- Restore a past revision into the draft working set (does not publish).
create or replace function public.restore_page_revision(target_revision uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare r record; b jsonb; i int := 0;
begin
  if not public.has_permission('pages.write') then
    raise exception 'Not authorized' using errcode = '42501';
  end if;
  select * into r from public.page_revisions where id = target_revision;
  if r is null then raise exception 'Revision not found' using errcode = 'P0002'; end if;
  delete from public.page_blocks where page_id = r.page_id;
  for b in select * from jsonb_array_elements(r.blocks) loop
    insert into public.page_blocks (page_id, block_type, config, sort_order, updated_by)
    values (r.page_id, b->>'type', b->'config', i, (select auth.uid()));
    i := i + 1;
  end loop;
end $$;

create trigger pages_audit after insert or update or delete on public.pages
  for each row execute function public.audit_row_change();

-- ---------------------------------------------------------------------------
-- UI string translations (labels, buttons, form messages)
-- ---------------------------------------------------------------------------
create table public.translation_keys (
  id          uuid primary key default gen_random_uuid(),
  namespace   text not null check (namespace ~ '^[A-Za-z_]+$'),
  key         text not null check (key ~ '^[A-Za-z0-9_.]+$'),
  description text,
  unique (namespace, key)
);

-- Published values (public) and drafts (staff only) are separate tables.
create table public.content_translations (
  key_id        uuid not null references public.translation_keys(id) on delete cascade,
  locale        text not null references public.locales(code) on update cascade,
  value         text not null,
  published_at  timestamptz not null default now(),
  published_by  uuid references auth.users(id) on delete set null,
  primary key (key_id, locale)
);

create table public.translation_drafts (
  key_id      uuid not null references public.translation_keys(id) on delete cascade,
  locale      text not null references public.locales(code) on update cascade,
  value       text not null,
  is_machine  boolean not null default false,  -- AI output: must be reviewed
  reviewed    boolean not null default false,
  updated_at  timestamptz not null default now(),
  updated_by  uuid references auth.users(id) on delete set null,
  primary key (key_id, locale)
);
create trigger translation_drafts_updated before update on public.translation_drafts
  for each row execute function public.set_updated_at();

-- Publish one draft. Machine translations must be marked reviewed first.
create or replace function public.publish_translation(target_key uuid, target_locale text)
returns void language plpgsql security definer set search_path = '' as $$
declare d record;
begin
  if not public.has_permission('translations.publish') then
    raise exception 'Not authorized' using errcode = '42501';
  end if;
  select * into d from public.translation_drafts where key_id = target_key and locale = target_locale;
  if d is null then raise exception 'No draft' using errcode = 'P0002'; end if;
  if d.is_machine and not d.reviewed then
    raise exception 'Machine translation must be reviewed before publishing' using errcode = 'P0001';
  end if;
  insert into public.content_translations (key_id, locale, value, published_by)
  values (target_key, target_locale, d.value, (select auth.uid()))
  on conflict (key_id, locale) do update
    set value = excluded.value, published_at = now(), published_by = excluded.published_by;
  delete from public.translation_drafts where key_id = target_key and locale = target_locale;
end $$;

create view public.published_ui_strings with (security_invoker = true) as
  select k.namespace, k.key, t.locale, t.value
  from public.translation_keys k
  join public.content_translations t on t.key_id = k.id;

-- ---------------------------------------------------------------------------
-- Media library
-- ---------------------------------------------------------------------------
create table public.media_assets (
  id           uuid primary key default gen_random_uuid(),
  bucket       text not null check (bucket in ('public-media', 'private-files', 'quarantine', 'releases')),
  path         text not null check (path !~ '\.\.' and path !~ '^/'),
  visibility   public.media_visibility not null,
  title        text,
  alt_text     jsonb check (public.is_localized_text(alt_text)),
  mime_type    text not null,
  size_bytes   bigint not null check (size_bytes >= 0),
  sha256       text check (sha256 ~ '^[a-f0-9]{64}$'),
  width        int,
  height       int,
  collection   text,
  scan_status  text not null default 'pending' check (scan_status in ('pending', 'clean', 'infected', 'skipped')),
  uploaded_by  uuid references auth.users(id) on delete set null,
  created_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  unique (bucket, path),
  check ((bucket = 'public-media') = (visibility = 'public'))
);
create index media_assets_created_idx on public.media_assets(created_at desc);

create table public.media_references (
  media_id     uuid not null references public.media_assets(id) on delete restrict,
  entity_type  text not null,
  entity_id    text not null,
  field        text not null,
  primary key (media_id, entity_type, entity_id, field)
);

-- Refuse deleting media still referenced anywhere.
create or replace function public.prevent_referenced_media_delete()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.deleted_at is not null and old.deleted_at is null
     and exists (select 1 from public.media_references where media_id = new.id) then
    raise exception 'Media asset is still referenced' using errcode = 'P0001';
  end if;
  return new;
end $$;
create trigger media_assets_safe_delete before update on public.media_assets
  for each row execute function public.prevent_referenced_media_delete();

alter table public.page_translations
  add constraint page_translations_og_fk foreign key (og_image_id)
  references public.media_assets(id) on delete set null;

-- ---------------------------------------------------------------------------
-- Notifications (per recipient)
-- ---------------------------------------------------------------------------
create table public.notifications (
  id            uuid primary key default gen_random_uuid(),
  recipient_id  uuid not null references auth.users(id) on delete cascade,
  kind          text not null,
  title         text not null,
  body          text,
  link          text check (link is null or link ~ '^/admin'),
  read_at       timestamptz,
  created_at    timestamptz not null default now()
);
create index notifications_recipient_idx on public.notifications(recipient_id, read_at, created_at desc);

-- Fan out a notification to all staff with a given permission.
create or replace function public.notify_staff(perm text, n_kind text, n_title text, n_body text, n_link text)
returns void language sql security definer set search_path = '' as $$
  insert into public.notifications (recipient_id, kind, title, body, link)
  select distinct ur.user_id, n_kind, n_title, n_body, n_link
  from public.user_roles ur
  join public.role_permissions rp on rp.role = ur.role and rp.permission_key = perm
$$;
revoke all on function public.notify_staff(text, text, text, text, text) from public;

-- =============================================================================
-- RLS
-- =============================================================================
alter table public.profiles               enable row level security;
alter table public.permissions            enable row level security;
alter table public.role_permissions       enable row level security;
alter table public.user_roles             enable row level security;
alter table public.audit_logs             enable row level security;
alter table public.locales                enable row level security;
alter table public.site_settings          enable row level security;
alter table public.site_setting_drafts    enable row level security;
alter table public.site_setting_revisions enable row level security;
alter table public.theme_presets          enable row level security;
alter table public.navigation_menus       enable row level security;
alter table public.navigation_items       enable row level security;
alter table public.footer_sections        enable row level security;
alter table public.pages                  enable row level security;
alter table public.page_translations      enable row level security;
alter table public.page_blocks            enable row level security;
alter table public.page_revisions         enable row level security;
alter table public.translation_keys       enable row level security;
alter table public.content_translations   enable row level security;
alter table public.translation_drafts     enable row level security;
alter table public.media_assets           enable row level security;
alter table public.media_references       enable row level security;
alter table public.notifications          enable row level security;

-- Profiles: own row readable/updatable; staff can read all.
create policy profiles_self_read on public.profiles for select to authenticated
  using (id = (select auth.uid()) or public.is_staff());
create policy profiles_self_update on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));

-- Permissions catalogue: staff read.
create policy permissions_staff_read on public.permissions for select to authenticated
  using (public.is_staff());
create policy role_permissions_staff_read on public.role_permissions for select to authenticated
  using (public.is_staff());

-- User roles: users see their own; role managers see/modify all.
create policy user_roles_read on public.user_roles for select to authenticated
  using (user_id = (select auth.uid()) or public.has_permission('roles.manage'));
create policy user_roles_insert on public.user_roles for insert to authenticated
  with check (public.has_permission('roles.manage'));
create policy user_roles_update on public.user_roles for update to authenticated
  using (public.has_permission('roles.manage')) with check (public.has_permission('roles.manage'));
create policy user_roles_delete on public.user_roles for delete to authenticated
  using (public.has_permission('roles.manage'));

-- Audit logs: read with permission; inserted only by definer triggers.
create policy audit_logs_read on public.audit_logs for select to authenticated
  using (public.has_permission('audit.read'));

-- Locales: everyone reads; settings managers write.
create policy locales_public_read on public.locales for select to anon, authenticated using (true);
create policy locales_write on public.locales for all to authenticated
  using (public.has_permission('languages.manage')) with check (public.has_permission('languages.manage'));

-- Settings
create policy site_settings_public_read on public.site_settings for select to anon, authenticated
  using (is_public or public.has_permission('settings.read'));
create policy site_settings_write on public.site_settings for all to authenticated
  using (public.has_permission('settings.publish')) with check (public.has_permission('settings.publish'));
create policy site_setting_drafts_rw on public.site_setting_drafts for all to authenticated
  using (public.has_permission('settings.write')) with check (public.has_permission('settings.write'));
create policy site_setting_revisions_read on public.site_setting_revisions for select to authenticated
  using (public.has_permission('settings.read'));

create policy theme_presets_read on public.theme_presets for select to anon, authenticated using (true);
create policy theme_presets_write on public.theme_presets for all to authenticated
  using (public.has_permission('appearance.write')) with check (public.has_permission('appearance.write'));

-- Navigation
create policy nav_menus_read on public.navigation_menus for select to anon, authenticated using (true);
create policy nav_menus_write on public.navigation_menus for all to authenticated
  using (public.has_permission('navigation.write')) with check (public.has_permission('navigation.write'));
create policy nav_items_read on public.navigation_items for select to anon, authenticated
  using (is_visible or public.has_permission('navigation.write'));
create policy nav_items_write on public.navigation_items for all to authenticated
  using (public.has_permission('navigation.write')) with check (public.has_permission('navigation.write'));
create policy footer_read on public.footer_sections for select to anon, authenticated
  using (is_visible or public.has_permission('navigation.write'));
create policy footer_write on public.footer_sections for all to authenticated
  using (public.has_permission('navigation.write')) with check (public.has_permission('navigation.write'));

-- Pages
create policy pages_read on public.pages for select to anon, authenticated
  using ((status = 'published' and deleted_at is null) or public.has_permission('pages.read'));
create policy pages_write on public.pages for all to authenticated
  using (public.has_permission('pages.write')) with check (public.has_permission('pages.write'));

create policy page_translations_read on public.page_translations for select to anon, authenticated
  using (
    public.has_permission('pages.read') or exists (
      select 1 from public.pages p
      where p.id = page_id and p.status = 'published' and p.deleted_at is null
    )
  );
create policy page_translations_write on public.page_translations for all to authenticated
  using (public.has_permission('pages.write')) with check (public.has_permission('pages.write'));

-- Draft blocks: staff only. Never public.
create policy page_blocks_staff on public.page_blocks for select to authenticated
  using (public.has_permission('pages.read'));
create policy page_blocks_write on public.page_blocks for all to authenticated
  using (public.has_permission('pages.write')) with check (public.has_permission('pages.write'));

-- Revisions: public may read ONLY the live revision of a published page.
create policy page_revisions_read on public.page_revisions for select to anon, authenticated
  using (
    public.has_permission('pages.read') or exists (
      select 1 from public.pages p
      where p.published_revision_id = page_revisions.id
        and p.status = 'published' and p.deleted_at is null
    )
  );

-- UI translations
create policy translation_keys_read on public.translation_keys for select to anon, authenticated using (true);
create policy translation_keys_write on public.translation_keys for all to authenticated
  using (public.has_permission('translations.write')) with check (public.has_permission('translations.write'));
create policy content_translations_read on public.content_translations for select to anon, authenticated
  using (true);
create policy content_translations_write on public.content_translations for all to authenticated
  using (public.has_permission('translations.publish')) with check (public.has_permission('translations.publish'));
create policy translation_drafts_rw on public.translation_drafts for all to authenticated
  using (public.has_permission('translations.write')) with check (public.has_permission('translations.write'));

-- Media: public assets readable by anyone; private/quarantine only by staff.
create policy media_public_read on public.media_assets for select to anon, authenticated
  using ((visibility = 'public' and deleted_at is null) or public.has_permission('media.read'));
create policy media_write on public.media_assets for all to authenticated
  using (public.has_permission('media.write')) with check (public.has_permission('media.write'));
create policy media_refs_read on public.media_references for select to authenticated
  using (public.has_permission('media.read'));
create policy media_refs_write on public.media_references for all to authenticated
  using (public.has_permission('media.write')) with check (public.has_permission('media.write'));

-- Notifications: own only.
create policy notifications_own on public.notifications for select to authenticated
  using (recipient_id = (select auth.uid()));
create policy notifications_mark_read on public.notifications for update to authenticated
  using (recipient_id = (select auth.uid())) with check (recipient_id = (select auth.uid()));
create policy notifications_delete_own on public.notifications for delete to authenticated
  using (recipient_id = (select auth.uid()));

-- ===== 20261118000002_content_modules.sql =====
-- =============================================================================
-- SH!VA — Migration 0002: Content modules
-- Taxonomy, Arsenal (tools/releases/files/downloads), Research, Projects,
-- Services, client requests, contact inbox, social links, ZeroTrace team,
-- Lab, Intelligence, announcements/ads, integrations, scheduled publishing.
-- =============================================================================

-- Standard policies for a publishable entity with a `<module>` permission set:
--   public: status = 'published', not deleted, published_at <= now()
--   staff:  <module>.read / <module>.write / <module>.delete
create or replace function public.apply_publishable_policies(tbl text, module text)
returns void language plpgsql set search_path = '' as $$
begin
  execute format('alter table public.%I enable row level security', tbl);
  execute format($p$create policy %1$s_public_read on public.%1$I for select to anon, authenticated
    using ((status = 'published' and deleted_at is null and (published_at is null or published_at <= now()))
           or public.has_permission(%2$L))$p$, tbl, module || '.read');
  execute format($p$create policy %1$s_insert on public.%1$I for insert to authenticated
    with check (public.has_permission(%2$L))$p$, tbl, module || '.write');
  execute format($p$create policy %1$s_update on public.%1$I for update to authenticated
    using (public.has_permission(%2$L)) with check (public.has_permission(%2$L))$p$, tbl, module || '.write');
  execute format($p$create policy %1$s_delete on public.%1$I for delete to authenticated
    using (public.has_permission(%2$L))$p$, tbl, module || '.delete');
  execute format('create trigger %1$s_updated before update on public.%1$I
    for each row execute function public.set_updated_at()', tbl);
  execute format('create trigger %1$s_audit after insert or update or delete on public.%1$I
    for each row execute function public.audit_row_change()', tbl);
end $$;

-- Child tables (translations, media, versions) inherit visibility from parent.
create or replace function public.apply_child_policies(tbl text, parent_tbl text, fk_col text, module text)
returns void language plpgsql set search_path = '' as $$
begin
  execute format('alter table public.%I enable row level security', tbl);
  execute format($p$create policy %1$s_read on public.%1$I for select to anon, authenticated
    using (public.has_permission(%5$L) or exists (
      select 1 from public.%2$I p where p.id = %1$I.%3$I
        and p.status = 'published' and p.deleted_at is null
        and (p.published_at is null or p.published_at <= now())))$p$,
    tbl, parent_tbl, fk_col, module, module || '.read');
  execute format($p$create policy %1$s_write on public.%1$I for all to authenticated
    using (public.has_permission(%2$L)) with check (public.has_permission(%2$L))$p$, tbl, module || '.write');
end $$;

-- Staff-only tables (no public access at all).
create or replace function public.apply_private_policies(tbl text, module text)
returns void language plpgsql set search_path = '' as $$
begin
  execute format('alter table public.%I enable row level security', tbl);
  execute format($p$create policy %1$s_staff_read on public.%1$I for select to authenticated
    using (public.has_permission(%2$L))$p$, tbl, module || '.read');
  execute format($p$create policy %1$s_staff_write on public.%1$I for all to authenticated
    using (public.has_permission(%2$L)) with check (public.has_permission(%2$L))$p$, tbl, module || '.write');
end $$;

-- ---------------------------------------------------------------------------
-- Taxonomy
-- ---------------------------------------------------------------------------
create table public.categories (
  id          uuid primary key default gen_random_uuid(),
  scope       text not null check (scope in ('tool', 'research', 'project', 'service', 'lab', 'resource')),
  parent_id   uuid references public.categories(id) on delete set null,
  slug        text not null check (slug ~ '^[a-z0-9\-]+$'),
  name        jsonb not null check (public.is_localized_text(name)),
  description jsonb check (public.is_localized_text(description)),
  icon        text,
  sort_order  int not null default 0,
  unique (scope, slug)
);
create table public.tags (
  id    uuid primary key default gen_random_uuid(),
  slug  text not null unique check (slug ~ '^[a-z0-9\-]+$'),
  name  jsonb not null check (public.is_localized_text(name))
);
alter table public.categories enable row level security;
alter table public.tags enable row level security;
create policy categories_read on public.categories for select to anon, authenticated using (true);
create policy categories_write on public.categories for all to authenticated
  using (public.has_permission('taxonomy.write')) with check (public.has_permission('taxonomy.write'));
create policy tags_read on public.tags for select to anon, authenticated using (true);
create policy tags_write on public.tags for all to authenticated
  using (public.has_permission('taxonomy.write')) with check (public.has_permission('taxonomy.write'));

-- Shared column set for publishable entities, expressed per table below:
--   status, published_at, is_featured, sort_order, created_by, timestamps, deleted_at

-- ---------------------------------------------------------------------------
-- Arsenal
-- ---------------------------------------------------------------------------
create table public.tools (
  id                uuid primary key default gen_random_uuid(),
  slug              text not null unique check (slug ~ '^[a-z0-9\-]+$'),
  category_id       uuid references public.categories(id) on delete set null,
  icon_media_id     uuid references public.media_assets(id) on delete set null,
  cover_media_id    uuid references public.media_assets(id) on delete set null,
  demo_video_url    text check (demo_video_url is null or demo_video_url ~* '^https://'),
  platforms         text[] not null default '{}',
  language          text,
  license           text,
  repository_url    text check (repository_url is null or repository_url ~* '^https://'),
  website_url       text check (website_url is null or website_url ~* '^https://'),
  author            text,
  status            public.publication_status not null default 'draft',
  published_at      timestamptz,
  is_featured       boolean not null default false,
  sort_order        int not null default 0,
  download_count    bigint not null default 0,
  created_by        uuid references auth.users(id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz
);
create index tools_public_idx on public.tools(status, is_featured, sort_order) where deleted_at is null;

create table public.tool_translations (
  tool_id            uuid not null references public.tools(id) on delete cascade,
  locale             text not null references public.locales(code) on update cascade,
  name               text not null check (char_length(name) between 1 and 120),
  short_description  text check (char_length(short_description) <= 300),
  description        jsonb,   -- sanitized rich-text document (TipTap JSON)
  requirements       text,
  installation       jsonb,
  usage              jsonb,
  documentation      jsonb,
  seo_title          text check (char_length(seo_title) <= 70),
  seo_description    text check (char_length(seo_description) <= 200),
  is_complete        boolean not null default false,
  primary key (tool_id, locale)
);

create table public.tool_tags (
  tool_id uuid not null references public.tools(id) on delete cascade,
  tag_id  uuid not null references public.tags(id) on delete cascade,
  primary key (tool_id, tag_id)
);

create table public.tool_versions (
  id             uuid primary key default gen_random_uuid(),
  tool_id        uuid not null references public.tools(id) on delete cascade,
  version        text not null check (version ~ '^[0-9A-Za-z.\-+]+$'),
  released_at    date,
  changelog      jsonb check (public.is_localized_text(changelog)),
  is_latest      boolean not null default false,
  is_visible     boolean not null default true,
  is_deprecated  boolean not null default false,
  deprecation_note jsonb check (public.is_localized_text(deprecation_note)),
  created_at     timestamptz not null default now(),
  unique (tool_id, version)
);
create unique index tool_versions_one_latest on public.tool_versions(tool_id) where is_latest;

create table public.tool_files (
  id              uuid primary key default gen_random_uuid(),
  version_id      uuid not null references public.tool_versions(id) on delete restrict,
  media_id        uuid not null references public.media_assets(id) on delete restrict,
  platform        text,
  label           text,
  review_status   text not null default 'pending' check (review_status in ('pending', 'approved', 'rejected')),
  reviewed_by     uuid references auth.users(id) on delete set null,
  reviewed_at     timestamptz,
  created_at      timestamptz not null default now()
);

create table public.tool_screenshots (
  id        uuid primary key default gen_random_uuid(),
  tool_id   uuid not null references public.tools(id) on delete cascade,
  media_id  uuid not null references public.media_assets(id) on delete restrict,
  caption   jsonb check (public.is_localized_text(caption)),
  sort_order int not null default 0
);

-- No IPs stored: only a daily-rotating salted hash for dedup/abuse limits.
create table public.tool_download_events (
  id            bigint generated always as identity primary key,
  tool_file_id  uuid not null references public.tool_files(id) on delete cascade,
  visitor_hash  text not null,
  locale        text,
  is_counted    boolean not null default true,   -- false = deduped/suspected abuse
  created_at    timestamptz not null default now()
);
create index tool_download_events_file_idx on public.tool_download_events(tool_file_id, created_at desc);

select public.apply_publishable_policies('tools', 'tools');
select public.apply_child_policies('tool_translations', 'tools', 'tool_id', 'tools');
select public.apply_child_policies('tool_tags', 'tools', 'tool_id', 'tools');
select public.apply_child_policies('tool_screenshots', 'tools', 'tool_id', 'tools');

alter table public.tool_versions enable row level security;
create policy tool_versions_read on public.tool_versions for select to anon, authenticated
  using (public.has_permission('tools.read') or (is_visible and exists (
    select 1 from public.tools t where t.id = tool_id and t.status = 'published' and t.deleted_at is null)));
create policy tool_versions_write on public.tool_versions for all to authenticated
  using (public.has_permission('tools.write')) with check (public.has_permission('tools.write'));

-- Files: public sees only APPROVED files of visible versions of published tools.
alter table public.tool_files enable row level security;
create policy tool_files_read on public.tool_files for select to anon, authenticated
  using (public.has_permission('tools.read') or (review_status = 'approved' and exists (
    select 1 from public.tool_versions v join public.tools t on t.id = v.tool_id
    where v.id = version_id and v.is_visible and t.status = 'published' and t.deleted_at is null)));
create policy tool_files_write on public.tool_files for all to authenticated
  using (public.has_permission('tools.write')) with check (public.has_permission('tools.write'));
-- Approval is a separate permission from upload.
create or replace function public.guard_tool_file_review()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.review_status is distinct from coalesce(old.review_status, 'pending')
     and current_user in ('anon', 'authenticated')
     and not public.has_permission('tools.approve') then
    raise exception 'Not authorized to review release files' using errcode = '42501';
  end if;
  if new.review_status <> 'pending' and new.review_status is distinct from old.review_status then
    new.reviewed_by := (select auth.uid());
    new.reviewed_at := now();
  end if;
  return new;
end $$;
create trigger tool_files_review_guard before insert or update on public.tool_files
  for each row execute function public.guard_tool_file_review();

alter table public.tool_download_events enable row level security;
create policy tool_downloads_read on public.tool_download_events for select to authenticated
  using (public.has_permission('analytics.read'));
-- Inserts happen only from the server download endpoint (service role).

-- ---------------------------------------------------------------------------
-- Research
-- ---------------------------------------------------------------------------
create table public.research_articles (
  id                uuid primary key default gen_random_uuid(),
  slug              text not null unique check (slug ~ '^[a-z0-9\-]+$'),
  kind              text not null default 'article' check (kind in ('article', 'report', 'tutorial', 'case_study', 'writeup')),
  category_id       uuid references public.categories(id) on delete set null,
  series            text,
  cover_media_id    uuid references public.media_assets(id) on delete set null,
  pdf_media_id      uuid references public.media_assets(id) on delete set null,
  author_id         uuid references auth.users(id) on delete set null,
  review_state      text not null default 'none' check (review_state in ('none', 'requested', 'approved', 'changes_requested')),
  disclosure_note   jsonb check (public.is_localized_text(disclosure_note)),
  reading_minutes   int,
  status            public.publication_status not null default 'draft',
  published_at      timestamptz,
  is_featured       boolean not null default false,
  sort_order        int not null default 0,
  created_by        uuid references auth.users(id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  deleted_at        timestamptz
);
create index research_public_idx on public.research_articles(status, published_at desc) where deleted_at is null;

create table public.research_translations (
  article_id       uuid not null references public.research_articles(id) on delete cascade,
  locale           text not null references public.locales(code) on update cascade,
  title            text not null check (char_length(title) between 1 and 200),
  excerpt          text check (char_length(excerpt) <= 400),
  body             jsonb,
  seo_title        text check (char_length(seo_title) <= 70),
  seo_description  text check (char_length(seo_description) <= 200),
  search_vector    tsvector,
  is_complete      boolean not null default false,
  primary key (article_id, locale)
);
create index research_translations_search_idx on public.research_translations using gin(search_vector);

create table public.research_revisions (
  id          uuid primary key default gen_random_uuid(),
  article_id  uuid not null references public.research_articles(id) on delete cascade,
  locale      text not null,
  snapshot    jsonb not null,
  created_at  timestamptz not null default now(),
  created_by  uuid references auth.users(id) on delete set null
);

create table public.research_references (
  id          uuid primary key default gen_random_uuid(),
  article_id  uuid not null references public.research_articles(id) on delete cascade,
  label       text not null,
  url         text check (url is null or url ~* '^https?://'),
  sort_order  int not null default 0
);

create table public.research_tags (
  article_id uuid not null references public.research_articles(id) on delete cascade,
  tag_id     uuid not null references public.tags(id) on delete cascade,
  primary key (article_id, tag_id)
);

select public.apply_publishable_policies('research_articles', 'research');
select public.apply_child_policies('research_translations', 'research_articles', 'article_id', 'research');
select public.apply_child_policies('research_references', 'research_articles', 'article_id', 'research');
select public.apply_child_policies('research_tags', 'research_articles', 'article_id', 'research');
alter table public.research_revisions enable row level security;
create policy research_revisions_staff on public.research_revisions for all to authenticated
  using (public.has_permission('research.write')) with check (public.has_permission('research.write'));

-- Contributors may only edit articles they created (unless they hold research.manage).
create policy research_contributor_scope on public.research_articles as restrictive for update to authenticated
  using (public.has_permission('research.manage') or created_by = (select auth.uid()));

-- ---------------------------------------------------------------------------
-- Projects
-- ---------------------------------------------------------------------------
create table public.projects (
  id               uuid primary key default gen_random_uuid(),
  slug             text not null unique check (slug ~ '^[a-z0-9\-]+$'),
  project_status   text not null default 'concept' check (project_status in
                   ('concept', 'planning', 'in_development', 'testing', 'completed', 'maintained', 'archived')),
  tech_stack       text[] not null default '{}',
  cover_media_id   uuid references public.media_assets(id) on delete set null,
  demo_video_url   text check (demo_video_url is null or demo_video_url ~* '^https://'),
  live_url         text check (live_url is null or live_url ~* '^https://'),
  repository_url   text check (repository_url is null or repository_url ~* '^https://'),
  started_on       date,
  finished_on      date,
  is_private       boolean not null default false,
  status           public.publication_status not null default 'draft',
  published_at     timestamptz,
  is_featured      boolean not null default false,
  sort_order       int not null default 0,
  created_by       uuid references auth.users(id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz
);
create table public.project_translations (
  project_id     uuid not null references public.projects(id) on delete cascade,
  locale         text not null references public.locales(code) on update cascade,
  name           text not null,
  summary        text,
  problem        jsonb,
  solution       jsonb,
  architecture   jsonb,
  features       jsonb,
  challenges     jsonb,
  outcomes       jsonb,
  seo_title       text,
  seo_description text,
  primary key (project_id, locale)
);
create table public.project_media (
  id          uuid primary key default gen_random_uuid(),
  project_id  uuid not null references public.projects(id) on delete cascade,
  media_id    uuid not null references public.media_assets(id) on delete restrict,
  caption     jsonb check (public.is_localized_text(caption)),
  sort_order  int not null default 0
);
create table public.project_links (
  project_id   uuid not null references public.projects(id) on delete cascade,
  tool_id      uuid references public.tools(id) on delete cascade,
  article_id   uuid references public.research_articles(id) on delete cascade,
  check ((tool_id is null) <> (article_id is null))
);
select public.apply_publishable_policies('projects', 'projects');
-- Private projects are never public even if "published".
create policy projects_not_private on public.projects as restrictive for select to anon, authenticated
  using (not is_private or public.has_permission('projects.read'));
select public.apply_child_policies('project_translations', 'projects', 'project_id', 'projects');
select public.apply_child_policies('project_media', 'projects', 'project_id', 'projects');
select public.apply_child_policies('project_links', 'projects', 'project_id', 'projects');

-- ---------------------------------------------------------------------------
-- Services
-- ---------------------------------------------------------------------------
create table public.services (
  id              uuid primary key default gen_random_uuid(),
  slug            text not null unique check (slug ~ '^[a-z0-9\-]+$'),
  icon            text,
  pricing_mode    text not null default 'quote' check (pricing_mode in ('quote', 'fixed', 'starting_at', 'hourly', 'free')),
  starting_price  numeric(12,2) check (starting_price is null or starting_price >= 0),
  currency        text check (currency is null or currency ~ '^[A-Z]{3}$'),
  status          public.publication_status not null default 'draft',
  published_at    timestamptz,
  is_featured     boolean not null default false,
  sort_order      int not null default 0,
  created_by      uuid references auth.users(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz
);
create table public.service_translations (
  service_id    uuid not null references public.services(id) on delete cascade,
  locale        text not null references public.locales(code) on update cascade,
  title         text not null,
  description   jsonb,
  scope         jsonb,
  deliverables  jsonb,
  technologies  text[],
  timeline      text,
  faq           jsonb,
  seo_title       text,
  seo_description text,
  primary key (service_id, locale)
);
select public.apply_publishable_policies('services', 'services');
select public.apply_child_policies('service_translations', 'services', 'service_id', 'services');

-- ---------------------------------------------------------------------------
-- Client requests (private). Public submissions go through the server API
-- (validation + Turnstile + rate limit) using the service role; there is no
-- anon INSERT policy, so the database cannot be written around those checks.
-- ---------------------------------------------------------------------------
create table public.service_requests (
  id               uuid primary key default gen_random_uuid(),
  reference        text not null unique default ('REQ-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10))),
  full_name        text not null check (char_length(full_name) between 1 and 120),
  email            text not null check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  phone            text,
  contact_method   text not null default 'email',
  country          text,
  organization     text,
  category         text not null,
  service_id       uuid references public.services(id) on delete set null,
  title            text not null check (char_length(title) between 1 and 200),
  description      text not null check (char_length(description) between 1 and 10000),
  features         text,
  timeline         text,
  budget_range     text,
  reference_links  text[] not null default '{}',
  authorization_confirmed boolean not null default false,
  privacy_consent  boolean not null check (privacy_consent),
  locale           text,
  status           text not null default 'new' check (status in ('new', 'reviewing', 'awaiting_info', 'qualified',
                   'proposal_sent', 'accepted', 'in_progress', 'completed', 'rejected', 'archived')),
  priority         text not null default 'normal' check (priority in ('low', 'normal', 'high', 'urgent')),
  assigned_to      uuid references auth.users(id) on delete set null,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  deleted_at       timestamptz,
  -- Security assessments require an explicit authorization/ownership confirmation.
  check (category <> 'security_assessment' or authorization_confirmed)
);
create index service_requests_status_idx on public.service_requests(status, created_at desc);

create table public.request_attachments (
  id          uuid primary key default gen_random_uuid(),
  request_id  uuid not null references public.service_requests(id) on delete cascade,
  media_id    uuid not null references public.media_assets(id) on delete restrict,
  kind        text not null default 'client' check (kind in ('client', 'proposal'))
);
create table public.request_notes (
  id          uuid primary key default gen_random_uuid(),
  request_id  uuid not null references public.service_requests(id) on delete cascade,
  author_id   uuid references auth.users(id) on delete set null default auth.uid(),
  body        text not null,
  created_at  timestamptz not null default now()
);
create table public.request_events (
  id          bigint generated always as identity primary key,
  request_id  uuid not null references public.service_requests(id) on delete cascade,
  actor_id    uuid,
  event       text not null,
  from_value  text,
  to_value    text,
  created_at  timestamptz not null default now()
);

create or replace function public.track_request_changes()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    insert into public.request_events (request_id, event, to_value) values (new.id, 'created', new.status);
    perform public.notify_staff('requests.read', 'request.new', 'New project request: ' || new.title,
      new.reference, '/admin/requests/' || new.id);
  elsif new.status is distinct from old.status then
    insert into public.request_events (request_id, actor_id, event, from_value, to_value)
    values (new.id, (select auth.uid()), 'status', old.status, new.status);
  elsif new.priority is distinct from old.priority then
    insert into public.request_events (request_id, actor_id, event, from_value, to_value)
    values (new.id, (select auth.uid()), 'priority', old.priority, new.priority);
  end if;
  return new;
end $$;
create trigger service_requests_track after insert or update on public.service_requests
  for each row execute function public.track_request_changes();
create trigger service_requests_updated before update on public.service_requests
  for each row execute function public.set_updated_at();

select public.apply_private_policies('service_requests', 'requests');
select public.apply_private_policies('request_attachments', 'requests');
select public.apply_private_policies('request_notes', 'requests');
alter table public.request_events enable row level security;
create policy request_events_read on public.request_events for select to authenticated
  using (public.has_permission('requests.read'));

-- ---------------------------------------------------------------------------
-- Contact inbox (private; inserted by server API only)
-- ---------------------------------------------------------------------------
create table public.contact_messages (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 1 and 120),
  email       text not null check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  subject     text check (char_length(subject) <= 200),
  body        text not null check (char_length(body) between 1 and 5000),
  locale      text,
  is_read     boolean not null default false,
  is_spam     boolean not null default false,
  priority    text not null default 'normal' check (priority in ('low', 'normal', 'high')),
  notes       text,
  archived_at timestamptz,
  created_at  timestamptz not null default now()
);
create index contact_messages_inbox_idx on public.contact_messages(is_read, created_at desc);
create or replace function public.notify_contact_message()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  perform public.notify_staff('messages.read', 'message.new', 'New message from ' || new.name,
    new.subject, '/admin/messages/' || new.id);
  return new;
end $$;
create trigger contact_messages_notify after insert on public.contact_messages
  for each row execute function public.notify_contact_message();
select public.apply_private_policies('contact_messages', 'messages');

-- ---------------------------------------------------------------------------
-- Social links
-- ---------------------------------------------------------------------------
create table public.social_links (
  id           uuid primary key default gen_random_uuid(),
  platform     text not null check (platform in ('instagram', 'facebook', 'whatsapp', 'telegram', 'github',
               'linkedin', 'email', 'youtube', 'discord', 'x', 'custom')),
  value        text not null check (
    value ~* '^https://' or (platform = 'email' and value ~* '^mailto:[^@\s]+@[^@\s]+$')
  ),
  label        jsonb check (public.is_localized_text(label)),
  description  jsonb check (public.is_localized_text(description)),
  placements   text[] not null default '{footer,contact}',
  is_visible   boolean not null default false,  -- hidden until the owner opts in
  sort_order   int not null default 0
);
alter table public.social_links enable row level security;
create policy social_links_read on public.social_links for select to anon, authenticated
  using (is_visible or public.has_permission('settings.read'));
create policy social_links_write on public.social_links for all to authenticated
  using (public.has_permission('settings.write')) with check (public.has_permission('settings.write'));

-- ---------------------------------------------------------------------------
-- ZeroTrace team
-- ---------------------------------------------------------------------------
create table public.team_members (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid references auth.users(id) on delete set null,
  display_name    text not null,
  role_title      jsonb check (public.is_localized_text(role_title)),
  bio             jsonb check (public.is_localized_text(bio)),
  avatar_media_id uuid references public.media_assets(id) on delete set null,
  links           jsonb not null default '[]'::jsonb,
  status          public.publication_status not null default 'draft',
  published_at    timestamptz,
  is_featured     boolean not null default false,
  sort_order      int not null default 0,
  created_by      uuid references auth.users(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz
);
select public.apply_publishable_policies('team_members', 'team');
create table public.team_projects (
  team_member_id uuid not null references public.team_members(id) on delete cascade,
  project_id     uuid not null references public.projects(id) on delete cascade,
  primary key (team_member_id, project_id)
);
alter table public.team_projects enable row level security;
create policy team_projects_read on public.team_projects for select to anon, authenticated using (true);
create policy team_projects_write on public.team_projects for all to authenticated
  using (public.has_permission('team.write')) with check (public.has_permission('team.write'));

-- ---------------------------------------------------------------------------
-- Lab
-- ---------------------------------------------------------------------------
create table public.lab_entries (
  id              uuid primary key default gen_random_uuid(),
  slug            text not null unique check (slug ~ '^[a-z0-9\-]+$'),
  category_id     uuid references public.categories(id) on delete set null,
  difficulty      text not null default 'beginner' check (difficulty in ('beginner', 'intermediate', 'advanced', 'expert')),
  is_writeup      boolean not null default false,
  cover_media_id  uuid references public.media_assets(id) on delete set null,
  status          public.publication_status not null default 'draft',
  published_at    timestamptz,
  is_featured     boolean not null default false,
  sort_order      int not null default 0,
  created_by      uuid references auth.users(id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  deleted_at      timestamptz
);
create table public.lab_translations (
  lab_id       uuid not null references public.lab_entries(id) on delete cascade,
  locale       text not null references public.locales(code) on update cascade,
  title        text not null,
  description  text,
  objectives   jsonb,
  requirements jsonb,
  walkthrough  jsonb,
  primary key (lab_id, locale)
);
create table public.lab_resources (
  id        uuid primary key default gen_random_uuid(),
  lab_id    uuid not null references public.lab_entries(id) on delete cascade,
  label     text not null,
  url       text check (url is null or url ~* '^https://'),
  media_id  uuid references public.media_assets(id) on delete restrict,
  sort_order int not null default 0
);
select public.apply_publishable_policies('lab_entries', 'lab');
select public.apply_child_policies('lab_translations', 'lab_entries', 'lab_id', 'lab');
select public.apply_child_policies('lab_resources', 'lab_entries', 'lab_id', 'lab');

-- ---------------------------------------------------------------------------
-- Intelligence (only real, attributed data from configured sources)
-- ---------------------------------------------------------------------------
create table public.intelligence_sources (
  id              uuid primary key default gen_random_uuid(),
  key             text not null unique check (key ~ '^[a-z0-9_]+$'),   -- e.g. 'nvd', 'cisa_kev'
  name            text not null,
  homepage_url    text not null check (homepage_url ~* '^https://'),
  is_enabled      boolean not null default false,
  sync_interval_minutes int not null default 360 check (sync_interval_minutes >= 15),
  last_synced_at  timestamptz,
  last_error      text
);
create table public.intelligence_items (
  id             uuid primary key default gen_random_uuid(),
  source_id      uuid not null references public.intelligence_sources(id) on delete cascade,
  external_id    text not null,
  title          text not null,
  summary        text,
  url            text check (url is null or url ~* '^https://'),
  severity       text check (severity is null or severity in ('none', 'low', 'medium', 'high', 'critical')),
  cvss_score     numeric(3,1),
  published_at   timestamptz,
  modified_at    timestamptz,
  is_featured    boolean not null default false,
  is_hidden      boolean not null default false,
  raw            jsonb,
  fetched_at     timestamptz not null default now(),
  unique (source_id, external_id)
);
create index intelligence_items_pub_idx on public.intelligence_items(published_at desc) where not is_hidden;
create table public.intelligence_sync_logs (
  id          bigint generated always as identity primary key,
  source_id   uuid not null references public.intelligence_sources(id) on delete cascade,
  started_at  timestamptz not null default now(),
  finished_at timestamptz,
  ok          boolean,
  items_upserted int,
  error       text
);
alter table public.intelligence_sources enable row level security;
alter table public.intelligence_items enable row level security;
alter table public.intelligence_sync_logs enable row level security;
create policy intel_sources_read on public.intelligence_sources for select to anon, authenticated
  using (is_enabled or public.has_permission('intelligence.read'));
create policy intel_sources_write on public.intelligence_sources for all to authenticated
  using (public.has_permission('intelligence.write')) with check (public.has_permission('intelligence.write'));
create policy intel_items_read on public.intelligence_items for select to anon, authenticated
  using ((not is_hidden and exists (select 1 from public.intelligence_sources s where s.id = source_id and s.is_enabled))
         or public.has_permission('intelligence.read'));
create policy intel_items_write on public.intelligence_items for update to authenticated
  using (public.has_permission('intelligence.write')) with check (public.has_permission('intelligence.write'));
create policy intel_logs_read on public.intelligence_sync_logs for select to authenticated
  using (public.has_permission('intelligence.read'));

-- ---------------------------------------------------------------------------
-- Announcements & advertisements
-- ---------------------------------------------------------------------------
create table public.announcements (
  id           uuid primary key default gen_random_uuid(),
  kind         text not null default 'bar' check (kind in ('bar', 'banner', 'maintenance', 'event')),
  title        jsonb not null check (public.is_localized_text(title)),
  body         jsonb check (public.is_localized_text(body)),
  cta_label    jsonb check (public.is_localized_text(cta_label)),
  cta_url      text check (cta_url is null or cta_url ~* '^https://' or cta_url ~ '^/[A-Za-z0-9/_\-]*$'),
  locales      text[],          -- null = all languages
  starts_at    timestamptz,
  ends_at      timestamptz,
  priority     int not null default 0,
  status       public.publication_status not null default 'draft',
  published_at timestamptz,
  is_featured  boolean not null default false,
  sort_order   int not null default 0,
  created_by   uuid references auth.users(id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  deleted_at   timestamptz,
  check (ends_at is null or starts_at is null or ends_at > starts_at)
);
create table public.advertisements (
  id             uuid primary key default gen_random_uuid(),
  placement      text not null check (placement in ('home_banner', 'sidebar_card', 'tool_page', 'research_page', 'footer')),
  is_sponsored   boolean not null default false,   -- rendered with a visible "Sponsored" label
  sponsor_name   text,
  title          jsonb not null check (public.is_localized_text(title)),
  body           jsonb check (public.is_localized_text(body)),
  image_media_id uuid references public.media_assets(id) on delete set null,
  cta_label      jsonb check (public.is_localized_text(cta_label)),
  cta_url        text not null check (cta_url ~* '^https://' or cta_url ~ '^/[A-Za-z0-9/_\-]*$'),
  locales        text[],
  starts_at      timestamptz,
  ends_at        timestamptz,
  priority       int not null default 0,
  click_count    bigint not null default 0,
  status         public.publication_status not null default 'draft',
  published_at   timestamptz,
  is_featured    boolean not null default false,
  sort_order     int not null default 0,
  created_by     uuid references auth.users(id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  deleted_at     timestamptz,
  check (not is_sponsored or sponsor_name is not null),
  check (ends_at is null or starts_at is null or ends_at > starts_at)
);
select public.apply_publishable_policies('announcements', 'ads');
select public.apply_publishable_policies('advertisements', 'ads');
-- Scheduling window enforced in the database for public readers.
create policy announcements_window on public.announcements as restrictive for select to anon, authenticated
  using (public.has_permission('ads.read') or ((starts_at is null or starts_at <= now()) and (ends_at is null or ends_at > now())));
create policy advertisements_window on public.advertisements as restrictive for select to anon, authenticated
  using (public.has_permission('ads.read') or ((starts_at is null or starts_at <= now()) and (ends_at is null or ends_at > now())));

-- ---------------------------------------------------------------------------
-- Integrations (non-secret config + health only; secrets stay in env vars)
-- ---------------------------------------------------------------------------
create table public.integration_settings (
  key          text primary key check (key ~ '^[a-z_]+$'),
  is_enabled   boolean not null default false,
  config       jsonb not null default '{}'::jsonb,
  last_ok_at   timestamptz,
  last_error   text,
  updated_at   timestamptz not null default now(),
  -- Defense in depth: reject anything that looks like a secret being stored.
  check (config::text !~* '(secret|password|service_role|api_key|private_key|token)')
);
select public.apply_private_policies('integration_settings', 'integrations');

-- ---------------------------------------------------------------------------
-- Scheduled publications (processed by a cron/edge function with service role)
-- ---------------------------------------------------------------------------
create table public.scheduled_publications (
  id            uuid primary key default gen_random_uuid(),
  entity_type   text not null check (entity_type in ('page', 'tools', 'research_articles', 'projects',
                'services', 'lab_entries', 'announcements', 'advertisements')),
  entity_id     uuid not null,
  action        text not null check (action in ('publish', 'unpublish')),
  run_at        timestamptz not null,
  processed_at  timestamptz,
  result        text,
  created_by    uuid references auth.users(id) on delete set null default auth.uid(),
  created_at    timestamptz not null default now()
);
create index scheduled_publications_due_idx on public.scheduled_publications(run_at) where processed_at is null;
select public.apply_private_policies('scheduled_publications', 'publishing');

-- Policy helpers are migration-time tools only.
revoke all on function public.apply_publishable_policies(text, text) from public;
revoke all on function public.apply_child_policies(text, text, text, text) from public;
revoke all on function public.apply_private_policies(text, text) from public;

-- ---------------------------------------------------------------------------
-- Publishing gate: holders of <module>.write can draft, but moving content to
-- 'published' or 'scheduled' requires <module>.publish (contributors draft only).
-- ---------------------------------------------------------------------------
create or replace function public.guard_publish()
returns trigger language plpgsql set search_path = '' as $$
begin
  if current_user in ('anon', 'authenticated')
     and new.status in ('published', 'scheduled')
     and (tg_op = 'INSERT' or old.status is distinct from new.status)
     and not public.has_permission(tg_argv[0]) then
    raise exception 'Publishing requires %', tg_argv[0] using errcode = '42501';
  end if;
  if new.status = 'published' and new.published_at is null then
    new.published_at := now();
  end if;
  return new;
end $$;

create trigger tools_publish_gate before insert or update on public.tools
  for each row execute function public.guard_publish('tools.publish');
create trigger research_publish_gate before insert or update on public.research_articles
  for each row execute function public.guard_publish('research.publish');
create trigger projects_publish_gate before insert or update on public.projects
  for each row execute function public.guard_publish('projects.publish');
create trigger services_publish_gate before insert or update on public.services
  for each row execute function public.guard_publish('services.publish');
create trigger lab_publish_gate before insert or update on public.lab_entries
  for each row execute function public.guard_publish('lab.publish');
create trigger team_publish_gate before insert or update on public.team_members
  for each row execute function public.guard_publish('team.publish');
create trigger announcements_publish_gate before insert or update on public.announcements
  for each row execute function public.guard_publish('ads.publish');
create trigger advertisements_publish_gate before insert or update on public.advertisements
  for each row execute function public.guard_publish('ads.publish');

-- ===== 20261118000003_storage.sql =====
-- =============================================================================
-- SH!VA — Migration 0003: Storage buckets & policies (Supabase Storage)
--   public-media  : public images/logos (read by anyone, write by media.write)
--   private-files : client attachments, proposals (never public URLs)
--   quarantine    : fresh uploads awaiting scan/review
--   releases      : approved tool release files, served via signed URLs only
-- =============================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('public-media', 'public-media', true, 10485760,
    array['image/png', 'image/jpeg', 'image/webp', 'image/avif', 'image/gif', 'image/x-icon',
          'image/vnd.microsoft.icon', 'video/mp4', 'video/webm', 'application/pdf']),
  ('private-files', 'private-files', false, 20971520,
    array['application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'text/plain',
          'application/zip', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document']),
  ('quarantine', 'quarantine', false, 209715200, null),
  ('releases', 'releases', false, 209715200,
    array['application/zip', 'application/x-tar', 'application/gzip', 'application/x-7z-compressed',
          'application/vnd.debian.binary-package', 'application/x-rpm', 'application/octet-stream',
          'application/x-msdownload', 'application/vnd.microsoft.portable-executable',
          'application/x-apple-diskimage', 'text/x-python', 'text/plain'])
on conflict (id) do nothing;

-- Public media
create policy "public-media read" on storage.objects for select to anon, authenticated
  using (bucket_id = 'public-media');
create policy "public-media write" on storage.objects for insert to authenticated
  with check (bucket_id = 'public-media' and public.has_permission('media.write'));
create policy "public-media update" on storage.objects for update to authenticated
  using (bucket_id = 'public-media' and public.has_permission('media.write'));
create policy "public-media delete" on storage.objects for delete to authenticated
  using (bucket_id = 'public-media' and public.has_permission('media.delete'));

-- Private buckets: staff only. Public visitors upload through the server API
-- (service role) into quarantine/private-files; tool downloads use signed URLs.
create policy "private read" on storage.objects for select to authenticated
  using (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.read'));
create policy "private write" on storage.objects for insert to authenticated
  with check (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.write'));
create policy "private update" on storage.objects for update to authenticated
  using (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.write'));
create policy "private delete" on storage.objects for delete to authenticated
  using (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.delete'));

-- ===== 20261118000004_defaults.sql =====
-- =============================================================================
-- SH!VA — Migration 0004: Required defaults (runs in every environment)
-- Permission catalogue, role matrix, locales, default settings, navigation,
-- and the system homepage. No fabricated achievements/statistics/clients.
-- =============================================================================

insert into public.permissions (key, description) values
  ('settings.read', 'Read private site settings'),
  ('settings.write', 'Edit draft site settings and social links'),
  ('settings.publish', 'Publish site settings'),
  ('appearance.write', 'Manage theme presets'),
  ('languages.manage', 'Enable/disable languages and set defaults'),
  ('navigation.write', 'Manage menus and footer'),
  ('pages.read', 'Read draft pages'),
  ('pages.write', 'Edit draft pages and blocks'),
  ('pages.publish', 'Publish pages'),
  ('translations.write', 'Edit draft UI translations'),
  ('translations.publish', 'Publish UI translations'),
  ('media.read', 'Read private media'),
  ('media.write', 'Upload and edit media'),
  ('media.delete', 'Delete media'),
  ('taxonomy.write', 'Manage categories and tags'),
  ('tools.read', 'Read draft tools'), ('tools.write', 'Edit tools'), ('tools.delete', 'Delete tools'),
  ('tools.publish', 'Publish tools'), ('tools.approve', 'Approve release files'),
  ('research.read', 'Read draft research'), ('research.write', 'Write research'),
  ('research.delete', 'Delete research'), ('research.publish', 'Publish research'),
  ('research.manage', 'Edit research written by others'),
  ('projects.read', 'Read draft projects'), ('projects.write', 'Edit projects'),
  ('projects.delete', 'Delete projects'), ('projects.publish', 'Publish projects'),
  ('services.read', 'Read draft services'), ('services.write', 'Edit services'),
  ('services.delete', 'Delete services'), ('services.publish', 'Publish services'),
  ('team.read', 'Read draft team'), ('team.write', 'Edit team'), ('team.delete', 'Delete team'),
  ('team.publish', 'Publish team members'),
  ('lab.read', 'Read draft labs'), ('lab.write', 'Edit labs'), ('lab.delete', 'Delete labs'),
  ('lab.publish', 'Publish labs'),
  ('ads.read', 'Read draft announcements/ads'), ('ads.write', 'Edit announcements/ads'),
  ('ads.delete', 'Delete announcements/ads'), ('ads.publish', 'Publish announcements/ads'),
  ('requests.read', 'Read client requests'), ('requests.write', 'Manage client requests'),
  ('messages.read', 'Read contact messages'), ('messages.write', 'Manage contact messages'),
  ('intelligence.read', 'Read intelligence admin data'), ('intelligence.write', 'Manage intelligence feeds'),
  ('integrations.read', 'Read integration status'), ('integrations.write', 'Configure integrations'),
  ('publishing.read', 'Read publishing schedule'), ('publishing.write', 'Schedule publishing'),
  ('analytics.read', 'View analytics'),
  ('audit.read', 'View audit logs'),
  ('security.read', 'View security center'),
  ('roles.manage', 'Manage users and roles');

-- Owner: everything.
insert into public.role_permissions (role, permission_key)
select 'owner', key from public.permissions;

-- Admin: everything except role management.
insert into public.role_permissions (role, permission_key)
select 'admin', key from public.permissions where key <> 'roles.manage';

-- Editor: content management and publishing; no settings publish, roles, audit, security, integrations.
insert into public.role_permissions (role, permission_key)
select 'editor', key from public.permissions
where split_part(key, '.', 1) in ('pages', 'translations', 'media', 'taxonomy', 'tools', 'research',
  'projects', 'services', 'team', 'lab', 'ads', 'publishing', 'navigation')
  and key not in ('tools.approve', 'media.delete');

-- Research contributor: drafts own research only.
insert into public.role_permissions (role, permission_key) values
  ('research_contributor', 'research.read'), ('research_contributor', 'research.write'),
  ('research_contributor', 'media.read'), ('research_contributor', 'media.write');

-- Tool maintainer: drafts tools and uploads releases; approval stays with owner/admin.
insert into public.role_permissions (role, permission_key) values
  ('tool_maintainer', 'tools.read'), ('tool_maintainer', 'tools.write'),
  ('tool_maintainer', 'media.read'), ('tool_maintainer', 'media.write');

-- Viewer: read-only access to drafts and analytics.
insert into public.role_permissions (role, permission_key)
select 'viewer', key from public.permissions
where key in ('pages.read', 'tools.read', 'research.read', 'projects.read', 'services.read',
              'lab.read', 'team.read', 'analytics.read');

-- Locales
insert into public.locales (code, name, native_name, direction, enabled, is_default, is_fallback, sort_order) values
  ('en', 'English', 'English', 'ltr', true, true, true, 0),
  ('ar', 'Arabic', 'العربية', 'rtl', true, false, false, 1),
  ('ru', 'Russian', 'Русский', 'ltr', true, false, false, 2);

-- Default published settings. All editable from Admin OS.
insert into public.site_settings (key, is_public, value) values
  ('branding', true, jsonb_build_object(
    'siteName', 'SH!VA',
    'tagline', jsonb_build_object('en', 'Explore. Research. Secure.', 'ar', 'استكشف. ابحث. أمّن.', 'ru', 'Исследуй. Изучай. Защищай.'),
    'subtitle', jsonb_build_object(
      'en', 'Cybersecurity research, ethical hacking, security tools, and digital innovation.',
      'ar', 'أبحاث الأمن السيبراني، الاختراق الأخلاقي، أدوات الأمن، والابتكار الرقمي.',
      'ru', 'Исследования в кибербезопасности, этичный хакинг, инструменты безопасности и цифровые инновации.'),
    'logo', null, 'logoDark', null, 'logoLight', null, 'logoMobile', null, 'favicon', null, 'ogImage', null,
    'copyright', jsonb_build_object('en', '© SH!VA. All rights reserved.', 'ar', '© SH!VA. جميع الحقوق محفوظة.', 'ru', '© SH!VA. Все права защищены.')
  )),
  ('founder', true, jsonb_build_object(
    'name', 'Ahmad Hamad',
    'title', jsonb_build_object(
      'en', 'Networks & Information Security student · Founder of ZeroTrace',
      'ar', 'طالب أمن الشبكات والمعلومات · مؤسس ZeroTrace',
      'ru', 'Студент направления «Сети и информационная безопасность» · основатель ZeroTrace'),
    'education', jsonb_build_object(
      'en', 'Fourth-year Networks & Information Security, An-Najah National University, Palestine',
      'ar', 'السنة الرابعة، أمن الشبكات والمعلومات، جامعة النجاح الوطنية، فلسطين',
      'ru', 'Четвёртый курс, сети и информационная безопасность, Национальный университет Ан-Наджах, Палестина'),
    'interests', jsonb_build_array('Ethical Hacking', 'Penetration Testing', 'Network Security',
      'Web Application Security', 'Vulnerability Assessment', 'OSINT', 'Digital Forensics',
      'Bug Bounty Research', 'Security Automation', 'Security Tool Development', 'Threat Intelligence',
      'Secure Software Development'),
    'avatar', null, 'cv', null
  )),
  ('theme', true, jsonb_build_object(
    'colors', jsonb_build_object(
      'background', '#080D16', 'backgroundSecondary', '#101827', 'surface', '#172338',
      'primary', '#00D5E9', 'secondary', '#8B5CF6', 'success', '#22C55E', 'warning', '#F59E0B',
      'danger', '#EF4444', 'text', '#F1F7FF', 'textMuted', '#9CAFC4', 'border', '#22324A'),
    'radius', 'md', 'motion', 'standard', 'fontLatin', 'inter', 'fontArabic', 'ibm-plex-arabic',
    'fontCyrillic', 'inter', 'fontMono', 'jetbrains-mono', 'heroVariant', 'terminal', 'allowLightMode', false
  )),
  ('maintenance', true, jsonb_build_object('enabled', false,
    'message', jsonb_build_object('en', 'SH!VA is undergoing maintenance. Please check back soon.',
      'ar', 'SH!VA قيد الصيانة. يرجى العودة قريبًا.', 'ru', 'SH!VA на обслуживании. Пожалуйста, зайдите позже.'))),
  ('contact', true, jsonb_build_object('publicEmail', null, 'availability', 'open', 'businessHours', null, 'location', null)),
  ('seo', true, jsonb_build_object('titleTemplate', '%s · SH!VA', 'defaultIndex', true)),
  ('features', true, jsonb_build_object('terminal', true, 'search', true, 'newsletter', false, 'intelligence', true));

insert into public.theme_presets (name, tokens, is_builtin)
select 'SH!VA Default', value, true from public.site_settings where key = 'theme';

-- Navigation
insert into public.navigation_menus (key, name) values ('header', 'Header'), ('footer_quick', 'Footer quick links'), ('footer_legal', 'Footer legal');

insert into public.navigation_items (menu_id, label, link_type, href, sort_order)
select m.id, x.label::jsonb, 'internal', x.href, x.ord
from public.navigation_menus m,
(values
  ('{"en":"Home","ar":"الرئيسية","ru":"Главная"}', '/', 0),
  ('{"en":"Arsenal","ar":"الترسانة","ru":"Арсенал"}', '/arsenal', 1),
  ('{"en":"Research","ar":"الأبحاث","ru":"Исследования"}', '/research', 2),
  ('{"en":"Projects","ar":"المشاريع","ru":"Проекты"}', '/projects', 3),
  ('{"en":"Services","ar":"الخدمات","ru":"Услуги"}', '/services', 4),
  ('{"en":"Intelligence","ar":"الاستخبارات","ru":"Разведка"}', '/intelligence', 5),
  ('{"en":"Lab","ar":"المختبر","ru":"Лаборатория"}', '/lab', 6),
  ('{"en":"ZeroTrace","ar":"ZeroTrace","ru":"ZeroTrace"}', '/zerotrace', 7),
  ('{"en":"About","ar":"من نحن","ru":"О нас"}', '/about', 8),
  ('{"en":"Contact","ar":"تواصل","ru":"Контакты"}', '/contact', 9)
) as x(label, href, ord)
where m.key = 'header';

insert into public.navigation_items (menu_id, label, link_type, href, sort_order)
select m.id, x.label::jsonb, 'internal', x.href, x.ord
from public.navigation_menus m,
(values
  ('{"en":"Privacy","ar":"الخصوصية","ru":"Конфиденциальность"}', '/privacy', 0),
  ('{"en":"Terms","ar":"الشروط","ru":"Условия"}', '/terms', 1)
) as x(label, href, ord)
where m.key = 'footer_legal';

insert into public.navigation_items (menu_id, label, link_type, href, sort_order)
select m.id, x.label::jsonb, 'internal', x.href, x.ord
from public.navigation_menus m,
(values
  ('{"en":"Arsenal","ar":"الترسانة","ru":"Арсенал"}', '/arsenal', 0),
  ('{"en":"Research","ar":"الأبحاث","ru":"Исследования"}', '/research', 1),
  ('{"en":"Request a Project","ar":"اطلب مشروعًا","ru":"Заказать проект"}', '/request-project', 2)
) as x(label, href, ord)
where m.key = 'footer_quick';

-- Homepage built from blocks, then published through the normal publish path.
insert into public.pages (key, is_system) values ('home', true);
insert into public.page_translations (page_id, locale, title, slug, seo_description)
select id, l.code, l.title, '', l.descr from public.pages,
(values
  ('en', 'Home', 'Cybersecurity research, ethical hacking, security tools, and digital innovation.'),
  ('ar', 'الرئيسية', 'أبحاث الأمن السيبراني، الاختراق الأخلاقي، أدوات الأمن، والابتكار الرقمي.'),
  ('ru', 'Главная', 'Исследования в кибербезопасности, этичный хакинг, инструменты безопасности и цифровые инновации.')
) as l(code, title, descr)
where key = 'home';

insert into public.page_blocks (page_id, block_type, sort_order, config)
select p.id, b.t, b.o, b.c::jsonb from public.pages p,
(values
  ('hero', 0, '{
     "heading":{"en":"SH!VA","ar":"SH!VA","ru":"SH!VA"},
     "tagline":{"en":"Explore. Research. Secure.","ar":"استكشف. ابحث. أمّن.","ru":"Исследуй. Изучай. Защищай."},
     "description":{"en":"Cybersecurity research, ethical hacking, security tools, and digital innovation.","ar":"أبحاث الأمن السيبراني، الاختراق الأخلاقي، أدوات الأمن، والابتكار الرقمي.","ru":"Исследования в кибербезопасности, этичный хакинг, инструменты безопасности и цифровые инновации."},
     "buttons":[
       {"label":{"en":"Explore Arsenal","ar":"استكشف الترسانة","ru":"Открыть арсенал"},"href":"/arsenal","variant":"primary"},
       {"label":{"en":"Discover Research","ar":"اكتشف الأبحاث","ru":"Исследования"},"href":"/research","variant":"secondary"},
       {"label":{"en":"Request a Project","ar":"اطلب مشروعًا","ru":"Заказать проект"},"href":"/request-project","variant":"ghost"}
     ],
     "showTerminal":true}'),
  ('founder_intro', 1, '{"heading":{"en":"The founder","ar":"المؤسس","ru":"Основатель"}}'),
  ('tool_showcase', 2, '{"heading":{"en":"Featured Arsenal","ar":"أبرز أدوات الترسانة","ru":"Избранный арсенал"},"limit":6}'),
  ('research_showcase', 3, '{"heading":{"en":"Latest Research","ar":"أحدث الأبحاث","ru":"Последние исследования"},"limit":3}'),
  ('project_showcase', 4, '{"heading":{"en":"Selected Projects","ar":"مشاريع مختارة","ru":"Избранные проекты"},"limit":3}'),
  ('statistics', 5, '{"heading":{"en":"By the numbers","ar":"بالأرقام","ru":"В цифрах"}}'),
  ('cta', 6, '{
     "heading":{"en":"Have a project, security challenge, or innovative idea?","ar":"لديك مشروع أو تحدٍ أمني أو فكرة مبتكرة؟","ru":"Есть проект, задача по безопасности или идея?"},
     "button":{"label":{"en":"Let''s Build Something Secure.","ar":"لنبنِ شيئًا آمنًا.","ru":"Давайте создадим что-то безопасное."},"href":"/request-project"}}')
) as b(t, o, c)
where p.key = 'home';

-- Publish the initial homepage revision (runs as migration owner).
do $$
declare pid uuid; rev uuid;
begin
  select id into pid from public.pages where key = 'home';
  insert into public.page_revisions (page_id, blocks, note)
  select pid, jsonb_agg(jsonb_build_object('id', id, 'type', block_type, 'config', config) order by sort_order), 'Initial'
  from public.page_blocks where page_id = pid
  returning id into rev;
  update public.pages set published_revision_id = rev, status = 'published' where id = pid;
end $$;

-- Intelligence sources are registered but DISABLED until the owner enables them.
insert into public.intelligence_sources (key, name, homepage_url) values
  ('nvd', 'NIST National Vulnerability Database', 'https://nvd.nist.gov'),
  ('cisa_kev', 'CISA Known Exploited Vulnerabilities', 'https://www.cisa.gov/known-exploited-vulnerabilities-catalog');

-- Default categories
insert into public.categories (scope, slug, name, sort_order)
select 'tool', x.slug, x.name::jsonb, x.o from (values
  ('osint', '{"en":"OSINT","ar":"استخبارات المصادر المفتوحة","ru":"OSINT"}', 0),
  ('network-analysis', '{"en":"Network Analysis","ar":"تحليل الشبكات","ru":"Анализ сетей"}', 1),
  ('web-security', '{"en":"Web Security","ar":"أمن الويب","ru":"Веб-безопасность"}', 2),
  ('vulnerability-assessment', '{"en":"Vulnerability Assessment","ar":"تقييم الثغرات","ru":"Оценка уязвимостей"}', 3),
  ('digital-forensics', '{"en":"Digital Forensics","ar":"التحليل الجنائي الرقمي","ru":"Цифровая криминалистика"}', 4),
  ('security-automation', '{"en":"Security Automation","ar":"أتمتة الأمن","ru":"Автоматизация безопасности"}', 5),
  ('defensive-monitoring', '{"en":"Defensive Monitoring","ar":"المراقبة الدفاعية","ru":"Защитный мониторинг"}', 6),
  ('cryptography', '{"en":"Cryptography","ar":"التشفير","ru":"Криптография"}', 7),
  ('linux-utilities', '{"en":"Linux Utilities","ar":"أدوات لينكس","ru":"Утилиты Linux"}', 8),
  ('developer-utilities', '{"en":"Developer Utilities","ar":"أدوات المطورين","ru":"Инструменты разработчика"}', 9),
  ('educational', '{"en":"Educational Tools","ar":"أدوات تعليمية","ru":"Обучающие инструменты"}', 10),
  ('other', '{"en":"Other","ar":"أخرى","ru":"Другое"}', 11)
) as x(slug, name, o);
