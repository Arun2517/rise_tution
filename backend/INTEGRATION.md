# RISE API and integration boundary

## Current status

This repository is static HTML/CSS/JavaScript. It has no deployed database, Supabase project, authentication integration or application API. `config.js` keeps `platformApiBaseUrl`, `paymentApiBaseUrl`, and `enquiryApiUrl` blank. Portal code describes requests; it does not make those endpoints exist.

The canonical proposed database sequence is now `supabase/migrations/001_core_schema.sql` through `005_subject_scope.sql`. Migration 005 adds subject grade/syllabus scope, curriculum notes, and teacher subject/class eligibility. Read `supabase/README.md`, `MIGRATION-PLAN.md`, `SCHEMA-DICTIONARY.md`, and `SECURITY-REVIEW.md` before applying any SQL. `backend/schema.sql` and `backend/migrations/004_teacher_portal_scheduling.sql` are legacy references only and must not be applied alongside the canonical migrations.

## Future API surface anticipated by the frontend

These are contracts to implement later, not live endpoints:

- Public enquiry: `POST /api/v1/enquiries`; validate/rate-limit fields and return a server-generated reference.
- Admin operations: authenticated admin-only teacher/student/enquiry/assignment/demo CRUD and admission transitions; class operations include `GET /admin/class-operations`, assignment lookup, schedule create/update/cancel, attendance correction and lesson report review.
- Teacher portal: `/teacher/session`, dashboard, assigned students/subjects/classes, availability, unavailability, attendance, lesson reports, profile and read-only earnings. Resolve teacher identity from the Supabase Auth session and role table, never from a submitted teacher ID.
- Parent portal: `/parent/session`, own-child invoices/payments, safe payment options, parent timetable and approved/shared progress reports. Resolve parent and children server-side.
- Manual payments: payment settings, fee rates, monthly invoice generation, parent proof submission, admin proof review/decision, financial reports and receipt download as documented in the main README. A screenshot submission never marks an invoice paid.

Future functions must check authenticated role/ownership on every request. Scheduling, invoice generation and payment approval need transaction-level validation. Private storage access requires server-issued signed URLs after an ownership check. Email delivery requires a configured provider and worker; queued rows are not sent-message confirmation.

## Supabase identity and privilege requirements

The migrations map `public.users.id` to `auth.users.id`; they do not create or store passwords. Future auth work must provision an application profile and controlled role mapping. Use Supabase Auth session claims, MFA for administrators, secure session handling, CSRF/origin protections where cookie-based requests apply, rate limits and audit attribution.

The migration foundation enables RLS but intentionally revokes direct table privileges from `anon` and `authenticated`. Do not remove those revokes wholesale. Define specific grants/RPCs only when an endpoint has a reviewed read/write-column model. Supabase `service_role` bypasses RLS and must never be sent to the browser; server functions using it must validate the user session and role before privileged writes.

Supabase Storage is not configured by these SQL files. Payment proof, receipt, QR and teacher media buckets must be private. Validate content signatures and size server-side; do not rely on browser MIME or client-side checks.

## Operational boundary

No environment variables, keys, URLs, project references, migration execution, or external provider settings are present. Do not put service-role keys, database passwords, signing secrets or storage secrets into `config.js`. Migration and RLS behavior remains unverified until a disposable local Supabase instance and synthetic role tests are run.
