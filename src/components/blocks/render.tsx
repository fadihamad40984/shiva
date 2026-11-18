import { getTranslations } from "next-intl/server";
import { ArrowRight, GraduationCap, Download, Box, FileText, FolderGit2 } from "lucide-react";
import { Link } from "@/i18n/navigation";
import { Button } from "@/components/ui/button";
import { Terminal } from "@/components/site/terminal";
import type { ParsedBlock, BlockConfig } from "@/lib/blocks/schema";
import { t as tr } from "@/lib/i18n/localized";
import { isInternalHref } from "@/lib/safe-url";
import type { Branding, Founder } from "@/lib/content/settings";
import { getPublicStats } from "@/lib/content/settings";
import { getFeaturedProjects, getFeaturedTools, getLatestResearch } from "@/lib/content/showcase";

type Ctx = { locale: string; fallback: string; branding: Branding; founder: Founder | null };

function SmartLink({ href, children, variant }: { href: string; children: React.ReactNode; variant: "primary" | "secondary" | "ghost" }) {
  return (
    <Button asChild variant={variant} size="lg">
      {isInternalHref(href) ? <Link href={href}>{children}</Link> : <a href={href} rel="noopener noreferrer">{children}</a>}
    </Button>
  );
}

function Section({ title, children, id }: { title?: string; children: React.ReactNode; id?: string }) {
  return (
    <section id={id} className="mx-auto max-w-7xl px-4 py-16 sm:px-6">
      {title && <h2 className="mb-8 text-2xl font-bold tracking-tight sm:text-3xl">{title}</h2>}
      {children}
    </section>
  );
}

async function Empty() {
  const t = await getTranslations("common");
  return <p className="rounded-[var(--shiva-radius)] border border-dashed border-line p-8 text-center text-sm text-muted">{t("empty")}</p>;
}

function Hero({ c, ctx }: { c: BlockConfig<"hero">; ctx: Ctx }) {
  const { locale, fallback } = ctx;
  const whoami = ctx.founder ? `${ctx.founder.name} — ${tr(ctx.founder.title, locale, fallback)}` : ctx.branding.siteName;
  return (
    <section className="relative overflow-hidden">
      <div className="grid-bg pointer-events-none absolute inset-0" aria-hidden />
      <div className="pointer-events-none absolute -top-40 start-1/2 size-[36rem] -translate-x-1/2 rounded-full bg-primary/10 blur-3xl rtl:translate-x-1/2" aria-hidden />
      <div className="relative mx-auto grid max-w-7xl items-center gap-12 px-4 py-20 sm:px-6 lg:grid-cols-2 lg:py-28">
        <div className="reveal">
          <h1 className="ltr-island inline-block font-mono text-5xl font-extrabold tracking-tight sm:text-7xl">
            <span className="text-primary">{tr(c.heading, locale, fallback).slice(0, 2)}</span>
            {tr(c.heading, locale, fallback).slice(2)}
          </h1>
          {c.tagline && <p className="caret mt-4 text-xl font-semibold text-fg sm:text-2xl">{tr(c.tagline, locale, fallback)}</p>}
          {c.description && <p className="mt-4 max-w-xl text-lg text-muted">{tr(c.description, locale, fallback)}</p>}
          {c.buttons.length > 0 && (
            <div className="mt-8 flex flex-wrap gap-3">
              {c.buttons.map((b, i) => (
                <SmartLink key={i} href={b.href} variant={b.variant}>
                  {tr(b.label, locale, fallback)}
                  {i === 0 && <ArrowRight className="size-4 rtl:rotate-180" aria-hidden />}
                </SmartLink>
              ))}
            </div>
          )}
        </div>
        {c.showTerminal && (
          <div className="reveal [animation-delay:150ms]">
            <Terminal whoami={whoami} />
          </div>
        )}
      </div>
    </section>
  );
}

