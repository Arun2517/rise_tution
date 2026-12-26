# RISE pilot backend

This bundle uses the schema from migrations 001–007, adds the portal RPC boundary in migration 008, applies the consent-trigger permission correction in migration 009, and adds the private payment proof workflow in migration 010. Verify current development migration history before deployment. Review all SQL before deployment.

## RPC contract

Every RPC below is callable only by `authenticated`; each checks the session role and derives actor IDs using `auth.uid()`, `rise_teacher_id()`, or `rise_parent_id()`. Every return value is JSONB, a UUID, or void as stated.

| RPC | Arguments | Return | Caller |
| --- | --- | --- | --- |
| `rise_pilot_context` | `{}` | `{"role":"admin"\|"teacher"\|"parent"}` | Active linked user |
| `rise_pilot_admin_snapshot` | `{}` | JSON object: parents, teachers, students, enquiries, demos, subjects, classLevels, syllabuses, assignments, classes, invoices | Admin |
| `rise_pilot_teacher_snapshot` | `{}` | JSON object: assigned classes and students | Teacher |
| `rise_pilot_parent_snapshot` | `{}` | JSON object: linked children, classes, invoices | Parent |
| `rise_pilot_admin_link_parent` | `p_auth_user_id`, `p_full_name`, `p_phone_e164`, `p_email` | Parent UUID | Admin |
| `rise_pilot_admin_link_teacher` | `p_auth_user_id`, `p_full_name`, `p_qualifications`, `p_experience_years`, `p_weekday`, `p_available_from`, `p_available_until`, `p_timezone` | Teacher UUID | Admin |
| `rise_pilot_admin_add_subject` | `p_name` | Subject UUID | Admin |
| `rise_pilot_admin_set_teacher_scope` | `p_teacher_id`, `p_subject_name`, `p_class_codes` (text array), `p_syllabus_names` (text array) | void | Admin |
| `rise_pilot_admin_approve_teacher` | `p_teacher_id` | void | Admin |
| `rise_pilot_admin_create_student` | `p_parent_id`, `p_full_name`, `p_class_level_id`, `p_syllabus_id`, `p_timezone`, `p_learning_requirements`, `p_enquiry_id` (optional) | Student UUID | Admin; linking a source enquiry redirects its demo entitlement in the same transaction |
| `rise_pilot_admin_create_first_demo` | `p_enquiry_id`, `p_student_id`, `p_subject_id`, `p_teacher_id`, `p_starts_at`, `p_ends_at` (student-local timestamp without zone), `p_timezone` | Demo booking UUID | Admin; creates no repeat approval |
| `rise_pilot_admin_create_repeat_demo` | `p_enquiry_id`, `p_student_id`, `p_subject_id`, `p_teacher_id`, `p_starts_at`, `p_ends_at` (student-local timestamp without zone), `p_timezone` | Demo booking UUID | Admin; atomically creates one approval tied to this repeat booking |
| `rise_pilot_parent_record_consent` | `p_student_id`, `p_consent_status` (`granted`, `declined`, `withdrawn`) | Consent event UUID | Linked parent |
| `rise_pilot_admin_activate_student` | `p_student_id` | void | Admin |
| `rise_pilot_admin_assign_teacher` | `p_student_id`, `p_subject_id`, `p_teacher_id`, `p_weekday`, `p_starts_at_local`, `p_ends_at_local`, `p_timezone` | Assignment UUID | Admin |
| `rise_pilot_admin_schedule_class` | `p_assignment_id`, `p_starts_at`, `p_ends_at` (student-local timestamp without zone), `p_timezone`, `p_google_meet_url` (nullable) | Class session UUID | Admin |
| `rise_pilot_teacher_set_meet_link` | `p_class_session_id`, `p_google_meet_url` | void | Assigned teacher |
| `rise_pilot_teacher_mark_attendance` | `p_class_session_id`, `p_status` (`present`, `absent`, `late`, `class_cancelled`) | void | Assigned teacher |
| `rise_pilot_admin_create_invoice` | `p_student_id`, `p_academic_month` (first day), `p_amount` (INR), `p_due_date` | Invoice UUID | Admin |
| `rise_pilot_admin_teacher_availability` | `p_teacher_id` | JSON object with active weekly windows, timezone, and breaks | Admin |
| `rise_pilot_parent_payment_snapshot` | `{}` | Own parent payment submissions, proof metadata, payment instructions | Parent |
| `rise_pilot_parent_begin_payment_proof` | `p_invoice_id`, `p_amount_claimed` (INR), `p_payment_method`, `p_transaction_reference`, `p_payment_date`, `p_parent_remarks`, `p_retry_payment_id` (optional rejected payment) | Payment UUID | Linked parent |
| `rise_pilot_parent_attach_payment_proof` | `p_payment_id`, `p_object_key`, `p_original_filename`, `p_mime_type`, `p_byte_size`, `p_sha256_hex` | Proof UUID | Linked parent |
| `rise_pilot_admin_payment_snapshot` | `{}` | Payment queue, private proof object keys, verification history | Admin |
| `rise_pilot_admin_verify_payment` | `p_payment_id`, `p_decision` (`approved` or `rejected`), `p_amount_verified` (INR), `p_transfer_charges_inr` (INR), `p_rejection_reason`, `p_internal_note` | JSON object with decision and invoice status | Admin |

