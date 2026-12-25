# Schema dictionary

Canonical definitions are in `migrations/001`–`005`. This document describes the proposed schema, not a verified live database. Existing legacy names are called out where useful.

## Identity and RISE profiles — migration 001

| Table | Purpose and key relationships |
|---|---|
| `roles` | Controlled role catalogue (`admin`, `teacher`, `parent`). |
| `users` | RISE application profile. `id` is the same UUID as `auth.users.id`; email and phone are profile fields. No password/hash/token is stored here. |
| `user_roles` | Many-to-many profile/role mapping. `granted_by` and `granted_at` support role attribution. Admin role writes must be a trusted operation. |
| `parents` | Guardian profile; optional `user_id` links to a Supabase Auth profile. One parent may have many students. |
| `teachers` | Teacher profile and approval state; optional `user_id` supports an admin-entered profile awaiting account provisioning. |
| `teacher_qualifications` | Private qualification rows linked to one teacher. |

## Curriculum, admissions and scheduling base — migration 002

| Table | Purpose and relationships |
|---|---|
| `subjects` | Subject catalogue. |
| `class_levels` | Student class catalogue. |
| `syllabuses` | Board/curriculum catalogue. |
| `teacher_subjects` | Teacher-to-subject many-to-many eligibility. |
| `teacher_class_levels` | Teacher-to-class-level many-to-many eligibility. |
| `teacher_syllabuses` | Teacher-to-syllabus many-to-many eligibility. |
| `students` | Student profile; references parent, class level and optional syllabus. `(id,parent_id)` is unique for parent-consistent composite FKs. |
| `enquiries` | Public enquiry/admissions record; may link to a parent and admitted student. `reference_code` is unique. |
| `enquiry_subjects` | Enquiry-to-subject many-to-many. |
| `student_subject_enrolments` | Subject enrolment lifecycle for a student. |
| `teacher_availability` | Weekly local-time availability window, teacher, weekday, validity dates, timezone and active flag. Current schema does not prevent overlapping windows. |
| `teacher_assignments` | Student + subject + teacher and recurring slot, with assignment/end actor and times. Partial unique index allows one active teacher for a student/subject. Exclusion constraints reject overlapping recurring slots for a teacher or student. |
| `assignment_history` | Append-only assignment lifecycle history with actor and reason. |
| `demo_bookings` | Enquiry/student, subject, teacher, start/end, timezone and demo status. Exclusion constraints cover confirmed demo overlap within the demo table. |
| `class_sessions` | One class occurrence tied to an assignment, student, subject and teacher; UTC instants plus timezone and status. Exclusion constraints prevent overlap with other scheduled/rescheduled session rows for the same teacher/student. Migration 004 adds duration, recurrence link and Meet URL. |
| `lesson_notes` | Teacher notes tied to a session, student and subject. |
| `student_progress_notes` | Teacher summary, optionally shared with parent by timestamp. Migration 004 adds the more structured reviewable `lesson_reports`. |
| `notification_outbox` | Email/WhatsApp delivery queue metadata and provider attempt state. It does not send messages itself. |
| `audit_events` | Append-only audit event envelope: actor, action, entity, metadata and time. Legacy request name “audit_logs” maps here. |

## Manual payments — migration 003

| Table | Purpose and relationships |
|---|---|
| `payment_settings` | Singleton manual bank/UPI configuration, encrypted bank account ciphertext, private QR object key and partial-payment flag. Admin-only RLS. |
| `tuition_fee_rates` | Effective-dated subject/class monthly prices in INR. Overlapping effective windows require backend validation. |
| `invoices` | One student/month consolidated invoice, parent, subtotal, discount, generated payable, paid amount, generated balance and status. Student and parent composite FK prevents mismatched ownership. |
| `invoice_items` | Subject/assignment snapshot and quantity/unit amount. Generated line amount. Invoice totals must be reconciled transactionally with item sums. |
| `payments` | One parent claim per manual rail with claimed/verified amounts, transaction reference, date and status. Unique index deduplicates `(payment_method, lower(transaction_reference))`. |
| `payment_proofs` | Private storage bucket/object metadata, filename, verified MIME metadata, size, SHA-256 and uploader parent. The row does not store file bytes or create storage policies. |
| `payment_verifications` | Admin decision, verified amount, internal note/rejection reason and actor/time. Append-only trigger. Parent must receive a sanitized response, not internal notes. |
| `payment_receipts` | Receipt number, linked payment/invoice/student/parent, verified amount, balance and private PDF key. PDF generation is not included. |

