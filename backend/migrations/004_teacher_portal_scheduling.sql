-- HISTORICAL REFERENCE ONLY — superseded by supabase/migrations/004_teacher_portal_scheduling.sql.
-- Do not apply this file. The canonical sequence is documented in supabase/README.md.
-- Historical Phase 4 proposal. Do not execute; use the canonical Supabase migration sequence instead.
-- Requires PostgreSQL 15+ and authenticated JWT subject claims mapped to users.id.
-- Phase 4: teacher portal, Google Meet links, attendance, reports and earnings.
-- Historical SQL only; the canonical migration performs explicit data preflight checks.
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
