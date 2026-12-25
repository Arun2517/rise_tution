# RISE API and integration boundary

## Current status

This repository is static HTML/CSS/JavaScript. The existing static portal now includes Supabase Auth client calls and a database RPC integration. It remains inactive until the development migrations are deployed and accounts are provisioned; no custom server or service-role API is deployed. `config.js` keeps `platformApiBaseUrl`, `paymentApiBaseUrl`, and `enquiryApiUrl` blank. Portal code describes requests; it does not make those endpoints exist.

The canonical database sequence is `supabase/migrations/001_core_schema.sql` through `008_pilot_operations.sql`. Migration 006 adds structured student admission details, flexible time zones, demo follow-up and INR quotations; migration 007 prepares private storage buckets and scoped object policies. Read `supabase/HOSTED-SETUP.md`, `supabase/README.md`, `MIGRATION-PLAN.md`, `SCHEMA-DICTIONARY.md`, and `SECURITY-REVIEW.md` before applying any SQL. `backend/schema.sql` and `backend/migrations/004_teacher_portal_scheduling.sql` are legacy references only and must not be applied alongside the canonical migrations.

## Future API surface anticipated by the frontend

The legacy REST endpoints below remain future work. Current pilot portals use the RPC contracts documented in `supabase/PILOT-BACKEND.md`:

- Public enquiry: `POST /api/v1/enquiries`; validate/rate-limit fields and return a server-generated reference.
- Admin operations: authenticated admin-only teacher/student/enquiry/assignment/demo CRUD and admission transitions; class operations include `GET /admin/class-operations`, assignment lookup, schedule create/update/cancel, attendance correction and lesson report review.
- Teacher portal: `/teacher/session`, dashboard, assigned students/subjects/classes, availability, unavailability, attendance, lesson reports, profile and read-only earnings. Resolve teacher identity from the Supabase Auth session and role table, never from a submitted teacher ID.
- Parent portal: `/parent/session`, own-child invoices/payments, safe payment options, parent timetable and approved/shared progress reports. Resolve parent and children server-side.
- Manual payments: payment settings, fee rates, monthly invoice generation, parent proof submission, admin proof review/decision, financial reports and receipt download as documented in the main README. A screenshot submission never marks an invoice paid.

Future functions must check authenticated role/ownership on every request. Scheduling, invoice generation and payment approval need transaction-level validation. Private storage access requires server-issued signed URLs after an ownership check. Email delivery requires a configured provider and worker; queued rows are not sent-message confirmation.

## Supabase identity and privilege requirements

The migrations map `public.users.id` to `auth.users.id`; they do not create or store passwords. Future auth work must provision an application profile and controlled role mapping. Use Supabase Auth session claims, MFA for administrators, secure session handling, CSRF/origin protections where cookie-based requests apply, rate limits and audit attribution.

The migration foundation enables RLS but intentionally revokes direct table privileges from `anon` and `authenticated`. Do not remove those revokes wholesale. Define specific grants/RPCs only when an endpoint has a reviewed read/write-column model. Supabase `service_role` bypasses RLS and must never be sent to the browser; server functions using it must validate the user session and role before privileged writes.

Migration 007 configures private payment proof, receipt, payment settings and teacher media buckets with scoped object policies. These policies are not runtime-tested. Validate content signatures and size server-side; do not rely on browser MIME or client-side checks.

## Operational boundary

The static site build accepts only `SUPABASE_URL` and `SUPABASE_ANON_KEY` (publishable or legacy anon) from a local environment file. It intentionally places those public values into generated browser configuration and rejects known secret/service-role formats. Do not put service-role keys, database passwords, signing secrets or storage secrets into `config.js`. No credentials are committed; the local `.env` is Git-ignored. Migration and RLS behavior remains unverified until a disposable local Supabase instance and synthetic role tests are run.

The local Auth config disables public signup. Hosted signup must be disabled separately. No custom server, invitation endpoint, or server-side session middleware is deployed. Portal route checks are a navigation aid; database RPC checks enforce authorization. Parent/teacher accounts are provisioned in Supabase Dashboard and linked by an active admin. The pilot RPC layer does not include payment verification, proof upload, receipt issuance, or notification delivery.
