-- RISE migration 004: availability exceptions, Meet links, attendance, reports and earnings.
-- Depends on migrations 001, 002 and 003. Apply exactly once through the migration runner.
DO $$
BEGIN
  IF to_regclass('public.class_sessions') IS NULL
     OR to_regclass('public.teacher_availability') IS NULL
     OR to_regclass('public.teacher_assignments') IS NULL
     OR to_regclass('public.payment_settings') IS NULL THEN
    RAISE EXCEPTION 'Migration 004 prerequisites missing; apply 001, 002, and 003 in order';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.class_sessions cs
    LEFT JOIN public.teacher_assignments a
      ON a.id = cs.assignment_id AND a.teacher_id = cs.teacher_id
      AND a.student_id = cs.student_id AND a.subject_id = cs.subject_id
    WHERE a.id IS NULL
  ) THEN
    RAISE EXCEPTION 'Existing class_sessions contain assignment identity mismatches; review and repair before migration 004';
  END IF;
  IF EXISTS (SELECT 1 FROM public.class_sessions
    WHERE ends_at - starts_at < interval '15 minutes'
       OR ends_at - starts_at > interval '4 hours') THEN
    RAISE EXCEPTION 'Existing class_sessions include durations outside 15 minutes to 4 hours; review before migration 004';
  END IF;
END
$$;

CREATE TABLE public.teacher_availability_breaks (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  availability_id UUID NOT NULL REFERENCES public.teacher_availability(id) ON DELETE CASCADE,
  starts_at_local TIME NOT NULL,
  ends_at_local TIME NOT NULL,
  label TEXT NOT NULL DEFAULT 'Break',
  CHECK (starts_at_local < ends_at_local)
);
CREATE INDEX availability_breaks_parent_idx ON public.teacher_availability_breaks(availability_id);
CREATE TABLE public.teacher_unavailability (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id) ON DELETE CASCADE,
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ NOT NULL,
  reason TEXT NOT NULL DEFAULT '',
  created_by UUID NOT NULL REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (starts_at < ends_at)
);
CREATE INDEX teacher_unavailability_teacher_time_idx ON public.teacher_unavailability(teacher_id, starts_at, ends_at);

