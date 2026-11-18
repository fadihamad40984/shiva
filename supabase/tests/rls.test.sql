-- =============================================================================
-- SH!VA RLS / authorization test suite.
-- Every assertion runs as a real API role (anon / authenticated / service_role)
-- with JWT claims, i.e. the same path as direct PostgREST access — not the UI.
-- =============================================================================
\set QUIET on
set client_min_messages = notice;

create schema tests;
grant usage on schema tests to anon, authenticated, service_role;

create table tests.results (n serial, ok boolean, msg text);
grant insert, select on tests.results to anon, authenticated, service_role;
grant usage on sequence tests.results_n_seq to anon, authenticated, service_role;

create function tests.ok(cond boolean, msg text) returns void language plpgsql security definer as $$
begin
  insert into tests.results (ok, msg) values (coalesce(cond, false), msg);
  raise notice '% - %', case when coalesce(cond, false) then 'ok  ' else 'FAIL' end, msg;
end $$;

-- Runs `stmt` as the current role; passes if it raises any error.
create function tests.throws(stmt text, msg text) returns void language plpgsql as $$
declare failed boolean := false; err text;
begin
  begin execute stmt; exception when others then failed := true; err := sqlerrm; end;
  perform tests.ok(failed, msg || coalesce(' [' || err || ']', ''));
end $$;

create function tests.rows(stmt text) returns bigint language plpgsql as $$
declare c bigint;
begin execute 'select count(*) from (' || stmt || ') q' into c; return c; end $$;

-- Affected-row count of a DML statement run as the current role.
create function tests.affected(stmt text) returns bigint language plpgsql as $$
declare c bigint;
begin execute stmt; get diagnostics c = row_count; return c; end $$;

grant execute on all functions in schema tests to anon, authenticated, service_role;

