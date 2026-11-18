"use server";

import { z } from "zod";
import { redirect } from "next/navigation";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { isSupabaseConfigured } from "@/lib/env";
import { safeAdminRedirect } from "@/lib/safe-url";

const loginSchema = z.object({
  email: z.email().max(254),
  password: z.string().min(8).max(200),
  next: z.string().max(200).optional(),
});

export type LoginState = { error?: string };

export async function signIn(_prev: LoginState, formData: FormData): Promise<LoginState> {
  if (!isSupabaseConfigured()) return { error: "Supabase is not configured." };
  const parsed = loginSchema.safeParse(Object.fromEntries(formData));
  // Generic message: never reveal whether an account exists.
  if (!parsed.success) return { error: "Invalid email or password." };

  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.auth.signInWithPassword({ email: parsed.data.email, password: parsed.data.password });
  if (error) return { error: "Invalid email or password." };

  const { data: claims } = await supabase.auth.getClaims();
  const { data: roles } = await supabase.from("user_roles").select("role").eq("user_id", claims?.claims?.sub ?? "");
  if (!roles?.length) {
    // Valid account, but not staff: do not keep a session in the admin area.
    await supabase.auth.signOut();
    return { error: "This account does not have Admin OS access." };
  }
  redirect(safeAdminRedirect(parsed.data.next));
}

export async function signOut() {
  if (isSupabaseConfigured()) {
    const supabase = await createSupabaseServerClient();
    await supabase.auth.signOut();
  }
  redirect("/admin/login");
}
