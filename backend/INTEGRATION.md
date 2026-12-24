# RISE management backend boundary

The current deliverable remains a static HTML/CSS/JavaScript website. `/admin/` is an interaction prototype using browser `localStorage`; it is deliberately marked as non-production and must never be used with real student, parent, or teacher data. It has no authentication, server persistence, access control, or reliable cross-device state.

## Production shape

Keep the public site static and add a same-origin JSON API behind `/api/v1`. A managed PostgreSQL database stores records defined in `schema.sql`. The API owns all validation, reference generation, matching, slot locking, admission transitions, and audit history. The browser's matching display is only a convenience; the server must recompute matches and reject stale or conflicting requests inside a transaction.

Recommended services:

- `POST /api/v1/enquiries` — validate public enquiry, create parent/contact and enquiry records, create `RISE-...` reference server-side, return the reference.
- `GET/POST/PATCH /api/v1/admin/teachers` — admin-only teacher CRUD, profile media key, approval/deactivation, availability and expertise links.
- `GET/POST/PATCH /api/v1/admin/students` — admin-only student admission and records.
- `GET/PATCH /api/v1/admin/enquiries` and `POST /api/v1/admin/enquiries/:id/admit` — status pipeline and idempotent admission.
- `GET /api/v1/admin/teacher-matches?studentId=&subjectId=&weekday=&start=&end=` — return only approved teachers matching subject, class, syllabus, availability and current conflict checks.
- `POST /api/v1/admin/assignments`, `POST /api/v1/admin/assignments/:id/end` — enforce one active teacher per student and subject, weekly slot exclusions, and append immutable history.
- `GET/POST/PATCH /api/v1/admin/demos` — request, confirm, reschedule or cancel; confirmation runs conflict checks and queues parent/teacher notifications.
- `GET/POST/PATCH /api/v1/admin/sessions` — create and manage individual class sessions in Asia/Kolkata; support recurrence through a series/occurrence service and check every occurrence for conflicts.
- Teacher portal route contract is in the Phase 4 section below; every teacher query must remain scoped to the authenticated teacher's assignments.

Use an established identity provider or secure server-side sessions, MFA for administrators, password hashing with Argon2id/bcrypt, CSRF protection for cookie sessions, rate limiting, input validation, and role checks on every endpoint. Never trust a role, teacher ID, assignment, or student ID supplied by the browser without checking the authenticated principal. Teacher users can access only their own students and schedules. Admin writes and assignment changes go to `audit_events`; reassignment also writes `assignment_history`.

Store profile photos in private object storage and issue short-lived signed URLs only to authorised staff. Keep parent/teacher communication provider credentials server-side. Store communication attempts in `notification_outbox`; do not send a notification until booking confirmation commits. Encrypt sensitive data in transit and at rest, set a retention policy, and back up the database.

## Scheduling and assignment invariants

- A teacher must be approved, active, and compatible with subject, class, syllabus, and availability at the time of assignment.
- An active student/subject pair has at most one teacher. Reassignment ends the old record with an authorised actor and reason, then creates a new record and history event in one transaction.
- Teachers and students cannot have overlapping active recurring assignments or confirmed demos/sessions. PostgreSQL exclusion constraints are the final race-safe guard for same-table rows; take transaction advisory locks for affected teacher/student IDs and check both demo and class-session tables to prevent cross-table overlap. The admin UI's pre-check is not sufficient.
- Store instants as `TIMESTAMPTZ`, keep the source timezone (`Asia/Kolkata`), and validate daylight/zone conversions at the API boundary.
- Recurrence must be expanded and checked transactionally for the requested horizon. The schema leaves `recurrence_rule` as RFC 5545; production should model a series plus generated occurrences if recurring classes need edits or exceptions.

## Public form integration

Set `RISE_CONFIG.enquiryApiUrl` to the deployed `POST /api/v1/enquiries` URL in `config.js`. The public site keeps a non-sending email/WhatsApp draft fallback when no endpoint is configured. The endpoint should return `{ reference: "RISE-..." }`; the page then shows that reference. Do not add database credentials or provider secrets to browser files.

The local admin prototype intentionally does not seed fabricated profiles or admissions. To clear its sample workspace, use the Settings view's clear-data control (when added) or remove localStorage key `rise.admin.prototype.v1` in the browser's developer tools.


## Manual payment collection boundary

`schema.sql` adds monthly fee rates, consolidated invoices and item snapshots, payment submissions, private proof metadata, append-only verification decisions, and receipt records. It deliberately includes no gateway state. Bank account values should be encrypted by the service before being stored in `payment_settings.account_number_ciphertext`; decrypt only in an authorised response that needs to show parent payment instructions. QR images and proofs belong in a private bucket. The Phase 4 RLS section scopes invoices, items, payments, proofs, and receipts to the parent; settings, fee rates, and verification details remain admin-only. Parent proof inserts are constrained to pending, unverified rows. Audit, assignment-history, and payment-verification rows have append-only triggers.

Required API contract and parent/admin screen behavior are documented in the root README. Parent routes must derive `parent_id` from the authenticated session and filter invoices, payments, proofs and receipts by that parent. Admin routes must check an admin role on every request. Never use a public object URL. The service may return short-lived signed preview/download URLs only after checking the viewer's access.

Implement invoice generation and all approval/rejection changes transactionally. Lock the invoice row before evaluating remaining balance. On approval, compare the independently verified bank/UPI amount with the remaining amount, set `payments.amount_verified`, `verified_by`, `verified_at`, update `invoices.paid_amount` and status, add `payment_verifications`, create a receipt record, and append an `audit_events` row in the same transaction. Rejecting a proof must record a parent-facing reason and not change the invoice balance. Add an idempotency key for proof submissions and approval requests; deduplicate transaction references. Never trust client MIME, invoice ownership, amount, admin ID, or status.

