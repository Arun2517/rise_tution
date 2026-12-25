# RISE pilot backend

This bundle uses the existing schema from migrations 001–007 and adds the portal RPC boundary in migration 008. Migrations 001, 002, 006, and 008 have local edits for active-account role checks, demo entitlement merging, and pilot operations. They are unapplied in the development project per the last status provided by RISE. Review the SQL before deployment.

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

The admin portal links Auth accounts that staff first provision in Supabase Dashboard. The database does not create passwords or permit public signup. Invoices are INR records only. The pilot has no payment-confirmation RPC; it does not mark payments paid.

## Security model

- Browser pages use the Supabase anon/publishable key and the user's Auth access token only. Never configure the service-role key in Vercel browser environment variables.
- Browser roles have no direct privileges on sensitive application tables. Authenticated RPCs use fixed empty `search_path`, `SECURITY DEFINER`, explicit role checks, and derive actor identity from the session.
- Admin checks require an active `public.users` row and an admin role. Teacher and parent identity helpers require active account and matching role mapping.
- Parent snapshots filter by `rise_parent_id()`. Teacher snapshots filter by `rise_teacher_id()`. Meet and attendance writes verify the assigned teacher against the exact class session.
- Teacher assignment checks approval, active student/consent, subject, class, syllabus, and weekly availability. Database exclusions prevent overlapping teacher/student assignments and class sessions.
- Consent events are append-only. Parent identity is resolved from the signed-in account and matched against the student's parent; declines and withdrawals pause active students in the same transaction. Activation is a separate admin operation requiring the latest event to be a matching grant.
- Migration 006 retains booking entitlement IDs as history and redirects enquiry/student aliases. It serializes entitlement operations by row locks and preserves one unapproved active free demo. Student creation can link a source enquiry in the same transaction, so a prior enquiry demo follows the student identity. Repeat approvals are bound to a single booking row and require an active admin; direct browser table grants remain revoked.
- The storage migration creates four private buckets with ownership-scoped policies. The pilot UI does not upload proofs or issue receipts.

## Validation and test plan

`tests/pilot_schema_checks.sql` is a single `SELECT`-only catalog report. It verifies required relations and RPCs, RLS, no direct browser privileges on protected tables, authenticated-only `SECURITY DEFINER` RPC access with an empty search path, and storage bucket/policy metadata. It does not read application rows or object names. `tests/pilot_role_isolation_template.sql` is a session-scoped parent/teacher snapshot isolation template; replace its fixture UUIDs with fictional development IDs before use.

`tests/demo_entitlement_tests.psql` is a transaction-scoped fixture test for first-demo success, duplicate first-demo rejection, cancellation/rebooking, and admin-approved repeat success. It requires a fictional active admin, a student (or enquiry), an approved teacher with matching subject/class/syllabus scope and availability, and non-overlapping local time slots. It is designed to end with `ROLLBACK`; it was not run here.

For concurrency, use two local database sessions with the same canonical entitlement. In session A call the first-demo RPC and keep its transaction open. In session B call the same RPC through the other linked identity alias, if one exists. Session B must wait on the entitlement row; after A commits, B must reject as a duplicate. Then repeat with A rolled back: B should be able to create the first demo. Do not simulate this in a shared or production database.

After migration deployment, run it with the CLI only after confirming the development project reference:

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

The dry run must list migrations `001` through `008` in order and target `ozwwfhqrfanmulxjdhpb`. After local SQL validation and explicit operator approval, the separate apply command is:

```sh
supabase db push --remote
```

Do not run the apply command until the dry run target and migration list are confirmed. Never use the production reference in this sequence. Afterwards, run the read-only catalog checks, inspect `supabase migration list --remote`, provision the first admin, then create fictional accounts and test the portal. Do not run `db reset` against the hosted project.
