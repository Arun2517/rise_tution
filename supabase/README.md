# RISE Supabase database foundation

## Status

This directory is the **canonical proposed database source** for RISE Phase 5.1. It has not been applied to a Supabase project or runtime-tested. No project, credentials, database, auth integration, storage bucket, or API is configured in this repository.

Apply only the ordered files in `migrations/`. Do not apply `backend/schema.sql` or `backend/migrations/004_teacher_portal_scheduling.sql`; both are retained as historical references. The former includes a custom `password_hash` field and combines phases; the latter assumes payment tables that it does not create. The canonical `001` maps `public.users.id` to Supabase `auth.users.id` and stores no password.

## Prerequisites and security model

The migrations target a fresh Supabase Postgres database (with Supabase Auth pre-provisioned), not generic PostgreSQL without Supabase’s `auth` schema. Migration 001 checks that `auth.users`, `auth.uid()`, and the Supabase API roles `anon`, `authenticated`, and `service_role` exist, and fails with an explicit prerequisite error otherwise. Migration 002 enables `btree_gist` for exclusion constraints. Email fields use `TEXT` with case-insensitive indexes, avoiding an unnecessary `citext` dependency. Availability of `btree_gist` and project extension privileges must still be verified in the target environment.

Authentication is deliberately not implemented here. Supabase Auth owns credentials. `public.users` is a RISE profile mapped by the same UUID to `auth.users`; a later auth phase must create and maintain that profile and the controlled `user_roles` membership. Do not add a parallel password store.

RLS is enabled on RISE data tables. Migrations define intended row policies but revoke direct table privileges from `anon` and `authenticated`; they do not grant broad browser access. A later API/RPC design must add reviewed, least-privilege grants. Supabase `service_role` bypasses RLS and must remain server-side only. Row policies are not column permissions: trusted operations must control writable columns and fields.

No storage bucket or `storage.objects` policy is created. Payment proofs, QR files, receipt PDFs, and future teacher images must use private buckets with later, reviewed parent/admin access policies and signed URLs. Do not store public file URLs in the database.

## Migration sequence

1. `001_core_schema.sql` — Supabase Auth profile mapping, roles, parents, teachers, qualifications, and baseline RLS.
2. `002_admissions_and_assignments.sql` — curriculum, students, enquiries, subject enrolments, teacher availability and assignments, demos, base class sessions, history, outbox and audit log.
3. `003_payments.sql` — manual invoices, line items, claimed/verified payments, private proof metadata, verification history, receipts and fee settings.
4. `004_teacher_portal_scheduling.sql` — availability breaks/leave, recurring schedules, Google Meet fields, attendance, lesson reports, class notifications and read-only teacher compensation/payout records.
5. `005_subject_scope.sql` — configurable subject class and syllabus scope, curriculum notes, and teacher eligibility for a subject/class combination.

The Supabase CLI migration history is the applied-version record. Keep these files immutable after application; later changes need a new, higher-numbered migration. These SQL files are not advertised as idempotent. Do not rerun a failed migration blindly.

## Local verification status and setup

**Phase 5.2 runtime validation is blocked in the current environment.** The repository was inspected on macOS Apple silicon. Supabase CLI, Docker CLI/daemon, and `psql` were not available, and no `supabase/config.toml` or `supabase/config.jsonc` exists. No software was installed or updated, no database command was run, and no SQL migration or RLS test is claimed as passed. See `PHASE-5.2-VALIDATION-REPORT.md`.

When an authorised developer is ready to validate locally:

1. Install a supported container runtime (Docker Desktop or another Docker API-compatible runtime) and start it. Verify with `docker info`.
2. Install the Supabase CLI using the [official CLI instructions](https://supabase.com/docs/guides/local-development/cli/getting-started). Homebrew installation is `brew install supabase/tap/supabase`. Record `supabase --version`; do not upgrade existing tools without reviewing their impact.
3. From the repository root, inspect `supabase/` first. It already contains migrations and docs but no local project config. Run `supabase init` only if it will add the missing local config without replacing any existing files; inspect the diff before continuing. Do not link a hosted project.
4. Run `supabase start`, then confirm the local services with `supabase status`.
5. Only after confirming the target is the disposable local stack, run `supabase db reset`. This is destructive to that local database and should apply the migration files from empty state.
6. Inspect the local migration history and schema, then run synthetic identity and RLS tests described in `SECURITY-REVIEW.md`. Record actual command output, errors, and fixes in the validation report.
7. Stop the local stack with `supabase stop` when finished. Do not link or push to any hosted project as part of local validation.

The Supabase CLI generates timestamped migration filenames for new migrations. Before running `db reset`, check whether the installed CLI accepts the current `001_`–`004_` names. If it does not, stop and choose one consistent, documented rename plan before applying anything. Do not create a second copy of the same SQL files as competing migration inputs.

No hosted project or database is connected. If a database exists later, take a backup and compare its schema and migration history before deciding whether this fresh-install sequence applies. The legacy schema is not an in-place upgrade script.

These commands are setup guidance, not tests already performed. No credentials belong in this repository. Supabase CLI credentials should be provided interactively or through an authorised secret store. `config.js` may later contain only a public project URL and anon key if a direct client is approved; it must never contain `service_role`, database passwords, JWT signing secrets or storage secrets.

## Current frontend assumptions

The static portals expect API paths listed in `backend/INTEGRATION.md` and `MIGRATION-PLAN.md`. No API exists. `platformApiBaseUrl` is blank. The older admin pages use local browser storage and remain prototypes. The new migration does not activate payment uploads, schedule changes, notifications, receipts, or teacher login.


Migration 005 extends the configurable subject catalogue with grade/class and syllabus scope, curriculum notes, and teacher eligibility combinations. Subject records do not assert staffing: public subject availability must be calculated from active catalogue scope and approved teacher qualifications and availability by the future API.
