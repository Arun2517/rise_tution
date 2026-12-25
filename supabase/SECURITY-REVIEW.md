# RLS and database security review

## Scope and status

This is a static review of the proposed migrations; a production Supabase project exists, but these policies have not been runtime-tested there. The reported read-only audit found no RISE application objects. “Intended” below describes the migration design, not verified deployed behavior. `audit_logs` in the request maps to the existing `audit_events` table. `student_teacher_assignments` maps to `teacher_assignments`.

### Hosted integration validation gate

Runtime RLS and privilege testing remains blocked: the production project is not a test target, no separate development project is configured, and Docker/PostgreSQL runtime tools are unavailable. No migration, database, or synthetic-user test was run. A limited source scan found no service-role key/token pattern; this is not a guarantee against secrets in all files and does not prove database security. Migration 007 now defines private buckets and object policies, but neither is deployed or verified. See `HOSTED-SETUP.md` for setup steps.

Migration 005 adds RLS-protected subject-to-class, subject-to-syllabus, and teacher subject/class mapping tables. These policies are static proposals only and have not been executed or tested.

Migration 006 adds `fee_quotations` with parent-owned read and admin write policies, then revokes direct `anon`/`authenticated` table privileges. It adds student/teacher time-zone and consent fields, demo approval metadata, and INR reconciliation fields. These policies and constraints have not been runtime-tested. The trusted API must validate IANA zones, active approved teacher assignment eligibility, repeat-free-demo approval, quotation discounts, and create audit events transactionally.

Migration 007 adds private buckets for proofs, receipts, payment settings and teacher media. Parent objects are scoped to parent payment/invoice paths; teacher media reads are scoped to the authenticated teacher path; admins have bucket-scoped access. Policies depend on trusted path construction and the RISE ownership helpers. They do not validate file signatures, malware, object/table metadata correspondence or signed URL lifetime. The migration fails if a target bucket ID already exists as public and does not rewrite existing private bucket settings.

## Identity, route, and migration status

- Supabase Auth owns credentials in `auth.users`; `public.users` is an application profile and `public.user_roles` maps admin, teacher and parent. No profile trigger, invite/provisioning endpoint, login UI, server session middleware or protected portal route is implemented. Disable public sign-up in local and hosted Auth. A publishable/anon key is not user authentication.
- Current migrations revoke direct `anon` and `authenticated` table privileges. Policies alone do not grant access. Do not enable broad browser table access; use a reviewed narrow grant/RPC plan or a trusted API that verifies Auth and resolves roles/ownership server-side.
- The static admin prototype still uses browser local storage. Parent/teacher pages depend on API endpoints that are only documented contracts. These routes are not production protected; do not enter real records.
- Existing files use `001_` through `007_`, not Supabase CLI's documented timestamp-prefixed convention. No local reset or hosted dry run was performed. First verify how the installed CLI interprets the list and stop if it rejects or reorders it. Do not duplicate, rename or repair migration history without a reviewed plan.

**Legend:** `—` no direct access; `own R` read rows belonging to the signed-in identity; `own W*` only a narrowly reviewed operation; `Admin*` admin-controlled trusted operations. No direct table privileges are currently granted to `anon` or `authenticated`; all roles are blocked from table SQL until a later API/grants phase. The RLS policies below are a second boundary once least-privilege grants are deliberately added.

## Table-by-table intended matrix

| Table | Anonymous visitor | Authenticated admin | Authenticated teacher | Authenticated parent | Proposed RLS / notes |
|---|---|---|---|---|---|
| `users` | — | Admin* | own R | own R | Migration 001; no password column. Profile ID maps to `auth.users.id`. |
| `user_roles` | — | Admin* | own role R | own role R | Migration 001; role grants must remain privileged and audited. Do not let user metadata set roles. |
| `parents` | — | Admin* | — direct; approved contact projection only | own R | Migration 001; teacher contact access should be a limited server projection. |
| `teachers` | — | Admin* | own R | — direct; assigned teacher projection only | Migration 001; do not return email/phone/photo keys unnecessarily to parents. |
| `teacher_qualifications` | — | Admin* | own R | — direct | Migration 001; parent visibility requires an explicit, limited projection. |
| `students` | — | Admin* | active assigned student R | own children R | Migration 002 scoped policy. Parent/teacher direct updates are denied. |
| `enquiries` | — direct; public form through future trusted endpoint | Admin* | — | own linked enquiry R | Migration 002; anonymous insert intentionally absent until public API validation/rate limit exists. |
| `demo_bookings` | — | Admin* | own teacher schedule R | own child/request R | Migration 002; new requests and changes are trusted operations. |
| `teacher_assignments` (`student_teacher_assignments`) | — | Admin* | own assignment R | own child assignment R | Migration 002; only admin writes. |
| `assignment_history` | — | Admin R; trusted append | own assignment R | own child assignment R | Migration 002 read policy and append-only trigger; no teacher/parent inserts. |
| `class_sessions` | — | Admin* | own class R; Meet URL only via later narrow RPC | own children R | Migration 004 denies direct teacher schedule writes; admin schedule policy. No direct table grants. |
| `teacher_availability` | — | Admin* | own availability R/W* | — | Migration 002; teacher changes must detect existing booking conflicts and audit. |
| `teacher_unavailability` | — | Admin* | own leave R/W* | — | Migration 004; API must protect actor attribution and report existing conflicts without cancelling classes. |
| `class_attendance` | — | Admin review/correct* | own class R/W* | own child R (if product decision retained) | Migration 004; corrections need actor/reason audit. No direct table grants. |
| `lesson_reports` | — | Admin review/share* | own draft/submitted R/W* | approved and shared own-child R | Migration 004 separates teacher submit from admin approval in RLS. Column/field validation still required. |
| `invoices` | — | Admin* | — | own parent R | Migration 003. Invoice totals/status must be changed by trusted transaction only. |
| `payment_proofs` | — | Admin R/review* | — | own uploaded proof R/upload* | Migration 003; metadata policy does not replace private Storage object policies. |
| `payment_verifications` | — | Admin* | — | — direct | Migration 003; parent gets a sanitized status/rejection projection, never internal notes. Append-only trigger. |
| `payment_settings` | — | Admin* | — | — direct | Migration 003; parent options require safe server projection. Never expose ciphertext or storage keys. |
| `notification_outbox` | — | Admin/worker* | — | — | Migration 002; no recipient access policy. Worker uses a trusted server role. |
| `audit_logs` (`audit_events`) | — | Admin R; trusted append | — | — | Migration 002 admin-only policy and append-only trigger. Trusted server writes must set actor from verified claims. |
| `fee_quotations` | — | Admin* | — | own child R | Migration 006. All stored quotation values are INR; trusted operation must confirm active assignment/teacher eligibility and discount approval. |
| `storage.objects` (proofs) | — | Bucket-scoped admin* | — | own payment-path R/upload* | Migration 007; private `rise-payment-proofs`; server builds safe paths and validates bytes. |
| `storage.objects` (receipts) | — | Bucket-scoped admin* | — | own invoice-path R | Migration 007; private `rise-payment-receipts`; signed URLs require ownership checks. |
| `storage.objects` (payment settings) | — | Bucket-scoped admin* | — | — | Migration 007; private `rise-payment-settings`. |
| `storage.objects` (teacher media) | — | Bucket-scoped admin* | own path R | — | Migration 007; private `rise-teacher-media`; upload workflow remains unimplemented. |

