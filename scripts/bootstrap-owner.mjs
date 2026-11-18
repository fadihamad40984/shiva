#!/usr/bin/env node
/**
 * One-time owner bootstrap.
 *
 *   1. Create the owner account in Supabase Auth (Dashboard → Authentication →
 *      Add user, or sign up once) and confirm the email.
 *   2. Run:  OWNER_EMAIL=you@example.com npm run bootstrap:owner
 *
 * Uses the service-role key from the environment (never committed). The
 * database function refuses to run once any owner exists.
 */
import { createClient } from "@supabase/supabase-js";

const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const key = process.env.SUPABASE_SECRET_KEY || process.env.SUPABASE_SERVICE_ROLE_KEY;
const email = process.env.OWNER_EMAIL || process.argv[2];

if (!url || !key) {
  console.error("Missing NEXT_PUBLIC_SUPABASE_URL or SUPABASE_SECRET_KEY / SUPABASE_SERVICE_ROLE_KEY.");
  process.exit(1);
}
if (!email || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
  console.error("Provide the owner email: OWNER_EMAIL=you@example.com npm run bootstrap:owner");
  process.exit(1);
}

const sb = createClient(url, key, { auth: { persistSession: false } });
const { data, error } = await sb.rpc("bootstrap_owner", { owner_email: email });
if (error) {
  console.error(`Bootstrap failed: ${error.message}`);
  process.exit(1);
}
console.log(`Owner role granted to ${email} (user ${data}). Bootstrap is now permanently disabled.`);
