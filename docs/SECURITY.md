# Security

Baseline: OWASP ASVS L2 and the OWASP Top 10. This file documents what is **implemented now** and what is **pending**; nothing is listed as done unless it is.

## Implemented (Milestone 1)

**Authorization**
- Defence in depth: proxy redirect (UX) → `requireStaff()` (JWT verified via `getClaims()`, roles from DB) → Postgres RLS on every table.
- No privilege derived from user-editable data (profiles/metadata). Self-promotion, admin→owner escalation and last-owner removal are blocked in the database and tested.
- Owner bootstrap is a one-shot, service-role-only DB function; no credentials in source.
- Publishing and release-file approval are separate permissions from editing/uploading.
- Public form tables have no anon INSERT policy, so visitors cannot bypass server-side validation, bot checks and rate limits by calling the REST API directly.

**Input/output**
- Zod validation of env, block configs, theme tokens and login input.
- CMS cannot inject HTML, JS or CSS: blocks are typed, links are allowlisted (app + DB CHECKs), theme values are hex/enums only.
- Generic login errors (no account enumeration); non-staff accounts are signed out of the admin area.
- Safe post-login redirects (only `/admin/...` paths).

**Transport and headers**
- CSP (`default-src 'self'`, `object-src 'none'`, `frame-ancestors 'none'`, `base-uri 'self'`, `form-action 'self'`), HSTS preload, `nosniff`, `X-Frame-Options: DENY`, strict referrer policy, Permissions-Policy, COOP; `X-Powered-By` removed.
- Admin: `noindex, nofollow`, `Cache-Control: private, no-store`.

**Secrets**
- Service-role key is `server-only` (bundling it client-side is a build error), never `NEXT_PUBLIC_`. Integration config in the DB rejects secret-like values.

**Storage**
- Separate buckets for public media, private client files, quarantine and releases; MIME and size limits per bucket; private buckets are staff-only, and downloads will use short-lived signed URLs.

**Audit**
- Append-only `audit_logs` for roles, settings, pages and all publishable content, storing identifiers only (no PII/row contents).

## Known gaps / pending (tracked)

| Item | Milestone |
|---|---|
| MFA enrolment + `aal2` enforcement for admins (currently a banner warns when MFA is inactive) | 7 |
| Nonce-based CSP to remove `'unsafe-inline'` from `script-src` (current trade-off keeps pages statically cacheable) | 7 |
| Rate limiting + Turnstile on login and public forms | 5 |
| Upload pipeline: quarantine → malware scan → checksum → approval; signed download endpoint with abuse limits | 4 |
| Rich-text (TipTap) sanitisation on render | 4 |
| Password reset / account recovery flows | 2 |
| Dependency scanning in CI (npm audit / Dependabot), Sentry | 7 |
| Webhook signature verification (when webhooks are added) | 5–6 |

## Rules that will not change

Uploaded tools are never executed on the server. There is no unrestricted shell or "hacking" endpoint; the homepage terminal is a client-side allowlist. Any future lab sandbox runs on separate, isolated infrastructure.

## Reporting

Please report vulnerabilities privately to the owner's configured security contact. Do not open public issues for security problems.