## Teacher portal and operations — migration 004

| Table | Purpose and relationships |
|---|---|
| `teacher_availability_breaks` | Break periods inside a weekly availability row. Cross-row containment/overlap checks are API responsibilities. |
| `teacher_unavailability` | Dated teacher leave/unavailable interval and reason. Existing classes are not automatically changed. |
| `recurring_schedules` | Weekly schedule rule linked to one assignment, teacher, student and subject. Occurrence generation/history is service logic. |
| `class_attendance` | One attendance record per class session, status, marker/time and remarks. Composite FK ties student/teacher to session. |
| `lesson_reports` | One report per class session: topic, homework, participation, understanding, strengths, improvement areas, teacher remarks and admin review/share status. |
| `class_notifications` | Class-specific notification queue event for scheduled/rescheduled/cancelled/Meet-link/reminder events. Provider delivery needs a worker. |
| `teacher_compensation` | Effective-dated admin-configured per-class/month/hour compensation model and amount. |
| `teacher_payouts` | Manual monthly teacher payout amount/status; not an automatic payment record. |

## Subject scope — migration 005

| Table / fields | Purpose and relationships |
|---|---|
| `subjects.category`, `subjects.curriculum_notes` | Optional admin-maintained subject grouping and curriculum guidance. These fields do not confirm teacher staffing. |
| `subject_class_levels` | Grades/classes in which a subject may be offered. |
| `subject_syllabuses` | Syllabuses for a subject with optional syllabus-specific curriculum notes. |
| `teacher_subject_class_levels` | Teacher eligibility intersection; rows require an existing teacher-subject and teacher-class mapping. Teacher syllabus eligibility remains in `teacher_syllabuses`. |

## Types and helper objects

Enums: `account_status`, `teacher_status`, `student_status`, `programme_type`, `enquiry_status`, `assignment_status`, `demo_status`, `class_status`, `notification_status`, `invoice_status`, `payment_method`, `manual_payment_status`, `payment_decision`, `attendance_status`, `lesson_report_status`, `class_notification_event`.

Security helpers: `rise_is_admin`, `rise_teacher_id`, `rise_parent_id`, `rise_teacher_has_student`, `rise_teacher_has_subject`, `rise_parent_owns_student`, `rise_parent_owns_invoice`, `rise_parent_owns_payment`, and `rise_parent_owns_class_session`. They derive identity from Supabase `auth.uid()` and are not a substitute for endpoint authorization.

Triggers: append-only rejection trigger on `assignment_history`, `audit_events`, and `payment_verifications`. It does not automatically record other data changes.

Extension: `btree_gist` for equality-plus-range exclusion constraints. Email uses `TEXT` with case-insensitive indexes. UUID generation uses PostgreSQL `gen_random_uuid()`.

## Cross-table relationships and integrity notes

- `auth.users` 1:1 `public.users`; `public.users` N:M `roles` via `user_roles`.
- Parent 1:N students; student N:M subjects via enrolment; teacher N:M subject/class/syllabus eligibility.
- Student + subject may have at most one active teacher assignment; assignment history is separate and append-only.
- Class session and recurring rule identify the same assignment, teacher, student and subject. Session rows carry the Meet URL; RLS gates row access.
- Invoice is consolidated per student/month; each payment is associated with the invoice’s parent. Multiple proof/verification events are separate from invoice paid balance.
- Parent status/history reads are scoped by RLS. File authorization remains a Supabase Storage policy/server responsibility.
