-- LEGACY REFERENCE ONLY — NOT CANONICAL AND NOT FOR NEW DEPLOYMENTS.
-- Canonical Supabase migration sequence: supabase/migrations/001 through 004.
-- This consolidated file is retained for historical comparison until the new
-- sequence receives runtime verification; do not apply it alongside those migrations.
-- Original project SQL (PostgreSQL 15+).
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE EXTENSION IF NOT EXISTS citext;

CREATE TYPE account_status AS ENUM ('active', 'disabled');
CREATE TYPE teacher_status AS ENUM ('pending_approval', 'approved', 'inactive');
CREATE TYPE student_status AS ENUM ('pending', 'active', 'paused', 'withdrawn');
CREATE TYPE programme_type AS ENUM ('school_tuition', 'ai_future', 'both');
CREATE TYPE enquiry_status AS ENUM ('new', 'contacted', 'demo_scheduled', 'demo_completed', 'awaiting_confirmation', 'admitted', 'rejected');
CREATE TYPE assignment_status AS ENUM ('active', 'ended');
CREATE TYPE demo_status AS ENUM ('requested', 'confirmed', 'completed', 'cancelled', 'rescheduled');
CREATE TYPE class_status AS ENUM ('scheduled', 'completed', 'cancelled', 'rescheduled');
CREATE TYPE notification_status AS ENUM ('queued', 'sent', 'failed', 'cancelled');

CREATE TABLE roles (
  id SMALLSERIAL PRIMARY KEY,
  role_key TEXT NOT NULL UNIQUE CHECK (role_key IN ('admin', 'teacher', 'parent')),
  display_name TEXT NOT NULL
);
INSERT INTO roles (role_key, display_name) VALUES ('admin','Administrator'),('teacher','Teacher'),('parent','Parent / guardian');

CREATE TABLE users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  email CITEXT NOT NULL UNIQUE,
  phone_e164 TEXT,
  password_hash TEXT NOT NULL,
  status account_status NOT NULL DEFAULT 'active',
  email_verified_at TIMESTAMPTZ,
  last_login_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
-- citext provides case-insensitive email uniqueness.

CREATE TABLE user_roles (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  role_id SMALLINT NOT NULL REFERENCES roles(id),
  granted_by UUID REFERENCES users(id),
  granted_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, role_id)
);

CREATE TABLE parents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID UNIQUE REFERENCES users(id),
  full_name TEXT NOT NULL,
  phone_e164 TEXT NOT NULL,
  email CITEXT,
  communication_preferences JSONB NOT NULL DEFAULT '{"email":true,"whatsapp":false}',
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE teachers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES users(id),
  full_name TEXT NOT NULL,
  qualifications_summary TEXT NOT NULL DEFAULT '',
  experience_years NUMERIC(4,1) NOT NULL DEFAULT 0 CHECK (experience_years >= 0),
  profile_photo_object_key TEXT,
  status teacher_status NOT NULL DEFAULT 'pending_approval',
  approved_by UUID REFERENCES users(id),
  approved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((status <> 'approved') OR (approved_by IS NOT NULL AND approved_at IS NOT NULL))
);

CREATE TABLE teacher_qualifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES teachers(id) ON DELETE CASCADE,
  qualification TEXT NOT NULL,
  institution TEXT,
  awarded_year SMALLINT CHECK (awarded_year IS NULL OR awarded_year BETWEEN 1950 AND 2100),
  sort_order SMALLINT NOT NULL DEFAULT 0
);

CREATE TABLE subjects (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  active BOOLEAN NOT NULL DEFAULT true
);
CREATE TABLE class_levels (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  grade_number SMALLINT,
  active BOOLEAN NOT NULL DEFAULT true
);
CREATE TABLE syllabuses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  active BOOLEAN NOT NULL DEFAULT true,
  availability_note TEXT
);
CREATE TABLE teacher_subjects (
  teacher_id UUID NOT NULL REFERENCES teachers(id) ON DELETE CASCADE,
  subject_id UUID NOT NULL REFERENCES subjects(id),
  PRIMARY KEY (teacher_id, subject_id)
);
CREATE TABLE teacher_class_levels (
  teacher_id UUID NOT NULL REFERENCES teachers(id) ON DELETE CASCADE,
  class_level_id UUID NOT NULL REFERENCES class_levels(id),
  PRIMARY KEY (teacher_id, class_level_id)
);
CREATE TABLE teacher_syllabuses (
  teacher_id UUID NOT NULL REFERENCES teachers(id) ON DELETE CASCADE,
  syllabus_id UUID NOT NULL REFERENCES syllabuses(id),
  PRIMARY KEY (teacher_id, syllabus_id)
);

