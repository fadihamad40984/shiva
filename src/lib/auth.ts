import "server-only";
import { cache } from "react";
import { redirect } from "next/navigation";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/env";

export type StaffContext = {
  userId: string;
  email: string | null;
  roles: string[];
  permissions: Set<string>;
  hasMfa: boolean;
};

/**
 * Authoritative server-side staff check. Verifies the JWT with Supabase
 * (getClaims validates the signature), then loads roles/permissions from the
 * database. The proxy redirect is only an optimistic UX shortcut.
 */
export const getStaffContext = cache(async (): Promise<StaffContext | null> => {
  if (!isSupabaseConfigured()) return null;
  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.auth.getClaims();
  if (error || !data?.claims?.sub) return null;
  const userId = data.claims.sub;

  const { data: roleRows } = await supabase.from("user_roles").select("role").eq("user_id", userId);
  const roles = (roleRows ?? []).map((r) => r.role as string);
  if (!roles.length) return null;

  const { data: permRows } = await supabase.from("role_permissions").select("permission_key").in("role", roles);
  return {
    userId,
    email: (data.claims.email as string | undefined) ?? null,
    roles,
    permissions: new Set((permRows ?? []).map((p) => p.permission_key as string)),
    hasMfa: data.claims.aal === "aal2",
  };
});

export async function requireStaff(permission?: string): Promise<StaffContext> {
  const ctx = await getStaffContext();
  if (!ctx) redirect("/admin/login");
  if (permission && !ctx.permissions.has(permission)) redirect("/admin/dashboard?denied=1");
  return ctx;
}
