# Migration plan and safety notes

## Canonical sequence

The dependency sequence is `001 → 002 → 003 → 004 → 005`. Apply through the Supabase migration runner so applied versions are recorded in Supabase’s migration history. The required filenames are the current logical versions. Verify the chosen Supabase CLI accepts this numbering convention before the first local run; if it requires timestamp prefixes, rename the files before anything is applied and use one consistent ordered naming scheme thereafter.

| Version | Purpose | Main dependencies |
|---|---|---|
| 001 | Supabase Auth mapping, roles, parent/teacher profiles, qualifications | Supabase `auth.users`, `auth.uid()`, expected Supabase API roles |
| 002 | Subjects/classes/syllabuses, students, enquiries, assignments, demos, base sessions, history, audit and notification outbox | 001; `btree_gist` for exclusion constraints |
| 003 | Fee rates, invoices/items, payments/proofs/verifications/receipts/settings | 001–002 |
| 004 | Breaks/leave/recurrence, Meet URL, attendance, approved reports, class notification queue, compensation and payouts | 001–003; validates existing session-to-assignment identity and duration before adding constraints |
| 005 | Subject grade/syllabus scope, curriculum notes, teacher eligibility by subject/class | 001–004 |

## Fresh installation

A fresh target is a Supabase project with its Auth schema and standard roles already provisioned. Run the migrations only through the Supabase migration runner after local review. There is no `IF NOT EXISTS` blanket around table/type/policy creation; duplicate or partially applied objects should fail visibly rather than be silently accepted.

The migration runner records completed versions. The SQL files themselves are **not claimed idempotent**. If a migration fails, stop. Inspect the local migration history and catalog, restore/reset a disposable local database when appropriate, fix the migration, and rerun there. Do not mark a migration applied or rerun it against a persistent database without a schema diff and explicit repair plan.

## Phase 5.2 validation status

Local runtime validation has **not** been performed. The inspected Mac environment had no Supabase CLI, Docker CLI/daemon, `psql`, or Supabase project config. No packages were installed and no database was started. This is a tooling blocker, not a migration pass. See `PHASE-5.2-VALIDATION-REPORT.md` for the environment check and exact next steps.

After tooling is available, verify migration filename compatibility with the installed Supabase CLI before applying. Run `supabase init` only after reviewing that it will add the missing local config without overwriting files, then `supabase start` and `supabase db reset` against the disposable local stack only. Inspect migration history and actual catalog objects; test RLS using synthetic identities. Do not link a hosted project for this validation.

## Existing database / legacy adoption

There is no deployed database in this project. Do not apply 001–005 to an existing database based only on filenames. First take a database backup, inventory schemas/tables/constraints/policies/extensions and migration history, then compare it with the canonical files.

`backend/schema.sql` is a consolidated historical reference, not a baseline migration. It has a custom `public.users.password_hash`; canonical migration 001 instead references Supabase `auth.users`. If a database was created from the legacy schema, it needs a separately reviewed identity/data reconciliation plan. Do not drop `password_hash`, remap IDs, or mark migrations applied automatically.

The old `backend/migrations/004_teacher_portal_scheduling.sql` is not a safe standalone migration. It does not create Phase 3 payment tables but enables RLS on them, and it is duplicated in the legacy consolidated schema. It is retained only for comparison. Never apply it with the new Supabase sequence.

## Migration safety and rollback

- Preserve applied migration files. Fixes after deployment are new forward migrations.
- No destructive down migrations are supplied. Production rollback means restore from a verified backup or apply a reviewed forward correction; dropping tables/types is not a routine rollback.
- Migration 004 performs explicit preflight checks for session/assignment mismatch and out-of-range class durations. Repair data with a separately reviewed forward change, then retry in a disposable copy first.
- Constraints for teacher/student conflicts use PostgreSQL exclusion constraints in migration 002. Migration 004 adds validated composite identity constraints after preflight checks.
- Migrations do not create Supabase Storage buckets or policies, Auth triggers, edge functions, API endpoints, table grants for browser roles, or a notification worker.
- Use a separate development project and synthetic data for tests. Do not test by inserting real child, parent, payment or teacher data.

## Integrity responsibilities

PostgreSQL constraints enforce one active assignment per student/subject, recurring assignment slot overlap, confirmed/rescheduled demo overlap, scheduled/rescheduled class overlap, invoice relationships, duplicate UTR (per payment rail), allowed proof MIME/size metadata, and immutable audit/payment-verification history.

A trusted transaction must still enforce actual file signature and private upload, invoice balance/partial-payment rules, invoice totals matching line items, verification amount and receipt creation, active assignment and availability/break/leave checks, conflicts across sessions/demos/recurrences, recurring occurrence expansion, report approval, audit attribution, and notification outbox creation. RLS does not provide those workflows.
