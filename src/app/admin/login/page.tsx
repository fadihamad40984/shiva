import { redirect } from "next/navigation";
import { getStaffContext } from "@/lib/auth";
import { isSupabaseConfigured } from "@/lib/env";
import { SetupNotice } from "@/components/site/setup-notice";
import { LoginForm } from "./login-form";

export const metadata = { title: "Sign in" };

export default async function LoginPage({ searchParams }: { searchParams: Promise<{ next?: string }> }) {
  if (!isSupabaseConfigured()) {
    return <SetupNotice title="Supabase is not configured" body="Set NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY, run the migrations, then bootstrap the owner (see README)." />;
  }
  if (await getStaffContext()) redirect("/admin/dashboard");
  const { next } = await searchParams;
  return (
    <main className="flex min-h-dvh items-center justify-center px-4">
      <div className="grid-bg pointer-events-none fixed inset-0" aria-hidden />
      <div className="glass relative w-full max-w-sm rounded-[var(--shiva-radius)] p-8">
        <p className="font-mono text-2xl font-bold"><span className="text-primary">SH</span>!VA <span className="text-sm font-normal text-muted">Admin OS</span></p>
        <h1 className="mt-6 text-lg font-semibold">Sign in</h1>
        <p className="mt-1 text-sm text-muted">Authorized personnel only. Activity is logged.</p>
        <LoginForm next={next} />
      </div>
    </main>
  );
}
