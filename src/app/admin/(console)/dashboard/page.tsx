import { requireStaff } from "@/lib/auth";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { integrations } from "@/lib/env";

export const metadata = { title: "Dashboard" };

/** Every number here is a live count under the signed-in user's RLS scope. */
export default async function Dashboard({ searchParams }: { searchParams: Promise<{ denied?: string }> }) {
  const staff = await requireStaff();
  const { denied } = await searchParams;
  const sb = await createSupabaseServerClient();

  const count = async (table: string, filter?: [string, string]) => {
    let q = sb.from(table).select("*", { count: "exact", head: true });
    if (filter) q = q.eq(filter[0], filter[1]);
    const { count: c, error } = await q;
    return error ? null : (c ?? 0);
  };

  const [tools, research, projects, newRequests, unread, notifications] = await Promise.all([
    count("tools", ["status", "published"]),
    count("research_articles", ["status", "published"]),
    count("projects", ["status", "published"]),
    staff.permissions.has("requests.read") ? count("service_requests", ["status", "new"]) : Promise.resolve(null),
    staff.permissions.has("messages.read") ? count("contact_messages", ["is_read", "false"]) : Promise.resolve(null),
    sb.from("notifications").select("id, title, created_at, read_at").order("created_at", { ascending: false }).limit(8),
  ]);
  const audit = staff.permissions.has("audit.read")
    ? (await sb.from("audit_logs").select("id, action, entity_type, created_at").order("created_at", { ascending: false }).limit(8)).data
    : null;

  const cards: [string, number | null][] = [
    ["Published tools", tools],
    ["Published articles", research],
    ["Published projects", projects],
    ["New requests", newRequests],
    ["Unread messages", unread],
  ];
  const health: [string, boolean][] = [
    ["Supabase", true],
    ["Email (Resend)", integrations.resend()],
    ["Bot protection (Turnstile)", integrations.turnstile()],
    ["Error monitoring (Sentry)", integrations.sentry()],
    ["GitHub", integrations.github()],
  ];
  const df = new Intl.DateTimeFormat("en", { dateStyle: "medium", timeStyle: "short" });

  return (
    <div className="space-y-8">
      {denied && <p role="alert" className="rounded-md border border-danger/40 bg-danger/10 px-4 py-2 text-sm text-danger">You do not have permission to open that section.</p>}
      <h1 className="text-2xl font-bold">Dashboard</h1>

      <dl className="grid grid-cols-2 gap-4 lg:grid-cols-5">
        {cards.map(([label, value]) => (
          <div key={label} className="glass rounded-[var(--shiva-radius)] p-5">
            <dt className="text-xs text-muted">{label}</dt>
            <dd className="mt-1 font-mono text-3xl font-bold">{value ?? <span className="text-base text-muted">—</span>}</dd>
          </div>
        ))}
      </dl>

      <div className="grid gap-6 lg:grid-cols-3">
        <section className="glass rounded-[var(--shiva-radius)] p-5">
          <h2 className="font-semibold">Notifications</h2>
          {notifications.data?.length ? (
            <ul className="mt-3 space-y-2 text-sm">
              {notifications.data.map((n) => (
                <li key={n.id} className={n.read_at ? "text-muted" : ""}>{n.title} <span className="text-xs text-muted">· {df.format(new Date(n.created_at))}</span></li>
              ))}
            </ul>
          ) : <p className="mt-3 text-sm text-muted">No notifications.</p>}
        </section>

        <section className="glass rounded-[var(--shiva-radius)] p-5">
          <h2 className="font-semibold">Recent admin activity</h2>
          {audit === null ? <p className="mt-3 text-sm text-muted">Requires audit permission.</p> : audit.length ? (
            <ul className="mt-3 space-y-2 font-mono text-xs">
              {audit.map((a) => <li key={a.id}>{a.action} {a.entity_type} <span className="text-muted">· {df.format(new Date(a.created_at))}</span></li>)}
            </ul>
          ) : <p className="mt-3 text-sm text-muted">No activity yet.</p>}
        </section>

        <section className="glass rounded-[var(--shiva-radius)] p-5">
          <h2 className="font-semibold">Integration health</h2>
          <ul className="mt-3 space-y-2 text-sm">
            {health.map(([name, ok]) => (
              <li key={name} className="flex items-center justify-between">
                {name}
                <span className={ok ? "text-success" : "text-muted"}>{ok ? "Configured" : "Not configured"}</span>
              </li>
            ))}
          </ul>
          <p className="mt-3 text-xs text-muted">Traffic analytics appear once an analytics provider is connected.</p>
        </section>
      </div>
    </div>
  );
}