The admin portal links Auth accounts that staff first provision in Supabase Dashboard. The database does not create passwords or permit public signup. Invoices are INR records only. The pilot has no payment-confirmation RPC; it does not mark payments paid.

## Security model

- Browser pages use the Supabase anon/publishable key and the user's Auth access token only. Never configure the service-role key in Vercel browser environment variables.
- Browser roles have no direct privileges on sensitive application tables. Authenticated RPCs use fixed empty `search_path`, `SECURITY DEFINER`, explicit role checks, and derive actor identity from the session.
- Admin checks require an active `public.users` row and an admin role. Teacher and parent identity helpers require active account and matching role mapping.
- Parent snapshots filter by `rise_parent_id()`. Teacher snapshots filter by `rise_teacher_id()`. Meet and attendance writes verify the assigned teacher against the exact class session.
- Teacher assignment checks approval, active student/consent, subject, class, syllabus, and weekly availability. Database exclusions prevent overlapping teacher/student assignments and class sessions.
- Consent events are append-only. Parent identity is resolved from the signed-in account and matched against the student's parent; declines and withdrawals pause active students in the same transaction. Activation is a separate admin operation requiring the latest event to be a matching grant.
- Migration 009 changes only `public.rise_check_consent_snapshot()` to `SECURITY DEFINER`; its consent consistency checks, empty `search_path`, and deferred constraint triggers remain. The migration requires `public.students` and `public.student_consent_events` to share an owner and rejects either table having `FORCE ROW LEVEL SECURITY`. It assigns the trigger function to that common table owner and verifies schema USAGE plus table SELECT privileges. It revokes function execution from `PUBLIC`, `anon`, and `authenticated`. It does not grant browser table access or change RLS. The function owner can bypass ordinary RLS because it owns both tables; the migration deliberately aborts instead of changing FORCE RLS. The migration executor must be permitted to change the function owner to the common table owner (normally the privileged migration role). Confirm the deployment role and table ownership in development before applying.
- Migration 010 reuses the existing private `rise-payment-proofs` bucket and payment/proof/verification tables. Parents create a pending payment through a role-checked RPC, upload with their signed-in token to the parent/payment-scoped storage path, then attach proof metadata through another role-checked RPC. Approval/rejection derives the admin from the session, locks invoice/payment rows, appends a verification event, and updates the INR invoice balance atomically. Approval creates a receipt record. A database trigger appends every payment status transition with actor and timestamp; proof and status history rows cannot be updated or deleted. File upload never marks an invoice paid. The migration does not grant browser table access or change the existing storage policies; the bucket must remain private with the existing MIME and 10 MiB limits. The browser receives no service-role credential.
- Payment methods remain disabled unless `payment_settings` has been configured. The pilot portal does not provide an editor for bank/UPI settings or encryption of bank account fields; an authorised operator must use the approved trusted setup process and enter genuine payment instructions before parents can submit proof. No credentials are seeded by these changes.
- Migration 006 retains booking entitlement IDs as history and redirects enquiry/student aliases. It serializes entitlement operations by row locks and preserves one unapproved active free demo. Student creation can link a source enquiry in the same transaction, so a prior enquiry demo follows the student identity. Repeat approvals are bound to a single booking row and require an active admin; direct browser table grants remain revoked.
- The storage migration creates four private buckets with ownership-scoped policies. The pilot UI does not upload proofs or issue receipts.

## Validation and test plan

