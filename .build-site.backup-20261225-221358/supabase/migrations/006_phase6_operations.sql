-- RISE migration 006: complete Phase 6 operations fields and INR quotations.
-- Apply after 001-005 through the Supabase migration runner. Do not edit an
-- already-applied migration; this file is an additive extension.
DO $$
BEGIN
  IF to_regclass('public.students') IS NULL
     OR to_regclass('public.demo_bookings') IS NULL
     OR to_regclass('public.recurring_schedules') IS NULL
     OR to_regclass('public.teacher_compensation') IS NULL THEN
    RAISE EXCEPTION 'Migration 006 prerequisites missing; apply 001-005 in order';
  END IF;
END
$$;

ALTER TABLE public.students
  ADD COLUMN student_reference TEXT NOT NULL
    DEFAULT ('RISE-ST-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10))),
  ADD COLUMN country TEXT NOT NULL DEFAULT '',
  ADD COLUMN city TEXT NOT NULL DEFAULT '',
  ADD COLUMN timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  ADD COLUMN preferred_sessions_per_week SMALLINT,
  ADD COLUMN preferred_session_minutes SMALLINT,
  ADD COLUMN preferred_weekdays SMALLINT[] NOT NULL DEFAULT '{}',
  ADD COLUMN parent_consent_status TEXT NOT NULL DEFAULT 'not_recorded',
  ADD COLUMN parent_consent_recorded_at TIMESTAMPTZ,
  ADD CONSTRAINT students_reference_unique UNIQUE (student_reference),
  ADD CONSTRAINT students_reference_nonempty CHECK (length(btrim(student_reference)) > 0),
  ADD CONSTRAINT students_preferred_frequency CHECK (preferred_sessions_per_week IS NULL OR preferred_sessions_per_week BETWEEN 1 AND 14),
  ADD CONSTRAINT students_preferred_duration CHECK (preferred_session_minutes IS NULL OR preferred_session_minutes BETWEEN 15 AND 240),
  ADD CONSTRAINT students_preferred_weekdays CHECK (
    cardinality(preferred_weekdays) <= 7 AND preferred_weekdays <@ ARRAY[0,1,2,3,4,5,6]::SMALLINT[]
  ),
  ADD CONSTRAINT students_consent_status CHECK (parent_consent_status IN ('not_recorded','granted','declined')),
  ADD CONSTRAINT students_consent_timestamp CHECK (
    (parent_consent_status = 'granted') = (parent_consent_recorded_at IS NOT NULL)
  ),
  ADD CONSTRAINT students_active_requires_consent CHECK (status <> 'active' OR parent_consent_status = 'granted'),
  ADD CONSTRAINT students_timezone_nonempty CHECK (length(btrim(timezone)) > 0);

ALTER TABLE public.teachers
  ADD COLUMN timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  ADD CONSTRAINT teachers_timezone_nonempty CHECK (length(btrim(timezone)) > 0);
ALTER TABLE public.teacher_availability
  ADD CONSTRAINT teacher_availability_timezone_nonempty CHECK (length(btrim(timezone)) > 0);

-- Recurring schedules follow each student's IANA time zone. Historical rows
-- keep their Asia/Kolkata default and must be reviewed before conversion.
ALTER TABLE public.recurring_schedules
  DROP CONSTRAINT recurring_schedules_timezone_check,
  ADD CONSTRAINT recurring_schedules_timezone_nonempty CHECK (length(btrim(timezone)) > 0);
ALTER TABLE public.class_sessions
  ADD CONSTRAINT class_sessions_timezone_nonempty CHECK (length(btrim(timezone)) > 0);

ALTER TABLE public.demo_bookings
  ADD COLUMN attendance TEXT NOT NULL DEFAULT 'not_recorded',
  ADD COLUMN parent_feedback TEXT NOT NULL DEFAULT '',
  ADD COLUMN follow_up_status TEXT NOT NULL DEFAULT 'not_started',
  ADD COLUMN google_meet_url TEXT,
  ADD COLUMN is_free_introductory BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN repeat_free_approval_by UUID REFERENCES public.users(id),
  ADD COLUMN repeat_free_approval_at TIMESTAMPTZ,
  ADD CONSTRAINT demo_attendance_status CHECK (attendance IN ('not_recorded','attended','student_absent','teacher_absent','cancelled')),
  ADD CONSTRAINT demo_followup_status CHECK (follow_up_status IN ('not_started','contacted','awaiting_parent','converted','closed')),
  ADD CONSTRAINT demo_repeat_free_approval_pair CHECK ((repeat_free_approval_by IS NULL) = (repeat_free_approval_at IS NULL)),
  ADD CONSTRAINT demo_meet_https CHECK (google_meet_url IS NULL OR google_meet_url ~ '^https://meet\.google\.com/');
CREATE UNIQUE INDEX demo_one_free_intro_per_enquiry
  ON public.demo_bookings(enquiry_id)
  WHERE is_free_introductory AND enquiry_id IS NOT NULL AND status IN ('requested','confirmed','completed');
CREATE UNIQUE INDEX demo_one_free_intro_per_student
  ON public.demo_bookings(student_id)
  WHERE is_free_introductory AND student_id IS NOT NULL AND status IN ('requested','confirmed','completed');

CREATE TABLE public.fee_quotations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  quotation_number TEXT NOT NULL UNIQUE,
  assignment_id UUID NOT NULL,
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  session_duration_minutes SMALLINT NOT NULL CHECK (session_duration_minutes BETWEEN 15 AND 240),
  sessions_per_week SMALLINT NOT NULL CHECK (sessions_per_week BETWEEN 1 AND 14),
  total_sessions_per_billing_period SMALLINT NOT NULL CHECK (total_sessions_per_billing_period BETWEEN 1 AND 100),
  rate_per_session_inr NUMERIC(12,2) NOT NULL CHECK (rate_per_session_inr >= 0),
  discount_amount_inr NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (discount_amount_inr >= 0),
  discount_approved_by UUID REFERENCES public.users(id),
  discount_approved_at TIMESTAMPTZ,
  monthly_amount_inr NUMERIC(14,2) GENERATED ALWAYS AS
    (total_sessions_per_billing_period * rate_per_session_inr - discount_amount_inr) STORED,
  currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  effective_from DATE NOT NULL,
  valid_until DATE NOT NULL,
  payment_due_day SMALLINT NOT NULL CHECK (payment_due_day BETWEEN 1 AND 31),
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','sent','accepted','declined','expired','superseded')),
  created_by UUID NOT NULL REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (valid_until >= effective_from),
  CHECK (discount_amount_inr <= total_sessions_per_billing_period * rate_per_session_inr),
  CHECK ((discount_amount_inr = 0) = (discount_approved_by IS NULL AND discount_approved_at IS NULL)),
  CHECK ((discount_approved_by IS NULL) = (discount_approved_at IS NULL)),
  FOREIGN KEY (assignment_id, teacher_id, student_id, subject_id)
    REFERENCES public.teacher_assignments(id, teacher_id, student_id, subject_id)
);
CREATE INDEX fee_quotations_student_status_idx ON public.fee_quotations(student_id, status, effective_from DESC);
ALTER TABLE public.fee_quotations ENABLE ROW LEVEL SECURITY;
CREATE POLICY fee_quotations_parent_read ON public.fee_quotations FOR SELECT TO authenticated
  USING (public.rise_parent_owns_student(student_id));
CREATE POLICY fee_quotations_admin_write ON public.fee_quotations FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
REVOKE ALL ON public.fee_quotations FROM anon, authenticated;

-- International remittances are still reconciled to the INR invoice amount.
-- amount_claimed and amount_verified remain INR; charges are recorded in INR.
ALTER TABLE public.payments
  ADD COLUMN transfer_charges_inr NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (transfer_charges_inr >= 0),
  ADD COLUMN actual_inr_credited NUMERIC(12,2) CHECK (actual_inr_credited IS NULL OR actual_inr_credited >= 0);

COMMENT ON COLUMN public.students.timezone IS 'IANA identifier used to display the student timetable locally; validate against IANA tzdb in trusted API.';
COMMENT ON COLUMN public.recurring_schedules.timezone IS 'IANA identifier for the agreed student-local recurring class time.';
COMMENT ON COLUMN public.payments.actual_inr_credited IS 'INR credited by RISE bank reconciliation; never the original foreign-currency remittance amount.';
COMMENT ON TABLE public.fee_quotations IS 'Parent-facing negotiated tuition quotations. All amounts and currency are INR.';
