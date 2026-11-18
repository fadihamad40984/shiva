"use client";

import { useRef, useState, type FormEvent } from "react";
import { useTranslations } from "next-intl";
import { useRouter } from "@/i18n/navigation";

import { resolveCommand } from "@/lib/terminal";

/** Decorative, SAFE terminal — see lib/terminal.ts for the command allowlist. */
export function Terminal({ whoami }: { whoami: string }) {
  const t = useTranslations("terminal");
  const router = useRouter();
  const [lines, setLines] = useState<{ id: number; text: string; input?: boolean }[]>([{ id: 0, text: t("welcome") }]);
  const [value, setValue] = useState("");
  const nextId = useRef(1);
  const push = (...texts: { text: string; input?: boolean }[]) =>
    setLines((prev) => [...prev, ...texts.map((x) => ({ ...x, id: nextId.current++ }))].slice(-40));

  function onSubmit(e: FormEvent) {
    e.preventDefault();
    const res = resolveCommand(value);
    setValue("");
    if (res.kind === "empty") return;
    if (res.kind === "clear") return setLines([]);
    const echo = { text: `$ ${value.trim().slice(0, 40)}`, input: true };
    if (res.kind === "help") push(echo, { text: t("help") });
    else if (res.kind === "whoami") push(echo, { text: whoami });
    else if (res.kind === "route") {
      push(echo, { text: t("navigating", { path: res.arg! }) });
      router.push(res.arg!);
    } else push(echo, { text: t("unknown", { cmd: res.arg! }) });
  }

  return (
    <section aria-label={t("label")} className="glass ltr-island w-full overflow-hidden rounded-[var(--shiva-radius)] text-start shadow-2xl" dir="ltr">
      <div className="flex items-center gap-1.5 border-b border-line px-4 py-2.5">
        <span className="size-3 rounded-full bg-danger/80" aria-hidden />
        <span className="size-3 rounded-full bg-warning/80" aria-hidden />
        <span className="size-3 rounded-full bg-success/80" aria-hidden />
        <span className="ms-3 font-mono text-xs text-muted">shiva@lab:~</span>
      </div>
      <div className="h-56 overflow-y-auto p-4 font-mono text-[13px] leading-6" aria-live="polite">
        {lines.map((l) => (
          <p key={l.id} dir="auto" className={l.input ? "text-primary" : "text-fg/90 text-start"}>{l.text}</p>
        ))}
        <form onSubmit={onSubmit} className="flex items-center gap-2">
          <span className="text-secondary" aria-hidden>$</span>
          <label className="sr-only" htmlFor="shiva-term">{t("inputLabel")}</label>
          <input
            id="shiva-term"
            value={value}
            onChange={(e) => setValue(e.target.value)}
            maxLength={40}
            autoComplete="off"
            spellCheck={false}
            className="flex-1 bg-transparent text-fg outline-none"
          />
        </form>
      </div>
    </section>
  );
}
