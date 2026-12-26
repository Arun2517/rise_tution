# RISE Supabase development setup

This guide is for a separate Supabase project created only for development. Do not use the production project reference `qayybndrcfyiztvhfvwg` in any command in this guide. A standalone project's main branch may still be labelled `production` by CLI environment metadata; verify the **project reference** in command output, not that label alone.

## Stage 1 — create a separate project

In the Supabase Dashboard, create a new project named for development, such as **RISE Online Tuition Dev**. Use the organisation's approved region and plan. Generate a new database password, store it in the organisation's password manager, and do not paste it into chat or a command. Keep public sign-up disabled. Do not create Auth users, student, parent, teacher, payment, or other business records.

After creation, copy only the development **project reference**. It is not a password. Do not reuse the production reference.

## Stage 2 — verify and link only the development project

From the repository root in the Mac Terminal:

```sh
supabase projects list
supabase link --project-ref <DEV_PROJECT_REF>
```

Replace `<DEV_PROJECT_REF>` with the reference copied from the new development project. If the CLI prompts for the database password, enter it only at the prompt. Linking changes local CLI state; it does not apply migrations. Stop if the selected reference is not the new development project.

Then verify which project the remote CLI sees:

```sh
supabase migration list --remote
```

The `Target` line must show the new development project reference. Stop on any mismatch. Do not run this command with `--remote=<production-ref>`.

## Stage 3 — validate the migrations on the local stack

The current workspace has Supabase CLI 3.8.0, but Docker is not installed/available in this environment. Install and start Docker Desktop before this stage. Then run:

```sh
docker info
supabase start
supabase status
```

Confirm the URLs shown by `supabase status` use local addresses. Keep that output private because it includes local development keys.

Apply the migration set to the disposable **local** database only:

```sh
supabase db reset --no-seed
supabase migration list
```

Do not add `--remote` to either command. `supabase db reset --no-seed` recreates the local database and applies the local migrations without loading seed data; it does not target the linked project unless `--remote` is explicitly passed. Local seed loading is disabled in `config.jsonc` because there is no seed file and this validation requires no data.

If reset fails, keep the full SQL error, note the migration filename, and stop. Do not run `migration repair`, edit applied history, or try a remote push. Fix any SQL in a new review cycle, then rerun the local reset.

## Stage 4 — inspect local results without business data

Use local-only read-only inspection, with no `--remote` flag. For example:

```sh
supabase db query --read-only "SELECT schemaname, tablename, rowsecurity FROM pg_tables WHERE schemaname = 'public' ORDER BY tablename;"
supabase db query --read-only "SELECT schemaname, tablename, policyname, cmd FROM pg_policies ORDER BY schemaname, tablename, policyname;"
```

These queries inspect the disposable local schema and policies. The migrations seed only their fixed role catalogue; no real or sample business records are required for schema validation. Any later role-isolation tests should use clearly synthetic identities and data in local development only.

## Migration compatibility review before local reset

- The seven existing files are numbered `001_` through `007_`. The reported development dry run already recognised them in order. Preserve those names; do not rename them or create copies.
- Migration 001 expects Supabase Auth and standard `anon`, `authenticated`, and `service_role` roles. The local Supabase stack supplies these.
- Migration 002 requires `btree_gist`; the local reset will verify that the extension is available and can be installed.
- Migration 004 stops if existing class sessions mismatch assignments or have durations outside 15 minutes to four hours. A fresh local reset has no such session rows.
- Migration 006 adds an active-student consent check and enquiry/student demo-entitlement redirects. Existing active students without recorded consent would make that migration fail. The fresh local reset is empty before migrations, so this is a data-adoption concern, not a fresh-schema blocker.
- Migration 006 drops the constraint created by migration 004 under the expected name `recurring_schedules_timezone_check`. A clean reset verifies that dependency.
- Migration 007 assumes Supabase Storage's `storage.buckets` and `storage.objects` exist. It creates four private buckets. It raises if one of those bucket IDs already exists as public; for an existing private bucket, `ON CONFLICT DO NOTHING` leaves its existing size and MIME configuration unchanged. A clean local reset should have none of those RISE buckets.
- Migrations are not generally idempotent. Re-run them only by resetting the disposable local database; do not manually rerun SQL against a hosted database.

## Stage 5 — optional development-project dry run

Only after the local reset succeeds, confirm the CLI still links to the development reference, inspect its remote audit, then preview migrations:

```sh
supabase migration list --remote
scripts/run-supabase-readonly-audit.sh
supabase db push --dry-run --remote
```

Check the `Target` reference before each remote command. The audit is read-only and the dry run does not apply migrations. Stop if the audit finds unexpected objects, records, buckets, or grants, or if the preview does not list exactly migrations 001–008 in order.

Applying migrations to the development project is a separate later action. Do not run `supabase db push --remote` until local SQL and RLS checks pass and the target reference is verified as the new development project. Never run a push/reset against production.

## Current project audit context

The completed production audit reported no RISE tables, zero Auth users and Storage objects, no buckets, and no migration-history table. Those findings describe only the audited production project and do not replace local development validation. This guide does not connect to or modify that project.