create function tests.login(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated')::text, true);
  perform set_config('role', 'authenticated', true);
end $$;
create function tests.anon() returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', '{"role":"anon"}', true);
  perform set_config('role', 'anon', true);
end $$;

-- Fixtures (as superuser) -------------------------------------------------------
insert into auth.users (id, email) values
  ('11111111-1111-1111-1111-111111111111', 'owner@example.test'),
  ('22222222-2222-2222-2222-222222222222', 'admin@example.test'),
  ('33333333-3333-3333-3333-333333333333', 'editor@example.test'),
  ('44444444-4444-4444-4444-444444444444', 'contrib1@example.test'),
  ('55555555-5555-5555-5555-555555555555', 'contrib2@example.test'),
  ('66666666-6666-6666-6666-666666666666', 'maintainer@example.test'),
  ('77777777-7777-7777-7777-777777777777', 'random@example.test');

-- ============================================================================
-- 1. Owner bootstrap
-- ============================================================================
begin;
select tests.login('77777777-7777-7777-7777-777777777777');
select tests.throws($$select public.bootstrap_owner('random@example.test')$$,
  'authenticated user cannot call bootstrap_owner');
commit;

begin;
set local role service_role;
select tests.ok(public.bootstrap_owner('owner@example.test') = '11111111-1111-1111-1111-111111111111',
  'service role bootstraps the first owner');
select tests.throws($$select public.bootstrap_owner('random@example.test')$$,
  'bootstrap refuses once an owner exists');
commit;

select tests.ok(exists(select 1 from public.profiles where id = '77777777-7777-7777-7777-777777777777'),
  'profile auto-created for new auth user (without any role)');

-- Owner grants staff roles through the normal API path.
begin;
select tests.login('11111111-1111-1111-1111-111111111111');
insert into public.user_roles (user_id, role) values
  ('22222222-2222-2222-2222-222222222222', 'admin'),
  ('33333333-3333-3333-3333-333333333333', 'editor'),
  ('44444444-4444-4444-4444-444444444444', 'research_contributor'),
  ('55555555-5555-5555-5555-555555555555', 'research_contributor'),
  ('66666666-6666-6666-6666-666666666666', 'tool_maintainer');
select tests.ok(tests.rows('select 1 from public.user_roles') = 6, 'owner can grant and list roles');
commit;

-- ============================================================================
-- 2. Privilege escalation
-- ============================================================================
begin;
select tests.login('77777777-7777-7777-7777-777777777777');
select tests.throws($$insert into public.user_roles (user_id, role) values ('77777777-7777-7777-7777-777777777777', 'owner')$$,
  'random user cannot make themselves owner');
select tests.throws($$insert into public.user_roles (user_id, role) values ('77777777-7777-7777-7777-777777777777', 'viewer')$$,
  'random user cannot grant themselves any role');
select tests.ok(not public.is_staff(), 'random user is not staff');
select tests.ok(tests.rows('select 1 from public.user_roles') = 0, 'random user sees no role rows');
select tests.ok(tests.affected($$update public.profiles set display_name = 'me' where id = '77777777-7777-7777-7777-777777777777'$$) = 1,
  'user can edit own profile');
select tests.ok(tests.affected($$update public.profiles set display_name = 'pwn' where id = '11111111-1111-1111-1111-111111111111'$$) = 0,
  'user cannot edit someone else''s profile');
commit;

begin;
select tests.login('22222222-2222-2222-2222-222222222222');
select tests.throws($$insert into public.user_roles (user_id, role) values ('22222222-2222-2222-2222-222222222222', 'owner')$$,
  'admin cannot promote self to owner');
select tests.throws($$insert into public.user_roles (user_id, role) values ('77777777-7777-7777-7777-777777777777', 'editor')$$,
  'admin (no roles.manage) cannot grant roles');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
select tests.throws($$delete from public.user_roles where role = 'owner'$$, 'the last owner cannot be removed');
commit;

-- ============================================================================
-- 3. Settings: published vs draft
-- ============================================================================
begin;
select tests.login('33333333-3333-3333-3333-333333333333');  -- editor
select tests.throws($$insert into public.site_setting_drafts (key, value) values ('branding', '{"siteName":"X"}')$$,
  'editor cannot draft site settings');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
insert into public.site_setting_drafts (key, value)
  select 'branding', value || '{"siteName":"SH!VA Labs"}'::jsonb from public.site_settings where key = 'branding';
commit;

begin;
select tests.anon();
select tests.ok((select value->>'siteName' from public.site_settings where key = 'branding') = 'SH!VA',
  'anon sees the published site name, not the draft');
select tests.ok(tests.rows('select 1 from public.site_setting_drafts') = 0, 'anon cannot read setting drafts');
select tests.ok(tests.affected($$update public.site_settings set value = '{}' where key = 'branding'$$) = 0,
  'anon cannot modify settings');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
select public.publish_setting('branding');
commit;

begin;
select tests.anon();
select tests.ok((select value->>'siteName' from public.site_settings where key = 'branding') = 'SH!VA Labs',
  'after publish, anon sees the new site name (Workflow A/B data path)');
commit;

select tests.ok((select count(*) from public.site_setting_revisions where key = 'branding') = 1,
  'publishing a setting records a revision');

-- ============================================================================
-- 4. Pages: drafts never leak
-- ============================================================================
begin;
select tests.login('33333333-3333-3333-3333-333333333333');  -- editor
update public.page_blocks set config = jsonb_set(config, '{tagline,en}', '"DRAFT TAGLINE"')
  where block_type = 'hero';
commit;

begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.page_blocks') = 0, 'anon cannot read draft page blocks');
select tests.ok(
  (select r.blocks->0->'config'->'tagline'->>'en' from public.pages p
     join public.page_revisions r on r.id = p.published_revision_id where p.key = 'home')
  = 'Explore. Research. Secure.', 'anon still sees the published hero tagline');
select tests.ok(tests.rows('select 1 from public.page_revisions') = 1, 'anon sees only the live revision');
commit;

begin;
select tests.login('33333333-3333-3333-3333-333333333333');
select public.publish_page((select id from public.pages where key = 'home'), 'test');
commit;

begin;
select tests.anon();
select tests.ok(
  (select r.blocks->0->'config'->'tagline'->>'en' from public.pages p
     join public.page_revisions r on r.id = p.published_revision_id where p.key = 'home')
  = 'DRAFT TAGLINE', 'after publish, anon sees the new hero tagline');
select tests.ok(tests.rows('select 1 from public.page_revisions') = 1, 'old revisions are not public');
commit;

begin;
select tests.login('44444444-4444-4444-4444-444444444444');  -- contributor
select tests.throws($$select public.publish_page((select id from public.pages where key = 'home'))$$,
  'research contributor cannot publish pages');
commit;

-- ============================================================================
-- 5. Arsenal: draft → files → review → publish
-- ============================================================================
begin;
select tests.login('66666666-6666-6666-6666-666666666666');  -- tool maintainer
insert into public.tools (id, slug) values ('aaaaaaaa-0000-0000-0000-000000000001', 'demo-scanner');
insert into public.tool_translations (tool_id, locale, name) values ('aaaaaaaa-0000-0000-0000-000000000001', 'en', 'Demo Scanner');
insert into public.tool_versions (id, tool_id, version, is_latest) values ('aaaaaaaa-0000-0000-0000-0000000000a1', 'aaaaaaaa-0000-0000-0000-000000000001', '1.0.0', true);
insert into public.media_assets (id, bucket, path, visibility, mime_type, size_bytes)
  values ('aaaaaaaa-0000-0000-0000-0000000000f1', 'releases', 'demo/1.0.0.zip', 'private', 'application/zip', 1024);
insert into public.tool_files (id, version_id, media_id) values ('aaaaaaaa-0000-0000-0000-0000000000b1', 'aaaaaaaa-0000-0000-0000-0000000000a1', 'aaaaaaaa-0000-0000-0000-0000000000f1');
select tests.throws($$update public.tools set status = 'published' where slug = 'demo-scanner'$$,
  'tool maintainer cannot publish a tool');
select tests.throws($$update public.tool_files set review_status = 'approved'$$,
  'tool maintainer cannot approve release files');
commit;

begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.tools') = 0, 'anon cannot see draft tools');
select tests.ok(tests.rows('select 1 from public.tool_translations') = 0, 'anon cannot see draft tool translations');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
update public.tools set status = 'published' where slug = 'demo-scanner';
commit;

begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.tools') = 1, 'anon sees the published tool');
select tests.ok((select published_at is not null from public.tools), 'published_at set automatically');
select tests.ok(tests.rows('select 1 from public.tool_files') = 0, 'anon cannot see unapproved release files');
select tests.ok(tests.rows('select 1 from public.media_assets where bucket = ''releases''') = 0,
  'anon cannot list private release media');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
update public.tool_files set review_status = 'approved';
select tests.ok((select reviewed_by = '11111111-1111-1111-1111-111111111111' from public.tool_files),
  'approval records the reviewer');
commit;

begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.tool_files') = 1, 'anon sees the approved release file');
select tests.throws($$insert into public.tool_download_events (tool_file_id, visitor_hash) values ('aaaaaaaa-0000-0000-0000-0000000000b1', 'x')$$,
  'anon cannot forge download events directly');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
select tests.throws($$delete from public.media_assets where id = 'aaaaaaaa-0000-0000-0000-0000000000f1'$$,
  'release media referenced by a release cannot be deleted');
commit;

-- ============================================================================
-- 6. Research: contributor scope
-- ============================================================================
begin;
select tests.login('44444444-4444-4444-4444-444444444444');
insert into public.research_articles (id, slug, created_by) values ('bbbbbbbb-0000-0000-0000-000000000001', 'contrib1-article', '44444444-4444-4444-4444-444444444444');
commit;

begin;
select tests.login('55555555-5555-5555-5555-555555555555');
select tests.ok(tests.affected($$update public.research_articles set series = 'hijack' where slug = 'contrib1-article'$$) = 0,
  'contributor cannot edit another contributor''s article');
commit;

begin;
select tests.login('44444444-4444-4444-4444-444444444444');
select tests.ok(tests.affected($$update public.research_articles set series = 'mine' where slug = 'contrib1-article'$$) = 1,
  'contributor can edit own draft');
select tests.throws($$update public.research_articles set status = 'published' where slug = 'contrib1-article'$$,
  'contributor cannot publish research');
commit;

begin;
select tests.login('33333333-3333-3333-3333-333333333333');
select tests.ok(tests.affected($$update public.research_articles set status = 'published' where slug = 'contrib1-article'$$) = 1,
  'editor can publish research');
commit;

-- Scheduled (future published_at) stays hidden.
begin;
select tests.login('11111111-1111-1111-1111-111111111111');
insert into public.research_articles (slug, status, published_at) values ('future-post', 'published', now() + interval '1 day');
commit;
begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.research_articles') = 1, 'future-dated research is not public yet');
commit;

-- ============================================================================
-- 7. Client requests & contact messages are private
-- ============================================================================
begin;
select tests.anon();
select tests.throws($$insert into public.service_requests (full_name, email, category, title, description, privacy_consent)
  values ('x', 'x@x.io', 'website', 't', 'd', true)$$, 'anon cannot insert requests directly (must use server API)');
select tests.throws($$insert into public.contact_messages (name, email, body) values ('x', 'x@x.io', 'hi')$$,
  'anon cannot insert contact messages directly');
commit;

begin;
set local role service_role;
insert into public.service_requests (full_name, email, category, title, description, privacy_consent)
  values ('Client', 'client@example.test', 'website', 'Portfolio site', 'Need a site', true);
insert into public.contact_messages (name, email, body) values ('Visitor', 'v@example.test', 'Hello');
commit;

select tests.throws($$insert into public.service_requests (full_name, email, category, title, description, privacy_consent)
  values ('x', 'x@x.io', 'security_assessment', 't', 'd', true)$$,
  'security assessment request requires authorization confirmation');

begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.service_requests') = 0, 'anon cannot read requests');
select tests.ok(tests.rows('select 1 from public.contact_messages') = 0, 'anon cannot read messages');
commit;

begin;
select tests.login('77777777-7777-7777-7777-777777777777');
select tests.ok(tests.rows('select 1 from public.service_requests') = 0, 'non-staff user cannot read requests');
commit;

begin;
select tests.login('33333333-3333-3333-3333-333333333333');
select tests.ok(tests.rows('select 1 from public.service_requests') = 0, 'editor cannot read requests');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
select tests.ok(tests.rows('select 1 from public.service_requests') = 1, 'owner reads requests');
select tests.ok(tests.rows($$select 1 from public.notifications where kind = 'request.new'$$) = 1,
  'owner was notified of the new request');
select tests.ok(tests.rows($$select 1 from public.notifications where kind = 'message.new'$$) = 1,
  'owner was notified of the new message');
update public.service_requests set status = 'reviewing';
insert into public.request_notes (request_id, body) select id, 'Looks good' from public.service_requests;
select tests.ok(tests.rows($$select 1 from public.request_events where event = 'status'$$) = 1,
  'status change recorded in request history');
commit;

begin;
select tests.login('33333333-3333-3333-3333-333333333333');
select tests.ok(tests.rows('select 1 from public.notifications') = 0, 'editor does not receive request notifications');
commit;

-- ============================================================================
-- 8. Locales, translations, ads, integrations, audit
-- ============================================================================
begin;
select tests.login('11111111-1111-1111-1111-111111111111');
set constraints all immediate;
select tests.throws($$update public.locales set enabled = false$$, 'cannot disable every language');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
insert into public.translation_keys (id, namespace, key) values ('cccccccc-0000-0000-0000-000000000001', 'common', 'cta.go');
insert into public.translation_drafts (key_id, locale, value, is_machine) values ('cccccccc-0000-0000-0000-000000000001', 'ar', 'انطلق', true);
select tests.throws($$select public.publish_translation('cccccccc-0000-0000-0000-000000000001', 'ar')$$,
  'unreviewed machine translation cannot be published');
update public.translation_drafts set reviewed = true;
select public.publish_translation('cccccccc-0000-0000-0000-000000000001', 'ar');
commit;
begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.translation_drafts') = 0, 'anon cannot read translation drafts');
select tests.ok((select value from public.published_ui_strings where key = 'cta.go' and locale = 'ar') = 'انطلق',
  'published UI string visible to anon');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
insert into public.advertisements (placement, title, cta_url, status, starts_at, ends_at) values
  ('home_banner', '{"en":"Live"}', '/services', 'published', now() - interval '1 day', now() + interval '1 day'),
  ('home_banner', '{"en":"Expired"}', '/services', 'published', now() - interval '3 day', now() - interval '1 day'),
  ('home_banner', '{"en":"Future"}', '/services', 'published', now() + interval '1 day', now() + interval '2 day');
select tests.throws($$insert into public.advertisements (placement, title, cta_url, is_sponsored) values ('home_banner', '{"en":"x"}', '/', true)$$,
  'sponsored ads must name the sponsor');
select tests.throws($$insert into public.advertisements (placement, title, cta_url) values ('home_banner', '{"en":"x"}', 'javascript:alert(1)')$$,
  'ad CTA rejects javascript: URLs');
select tests.throws($$insert into public.navigation_items (menu_id, label, link_type, href) select id, '{"en":"x"}', 'internal', '/admin/users' from public.navigation_menus limit 1$$,
  'navigation cannot link to admin routes');
select tests.throws($$insert into public.integration_settings (key, config) values ('resend', '{"api_key":"re_123"}')$$,
  'integration settings reject secrets');
commit;
begin;
select tests.anon();
select tests.ok(tests.rows('select 1 from public.advertisements') = 1, 'only in-window ads are public (Workflow G)');
select tests.ok(tests.rows('select 1 from public.intelligence_items') = 0, 'no intelligence shown from disabled sources');
select tests.ok(tests.rows('select 1 from public.audit_logs') = 0, 'anon cannot read audit logs');
select tests.ok(tests.rows('select 1 from public.social_links') = 0, 'no social links published by default');
commit;

begin;
select tests.login('11111111-1111-1111-1111-111111111111');
select tests.ok(tests.rows('select 1 from public.audit_logs') > 0, 'owner can read audit logs');
select tests.ok(tests.affected($$delete from public.audit_logs$$) = 0, 'audit logs cannot be deleted via API');
commit;

begin;
select tests.anon();
select tests.throws($$insert into storage.objects (bucket_id, name) values ('public-media', 'evil.png')$$,
  'anon cannot upload to public storage');
commit;

-- ============================================================================
\echo
select count(*) filter (where ok) as passed, count(*) filter (where not ok) as failed from tests.results;
do $$ begin
  if exists (select 1 from tests.results where not ok) then
    raise exception 'RLS test suite FAILED';
  end if;
end $$;
