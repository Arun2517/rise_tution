# RISE Online Tuition

The public site is a responsive static HTML/CSS/JavaScript frontend. It includes the RISE AI Future programme and a parent enquiry form. The separate `/admin/` route is a local interaction prototype for admissions and one-to-one tuition operations.

## Run locally

From the project root:

```sh
python3 -m http.server 8000
```

Open `http://localhost:8000` for the public site and `http://localhost:8000/admin/` for the admin prototype.

## Admin prototype boundary

The admin interface stores prototype records in this browser's `localStorage` under `rise.admin.prototype.v1`. It has no authentication or backend and is not safe for real teacher, parent, or student information. The dashboard starts empty; it does not seed fabricated people or records.

## Contact and enquiry integration

`config.js` accepts verified WhatsApp and email contact details, plus an optional `enquiryApiUrl`. Leave `enquiryApiUrl` empty until a same-origin backend is deployed. With an endpoint configured, the public form POSTs parent, student, programme, multi-subject, syllabus, preferred timing, and learning-requirement data as JSON. The endpoint must validate and return a server-created `{ "reference": "RISE-..." }`. Without an endpoint, the site opens a configured email or WhatsApp draft, or clearly says nothing was registered when no contact channel is configured.

## Backend foundation

`backend/schema.sql` defines a PostgreSQL relational starting point for roles, parent and teacher profiles, qualifications, subjects, classes, syllabuses, enquiries, admissions, availability, subject-specific assignments, demos, class sessions, lesson/progress notes, notifications, and audit history. `backend/INTEGRATION.md` documents the API boundary, security requirements, matching rules, and scheduling constraints.

A production deployment still needs a backend service, managed database, migrations, authentication/authorisation, protected photo storage, notification provider, backups, monitoring, and security/privacy review. Do not put database credentials or communication-provider secrets in browser files.


## Manual tuition payments (Phase 3)

The project now includes a parent payment interface at `/parent/` and payment views in `/admin/`. These are frontend integration points only until an authenticated server API and PostgreSQL database are deployed. Leave `paymentApiBaseUrl` blank in `config.js` in this repository state. The pages then show setup notices and do not load or persist payment records, bank details, or QR images. No payment credential or sample QR is supplied.

When configured, the browser expects same-origin, cookie-authenticated endpoints under the configured base. The API must provide:

- `GET /parent/session`, `GET /parent/invoices`, `GET /parent/payment-options`, and `GET /parent/payments`.
- `POST /parent/invoices/:invoiceId/payments` as multipart form data (`paymentMethod`, `amountPaid`, `transactionReference`, `paymentDate`, `remarks`, and `proof`). Only a parent-authenticated, invoice-owned request may create a pending proof. The response must not mark the invoice paid.
- `GET /admin/session`, `GET/PUT /admin/payment-settings`, `GET /admin/invoices`, `POST /admin/invoices/generate`, `GET/POST /admin/fee-rates`, `GET /admin/fee-rate-options`, `GET /admin/payment-proofs`, `GET /admin/payments/:id`, `POST /admin/payments/:id/verify`, and `GET /admin/financial-reports?month=YYYY-MM`.
- Admin verification uses `{decision:"approved", verifiedAmount, internalNote}` or `{decision:"rejected", rejectionReason, internalNote}`. An approval transaction must validate remaining balance, mark only the verified amount as paid, update invoice status/balance, append an immutable verification and audit event, and issue a receipt. A rejection leaves the invoice unpaid/partially paid and makes corrected proof eligible for resubmission.

The database structure is in `backend/schema.sql`. Encrypt bank account numbers server-side before storing them in `payment_settings.account_number_ciphertext`. Store QR images, payment proofs, and receipt PDFs in private object storage. Validate file signatures (not just browser MIME), type and 10 MB size server-side; use non-guessable object keys, malware scanning where available, and short-lived authorised preview/download URLs. Parents may access only their own children’s invoices, proofs and receipts; admins require an authorised admin role. Do not expose storage URLs publicly. Enable CSRF protection for cookie sessions, rate limits and audit events.

Invoice generation must snapshot effective subject/class fee rates and applicable discounts. Compute balance and status on the server in a database transaction. A parent’s claimed amount is not collected revenue; reports count approved verified amounts only. Partial payments, if enabled by an administrator, each require their own proof and approval. Never accept a client-supplied paid status or verified amount as authoritative. Notification delivery after approval/rejection requires a configured server-side email/WhatsApp integration; no notification provider is configured here.

This repository has no authentication provider, API implementation, database connection, private file store, bank account details, or UPI QR image. Payment flows therefore cannot be used for real collections yet. The prior admin admissions prototype still uses browser storage for its non-payment sample workspace; the new payment subsystem does not use browser storage.

## Teacher portal and class scheduling (Phase 4)

A separate responsive teacher workspace is available at `/teacher/`. The teacher portal, parent timetable/progress view, and admin class-operations view use `RISE_CONFIG.platformApiBaseUrl`. Leave it empty until the secure same-origin platform API is deployed. The teacher sign-in page then remains gated and no real records are stored in browser storage.

For an existing database, apply `backend/migrations/004_teacher_portal_scheduling.sql` once after reviewing it and backing up the database. For a fresh install, `backend/schema.sql` includes the Phase 4 additions. The migration extends current availability and class-session tables and adds unavailability, recurring schedules, attendance, lesson reports, notification queue entries, compensation and payout records, plus RLS policies. Read `backend/INTEGRATION.md` for the expected route contracts, timezone/conflict rules, RLS identity assumptions and deployment requirements.

Teachers add Google Meet links manually. The portal accepts only HTTPS URLs on the exact `meet.google.com` host; RISE does not create meetings automatically. Parent timetable links and approved progress reports require authenticated parent-scoped API responses. Email notifications require a configured provider and worker. Earnings and payout records require admin-configured compensation; payout is not automated.

**Required setup:** configure `platformApiBaseUrl`, deploy the API/auth service, apply the PostgreSQL migration, configure cookie/JWT and CSRF controls, and deploy email only if notifications should be sent. No backend credentials, teacher login service, Google Calendar credentials, database connection, or email provider are included here.