async function FounderIntro({ c, ctx }: { c: BlockConfig<"founder_intro">; ctx: Ctx }) {
  const f = ctx.founder;
  if (!f) return null;
  const t = await getTranslations("home");
  const { locale, fallback } = ctx;
  return (
    <Section title={tr(c.heading, locale, fallback)}>
      <div className="glass grid gap-8 rounded-[var(--shiva-radius)] p-6 sm:p-8 md:grid-cols-[auto_1fr]">
        {f.avatar ? (
          // eslint-disable-next-line @next/next/no-img-element -- admin-managed asset
          <img src={f.avatar} alt={f.name} className="size-28 rounded-full border border-line object-cover" />
        ) : (
          <div aria-hidden className="flex size-28 items-center justify-center rounded-full border border-line bg-bg-2 font-mono text-3xl text-primary">
            {f.name.split(" ").map((p) => p[0]).join("")}
          </div>
        )}
        <div>
          <p className="text-2xl font-bold">{f.name}</p>
          <p className="mt-1 text-primary">{tr(f.title, locale, fallback)}</p>
          {f.bio && <p className="mt-4 text-muted">{tr(f.bio, locale, fallback)}</p>}
          {f.education && (
            <p className="mt-4 flex items-start gap-2 text-sm text-muted">
              <GraduationCap className="mt-0.5 size-4 shrink-0" aria-label={t("education")} />
              {tr(f.education, locale, fallback)}
            </p>
          )}
          {!!f.interests?.length && (
            <>
              <h3 className="mt-6 text-sm font-semibold">{t("interests")}</h3>
              <ul className="mt-2 flex flex-wrap gap-2">
                {f.interests.map((i) => (
                  <li key={i} className="ltr-island rounded-full border border-line bg-bg-2 px-3 py-1 text-xs text-muted">{i}</li>
                ))}
              </ul>
            </>
          )}
          {f.cv && (
            <Button asChild variant="ghost" size="sm" className="mt-6">
              <a href={f.cv} rel="noopener noreferrer"><Download className="size-4" aria-hidden /> {t("downloadCv")}</a>
            </Button>
          )}
        </div>
      </div>
    </Section>
  );
}

async function ToolShowcase({ c, ctx }: { c: BlockConfig<"tool_showcase">; ctx: Ctx }) {
  const tools = await getFeaturedTools(ctx.locale, c.limit, c.featuredOnly);
  const t = await getTranslations("common");
  return (
    <Section title={tr(c.heading, ctx.locale, ctx.fallback)}>
      {tools.length === 0 ? <Empty /> : (
        <ul className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
          {tools.map((tool) => (
            <li key={tool.id} className="glass group rounded-[var(--shiva-radius)] p-5 transition-colors hover:border-primary/50">
              <div className="flex items-center justify-between">
                <Box className="size-6 text-primary" aria-hidden />
                {tool.version && <span className="ltr-island rounded bg-bg-2 px-2 py-0.5 text-xs text-muted">{t("version", { version: tool.version })}</span>}
              </div>
              <h3 className="mt-4 font-semibold">{tool.name}</h3>
              {tool.categoryName && <p className="text-xs text-secondary">{tr(tool.categoryName, ctx.locale, ctx.fallback)}</p>}
              {tool.shortDescription && <p className="mt-2 text-sm text-muted">{tool.shortDescription}</p>}
              {tool.platforms.length > 0 && <p className="ltr-island mt-3 text-xs text-muted">{tool.platforms.join(" · ")}</p>}
            </li>
          ))}
        </ul>
      )}
    </Section>
  );
}

async function ResearchShowcase({ c, ctx }: { c: BlockConfig<"research_showcase">; ctx: Ctx }) {
  const items = await getLatestResearch(ctx.locale, c.limit);
  const t = await getTranslations("common");
  const df = new Intl.DateTimeFormat(ctx.locale, { dateStyle: "medium" });
  return (
    <Section title={tr(c.heading, ctx.locale, ctx.fallback)}>
      {items.length === 0 ? <Empty /> : (
        <ul className="grid gap-4 md:grid-cols-3">
          {items.map((a) => (
            <li key={a.id} className="glass rounded-[var(--shiva-radius)] p-5">
              <FileText className="size-5 text-secondary" aria-hidden />
              <h3 className="mt-3 font-semibold">{a.title}</h3>
              {a.excerpt && <p className="mt-2 line-clamp-3 text-sm text-muted">{a.excerpt}</p>}
              <p className="mt-3 text-xs text-muted">
                {a.publishedAt && <time dateTime={a.publishedAt}>{df.format(new Date(a.publishedAt))}</time>}
                {a.readingMinutes ? ` · ${t("minRead", { minutes: a.readingMinutes })}` : ""}
              </p>
            </li>
          ))}
        </ul>
      )}
    </Section>
  );
}

async function ProjectShowcase({ c, ctx }: { c: BlockConfig<"project_showcase">; ctx: Ctx }) {
  const items = await getFeaturedProjects(ctx.locale, c.limit, c.featuredOnly);
  return (
    <Section title={tr(c.heading, ctx.locale, ctx.fallback)}>
      {items.length === 0 ? <Empty /> : (
        <ul className="grid gap-4 md:grid-cols-3">
          {items.map((p) => (
            <li key={p.id} className="glass rounded-[var(--shiva-radius)] p-5">
              <FolderGit2 className="size-5 text-primary" aria-hidden />
              <h3 className="mt-3 font-semibold">{p.name}</h3>
              {p.summary && <p className="mt-2 text-sm text-muted">{p.summary}</p>}
              {p.techStack.length > 0 && <p className="ltr-island mt-3 text-xs text-muted">{p.techStack.join(" · ")}</p>}
            </li>
          ))}
        </ul>
      )}
    </Section>
  );
}