CREATE TABLE public.recurring_schedules (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES public.teacher_assignments(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  starts_at_local TIME NOT NULL,
  duration_minutes SMALLINT NOT NULL CHECK (duration_minutes BETWEEN 15 AND 240),
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata' CHECK (timezone = 'Asia/Kolkata'),
  weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  starts_on DATE NOT NULL,
  ends_on DATE,
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','ended')),
  created_by UUID NOT NULL REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (ends_on IS NULL OR ends_on >= starts_on)
);
CREATE INDEX recurring_schedules_teacher_idx ON public.recurring_schedules(teacher_id, status, weekday);
CREATE INDEX recurring_schedules_student_idx ON public.recurring_schedules(student_id, status, weekday);
CREATE UNIQUE INDEX recurring_schedule_identity_unique
  ON public.recurring_schedules(id, teacher_id, student_id, subject_id);

ALTER TABLE public.class_sessions
  ADD COLUMN google_meet_url TEXT,
  ADD COLUMN recurring_schedule_id UUID REFERENCES public.recurring_schedules(id),
  ADD COLUMN duration_minutes INTEGER GENERATED ALWAYS AS
    ((extract(epoch FROM (ends_at - starts_at)) / 60)::integer) STORED;
ALTER TABLE public.class_sessions ADD CONSTRAINT class_sessions_google_meet_https
  CHECK (google_meet_url IS NULL OR google_meet_url ~ '^https://meet\.google\.com/');
ALTER TABLE public.class_sessions ADD CONSTRAINT class_sessions_duration_range
  CHECK (ends_at - starts_at BETWEEN interval '15 minutes' AND interval '4 hours');
-- Migration 002 already creates a unique index on these exact columns; reuse
-- it as the referenced key rather than creating a duplicate index/constraint.
ALTER TABLE public.class_sessions ADD CONSTRAINT class_session_assignment_match
  FOREIGN KEY (assignment_id, teacher_id, student_id, subject_id)
  REFERENCES public.teacher_assignments(id, teacher_id, student_id, subject_id);
ALTER TABLE public.class_sessions ADD CONSTRAINT class_session_identity_unique
  UNIQUE (id, student_id, teacher_id, subject_id);
ALTER TABLE public.class_sessions ADD CONSTRAINT class_session_participant_unique
  UNIQUE (id, student_id, teacher_id);
ALTER TABLE public.recurring_schedules ADD CONSTRAINT recurring_assignment_match
  FOREIGN KEY (assignment_id, teacher_id, student_id, subject_id)
  REFERENCES public.teacher_assignments(id, teacher_id, student_id, subject_id);

CREATE TYPE public.attendance_status AS ENUM ('present','absent','late','class_cancelled');
CREATE TABLE public.class_attendance (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  class_session_id UUID NOT NULL UNIQUE REFERENCES public.class_sessions(id),
  student_id UUID NOT NULL REFERENCES public.students(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  status public.attendance_status NOT NULL,
  marked_by UUID NOT NULL REFERENCES public.users(id),
  marked_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  remarks TEXT NOT NULL DEFAULT '',
  updated_by UUID REFERENCES public.users(id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (class_session_id, student_id, teacher_id)
    REFERENCES public.class_sessions(id, student_id, teacher_id)
);
CREATE INDEX class_attendance_teacher_time_idx ON public.class_attendance(teacher_id, marked_at DESC);
CREATE INDEX class_attendance_student_time_idx ON public.class_attendance(student_id, marked_at DESC);

CREATE TYPE public.lesson_report_status AS ENUM ('draft','submitted','approved','returned');
CREATE TABLE public.lesson_reports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  class_session_id UUID NOT NULL UNIQUE REFERENCES public.class_sessions(id),
  student_id UUID NOT NULL REFERENCES public.students(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  topics_covered TEXT NOT NULL DEFAULT '',
  homework_assigned TEXT NOT NULL DEFAULT '',
  participation TEXT NOT NULL DEFAULT '',
  understanding_level SMALLINT CHECK (understanding_level BETWEEN 1 AND 5),
  strengths TEXT NOT NULL DEFAULT '',
  improvement_areas TEXT NOT NULL DEFAULT '',
  teacher_remarks TEXT NOT NULL DEFAULT '',
  status public.lesson_report_status NOT NULL DEFAULT 'draft',
  submitted_at TIMESTAMPTZ,
  reviewed_by UUID REFERENCES public.users(id),
  reviewed_at TIMESTAMPTZ,
  review_note TEXT NOT NULL DEFAULT '',
  shared_with_parent_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((status IN ('approved','returned')) = (reviewed_by IS NOT NULL AND reviewed_at IS NOT NULL)),
  CHECK ((reviewed_by IS NULL) = (reviewed_at IS NULL)),
  CHECK ((status IN ('submitted','approved','returned')) = (submitted_at IS NOT NULL)),
  CHECK (shared_with_parent_at IS NULL OR status = 'approved'),
  FOREIGN KEY (class_session_id, student_id, teacher_id, subject_id)
    REFERENCES public.class_sessions(id, student_id, teacher_id, subject_id)
);
CREATE INDEX lesson_reports_teacher_student_idx ON public.lesson_reports(teacher_id, student_id, created_at DESC);
CREATE INDEX lesson_reports_parent_visible_idx ON public.lesson_reports(student_id, shared_with_parent_at DESC)
  WHERE status = 'approved' AND shared_with_parent_at IS NOT NULL;

CREATE TYPE public.class_notification_event AS ENUM ('scheduled','rescheduled','cancelled','meet_link_updated','reminder');
CREATE TABLE public.class_notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  class_session_id UUID NOT NULL REFERENCES public.class_sessions(id),
  recipient_user_id UUID NOT NULL REFERENCES public.users(id),
  event public.class_notification_event NOT NULL,
  channel TEXT NOT NULL DEFAULT 'email' CHECK (channel IN ('email','whatsapp')),
  status public.notification_status NOT NULL DEFAULT 'queued',
  payload JSONB NOT NULL DEFAULT '{}',
  provider_message_id TEXT,
  attempts SMALLINT NOT NULL DEFAULT 0,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  sent_at TIMESTAMPTZ
);
CREATE INDEX class_notifications_queue_idx ON public.class_notifications(status, created_at)
  WHERE status IN ('queued','failed');
CREATE INDEX class_notifications_session_idx ON public.class_notifications(class_session_id, created_at DESC);

CREATE TABLE public.teacher_compensation (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  model TEXT NOT NULL CHECK (model IN ('per_class','monthly_fixed','per_hour')),
  amount NUMERIC(12,2) NOT NULL CHECK (amount >= 0),
  currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  effective_from DATE NOT NULL,
  effective_until DATE,
  configured_by UUID NOT NULL REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
CREATE INDEX teacher_compensation_effective_idx ON public.teacher_compensation(teacher_id, effective_from DESC);
CREATE TABLE public.teacher_payouts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  period_month DATE NOT NULL CHECK (period_month = date_trunc('month', period_month)::date),
  amount NUMERIC(12,2) NOT NULL CHECK (amount >= 0),
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','paid')),
  paid_at TIMESTAMPTZ,
  configured_by UUID NOT NULL REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (teacher_id, period_month),
  CHECK ((status = 'paid') = (paid_at IS NOT NULL))
);
CREATE INDEX teacher_payouts_teacher_period_idx ON public.teacher_payouts(teacher_id, period_month DESC);

CREATE FUNCTION public.rise_parent_owns_class_session(target_session UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.class_sessions cs
    WHERE cs.id = target_session AND public.rise_parent_owns_student(cs.student_id))
$$;
REVOKE ALL ON FUNCTION public.rise_parent_owns_class_session(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.rise_parent_owns_class_session(UUID) TO authenticated;

ALTER TABLE public.teacher_availability ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_availability_breaks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_unavailability ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recurring_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lesson_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_compensation ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_payouts ENABLE ROW LEVEL SECURITY;

CREATE POLICY availability_breaks_scoped ON public.teacher_availability_breaks FOR ALL TO authenticated
  USING (public.rise_is_admin() OR EXISTS (SELECT 1 FROM public.teacher_availability a
    WHERE a.id = availability_id AND a.teacher_id = public.rise_teacher_id()))
  WITH CHECK (public.rise_is_admin() OR EXISTS (SELECT 1 FROM public.teacher_availability a
    WHERE a.id = availability_id AND a.teacher_id = public.rise_teacher_id()));
CREATE POLICY unavailability_scoped ON public.teacher_unavailability FOR ALL TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id())
  WITH CHECK (public.rise_is_admin() OR teacher_id = public.rise_teacher_id());
CREATE POLICY recurring_schedules_scoped_read ON public.recurring_schedules FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR public.rise_parent_owns_student(student_id));
CREATE POLICY recurring_schedules_admin_write ON public.recurring_schedules FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());