`roles`, curriculum lookup tables and teacher-subject/class/syllabus join tables also receive RLS. Curriculum rows have read policies for `anon`/`authenticated`, but table grants are revoked in this foundation; exposing safe catalog reads can be considered later.

## Important policy and privilege gaps to close before API launch

1. **No live permission test:** policy SQL has not been run. Validate with representative Supabase Auth users and direct PostgREST/SQL calls before any data is entered.
2. **No direct table grants by design:** migrations revoke direct grants from `anon` and `authenticated`. Do not remove this blanket boundary until each route/RPC has a reviewed table/column grant plan. Policies do not grant access themselves.
3. **Service role bypass:** Supabase `service_role` bypasses RLS. Never send it to a browser or teacher/parent portal. Edge/server functions must authenticate the JWT, resolve role from `user_roles`, validate record ownership and allowed columns, then perform privileged transactions.
4. **Column-level authorization:** RLS is row-based. A future broad `UPDATE` grant can let a teacher alter fields on an otherwise own row. Give teachers no direct `class_sessions` update; expose a trusted operation that updates only `google_meet_url`. Keep report approval, assignment/role changes, invoice/payment verification, compensation and payout writes admin-only operations.
5. **Auth mapping:** `public.users` references `auth.users`; no trigger/profile lifecycle is implemented. A later auth phase must safely provision/link profile rows and prevent role escalation. No custom password hashing should be added.
6. **Function ownership:** helper functions use `SECURITY DEFINER`, an empty search path and fully qualified table references, and public execute is revoked. Confirm function owner, grants and behavior in Supabase. Tables do not use `FORCE ROW LEVEL SECURITY`, so owners and BYPASSRLS roles need special handling; do not run user-facing logic as table owner.
7. **Sensitive data projection:** RLS is not column masking. Do not expose parent contact fields to a teacher unless that teacher has an active assignment and the specific contact field is authorised. Do not expose `payment_verifications.internal_note`, encrypted bank fields, object keys, user IDs or auth metadata unnecessarily.
8. **Storage:** migration 007 defines scoped policies but they are untested. Validate them with synthetic parent/teacher/admin accounts, including invalid paths, overwrites, object/table mismatches and signed URLs. Keep buckets private and issue short-lived signed URLs from an authorised server operation.
9. **Audit completeness:** append-only triggers prevent edits/deletes to selected rows, but do not automatically create events. Each trusted write must insert an audit event transactionally with authenticated actor, reason and before/after-relevant metadata. Protect worker access separately.
10. **Public enquiry abuse:** anonymous visitors have no direct table insert policy. The future public endpoint needs strict field validation, rate limiting, spam controls and a server-created reference.

## Integrity boundary

### Enforced or intended at PostgreSQL level

- UUID foreign keys and composite student-parent / invoice-parent / session-assignment identity relationships.
- At most one active student/subject teacher assignment.
- Exclusion constraints for overlapping active recurring assignment slots, confirmed/rescheduled demos, and scheduled/rescheduled class occurrences for the same teacher or student.
- Invoice arithmetic generated columns and bounds; duplicate transaction reference per payment method; proof metadata MIME/size checks.
- Append-only assignment, audit and payment verification history.

### Requires trusted transactional validation

- A schedule falls within teacher availability and outside breaks/leave; conflicts spanning demo, sessions and recurring series; recurrence expansion and race-free locking.
- A teacher may update only the Meet URL, not schedule/status/assignment columns.
- Claimed payment amount does not exceed remaining invoice balance; only independently verified amounts update paid balance/status; approval/rejection, verification history, receipt and audit rows commit atomically.
- Invoice subtotal equals its line-item sum, fee-rate effective windows do not overlap, and partial-payment settings are respected.
- Real file signature, malware/size checks and private object upload; database MIME metadata alone does not validate a file.
- Parent/teacher notifications are queued in the same transaction and delivery status is updated only after provider confirmation.