async function Statistics({ c, ctx }: { c: BlockConfig<"statistics">; ctx: Ctx }) {
  const stats = await getPublicStats();
  if (!stats) return null;
  const t = await getTranslations("home");
  const nf = new Intl.NumberFormat(ctx.locale);
  const items = [
    [t("statTools"), stats.tools],
    [t("statResearch"), stats.research],
    [t("statWriteups"), stats.writeups],
    [t("statProjects"), stats.projects],
    [t("statDownloads"), stats.downloads],
  ] as const;
  return (
    <Section title={tr(c.heading, ctx.locale, ctx.fallback)}>
      <dl className="grid grid-cols-2 gap-4 md:grid-cols-5">
        {items.map(([label, value]) => (
          <div key={label} className="glass rounded-[var(--shiva-radius)] p-5 text-center">
            <dd className="font-mono text-3xl font-bold text-primary">{nf.format(value)}</dd>
            <dt className="mt-1 text-xs text-muted">{label}</dt>
          </div>
        ))}
      </dl>
      <p className="mt-3 text-xs text-muted">{t("statsNote")}</p>
    </Section>
  );
}

function Cta({ c, ctx }: { c: BlockConfig<"cta">; ctx: Ctx }) {
  return (
    <section className="mx-auto max-w-5xl px-4 py-16 sm:px-6">
      <div className="glass glow-primary rounded-[calc(var(--shiva-radius)*2)] p-10 text-center">
        <h2 className="text-2xl font-bold sm:text-3xl">{tr(c.heading, ctx.locale, ctx.fallback)}</h2>
        {c.description && <p className="mt-3 text-muted">{tr(c.description, ctx.locale, ctx.fallback)}</p>}
        <div className="mt-8">
          <SmartLink href={c.button.href} variant={c.button.variant}>{tr(c.button.label, ctx.locale, ctx.fallback)}</SmartLink>
        </div>
      </div>
    </section>
  );
}

export async function BlockRenderer({ blocks, ctx }: { blocks: ParsedBlock[]; ctx: Ctx }) {
  return (
    <>
      {blocks.map((b) => {
        switch (b.type) {
          case "hero": return <Hero key={b.id} c={b.config} ctx={ctx} />;
          case "founder_intro": return <FounderIntro key={b.id} c={b.config} ctx={ctx} />;
          case "tool_showcase": return <ToolShowcase key={b.id} c={b.config} ctx={ctx} />;
          case "research_showcase": return <ResearchShowcase key={b.id} c={b.config} ctx={ctx} />;
          case "project_showcase": return <ProjectShowcase key={b.id} c={b.config} ctx={ctx} />;
          case "statistics": return <Statistics key={b.id} c={b.config} ctx={ctx} />;
          case "cta": return <Cta key={b.id} c={b.config} ctx={ctx} />;
          case "heading": {
            const H = b.config.level === 3 ? "h3" : "h2";
            return <Section key={b.id}><H className="text-2xl font-bold">{tr(b.config.text, ctx.locale, ctx.fallback)}</H></Section>;
          }
          case "paragraph": return <Section key={b.id}><p className="max-w-3xl text-muted">{tr(b.config.text, ctx.locale, ctx.fallback)}</p></Section>;
          case "divider": return <hr key={b.id} className="mx-auto max-w-7xl border-line" />;
          case "spacer": return <div key={b.id} className={b.config.size === "sm" ? "h-6" : b.config.size === "lg" ? "h-24" : "h-12"} aria-hidden />;
          case "code_snippet": return <Section key={b.id}><pre className="glass overflow-x-auto rounded-[var(--shiva-radius)] p-4 text-sm"><code>{b.config.code}</code></pre></Section>;
          case "announcement": return (
            <div key={b.id} className="bg-secondary/15 py-2 text-center text-sm">
              {!b.config.href ? tr(b.config.text, ctx.locale, ctx.fallback)
                : isInternalHref(b.config.href) ? <Link href={b.config.href} className="underline">{tr(b.config.text, ctx.locale, ctx.fallback)}</Link>
                : <a href={b.config.href} rel="noopener noreferrer" className="underline">{tr(b.config.text, ctx.locale, ctx.fallback)}</a>}
            </div>
          );
          default: return null;
        }
      })}
    </>
  );
}
