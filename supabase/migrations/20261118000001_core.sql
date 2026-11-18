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
