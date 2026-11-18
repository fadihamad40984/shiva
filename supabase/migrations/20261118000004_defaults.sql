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
