# Connect RISE to a hosted Supabase project

## Current boundary

The website is still a static prototype. The build can place the public Supabase URL and publishable/legacy anon key into `config.js`, but no page currently performs Supabase Auth login and no trusted RISE API is deployed. Teacher, parent, and admin records must not be entered into the prototype. A public URL/key does not make the portals secure or enable login by itself.

## Values to obtain

In the Supabase Dashboard, create a project, then open **Connect** or **Project Settings → API Keys**:

| Value | Use | Where |
|---|---|---|
| Project URL | `SUPABASE_URL` | Connect dialog / API settings |
| Publishable key (`sb_publishable_…`) | `SUPABASE_ANON_KEY` for this frontend | Connect dialog / API Keys; a legacy `anon` key is also accepted |
| Project reference (not secret) | `supabase link --project-ref` | Project URL/subdomain or project settings |
| Database password | CLI's secure prompt when linking, if requested | Set when creating the project; reset in database settings if lost |
| Supabase personal access token | `supabase login` | Create under your Supabase account's Access Tokens; handled by the CLI, never put in this repository |

If a trusted provisioning/API service later needs the Supabase Admin API, obtain the **secret key** (`sb_secret_…`; older projects may show `service_role`). Store it only in that server/Edge Function's secret manager. It bypasses RLS. Do not put it in `.env`, `config.js`, browser build variables, source control, or a browser request. The current static build does not need a server key.

## Prepare the project and review migrations

1. Make a separate development Supabase project first. Keep production empty until the full migration set has been reviewed and tested against development with synthetic accounts/data.
2. Install/update the Supabase CLI using its official CLI installation instructions. From the repository root, authenticate and link the development project:

   ```sh
   supabase login
   supabase link --project-ref <PROJECT_REF>
   ```

   Enter the database password only at the CLI prompt. Do not add it to a command, shell history, or `.env`.

3. Inspect remote migration history before applying anything:

   ```sh
   supabase migration list --remote
   ```

   Stop if the project contains unexpected schema or migration history. The intended order is:

   1. `001_core_schema.sql`
   2. `002_admissions_and_assignments.sql`
   3. `003_payments.sql`
   4. `004_teacher_portal_scheduling.sql`
   5. `005_subject_scope.sql`
   6. `006_phase6_operations.sql`
   7. `007_private_storage.sql`

   `backend/schema.sql` and `backend/migrations/004_teacher_portal_scheduling.sql` are legacy references, not inputs. Do not apply both schema sets.

   Because a clean migration history does not establish that the database has no pre-existing objects, run the catalog-only inventory before any migration decision:

   ```sh
   supabase db query --remote --read-only --file supabase/REMOTE-SAFETY-AUDIT.sql
   ```

   The file contains catalog `SELECT`s only. Review every existing application schema/table/type/constraint/index/function/trigger/policy/grant and storage bucket against the seven migration files. If any RISE object or bucket ID already exists, stop for a manual conflict/data review; migration 007 does not reconcile an existing private bucket's file-size or MIME settings.

4. Preview the pending migration set. This command is a dry run and must not apply changes:

   ```sh
   supabase db push --dry-run --remote
   ```

   Check that it lists exactly the seven canonical files above, in order. Existing files retain their `001_` through `007_` names. Supabase CLI documentation uses timestamp-prefixed filenames as its standard. If the installed CLI rejects or reorders these files, stop. Do not rename, repair, mark applied, or push anything until migration naming and remote history have been reviewed together.

5. Only after development dry-run output is correct and SQL has passed a disposable local/development review, apply to the development project:

   ```sh
   supabase db push --remote
   supabase migration list --remote
   ```

   Do not run these against production until development schema and RLS tests pass. None of these hosted commands has been executed as part of this repository preparation.

## Configure Auth and first administrator

1. In the hosted dashboard, open **Authentication → Sign In / Providers**. Keep email/password sign-in enabled if selected for staff/parent login, turn **Allow new users to sign up** off, and turn anonymous sign-ins off. Configure email confirmation, a strong password policy, rate limits, SMTP and administrator MFA before invitations. A verified production SMTP sender is not configured here.
2. Set the production **Site URL** and exact allow-listed redirect URLs after choosing the final HTTPS domain and callback routes. Do not use wildcard redirects. The local CLI config disables sign-up; its localhost URL is only for local development.
3. Create the first Auth user through the trusted administrator workflow or Dashboard. Record the Auth UUID, then follow [BOOTSTRAP-FIRST-ADMIN.md](BOOTSTRAP-FIRST-ADMIN.md) for the reviewed one-time profile and `admin` role insertion. Do not expose a public bootstrap route or give the browser a secret key. Remove temporary bootstrap access after the trusted API is available and verified.
4. Build an invite-only provisioning endpoint before creating normal accounts. It must authenticate an existing admin, create Auth users using the server-only Admin API, create profile and role mapping, create the related parent/teacher record, and write an audit event. Derive roles from trusted admin actions, never user metadata. Auth and Postgres writes cannot share one transaction through the Admin API, so use idempotency and compensating cleanup for partial failures. Public admin, teacher and parent registration must remain disabled.

## Public frontend build

Copy `.env.example` to a local `.env`, then fill in only the project URL and **publishable/anon** key. `.env` is ignored by Git:

```sh
cp .env.example .env
# Edit .env with the two public values from the Dashboard.
node --env-file=.env scripts/build-site.mjs
```

The default output is `.build-site/`. The script refuses an existing output path and rejects a secret/service-role key. The browser key is intentionally public; its safety depends on RLS and narrow grants. Deploy the generated static output only after authenticated API and route protections described below exist. The script does not implement login.

## Required backend and portal work before real use

- Implement Supabase Auth login/session handling and server-side role resolution for admin, teacher and parent; include logout, session expiry, recovery, rate limits and admin MFA.
- Enforce route authorization at the hosting/API layer. Client-side redirects are usability only, not access control. A parent API must resolve only that parent's children; a teacher API must resolve only that teacher's active assignments. Admin endpoints must require the admin role.
- Preserve current migration revokes. Define narrow grants or trusted server operations only after reviewing each endpoint. Never grant direct browser writes to roles, role mappings, payments, payment verification, invoices, compensation, assignments, audit rows or scheduling.
- Add trusted transactions for teacher eligibility/verification, availability and conflict checks, payment review, invoices/receipts and audit writes. Parent proof upload must remain pending until an authorised admin approves the payment.
- Upload objects only to migration 007 private buckets, validate file signatures and size server-side, use unguessable names matching the documented parent/teacher path, and issue short-lived signed links after ownership checks. Never make a bucket public.
- Test each role with synthetic accounts, including cross-parent and cross-teacher denial, anonymous denial, role escalation attempts, proof/receipt isolation and admin-only payment approval. Record actual versions/results before launch.

## Safe interim operation

Until those steps are complete, use the public website only for public enquiries via its existing WhatsApp/email actions. Staff can maintain admissions and payments in an approved access-controlled business process outside this static site. Do not collect student records, payment proofs, credentials or bank details in prototype pages or browser storage. No portal login is currently active.