CREATE TABLE teacher_availability (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES teachers(id) ON DELETE CASCADE,
  weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 0 AND 6), -- ISO: Monday=0 in API contract
  starts_at_local TIME NOT NULL,
  ends_at_local TIME NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  valid_from DATE,
  valid_until DATE,
  active BOOLEAN NOT NULL DEFAULT true,
  CHECK (starts_at_local < ends_at_local),
  CHECK (valid_until IS NULL OR valid_from IS NULL OR valid_until >= valid_from)
);
CREATE INDEX teacher_availability_lookup ON teacher_availability (teacher_id, weekday, active);

CREATE TABLE students (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id UUID NOT NULL REFERENCES parents(id),
  full_name TEXT NOT NULL,
  class_level_id UUID NOT NULL REFERENCES class_levels(id),
  syllabus_id UUID REFERENCES syllabuses(id),
  programme programme_type NOT NULL DEFAULT 'school_tuition',
  status student_status NOT NULL DEFAULT 'pending',
  learning_requirements TEXT NOT NULL DEFAULT '',
  preferred_timings TEXT NOT NULL DEFAULT '',
  admitted_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE students ADD CONSTRAINT students_id_parent_unique UNIQUE (id, parent_id);
CREATE INDEX students_parent_idx ON students(parent_id);

CREATE TABLE enquiries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reference_code TEXT NOT NULL UNIQUE,
  parent_id UUID REFERENCES parents(id),
  parent_name TEXT NOT NULL,
  parent_phone_e164 TEXT NOT NULL,
  parent_email CITEXT,
  student_name TEXT NOT NULL,
  class_level_id UUID NOT NULL REFERENCES class_levels(id),
  syllabus_id UUID REFERENCES syllabuses(id),
  programme programme_type NOT NULL DEFAULT 'school_tuition',
  preferred_timings TEXT NOT NULL DEFAULT '',
  learning_requirements TEXT NOT NULL DEFAULT '',
  status enquiry_status NOT NULL DEFAULT 'new',
  source TEXT NOT NULL DEFAULT 'website',
  assigned_admin_id UUID REFERENCES users(id),
  admitted_student_id UUID UNIQUE REFERENCES students(id),
  contacted_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX enquiries_status_created_idx ON enquiries(status, created_at DESC);
CREATE TABLE enquiry_subjects (
  enquiry_id UUID NOT NULL REFERENCES enquiries(id) ON DELETE CASCADE,
  subject_id UUID NOT NULL REFERENCES subjects(id),
  PRIMARY KEY (enquiry_id, subject_id)
);

CREATE TABLE student_subject_enrolments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES students(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','ended')),
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ended_at TIMESTAMPTZ,
  UNIQUE (student_id, subject_id),
  CHECK ((status = 'ended') = (ended_at IS NOT NULL))
);

CREATE TABLE teacher_assignments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES students(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  status assignment_status NOT NULL DEFAULT 'active',
  weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  starts_at_local TIME NOT NULL,
  ends_at_local TIME NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  assigned_by UUID NOT NULL REFERENCES users(id),
  assigned_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ended_by UUID REFERENCES users(id),
  ended_at TIMESTAMPTZ,
  ended_reason TEXT,
  CHECK (starts_at_local < ends_at_local),
  CHECK ((status = 'ended') = (ended_at IS NOT NULL))
);
-- Exactly one active teacher per student and subject.
CREATE UNIQUE INDEX one_active_teacher_per_student_subject
  ON teacher_assignments(student_id, subject_id) WHERE status = 'active';
-- Recurring slot conflict prevention for both teachers and students.
ALTER TABLE teacher_assignments ADD CONSTRAINT assignment_teacher_slot_exclusion
  EXCLUDE USING gist (teacher_id WITH =, weekday WITH =,
    int4range((extract(epoch FROM starts_at_local) / 60)::integer, (extract(epoch FROM ends_at_local) / 60)::integer, '[)') WITH &&)
  WHERE (status = 'active');
ALTER TABLE teacher_assignments ADD CONSTRAINT assignment_student_slot_exclusion
  EXCLUDE USING gist (student_id WITH =, weekday WITH =,
    int4range((extract(epoch FROM starts_at_local) / 60)::integer, (extract(epoch FROM ends_at_local) / 60)::integer, '[)') WITH &&)
  WHERE (status = 'active');
CREATE INDEX assignments_teacher_status_idx ON teacher_assignments(teacher_id, status);
CREATE INDEX assignments_student_status_idx ON teacher_assignments(student_id, status);

CREATE TABLE assignment_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES teacher_assignments(id),
  student_id UUID NOT NULL REFERENCES students(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  event_type TEXT NOT NULL CHECK (event_type IN ('assigned','ended','reassigned')),
  reason TEXT NOT NULL DEFAULT '',
  actor_user_id UUID NOT NULL REFERENCES users(id),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX assignment_history_student_idx ON assignment_history(student_id, occurred_at DESC);

CREATE TABLE demo_bookings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  enquiry_id UUID REFERENCES enquiries(id),
  student_id UUID REFERENCES students(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  status demo_status NOT NULL DEFAULT 'requested',
  requested_by_parent_id UUID REFERENCES parents(id),
  confirmed_by UUID REFERENCES users(id),
  cancellation_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (starts_at < ends_at),
  CHECK (enquiry_id IS NOT NULL OR student_id IS NOT NULL)
);
ALTER TABLE demo_bookings ADD CONSTRAINT demo_teacher_no_overlap
  EXCLUDE USING gist (teacher_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status = 'confirmed');
ALTER TABLE demo_bookings ADD CONSTRAINT demo_student_no_overlap
  EXCLUDE USING gist (student_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status = 'confirmed' AND student_id IS NOT NULL);
CREATE INDEX demos_status_start_idx ON demo_bookings(status, starts_at);

CREATE TABLE class_sessions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES teacher_assignments(id),
  student_id UUID NOT NULL REFERENCES students(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  recurrence_rule TEXT, -- RFC 5545 RRULE; expanded occurrences are checked by the scheduler.
  status class_status NOT NULL DEFAULT 'scheduled',
  created_by UUID NOT NULL REFERENCES users(id),
  updated_by UUID REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (starts_at < ends_at)
);
ALTER TABLE class_sessions ADD CONSTRAINT session_teacher_no_overlap
  EXCLUDE USING gist (teacher_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status IN ('scheduled','rescheduled'));
ALTER TABLE class_sessions ADD CONSTRAINT session_student_no_overlap
  EXCLUDE USING gist (student_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status IN ('scheduled','rescheduled'));
CREATE INDEX sessions_teacher_start_idx ON class_sessions(teacher_id, starts_at);
CREATE INDEX sessions_student_start_idx ON class_sessions(student_id, starts_at);

CREATE TABLE lesson_notes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id UUID NOT NULL REFERENCES class_sessions(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  student_id UUID NOT NULL REFERENCES students(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  note TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE student_progress_notes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES students(id),
  subject_id UUID REFERENCES subjects(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  summary TEXT NOT NULL,
  shared_with_parent_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE notification_outbox (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_user_id UUID REFERENCES users(id),
  recipient_contact TEXT NOT NULL,
  channel TEXT NOT NULL CHECK (channel IN ('email','whatsapp')),
  template_key TEXT NOT NULL,
  payload JSONB NOT NULL,
  status notification_status NOT NULL DEFAULT 'queued',
  provider_message_id TEXT,
  attempts SMALLINT NOT NULL DEFAULT 0,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  sent_at TIMESTAMPTZ
);
CREATE INDEX notification_outbox_queue_idx ON notification_outbox(status, created_at) WHERE status IN ('queued','failed');

CREATE TABLE audit_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID REFERENCES users(id),
  action TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id UUID,
  metadata JSONB NOT NULL DEFAULT '{}',
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX audit_events_entity_idx ON audit_events(entity_type, entity_id, occurred_at DESC);

-- Manual fee collection only. No gateway, card token, or automatic UPI payment state.
CREATE TYPE invoice_status AS ENUM ('unpaid','awaiting_payment_proof','verification_pending','paid','rejected','partially_paid','overdue');
CREATE TYPE payment_method AS ENUM ('bank_transfer','upi_qr');
CREATE TYPE manual_payment_status AS ENUM ('verification_pending','approved','rejected');
CREATE TYPE payment_decision AS ENUM ('approved','rejected');

-- Singleton settings are only read or written through admin-authorised API handlers.
CREATE TABLE payment_settings (
  singleton BOOLEAN PRIMARY KEY DEFAULT true CHECK (singleton),
  bank_transfer_enabled BOOLEAN NOT NULL DEFAULT false,
  upi_enabled BOOLEAN NOT NULL DEFAULT false,
  partial_payments_enabled BOOLEAN NOT NULL DEFAULT false,
  account_holder_name TEXT,
  bank_name TEXT,
  account_number_ciphertext BYTEA,
  ifsc_code TEXT,
  branch_name TEXT,
  upi_id TEXT,
  upi_qr_object_key TEXT, -- private object storage key, never a public URL
  payment_instructions TEXT NOT NULL DEFAULT '',
  updated_by UUID REFERENCES users(id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (NOT bank_transfer_enabled OR (account_holder_name IS NOT NULL AND bank_name IS NOT NULL AND account_number_ciphertext IS NOT NULL AND ifsc_code IS NOT NULL AND branch_name IS NOT NULL)),
  CHECK (NOT upi_enabled OR (upi_id IS NOT NULL AND upi_qr_object_key IS NOT NULL))
);

-- Effective-dated subject/class rates are the source for future invoice generation.
CREATE TABLE tuition_fee_rates (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  class_level_id UUID NOT NULL REFERENCES class_levels(id),
  monthly_amount NUMERIC(12,2) NOT NULL CHECK (monthly_amount >= 0),
  currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  effective_from DATE NOT NULL,
  effective_until DATE,
  active BOOLEAN NOT NULL DEFAULT true,
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
CREATE INDEX fee_rates_lookup_idx ON tuition_fee_rates(subject_id, class_level_id, effective_from DESC) WHERE active;

CREATE TABLE invoices (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_number TEXT NOT NULL UNIQUE,
  student_id UUID NOT NULL REFERENCES students(id),
  parent_id UUID NOT NULL REFERENCES parents(id),
  academic_month DATE NOT NULL CHECK (academic_month = date_trunc('month', academic_month)::date),
  currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  subtotal_amount NUMERIC(12,2) NOT NULL CHECK (subtotal_amount >= 0),
  discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
  payable_amount NUMERIC(12,2) GENERATED ALWAYS AS (subtotal_amount - discount_amount) STORED,
  paid_amount NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (paid_amount >= 0),
  balance_amount NUMERIC(12,2) GENERATED ALWAYS AS (greatest(subtotal_amount - discount_amount - paid_amount, 0)) STORED,
  due_date DATE NOT NULL,
  status invoice_status NOT NULL DEFAULT 'unpaid',
  notes TEXT NOT NULL DEFAULT '',
  generated_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (student_id, academic_month),
  CHECK (discount_amount <= subtotal_amount),
  CHECK (paid_amount <= subtotal_amount - discount_amount),
  UNIQUE (id, parent_id),
  UNIQUE (id, parent_id, student_id),
  FOREIGN KEY (student_id, parent_id) REFERENCES students(id, parent_id)
);
CREATE INDEX invoices_parent_month_idx ON invoices(parent_id, academic_month DESC);
CREATE INDEX invoices_status_due_idx ON invoices(status, due_date);

CREATE TABLE invoice_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES invoices(id) ON DELETE CASCADE,
  subject_id UUID REFERENCES subjects(id),
  teacher_assignment_id UUID REFERENCES teacher_assignments(id),
  subject_name_snapshot TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT 'Monthly tuition',
  quantity NUMERIC(8,2) NOT NULL DEFAULT 1 CHECK (quantity > 0),
  unit_amount NUMERIC(12,2) NOT NULL CHECK (unit_amount >= 0),
  line_amount NUMERIC(12,2) GENERATED ALWAYS AS (quantity * unit_amount) STORED,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX invoice_items_invoice_idx ON invoice_items(invoice_id);

CREATE TABLE payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES invoices(id),
  parent_id UUID NOT NULL REFERENCES parents(id),
  payment_method payment_method NOT NULL,
  amount_claimed NUMERIC(12,2) NOT NULL CHECK (amount_claimed > 0),
  amount_verified NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (amount_verified >= 0 AND amount_verified <= amount_claimed),
  transaction_reference TEXT NOT NULL,
  payment_date DATE NOT NULL,
  status manual_payment_status NOT NULL DEFAULT 'verification_pending',
  parent_remarks TEXT NOT NULL DEFAULT '',
  verified_by UUID REFERENCES users(id),
  verified_at TIMESTAMPTZ,
  rejection_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((status = 'approved') = (verified_by IS NOT NULL AND verified_at IS NOT NULL)),
  CHECK ((verified_by IS NULL) = (verified_at IS NULL)),
  CHECK (status <> 'approved' OR amount_verified > 0),
  CHECK (status <> 'rejected' OR rejection_reason IS NOT NULL),
  UNIQUE (id, parent_id),
  FOREIGN KEY (invoice_id, parent_id) REFERENCES invoices(id, parent_id)
);
-- A transaction/UTR cannot be submitted twice for the same payment rail.
CREATE UNIQUE INDEX payment_transaction_dedupe_idx
  ON payments(payment_method, lower(transaction_reference));
CREATE INDEX payments_invoice_status_idx ON payments(invoice_id, status, created_at DESC);
CREATE INDEX payments_parent_idx ON payments(parent_id, created_at DESC);

CREATE TABLE payment_proofs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL,
  storage_bucket TEXT NOT NULL DEFAULT 'rise-payment-proofs' CHECK (storage_bucket = 'rise-payment-proofs'),
  object_key TEXT NOT NULL UNIQUE,
  original_filename TEXT NOT NULL,
  detected_mime_type TEXT NOT NULL CHECK (detected_mime_type IN ('image/jpeg','image/png','application/pdf')),
  byte_size BIGINT NOT NULL CHECK (byte_size > 0 AND byte_size <= 10485760),
  sha256_hex TEXT NOT NULL CHECK (sha256_hex ~ '^[0-9a-f]{64}$'),
  uploaded_by_parent_id UUID NOT NULL REFERENCES parents(id),
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (payment_id, uploaded_by_parent_id) REFERENCES payments(id, parent_id) ON DELETE CASCADE
);
CREATE INDEX payment_proofs_payment_idx ON payment_proofs(payment_id, uploaded_at DESC);

CREATE TABLE payment_verifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES payments(id),
  decision payment_decision NOT NULL,
  amount_verified NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (amount_verified >= 0),
  internal_note TEXT NOT NULL DEFAULT '',
  rejection_reason TEXT,
  admin_user_id UUID NOT NULL REFERENCES users(id),
  verified_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (decision <> 'approved' OR amount_verified > 0),
  CHECK (decision <> 'rejected' OR rejection_reason IS NOT NULL)
);
CREATE INDEX payment_verifications_payment_idx ON payment_verifications(payment_id, verified_at DESC);

CREATE TABLE payment_receipts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  receipt_number TEXT NOT NULL UNIQUE,
  payment_id UUID NOT NULL UNIQUE,
  invoice_id UUID NOT NULL,
  parent_id UUID NOT NULL REFERENCES parents(id),
  student_id UUID NOT NULL REFERENCES students(id),
  verified_amount NUMERIC(12,2) NOT NULL CHECK (verified_amount > 0),
  remaining_balance NUMERIC(12,2) NOT NULL CHECK (remaining_balance >= 0),
  issued_by UUID NOT NULL REFERENCES users(id),
  issued_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  pdf_object_key TEXT, -- optional private generated PDF; authorised download may generate on demand
  FOREIGN KEY (payment_id, parent_id) REFERENCES payments(id, parent_id),
  FOREIGN KEY (invoice_id, parent_id, student_id) REFERENCES invoices(id, parent_id, student_id)
);
CREATE INDEX receipts_parent_idx ON payment_receipts(parent_id, issued_at DESC);

-- Payment changes are included in the existing audit_events table.
-- Invoice balance/status and receipt writes must happen in the same DB transaction
-- as an admin approval. Browser code must never update these columns directly.

-- Phase 4: teacher portal, Google Meet links, attendance, reports and earnings.
-- Legacy section only; canonical migration 004 performs explicit data preflight checks.
CREATE TABLE teacher_availability_breaks (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  availability_id UUID NOT NULL REFERENCES teacher_availability(id) ON DELETE CASCADE,
  starts_at_local TIME NOT NULL,
  ends_at_local TIME NOT NULL,
  label TEXT NOT NULL DEFAULT 'Break',
  CHECK (starts_at_local < ends_at_local)
);
CREATE INDEX availability_breaks_parent_idx ON teacher_availability_breaks(availability_id);

CREATE TABLE teacher_unavailability (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES teachers(id) ON DELETE CASCADE,
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ NOT NULL,
  reason TEXT NOT NULL DEFAULT '',
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (starts_at < ends_at)
);
CREATE INDEX teacher_unavailability_teacher_time_idx ON teacher_unavailability(teacher_id, starts_at, ends_at);

CREATE TABLE recurring_schedules (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES teacher_assignments(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  student_id UUID NOT NULL REFERENCES students(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  starts_at_local TIME NOT NULL,
  duration_minutes SMALLINT NOT NULL CHECK (duration_minutes BETWEEN 15 AND 240),
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata' CHECK (timezone = 'Asia/Kolkata'),
  weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  starts_on DATE NOT NULL,
  ends_on DATE,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','ended')),
  created_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (ends_on IS NULL OR ends_on >= starts_on)
);
CREATE INDEX recurring_schedules_teacher_idx ON recurring_schedules(teacher_id, status, weekday);
CREATE INDEX recurring_schedules_student_idx ON recurring_schedules(student_id, status, weekday);

ALTER TABLE class_sessions
  ADD COLUMN google_meet_url TEXT,
  ADD COLUMN recurring_schedule_id UUID REFERENCES recurring_schedules(id),
  ADD COLUMN duration_minutes INTEGER GENERATED ALWAYS AS
    ((extract(epoch FROM (ends_at - starts_at)) / 60)::integer) STORED;
ALTER TABLE class_sessions ADD CONSTRAINT class_sessions_google_meet_https
  CHECK (google_meet_url IS NULL OR google_meet_url ~ '^https://meet\.google\.com/');
ALTER TABLE class_sessions ADD CONSTRAINT class_sessions_duration_range
  CHECK (ends_at - starts_at BETWEEN interval '15 minutes' AND interval '4 hours') NOT VALID;
ALTER TABLE teacher_assignments ADD CONSTRAINT teacher_assignment_identity_unique
  UNIQUE (id, teacher_id, student_id, subject_id);
ALTER TABLE class_sessions ADD CONSTRAINT class_session_assignment_match
  FOREIGN KEY (assignment_id, teacher_id, student_id, subject_id)
  REFERENCES teacher_assignments(id, teacher_id, student_id, subject_id) NOT VALID;
ALTER TABLE class_sessions ADD CONSTRAINT class_session_identity_unique
  UNIQUE (id, student_id, teacher_id, subject_id);
ALTER TABLE class_sessions ADD CONSTRAINT class_session_participant_unique
  UNIQUE (id, student_id, teacher_id);
ALTER TABLE recurring_schedules ADD CONSTRAINT recurring_assignment_match
  FOREIGN KEY (assignment_id, teacher_id, student_id, subject_id)
  REFERENCES teacher_assignments(id, teacher_id, student_id, subject_id);

CREATE TYPE attendance_status AS ENUM ('present','absent','late','class_cancelled');
CREATE TABLE class_attendance (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  class_session_id UUID NOT NULL UNIQUE REFERENCES class_sessions(id),
  student_id UUID NOT NULL REFERENCES students(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  status attendance_status NOT NULL,
  marked_by UUID NOT NULL REFERENCES users(id),
  marked_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  remarks TEXT NOT NULL DEFAULT '',
  updated_by UUID REFERENCES users(id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
ALTER TABLE class_attendance ADD CONSTRAINT attendance_session_identity_match
  FOREIGN KEY (class_session_id, student_id, teacher_id)
  REFERENCES class_sessions(id, student_id, teacher_id);
CREATE INDEX class_attendance_teacher_time_idx ON class_attendance(teacher_id, marked_at DESC);
CREATE INDEX class_attendance_student_time_idx ON class_attendance(student_id, marked_at DESC);

CREATE TYPE lesson_report_status AS ENUM ('draft','submitted','approved','returned');
CREATE TABLE lesson_reports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  class_session_id UUID NOT NULL UNIQUE REFERENCES class_sessions(id),
  student_id UUID NOT NULL REFERENCES students(id),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  subject_id UUID NOT NULL REFERENCES subjects(id),
  topics_covered TEXT NOT NULL DEFAULT '',
  homework_assigned TEXT NOT NULL DEFAULT '',
  participation TEXT NOT NULL DEFAULT '',
  understanding_level SMALLINT CHECK (understanding_level BETWEEN 1 AND 5),
  strengths TEXT NOT NULL DEFAULT '',
  improvement_areas TEXT NOT NULL DEFAULT '',
  teacher_remarks TEXT NOT NULL DEFAULT '',
  status lesson_report_status NOT NULL DEFAULT 'draft',
  submitted_at TIMESTAMPTZ,
  reviewed_by UUID REFERENCES users(id),
  reviewed_at TIMESTAMPTZ,
  review_note TEXT NOT NULL DEFAULT '',
  shared_with_parent_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((status IN ('approved','returned')) = (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)),
  CHECK ((reviewed_by IS NULL) = (reviewed_at IS NULL)),
  CHECK ((status IN ('submitted','approved','returned')) = (submitted_at IS NOT NULL)),
  CHECK (shared_with_parent_at IS NULL OR status = 'approved')
);
ALTER TABLE lesson_reports ADD CONSTRAINT lesson_report_session_identity_match
  FOREIGN KEY (class_session_id, student_id, teacher_id, subject_id)
  REFERENCES class_sessions(id, student_id, teacher_id, subject_id);
CREATE INDEX lesson_reports_teacher_student_idx ON lesson_reports(teacher_id, student_id, created_at DESC);
CREATE INDEX lesson_reports_parent_visible_idx ON lesson_reports(student_id, shared_with_parent_at DESC) WHERE status = 'approved' AND shared_with_parent_at IS NOT NULL;

CREATE TYPE class_notification_event AS ENUM ('scheduled','rescheduled','cancelled','meet_link_updated','reminder');
CREATE TABLE class_notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  class_session_id UUID NOT NULL REFERENCES class_sessions(id),
  recipient_user_id UUID NOT NULL REFERENCES users(id),
  event class_notification_event NOT NULL,
  channel TEXT NOT NULL DEFAULT 'email' CHECK (channel IN ('email','whatsapp')),
  status notification_status NOT NULL DEFAULT 'queued',
  payload JSONB NOT NULL DEFAULT '{}',
  provider_message_id TEXT,
  attempts SMALLINT NOT NULL DEFAULT 0,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  sent_at TIMESTAMPTZ
);
CREATE INDEX class_notifications_queue_idx ON class_notifications(status, created_at) WHERE status IN ('queued','failed');
CREATE INDEX class_notifications_session_idx ON class_notifications(class_session_id, created_at DESC);

CREATE TABLE teacher_compensation (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  model TEXT NOT NULL CHECK (model IN ('per_class','monthly_fixed','per_hour')),
  amount NUMERIC(12,2) NOT NULL CHECK (amount >= 0),
  currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  effective_from DATE NOT NULL,
  effective_until DATE,
  configured_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
CREATE INDEX teacher_compensation_effective_idx ON teacher_compensation(teacher_id, effective_from DESC);
CREATE TABLE teacher_payouts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES teachers(id),
  period_month DATE NOT NULL CHECK (period_month = date_trunc('month', period_month)::date),
  amount NUMERIC(12,2) NOT NULL CHECK (amount >= 0),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','paid')),
  paid_at TIMESTAMPTZ,
  configured_by UUID NOT NULL REFERENCES users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (teacher_id, period_month),
  CHECK ((status = 'paid') = (paid_at IS NOT NULL))
);
CREATE INDEX teacher_payouts_teacher_period_idx ON teacher_payouts(teacher_id, period_month DESC);

-- The backend must use the authenticated JWT subject as users.id. These policies
-- complement (and do not replace) per-endpoint authorization in the API.
CREATE FUNCTION rise_current_user_id() RETURNS UUID LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
CREATE FUNCTION rise_is_admin() RETURNS BOOLEAN LANGUAGE sql STABLE AS $$
  SELECT EXISTS (SELECT 1 FROM user_roles ur JOIN roles r ON r.id = ur.role_id
    WHERE ur.user_id = rise_current_user_id() AND r.role_key = 'admin')
$$;
CREATE FUNCTION rise_teacher_id() RETURNS UUID LANGUAGE sql STABLE AS $$
  SELECT t.id FROM teachers t WHERE t.user_id = rise_current_user_id() LIMIT 1
$$;
CREATE FUNCTION rise_parent_id() RETURNS UUID LANGUAGE sql STABLE AS $$
  SELECT p.id FROM parents p WHERE p.user_id = rise_current_user_id() LIMIT 1
$$;
CREATE FUNCTION rise_teacher_has_student(target_student UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM teacher_assignments a
    WHERE a.student_id = target_student AND a.teacher_id = rise_teacher_id() AND a.status = 'active')
$$;
CREATE FUNCTION rise_teacher_has_subject(target_student UUID, target_subject UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM teacher_assignments a
    WHERE a.student_id = target_student AND a.subject_id = target_subject AND a.teacher_id = rise_teacher_id() AND a.status = 'active')
$$;
CREATE FUNCTION rise_parent_owns_student(target_student UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM students s WHERE s.id = target_student AND s.parent_id = rise_parent_id())
$$;
CREATE FUNCTION rise_parent_owns_invoice(target_invoice UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM invoices i WHERE i.id = target_invoice AND i.parent_id = rise_parent_id())
$$;
CREATE FUNCTION rise_parent_owns_payment(target_payment UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (SELECT 1 FROM payments p WHERE p.id = target_payment AND p.parent_id = rise_parent_id())
$$;
REVOKE ALL ON FUNCTION rise_current_user_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_is_admin() FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_teacher_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_parent_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_teacher_has_student(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_teacher_has_subject(UUID, UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_parent_owns_student(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_parent_owns_invoice(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION rise_parent_owns_payment(UUID) FROM PUBLIC;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_current_user_id() TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_is_admin() TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_teacher_id() TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_parent_id() TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_teacher_has_student(UUID) TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_teacher_has_subject(UUID, UUID) TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_parent_owns_student(UUID) TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_parent_owns_invoice(UUID) TO authenticated';
    EXECUTE 'GRANT EXECUTE ON FUNCTION rise_parent_owns_payment(UUID) TO authenticated';
  END IF;
END $$;

ALTER TABLE teacher_availability ENABLE ROW LEVEL SECURITY;
ALTER TABLE teacher_availability_breaks ENABLE ROW LEVEL SECURITY;
ALTER TABLE teacher_unavailability ENABLE ROW LEVEL SECURITY;
ALTER TABLE recurring_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE class_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE class_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE lesson_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE class_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE teacher_compensation ENABLE ROW LEVEL SECURITY;
ALTER TABLE teacher_payouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE students ENABLE ROW LEVEL SECURITY;
ALTER TABLE student_subject_enrolments ENABLE ROW LEVEL SECURITY;
ALTER TABLE teacher_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE lesson_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE student_progress_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE tuition_fee_rates ENABLE ROW LEVEL SECURITY;
ALTER TABLE invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE invoice_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_proofs ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE payment_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE audit_events ENABLE ROW LEVEL SECURITY;

CREATE POLICY student_record_scope ON students
  USING (rise_is_admin() OR parent_id = rise_parent_id() OR rise_teacher_has_student(id))
  WITH CHECK (rise_is_admin());
CREATE POLICY student_subject_scope ON student_subject_enrolments
  USING (rise_is_admin() OR rise_teacher_has_subject(student_id, subject_id) OR rise_parent_owns_student(student_id))
  WITH CHECK (rise_is_admin());
CREATE POLICY teacher_assignment_scope ON teacher_assignments
  USING (rise_is_admin() OR teacher_id = rise_teacher_id() OR rise_parent_owns_student(student_id))
  WITH CHECK (rise_is_admin());

CREATE POLICY teacher_availability_scope ON teacher_availability
  USING (rise_is_admin() OR teacher_id = rise_teacher_id())
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY teacher_availability_break_scope ON teacher_availability_breaks
  USING (rise_is_admin() OR EXISTS (SELECT 1 FROM teacher_availability a WHERE a.id = availability_id AND a.teacher_id = rise_teacher_id()))
  WITH CHECK (rise_is_admin() OR EXISTS (SELECT 1 FROM teacher_availability a WHERE a.id = availability_id AND a.teacher_id = rise_teacher_id()));
CREATE POLICY teacher_unavailability_scope ON teacher_unavailability
  USING (rise_is_admin() OR teacher_id = rise_teacher_id())
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY recurring_schedule_scope ON recurring_schedules
  USING (rise_is_admin() OR teacher_id = rise_teacher_id() OR rise_parent_owns_student(student_id))
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY class_session_scope ON class_sessions
  USING (rise_is_admin() OR teacher_id = rise_teacher_id() OR rise_parent_owns_student(student_id))
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY class_attendance_scope ON class_attendance
  USING (rise_is_admin() OR teacher_id = rise_teacher_id() OR rise_parent_owns_student(student_id))
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY lesson_report_scope ON lesson_reports
  USING (rise_is_admin() OR teacher_id = rise_teacher_id() OR (status = 'approved' AND shared_with_parent_at IS NOT NULL AND rise_parent_owns_student(student_id)))
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY lesson_note_scope ON lesson_notes
  USING (rise_is_admin() OR teacher_id = rise_teacher_id())
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY student_progress_note_scope ON student_progress_notes
  USING (rise_is_admin() OR teacher_id = rise_teacher_id() OR (shared_with_parent_at IS NOT NULL AND rise_parent_owns_student(student_id)))
  WITH CHECK (rise_is_admin() OR teacher_id = rise_teacher_id());
CREATE POLICY class_notification_scope ON class_notifications
  USING (rise_is_admin() OR recipient_user_id = rise_current_user_id())
  WITH CHECK (rise_is_admin());
CREATE POLICY teacher_compensation_scope ON teacher_compensation
  USING (rise_is_admin() OR teacher_id = rise_teacher_id())
  WITH CHECK (rise_is_admin());
CREATE POLICY teacher_payout_scope ON teacher_payouts
  USING (rise_is_admin() OR teacher_id = rise_teacher_id())
  WITH CHECK (rise_is_admin());
CREATE POLICY payment_settings_admin_only ON payment_settings
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY fee_rates_admin_only ON tuition_fee_rates
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY invoice_read_scope ON invoices FOR SELECT
  USING (rise_is_admin() OR parent_id = rise_parent_id());
CREATE POLICY invoice_admin_write ON invoices FOR ALL
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY invoice_item_read_scope ON invoice_items FOR SELECT
  USING (rise_is_admin() OR rise_parent_owns_invoice(invoice_id));
CREATE POLICY invoice_item_admin_write ON invoice_items FOR ALL
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY payment_parent_read ON payments FOR SELECT
  USING (rise_is_admin() OR parent_id = rise_parent_id());
CREATE POLICY payment_parent_insert_pending ON payments FOR INSERT
  WITH CHECK (parent_id = rise_parent_id() AND rise_parent_owns_invoice(invoice_id)
    AND status = 'verification_pending' AND amount_verified = 0 AND verified_by IS NULL AND verified_at IS NULL);
CREATE POLICY payment_admin_write ON payments FOR ALL
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY payment_proof_parent_read ON payment_proofs FOR SELECT
  USING (rise_is_admin() OR uploaded_by_parent_id = rise_parent_id());
CREATE POLICY payment_proof_parent_insert ON payment_proofs FOR INSERT
  WITH CHECK (uploaded_by_parent_id = rise_parent_id() AND rise_parent_owns_payment(payment_id));
CREATE POLICY payment_proof_admin_write ON payment_proofs FOR ALL
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY payment_verification_admin_only ON payment_verifications
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY payment_receipt_read_scope ON payment_receipts FOR SELECT
  USING (rise_is_admin() OR parent_id = rise_parent_id());
CREATE POLICY payment_receipt_admin_write ON payment_receipts FOR ALL
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());
CREATE POLICY audit_events_admin_only ON audit_events
  USING (rise_is_admin()) WITH CHECK (rise_is_admin());

CREATE FUNCTION rise_block_audit_mutation() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  RAISE EXCEPTION 'audit and verification history is append-only';
END;
$$;
CREATE TRIGGER audit_events_append_only BEFORE UPDATE OR DELETE ON audit_events
  FOR EACH ROW EXECUTE FUNCTION rise_block_audit_mutation();
CREATE TRIGGER assignment_history_append_only BEFORE UPDATE OR DELETE ON assignment_history
  FOR EACH ROW EXECUTE FUNCTION rise_block_audit_mutation();
CREATE TRIGGER payment_verifications_append_only BEFORE UPDATE OR DELETE ON payment_verifications
  FOR EACH ROW EXECUTE FUNCTION rise_block_audit_mutation();

-- Storage policies for Meet URLs must follow class-session authorization above.
-- Keep private proofs/receipts and teacher media in private buckets with service
-- issued short-lived URLs; do not expose Google Meet links through public pages.
