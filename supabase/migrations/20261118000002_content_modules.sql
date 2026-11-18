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
