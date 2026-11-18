/**
 * Command allowlist for the decorative homepage terminal. Input is never sent
 * to a server or evaluated; unknown input simply prints "command not found".
 */
const ROUTES: Record<string, string> = {
  about: "/about",
  tools: "/arsenal",
  research: "/research",
  projects: "/projects",
  contact: "/contact",
};

export type TerminalResult = { kind: "help" | "whoami" | "clear" | "route" | "unknown" | "empty"; arg?: string };

export function resolveCommand(raw: string): TerminalResult {
  const cmd = raw.trim().toLowerCase().slice(0, 40);
  if (!cmd) return { kind: "empty" };
  if (cmd === "help") return { kind: "help" };
  if (cmd === "whoami") return { kind: "whoami" };
  if (cmd === "clear") return { kind: "clear" };
  if (Object.hasOwn(ROUTES, cmd)) return { kind: "route", arg: ROUTES[cmd] };
  return { kind: "unknown", arg: cmd };
}