CREATE POLICY class_sessions_scoped_read ON public.class_sessions FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR public.rise_parent_owns_student(student_id));
-- Schedule writes are admin-only at the table layer. Teacher Meet-link updates
-- must use a later trusted RPC/API that changes only google_meet_url and audits it.
CREATE POLICY class_sessions_admin_write ON public.class_sessions FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY attendance_scoped_read ON public.class_attendance FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR public.rise_parent_owns_student(student_id));
CREATE POLICY attendance_teacher_insert ON public.class_attendance FOR INSERT TO authenticated
  WITH CHECK ((public.rise_is_admin() OR (teacher_id = public.rise_teacher_id() AND marked_by = auth.uid())));
CREATE POLICY attendance_teacher_update ON public.class_attendance FOR UPDATE TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id())
  WITH CHECK (public.rise_is_admin() OR (teacher_id = public.rise_teacher_id() AND updated_by = auth.uid()));
CREATE POLICY attendance_admin_delete ON public.class_attendance FOR DELETE TO authenticated
  USING (public.rise_is_admin());

CREATE POLICY lesson_reports_scoped_read ON public.lesson_reports FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR (status = 'approved' AND shared_with_parent_at IS NOT NULL
      AND public.rise_parent_owns_student(student_id)));
CREATE POLICY lesson_reports_teacher_insert ON public.lesson_reports FOR INSERT TO authenticated
  WITH CHECK (teacher_id = public.rise_teacher_id() AND status IN ('draft','submitted'));
CREATE POLICY lesson_reports_teacher_update ON public.lesson_reports FOR UPDATE TO authenticated
  USING (teacher_id = public.rise_teacher_id() AND status IN ('draft','submitted'))
  WITH CHECK (teacher_id = public.rise_teacher_id() AND status IN ('draft','submitted'));
CREATE POLICY lesson_reports_admin_write ON public.lesson_reports FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());

CREATE POLICY class_notifications_recipient_read ON public.class_notifications FOR SELECT TO authenticated
  USING (recipient_user_id = auth.uid() OR public.rise_is_admin());
CREATE POLICY class_notifications_admin_write ON public.class_notifications FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY teacher_compensation_self_read ON public.teacher_compensation FOR SELECT TO authenticated
  USING (teacher_id = public.rise_teacher_id() OR public.rise_is_admin());
CREATE POLICY teacher_compensation_admin_write ON public.teacher_compensation FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY teacher_payouts_self_read ON public.teacher_payouts FOR SELECT TO authenticated
  USING (teacher_id = public.rise_teacher_id() OR public.rise_is_admin());
CREATE POLICY teacher_payouts_admin_write ON public.teacher_payouts FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());

REVOKE ALL ON TABLE public.teacher_availability, public.teacher_availability_breaks,
  public.teacher_unavailability, public.recurring_schedules, public.class_sessions,
  public.class_attendance, public.lesson_reports, public.class_notifications,
  public.teacher_compensation, public.teacher_payouts FROM anon, authenticated;