`tests/pilot_schema_checks.sql` is a single SELECT-only catalog report. It checks each required relation for existence and separately requires RLS to be enabled; `public.demo_bookings` is in the required set. For every listed relation it checks table-level SELECT/INSERT/UPDATE/DELETE and column-level SELECT/INSERT/UPDATE/REFERENCES privileges for `anon` and `authenticated`. It checks that each listed RPC, including `rise_pilot_admin_add_subject(text)`, exists and that every discovered `public.rise_pilot_*` function is SECURITY DEFINER, has an empty configured search path, is executable by `authenticated`, and is not executable by `anon` or PUBLIC. It separately verifies `rise_create_demo_internal(boolean,uuid,uuid,uuid,uuid,timestamp without time zone,timestamp without time zone,text)` exists, is SECURITY DEFINER with an empty configured search path, and is not executable by PUBLIC, `anon`, or `authenticated`. It also verifies `rise_check_consent_snapshot()` is SECURITY DEFINER with an empty configured search path, owned by the owners of both consent tables, has SELECT privilege on those tables, runs without FORCE RLS on either table, and is not executable by PUBLIC, `anon`, or `authenticated`. It checks the four expected buckets are private, have the expected 10 MiB limit and exact MIME allowlist, and checks each named storage policy's command, authenticated-only role list, and required predicate text fragments. Any additional `storage.objects` policy fails the report, and the overall row is PASS only when every individual check passes. It reads catalog metadata only, not application rows, user details, or object names.

The report is a focused guard, not a proof of equivalent policy semantics. Predicate checks look for required text fragments; they do not prove that a policy is logically equivalent to the intended rule, identify every possible unsafe function called by a predicate, or audit policies on other relations. It also does not test actual parent/teacher row isolation, function behavior, trigger behavior, column data exposure through views, sequence privileges, bucket object contents, or account provisioning. Review any reported policy text and run the role-isolation and RPC behavior tests separately. Because the check rejects any additional `storage.objects` policy, an intentional additional policy needs a reviewed update to this check before it can pass.

`tests/pilot_role_isolation_template.sql` is a session-scoped parent/teacher snapshot isolation template; replace its fixture UUIDs with fictional development IDs before use.

The schema check also requires the migration 010 RPCs, continued absence of direct browser privileges on payment tables, the enabled append-only proof trigger, and the payment status audit trigger/table. It is a catalog check only. After deploying to a disposable development project, manually test with fictional accounts and invoices: parent A can submit/download only parent A proofs; parent B cannot read A's object; a parent cannot execute the admin verification RPC or change invoice/payment status through table APIs; a teacher cannot execute payment snapshot/verification RPCs or read payment proof objects; admin can download a private proof and approve/reject once; rejection leaves the invoice unpaid and allows replacement; screenshot upload leaves the invoice unpaid; admin approval updates paid amount/invoice status and creates a verifier/time audit row atomically. Confirm a `payment_verifications` row exists for each decision and `payment_status_events` rows capture initial submission, rejection, retry, and approval. These runtime and role-isolation tests were not run in this workspace.

`tests/demo_entitlement_tests.psql` is a transaction-scoped fixture test for first-demo success, duplicate first-demo rejection with the exact expected error, cancellation/rebooking with no repeat approval, and admin-approved repeat success. Before `BEGIN`, it requires the operator to type the development project reference and checks psql's active host against `db.ozwwfhqrfanmulxjdhpb.supabase.co` and its database user against `postgres` or `postgres.ozwwfhqrfanmulxjdhpb`; any mismatch aborts. Run with the direct development database endpoint. The fixed host check intentionally rejects pooler and alternate endpoints until an operator has reviewed and adjusted the guard for that exact development endpoint. The script keeps test row mutations in one transaction and ends with `ROLLBACK` (psql disconnect/error also rolls back an open transaction).

Replace the placeholder IDs with fictional development fixtures only. The required fixture is an active admin Auth user, a student with the chosen subject/class/syllabus (and optionally an enquiry linked to that student), and an approved active teacher whose subject/class/syllabus scope and weekly availability cover both supplied local-time slots. The selected time zone must be a valid IANA zone and, for a student-backed test, match the student's time zone. Choose two non-overlapping times that avoid existing teacher/student bookings and unavailability. Do not use a real family, teacher, consent, or payment record. The test was not run here.

For concurrency, use two local database sessions with the same canonical entitlement. In session A call the first-demo RPC and keep its transaction open. In session B call the same RPC through the other linked identity alias, if one exists. Session B must wait on the entitlement row; after A commits, B must reject as a duplicate. Then repeat with A rolled back: B should be able to create the first demo. Do not simulate this in a shared or production database.

After migrations 001–010 have been reviewed and deployed to development, run the schema check with the CLI only after confirming the development project reference:

```sh
supabase db query --remote --read-only --file supabase/tests/pilot_schema_checks.sql
```

It was not executed as part of this implementation.

Then create clearly fictional Auth users (one admin, two teachers, and two parents) through the Dashboard with public signup disabled. Use those identities for the following test matrix in a disposable development project. Do not reuse real student data:

