# Phase 5.2 — Local Supabase migration validation report

**Status: BLOCKED — runtime validation was not started.** This report records the tool check and static inspection only. It does not certify that the migrations execute or that RLS works.

This environment report predates migration 005. Migration 005 has also not been run or runtime-validated.

## Current status update (2026-12-25)

The historical environment details below were accurate when Phase 5.2 was written, but are now superseded. Supabase CLI 3.8.0 is available and `supabase/config.jsonc` was added locally with public signup disabled. Docker and `psql` are still unavailable, no local stack was started, and no migration was executed. The user later reported a completed read-only production audit; this report does not represent a production connection or audit execution. Canonical SQL now includes migrations 001–007. Migration 007 defines private storage buckets/policies but remains untested. See `DEVELOPMENT-SETUP.md` for the separate development project and local-only validation plan.

## Environment inspected

- Platform: macOS Apple silicon (`Darwin`, `arm64`).
- Supabase CLI: not installed; version unavailable.
- Docker CLI/runtime: not installed; daemon status could not be queried.
- PostgreSQL client (`psql`): not installed; version unavailable.
- Project config: no `supabase/config.toml`, `supabase/config.jsonc`, compose file, or other existing local Supabase configuration found.
- Migration files present: `001_core_schema.sql`, `002_admissions_and_assignments.sql`, `003_payments.sql`, and `004_teacher_portal_scheduling.sql`.
- Hosted Supabase project/database: none configured or contacted.

## Commands executed

Environment discovery:

```sh
command -v supabase
command -v docker
command -v psql
supabase --version
psql --version
docker version --format 'client={{.Client.Version}} server={{.Server.Version}}'
rg --files -g 'config.toml' -g 'supabase.toml' -g 'docker-compose.yml' -g 'compose.yaml' -g 'supabase/**'
find supabase/migrations -maxdepth 1 -type f -name '*.sql' -print | sort
```

The executable/version checks returned no installed tools. The file search found the four migrations and documentation, but no local Supabase config. The daemon check could not run because Docker was absent.

A source-only scan was also run against public, admin, parent, teacher, config and root HTML/JS files for service-role key/token patterns. It found no matches in those paths. This is a limited scan, not a credential audit or runtime security test.

## Migration results

- `supabase init`: not run.
- `supabase start`: not run.
- `supabase db reset`: not run.
- Clean database application: **not tested**.
- Supabase migration history: **not inspected**.
- Resulting tables, functions, triggers, policies, grants, indexes, and exclusion constraints: **not runtime-verified**.
- `btree_gist` extension availability/install privilege: **not runtime-verified**. Migration 002 includes a preflight check and extension creation statement, but this environment cannot confirm the target Supabase image or privileges.
- Migration filename compatibility with an installed CLI: **not tested**. Current names use short numeric prefixes; verify before applying. Do not silently create duplicate migration copies.

## RLS test results

No synthetic identities or database tests were created. All requested cases remain untested:

- Anonymous reads/writes.
- Admin operations and role assignment.
- Teacher access to assigned versus unrelated students.
- Teacher attempts to modify roles or approve reports.
- Parent access to linked versus unrelated children, invoices, and payment proofs.
- Whether grants and RLS combine as designed.

The migration source revokes direct `anon` and `authenticated` table privileges and declares RLS policies, but only a clean local install plus role-based requests can prove the resulting behavior. Service-role bypass behavior and Storage policy isolation were not exercised. No Storage bucket/policies are created by the current migration set.

## Errors and corrections

No SQL was executed, so no migration error was encountered and no migration correction was made during Phase 5.2. The blocker is unavailable tooling. No package was installed or updated.

## Remaining risks

1. SQL syntax and migration sequencing remain unproven at runtime.
2. `btree_gist` installation and permissions may vary by local Supabase image; verify using the actual clean stack.
3. The CLI may require or prefer timestamped migration versions; confirm with the installed version before the first reset.
4. RLS policies and revokes have not been tested with synthetic JWT claims and browser-equivalent roles.
5. Private Storage has no configured buckets or policies. Payment proof, QR, receipt, and profile-image access remains unimplemented.
6. The API/auth phase still needs safe Auth-to-profile provisioning, server-controlled role assignment, narrow write operations, audit attribution, and transactional payment/scheduling rules.

## Exact local setup and next validation steps

This repository is on Apple silicon and Homebrew is present. No install was performed. Follow the official [Supabase CLI setup](https://supabase.com/docs/guides/local-development/cli/getting-started) and [Docker Desktop for Mac setup](https://docs.docker.com/desktop/setup/install/mac-install/) instructions. The official Homebrew CLI command is:

```sh
brew install supabase/tap/supabase
```

Then, in a terminal:

```sh
# Start Docker Desktop (or another supported Docker API-compatible runtime) first.
docker info
supabase --version

# From the RISE repository root, inspect existing files before initialization.
# There is currently no Supabase config, but supabase/ already contains migrations/docs.
supabase init
# Review `git diff` and confirm init only added local configuration.

supabase start
supabase status

# Only after confirming this is the disposable local stack:
supabase db reset

# Inspect migration history/schema and run synthetic role/RLS tests.
# Record actual output and any corrections here before reporting a pass.
supabase stop
```

`supabase db reset` resets the local development database and should only be used after confirming the target is local and disposable. Do not link a hosted project, pass production credentials, or run `db push` for this validation. If `supabase init` would overwrite or reject existing files, stop and review the CLI behavior rather than replacing configuration blindly.
