# RISE Supabase project setup

## Status

This directory is the **canonical proposed database source** for RISE. The production Supabase project has not received these migrations. The reported read-only audit found no RISE tables, Auth users, Storage objects, buckets, or migration-history table there; those findings do not make production a test target. No separate development project or runtime validation is configured here. `config.jsonc` is local CLI configuration only and contains no hosted project reference or secret.

Follow [HOSTED-SETUP.md](HOSTED-SETUP.md) for exact hosted-project setup and migration commands. Public sign-up is disabled in the local Auth configuration; disable it in hosted Auth too.

Apply only the ordered files in `migrations/`. Do not apply `backend/schema.sql` or `backend/migrations/004_teacher_portal_scheduling.sql`; both are retained as historical references. The former includes a custom `password_hash` field and combines phases; the latter assumes payment tables that it does not create. The canonical `001` maps `public.users.id` to Supabase `auth.users.id` and stores no password.

## Prerequisites and security model

The migrations target a fresh Supabase Postgres database (with Supabase Auth pre-provisioned), not generic PostgreSQL without Supabase’s `auth` schema. Migration 001 checks that `auth.users`, `auth.uid()`, and the Supabase API roles `anon`, `authenticated`, and `service_role` exist, and fails with an explicit prerequisite error otherwise. Migration 002 enables `btree_gist` for exclusion constraints. Email fields use `TEXT` with case-insensitive indexes, avoiding an unnecessary `citext` dependency. Availability of `btree_gist` and project extension privileges must still be verified in the target environment.

Authentication is deliberately not implemented here. Supabase Auth owns credentials. `public.users` is a RISE profile mapped by the same UUID to `auth.users`; a later auth phase must create and maintain that profile and the controlled `user_roles` membership. There is no Auth trigger, invite endpoint, login UI, server session, or protected route middleware yet. Do not add a parallel password store.

RLS is enabled on RISE data tables. Migrations define intended row policies but revoke direct table privileges from `anon` and `authenticated`; they do not grant broad browser access. A later API/RPC design must add reviewed, least-privilege grants. Supabase `service_role` bypasses RLS and must remain server-side only. Row policies are not column permissions: trusted operations must control writable columns and fields.

Migration 007 creates private buckets and ownership-scoped `storage.objects` policies for payment proofs, receipts, payment settings files and teacher media. Policies have not been runtime-tested; use short-lived signed URLs only after server-side ownership checks. Do not store public file URLs in the database.

## Migration sequence

1. `001_core_schema.sql` — Supabase Auth profile mapping, roles, parents, teachers, qualifications, and baseline RLS.
2. `002_admissions_and_assignments.sql` — curriculum, students, enquiries, subject enrolments, teacher availability and assignments, demos, base class sessions, history, outbox and audit log.
3. `003_payments.sql` — manual invoices, line items, claimed/verified payments, private proof metadata, verification history, receipts and fee settings.
4. `004_teacher_portal_scheduling.sql` — availability breaks/leave, recurring schedules, Google Meet fields, attendance, lesson reports, class notifications and read-only teacher compensation/payout records.
5. `005_subject_scope.sql` — configurable subject class and syllabus scope, curriculum notes, and teacher eligibility for a subject/class combination.
6. `006_phase6_operations.sql` — structured admission, student-local time zones, demo follow-up, parent-facing INR quotations and INR international transfer reconciliation fields.
7. `007_private_storage.sql` — private storage buckets and parent/teacher/admin object ownership policies.

The Supabase CLI migration history is the applied-version record. Keep these files immutable after application; later changes need a new, higher-numbered migration. These SQL files are not advertised as idempotent. Do not rerun a failed migration blindly. Existing filenames remain `001_` through `007_`; if the installed CLI rejects or reorders them, stop for a reviewed migration naming plan. Do not make duplicate copies.

## Local verification status and setup

**Local runtime validation is still blocked in this environment.** The production project exists, but it is not a migration test target. No local Supabase stack has been started and none of these migrations has been applied. Supabase CLI 3.8.0 is available; Docker and `psql` are unavailable here. The reported remote migration dry run accepted files 001–007 in order. No RLS test is claimed as passed. See `DEVELOPMENT-SETUP.md`.

When an authorised developer is ready to validate locally:

1. Install a supported container runtime (Docker Desktop or another Docker API-compatible runtime) and start it. Verify with `docker info`.
2. Install the Supabase CLI using the [official CLI instructions](https://supabase.com/docs/guides/local-development/cli/getting-started). Homebrew installation is `brew install supabase/tap/supabase`. Record `supabase --version`; do not upgrade existing tools without reviewing their impact.
3. From the repository root, inspect `supabase/` first. It contains the local CLI config, migrations, and docs. Do not link a hosted project during local review.
4. Run `supabase start`, then confirm the local services with `supabase status`.
5. Only after confirming the target is the disposable local stack, run `supabase db reset`. This is destructive to that local database and should apply the migration files from empty state.
6. Inspect the local migration history and schema, then run synthetic identity and RLS tests described in `SECURITY-REVIEW.md`. Record actual command output, errors, and fixes in the validation report.
7. Stop the local stack with `supabase stop` when finished. Do not link or push to any hosted project as part of local validation.

The Supabase CLI normally generates timestamped migration filenames. The project owner reports that the current CLI dry run accepted these existing `001_`–`007_` files in order. Preserve those names; do not create duplicate copies.

The production project exists but is not a migration test target. A separate development project is still required. If any target has a database state beyond a fresh Supabase base, take a backup and compare its schema and migration history before deciding whether this fresh-install sequence applies. The legacy schema is not an in-place upgrade script.

These commands are setup guidance, not tests already performed. No credentials belong in this repository. Supabase CLI credentials should be provided interactively or through an authorised secret store. The deployment build injects only a public project URL and publishable/anon key into generated `config.js`; source `config.js` stays blank. It must never contain `service_role`, database passwords, JWT signing secrets or storage secrets.

## Current frontend assumptions

The static portals expect API paths listed in `backend/INTEGRATION.md` and `MIGRATION-PLAN.md`. No API exists. `platformApiBaseUrl` is blank. The older admin pages use local browser storage and remain prototypes. The new migration does not activate payment uploads, schedule changes, notifications, receipts, or teacher login.


Migration 005 extends the configurable subject catalogue with grade/class and syllabus scope, curriculum notes, and teacher eligibility combinations. Migration 006 adds admission fields, student-local time zones, demo attendance/follow-up and negotiated INR quotations. Subject records do not assert staffing: public subject availability must be calculated from active catalogue scope and approved teacher qualifications and availability by the future API. The migration records structural support; trusted API operations must still enforce teacher eligibility, repeat-demo approval, discounts, conflict checks, audit history and payment approval.

For a separate development project and a local-only migration reset procedure, follow [DEVELOPMENT-SETUP.md](DEVELOPMENT-SETUP.md). The production project is not a migration test target. Local seed loading is disabled because this repository contains no seed file and schema validation requires no business data.