Use RLS as a defence-in-depth layer with the authenticated JWT-aware database role; privileged writes and private storage access should still go through trusted server handlers. The Phase 4 migration includes parent/admin payment record policies, but storage policies must be configured in the selected private object store. No credentials or storage policy are supplied in this static project, so live payment settings and actions remain unavailable until the API, auth, database, private storage, and notification services are configured.

## Phase 4 teacher portal and class scheduling

`backend/migrations/004_teacher_portal_scheduling.sql` is the additive migration for an existing installation; `backend/schema.sql` also contains the same Phase 4 definitions for fresh schema setup. Apply the migration once after the current core schema and take a backup first. It does not drop or rewrite existing class records. The existing `teacher_availability` and `class_sessions` tables are extended instead of replaced.

Set the browser-safe `RISE_CONFIG.platformApiBaseUrl` in `config.js` to the same-origin platform API root. Keep it empty until deployment. Do not put database, signing, object-storage, email-provider, or WhatsApp-provider secrets in this file. The teacher UI expects:

- `POST /auth/login`, `POST /auth/logout`, `GET /teacher/session`.
- `GET /teacher/dashboard`, `/teacher/students`, `/teacher/subjects`, `/teacher/profile`, `/teacher/earnings`.
- `GET /teacher/classes?view=weekly|daily|history|all|attendance|reportable&date=YYYY-MM-DD`.
- `GET/PUT /teacher/availability`; `POST /teacher/unavailability`.
- `PATCH /teacher/classes/:id/meet-link`, `PUT /teacher/classes/:id/attendance`, `GET/POST /teacher/lesson-reports`.

The parent portal uses `GET /parent/classes?view=weekly|daily|history&date=...` and `GET /parent/progress-reports`. It must derive the parent identity from the authenticated server session and return only that parent’s children. Return a Meet URL only for a class the parent may view. Lesson reports must be approved and explicitly shared before the parent route returns them.

The admin class-operations screen expects `GET /admin/session`, `GET /admin/class-operations`, `GET /admin/assignments?status=active`, `POST /admin/classes`, `PATCH /admin/classes/:id`, `POST /admin/lesson-reports/:id/review`, and `PUT /admin/classes/:id/attendance`. The class API must support audited rescheduling, cancellation, administrative overrides with a required reason, Meet-link edits, and recurrence expansion. A cancellation/reschedule event should be committed with notification-outbox records in the same transaction. The UI reports a save/queue result only after the API confirms it; a worker should report delivery separately.

### Scheduling and Meet invariants

Parse local `datetime-local` values using the explicit `Asia/Kolkata` timezone at the API boundary. Do not depend on a server’s local timezone. Validate start before end, a 15-minute to 4-hour duration, active teacher assignment, teacher availability, availability breaks, temporary unavailability, and conflicts with classes, demos, and recurring slots inside a transaction. `class_sessions` has exclusion constraints for teacher and student overlaps. These constraints do not alone cover demo rows or teacher availability; take advisory/row locks and check all relevant records before committing. Expanding a recurring weekly schedule must check every generated occurrence over the requested horizon and preserve per-occurrence cancellation/reschedule history.

Teachers create Meet links with their own Google account and paste them into the portal. Validate parsed URLs server-side: HTTPS and exact host `meet.google.com`. No link is generated by RISE. Keep Google Calendar API/OAuth integration as a future server-side adapter; no Google credentials are configured now. Never place Meet URLs in public HTML, public API responses, analytics, or notifications sent to an unrelated account.

### Role and RLS boundary

The migration enables RLS on student/assignment scope, teacher availability, recurring schedules, class sessions, attendance, reports, class notifications, compensation, payouts, and payment records. Policies expect `request.jwt.claim.sub` to equal `users.id`; this is compatible with a trusted JWT-aware gateway such as Supabase. If a custom API uses another identity mechanism, adapt the helper functions and policies before deployment. The API must still enforce each route’s role and column-level permissions: RLS does not by itself stop an authorised teacher from changing a column they should not edit. Only the admin can write assignment, compensation, payout, invoice, verification, and class override fields. Teachers can read only active assigned students/classes and create/update their own attendance and reports. Parents see only their own children’s class links, invoices, proofs, and approved/shared reports. Grant only the necessary table/column privileges to the application roles; do not use a service-role key in browser code. Parent payment options must come from an authenticated server projection that omits encrypted bank values and private storage keys.

`class_notifications` is a queue record, not proof of delivery. Configure an email service and worker before claiming notifications were sent. WhatsApp remains optional. Earnings are read-only to teachers and must be calculated server-side from RISE-configured effective compensation and completed sessions; payout status is manually updated by authorised administrators, with no automatic payout integration.

### Deployment configuration still required

- Same-origin API base in `config.js` (`platformApiBaseUrl`).
- Backend-only PostgreSQL connection secret (for example `RISE_DATABASE_URL`) and migration runner.
- Secure cookie/session or trusted JWT provider, CSRF token issuance/validation, password reset, MFA for admin, and rate limiting.
- Private object storage only if teacher photos or report attachments are later added.
- Email provider credentials and worker configuration if email class notifications are enabled (for example `RISE_EMAIL_*`).
- No Google OAuth/Calendar credentials are needed for the manual Meet-link flow.

These are deployment requirements, not variables consumed by this static repository. Store them in the server’s secret manager, never in `config.js` or other browser assets.

This repository contains static interfaces and contracts, not the auth service or API implementation. Sign-in, scheduling, RLS, notifications, attendance, reports, and earnings cannot be validated against real accounts until that service and database are deployed.