1. **Authentication:** sign in with each invited account; role lookup returns only that account's role; disabled user, anonymous user, and a user with no RISE role are rejected.
2. **Parent isolation:** parent A's snapshot contains only parent A's child, timetable, and invoices. Calling consent with parent B's child's UUID must fail. Confirm no table SELECT/INSERT/UPDATE/DELETE privilege exists for `authenticated`.
3. **Teacher isolation:** teacher A sees only sessions and students assigned to teacher A. Teacher A cannot set a Meet link or attendance for teacher B's session, even with its UUID.
4. **Assignment:** pending/unverified teacher, mismatched subject/class/syllabus, unavailable time, or unconsented/inactive student must fail. A matching approved and available teacher assignment succeeds once; second active teacher for the same subject and overlap conflicts fail.
5. **Timetable:** class timestamps are entered as student-local wall time and stored as `timestamptz`; verify the display in the student's IANA zone. Duplicate teacher/student overlap fails. Invalid Meet domains fail.
6. **Attendance:** assigned teacher can insert and update attendance for their session. Unassigned teacher, parent, and anonymous caller fail. Parent sees no attendance rows for other families; current portal parent snapshot intentionally shows the timetable and invoice view, not attendance details.
7. **Fees:** admin can create one INR invoice per student per billing month. Invalid month, zero/negative amount, non-INR currency path, duplicate month, or non-admin call fails. Parent sees only its invoice. No test should set paid amount or invent a receipt.
8. **Consent:** parent grant creates a grant event and snapshot atomically; parent decline/withdraw creates an immutable event and pauses an active student; later events remain visible in the append-only event table to trusted operators. Admin activation succeeds only when the latest matching parent event is grant.
9. **Demo entitlement:** the admin portal offers separate first and repeat booking actions. The first path creates no approval; concurrent first requests serialize on the canonical entitlement and only one can succeed. A cancelled demo releases the free entitlement, while requested/confirmed/rescheduled/completed bookings consume it. The repeat path requires a prior consumed free demo and binds a single approval to exactly that repeat booking in the same transaction, deriving the approver from the authenticated admin. Migration 006's merge operation links enquiry/student aliases without rewriting historical booking IDs.
10. **Privilege escalation:** anonymous and browser direct writes to protected tables fail; non-admin RPC calls fail; parent-supplied or teacher-supplied actor IDs are never accepted by trusted functions.

Run concurrent cases from two separate database sessions against disposable synthetic records. Use transactions and roll back if the fixture setup supports it; do not run destructive test cleanup against any shared project. Record actual output and failures before calling any test passed.

## First administrator and test accounts

1. In Supabase Dashboard, confirm **development** project reference `ozwwfhqrfanmulxjdhpb`. Keep public signups disabled.
2. Create/invite one administrator Auth account in the Dashboard and copy its Auth UUID. Do not send its password or token to chat.
3. Run the one-time bootstrap SQL already documented in [`BOOTSTRAP-FIRST-ADMIN.md`](BOOTSTRAP-FIRST-ADMIN.md), replacing only the placeholder UUID with that verified Auth UUID. The bootstrap must be reviewed and run by an authorised database operator after migrations succeed. Do not add a service-role key to the app.
4. Sign in as that administrator, then create/invite fictional teacher and parent Auth users in Dashboard. Use the admin portal to link their UUIDs, add verified teacher scope, and approve only after checking real teacher records. Create fictional student records only in development.
5. Keep test names obviously fictional, for example `Pilot Student A`; do not enter real school, contact, consent, payment, or qualification information.

## Development deployment commands

These commands are provided for the operator and were not run here. `--remote` means the linked project. Verify the project ref output each time. The sequence stops before applying SQL so the migration set can be reviewed:

```sh
cd /Users/arun/Desktop/Tution
supabase link --project-ref ozwwfhqrfanmulxjdhpb
supabase migration list --remote
supabase db push --dry-run --remote
```

The dry run must list migrations `001` through `010` in order and target `ozwwfhqrfanmulxjdhpb`. Confirm migration 009's owner preflight assumptions, migration 010's private bucket preflight, and review the complete SQL before applying. The separate apply command is:

```sh
supabase db push --remote
```

Do not run the apply command until the dry run target and migration list are confirmed. Never use the production reference in this sequence. Afterwards, inspect `supabase migration list --remote` and run the read-only catalog checks above. Migration 009's deployment is not proven by a successful push alone: the schema check must report the consent trigger security assertion as PASS. Migration 010's deployment is not proven until the payment RPC, append-only, private bucket, role-isolation, upload, and verification tests pass. Then provision the first admin, create fictional accounts, and test the portal. Do not run `db reset` against the hosted project.
