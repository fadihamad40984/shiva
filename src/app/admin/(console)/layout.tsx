import Link from "next/link";
import {
  LayoutDashboard, FileText, Box, BookOpen, FolderGit2, Briefcase, Inbox, Mail, Image as ImageIcon,
  Navigation, Languages, Palette, Megaphone, BarChart3, Users, Shield, Plug, Settings, ScrollText, ShieldAlert,
} from "lucide-react";
import { requireStaff } from "@/lib/auth";
import { signOut } from "../actions";

/** Sidebar entries; `ready` marks modules implemented in the current milestone. */
const NAV = [
  { href: "/admin/dashboard", label: "Dashboard", icon: LayoutDashboard, perm: null, ready: true },
  { href: "/admin/pages", label: "Pages", icon: FileText, perm: "pages.read", ready: false },
  { href: "/admin/tools", label: "Arsenal", icon: Box, perm: "tools.read", ready: false },
  { href: "/admin/research", label: "Research", icon: BookOpen, perm: "research.read", ready: false },
  { href: "/admin/projects", label: "Projects", icon: FolderGit2, perm: "projects.read", ready: false },
  { href: "/admin/services", label: "Services", icon: Briefcase, perm: "services.read", ready: false },
  { href: "/admin/requests", label: "Requests", icon: Inbox, perm: "requests.read", ready: false },
  { href: "/admin/messages", label: "Messages", icon: Mail, perm: "messages.read", ready: false },
  { href: "/admin/media", label: "Media", icon: ImageIcon, perm: "media.read", ready: false },
  { href: "/admin/navigation", label: "Navigation", icon: Navigation, perm: "navigation.write", ready: false },
  { href: "/admin/translations", label: "Translations", icon: Languages, perm: "translations.write", ready: false },
  { href: "/admin/appearance", label: "Appearance", icon: Palette, perm: "appearance.write", ready: false },
  { href: "/admin/advertisements", label: "Ads & Announcements", icon: Megaphone, perm: "ads.read", ready: false },
  { href: "/admin/analytics", label: "Analytics", icon: BarChart3, perm: "analytics.read", ready: false },
  { href: "/admin/users", label: "Users & Roles", icon: Users, perm: "roles.manage", ready: false },
  { href: "/admin/security", label: "Security", icon: Shield, perm: "security.read", ready: false },
  { href: "/admin/integrations", label: "Integrations", icon: Plug, perm: "integrations.read", ready: false },
  { href: "/admin/settings", label: "Settings", icon: Settings, perm: "settings.read", ready: false },
  { href: "/admin/audit-logs", label: "Audit Logs", icon: ScrollText, perm: "audit.read", ready: false },
] as const;

export default async function ConsoleLayout({ children }: { children: React.ReactNode }) {
  const staff = await requireStaff();
  const items = NAV.filter((n) => !n.perm || staff.permissions.has(n.perm));

  return (
    <div className="flex min-h-dvh">
      <aside className="hidden w-64 shrink-0 border-e border-line bg-bg-2 md:block">
        <div className="flex h-16 items-center px-5 font-mono text-lg font-bold">
          <span className="text-primary">SH</span>!VA <span className="ms-2 text-xs font-normal text-muted">Admin OS</span>
        </div>
        <nav aria-label="Admin" className="px-3 pb-6">
          <ul className="space-y-0.5">
            {items.map(({ href, label, icon: Icon, ready }) => (
              <li key={href}>
                {ready ? (
                  <Link href={href} className="flex items-center gap-3 rounded-md px-3 py-2 text-sm text-fg hover:bg-surface">
                    <Icon className="size-4 text-primary" aria-hidden /> {label}
                  </Link>
                ) : (
                  // Not yet implemented: shown disabled, never as a working-looking link.
                  <span aria-disabled="true" title="Planned for a later milestone" className="flex cursor-not-allowed items-center gap-3 rounded-md px-3 py-2 text-sm text-muted/60">
                    <Icon className="size-4" aria-hidden /> {label}
                    <span className="ms-auto rounded bg-bg px-1.5 text-[10px] uppercase tracking-wide">soon</span>
                  </span>
                )}
              </li>
            ))}
          </ul>
        </nav>
      </aside>
      <div className="flex min-w-0 flex-1 flex-col">
        <header className="flex h-16 items-center justify-between border-b border-line px-6">
          <p className="text-sm text-muted">
            Signed in as <span className="text-fg">{staff.email}</span> · <span className="capitalize">{staff.roles.join(", ").replaceAll("_", " ")}</span>
          </p>
          <form action={signOut}>
            <button className="rounded-md border border-line px-3 py-1.5 text-sm hover:bg-surface">Sign out</button>
          </form>
        </header>
        {!staff.hasMfa && (
          <div role="status" className="flex items-center gap-2 border-b border-warning/30 bg-warning/10 px-6 py-2 text-sm text-warning">
            <ShieldAlert className="size-4" aria-hidden /> MFA is not active for this session. Enrolling a TOTP factor is strongly recommended for admin accounts (Security Center, Milestone 7).
          </div>
        )}
        <main className="flex-1 p-6">{children}</main>
      </div>
    </div>
  );
}
