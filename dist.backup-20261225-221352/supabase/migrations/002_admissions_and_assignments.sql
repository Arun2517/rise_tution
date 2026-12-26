-- RISE migration 002: curriculum, admissions, teacher assignments and base sessions.
-- Depends on 001_core_schema.sql and the Supabase Auth/RLS prerequisites it checks.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_available_extensions WHERE name = 'btree_gist') THEN
    RAISE EXCEPTION 'Required PostgreSQL extension btree_gist is not available in this Supabase project';
  END IF;
END
$$;
CREATE EXTENSION IF NOT EXISTS btree_gist;

CREATE TYPE public.student_status AS ENUM ('pending', 'active', 'paused', 'withdrawn');
CREATE TYPE public.programme_type AS ENUM ('school_tuition', 'ai_future', 'both');
CREATE TYPE public.enquiry_status AS ENUM ('new', 'contacted', 'demo_scheduled', 'demo_completed', 'awaiting_confirmation', 'admitted', 'rejected');
CREATE TYPE public.assignment_status AS ENUM ('active', 'ended');
CREATE TYPE public.demo_status AS ENUM ('requested', 'confirmed', 'completed', 'cancelled', 'rescheduled');
CREATE TYPE public.class_status AS ENUM ('scheduled', 'completed', 'cancelled', 'rescheduled');
CREATE TYPE public.notification_status AS ENUM ('queued', 'sent', 'failed', 'cancelled');

CREATE TABLE public.subjects (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  active BOOLEAN NOT NULL DEFAULT true
);
CREATE TABLE public.class_levels (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code TEXT NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  grade_number SMALLINT,
  active BOOLEAN NOT NULL DEFAULT true
);
CREATE TABLE public.syllabuses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL UNIQUE,
  active BOOLEAN NOT NULL DEFAULT true,
  availability_note TEXT
);
CREATE TABLE public.teacher_subjects (
  teacher_id UUID NOT NULL REFERENCES public.teachers(id) ON DELETE CASCADE,
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  PRIMARY KEY (teacher_id, subject_id)
);
CREATE TABLE public.teacher_class_levels (
  teacher_id UUID NOT NULL REFERENCES public.teachers(id) ON DELETE CASCADE,
  class_level_id UUID NOT NULL REFERENCES public.class_levels(id),
  PRIMARY KEY (teacher_id, class_level_id)
);
CREATE TABLE public.teacher_syllabuses (
  teacher_id UUID NOT NULL REFERENCES public.teachers(id) ON DELETE CASCADE,
  syllabus_id UUID NOT NULL REFERENCES public.syllabuses(id),
  PRIMARY KEY (teacher_id, syllabus_id)
);

CREATE TABLE public.students (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id UUID NOT NULL REFERENCES public.parents(id),
  full_name TEXT NOT NULL,
  class_level_id UUID NOT NULL REFERENCES public.class_levels(id),
  syllabus_id UUID REFERENCES public.syllabuses(id),
  programme public.programme_type NOT NULL DEFAULT 'school_tuition',
  status public.student_status NOT NULL DEFAULT 'pending',
  learning_requirements TEXT NOT NULL DEFAULT '',
  preferred_timings TEXT NOT NULL DEFAULT '',
  admitted_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (id, parent_id)
);
CREATE INDEX students_parent_idx ON public.students(parent_id);

CREATE TABLE public.enquiries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  reference_code TEXT NOT NULL UNIQUE,
  parent_id UUID REFERENCES public.parents(id),
  parent_name TEXT NOT NULL,
  parent_phone_e164 TEXT NOT NULL,
  parent_email TEXT,
  student_name TEXT NOT NULL,
  class_level_id UUID NOT NULL REFERENCES public.class_levels(id),
  syllabus_id UUID REFERENCES public.syllabuses(id),
  programme public.programme_type NOT NULL DEFAULT 'school_tuition',
  preferred_timings TEXT NOT NULL DEFAULT '',
  learning_requirements TEXT NOT NULL DEFAULT '',
  status public.enquiry_status NOT NULL DEFAULT 'new',
  source TEXT NOT NULL DEFAULT 'website',
  assigned_admin_id UUID REFERENCES public.users(id),
  admitted_student_id UUID UNIQUE REFERENCES public.students(id),
  contacted_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX enquiries_status_created_idx ON public.enquiries(status, created_at DESC);
CREATE INDEX enquiries_parent_email_ci_idx ON public.enquiries(lower(parent_email)) WHERE parent_email IS NOT NULL;
CREATE TABLE public.enquiry_subjects (
  enquiry_id UUID NOT NULL REFERENCES public.enquiries(id) ON DELETE CASCADE,
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  PRIMARY KEY (enquiry_id, subject_id)
);

CREATE TABLE public.student_subject_enrolments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','ended')),
  started_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ended_at TIMESTAMPTZ,
  UNIQUE (student_id, subject_id),
  CHECK ((status = 'ended') = (ended_at IS NOT NULL))
);

CREATE TABLE public.teacher_availability (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id) ON DELETE CASCADE,
  weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 0 AND 6), -- API contract: Monday=0
  starts_at_local TIME NOT NULL,
  ends_at_local TIME NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  valid_from DATE,
  valid_until DATE,
  active BOOLEAN NOT NULL DEFAULT true,
  CHECK (starts_at_local < ends_at_local),
  CHECK (valid_until IS NULL OR valid_from IS NULL OR valid_until >= valid_from)
);
CREATE INDEX teacher_availability_lookup ON public.teacher_availability(teacher_id, weekday, active);

CREATE TABLE public.teacher_assignments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  status public.assignment_status NOT NULL DEFAULT 'active',
  weekday SMALLINT NOT NULL CHECK (weekday BETWEEN 0 AND 6),
  starts_at_local TIME NOT NULL,
  ends_at_local TIME NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  assigned_by UUID NOT NULL REFERENCES public.users(id),
  assigned_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  ended_by UUID REFERENCES public.users(id),
  ended_at TIMESTAMPTZ,
  ended_reason TEXT,
  CHECK (starts_at_local < ends_at_local),
  CHECK ((status = 'ended') = (ended_at IS NOT NULL))
);
CREATE UNIQUE INDEX one_active_teacher_per_student_subject
  ON public.teacher_assignments(student_id, subject_id) WHERE status = 'active';
ALTER TABLE public.teacher_assignments ADD CONSTRAINT assignment_teacher_slot_exclusion
  EXCLUDE USING gist (teacher_id WITH =, weekday WITH =,
    int4range((extract(epoch FROM starts_at_local) / 60)::integer,
              (extract(epoch FROM ends_at_local) / 60)::integer, '[)') WITH &&)
  WHERE (status = 'active');
ALTER TABLE public.teacher_assignments ADD CONSTRAINT assignment_student_slot_exclusion
  EXCLUDE USING gist (student_id WITH =, weekday WITH =,
    int4range((extract(epoch FROM starts_at_local) / 60)::integer,
              (extract(epoch FROM ends_at_local) / 60)::integer, '[)') WITH &&)
  WHERE (status = 'active');
CREATE INDEX assignments_teacher_status_idx ON public.teacher_assignments(teacher_id, status);
CREATE INDEX assignments_student_status_idx ON public.teacher_assignments(student_id, status);
CREATE UNIQUE INDEX teacher_assignment_identity_unique
  ON public.teacher_assignments(id, teacher_id, student_id, subject_id);

CREATE TABLE public.assignment_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES public.teacher_assignments(id),
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  event_type TEXT NOT NULL CHECK (event_type IN ('assigned','ended','reassigned')),
  reason TEXT NOT NULL DEFAULT '',
  actor_user_id UUID NOT NULL REFERENCES public.users(id),
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX assignment_history_student_idx ON public.assignment_history(student_id, occurred_at DESC);

CREATE TABLE public.demo_bookings (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  enquiry_id UUID REFERENCES public.enquiries(id),
  student_id UUID REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  status public.demo_status NOT NULL DEFAULT 'requested',
  requested_by_parent_id UUID REFERENCES public.parents(id),
  confirmed_by UUID REFERENCES public.users(id),
  cancellation_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (starts_at < ends_at),
  CHECK (enquiry_id IS NOT NULL OR student_id IS NOT NULL)
);
ALTER TABLE public.demo_bookings ADD CONSTRAINT demo_teacher_no_overlap
  EXCLUDE USING gist (teacher_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status IN ('confirmed','rescheduled'));
ALTER TABLE public.demo_bookings ADD CONSTRAINT demo_student_no_overlap
  EXCLUDE USING gist (student_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status IN ('confirmed','rescheduled') AND student_id IS NOT NULL);
CREATE INDEX demos_status_start_idx ON public.demo_bookings(status, starts_at);

-- Base session rows are created here; 004 adds Meet links, recurrence and review workflows.
CREATE TABLE public.class_sessions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  assignment_id UUID NOT NULL REFERENCES public.teacher_assignments(id),
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  starts_at TIMESTAMPTZ NOT NULL,
  ends_at TIMESTAMPTZ NOT NULL,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  recurrence_rule TEXT,
  status public.class_status NOT NULL DEFAULT 'scheduled',
  created_by UUID NOT NULL REFERENCES public.users(id),
  updated_by UUID REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (starts_at < ends_at)
);
ALTER TABLE public.class_sessions ADD CONSTRAINT session_teacher_no_overlap
  EXCLUDE USING gist (teacher_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status IN ('scheduled','rescheduled'));
ALTER TABLE public.class_sessions ADD CONSTRAINT session_student_no_overlap
  EXCLUDE USING gist (student_id WITH =, tstzrange(starts_at, ends_at, '[)') WITH &&)
  WHERE (status IN ('scheduled','rescheduled'));
CREATE INDEX sessions_teacher_start_idx ON public.class_sessions(teacher_id, starts_at);
CREATE INDEX sessions_student_start_idx ON public.class_sessions(student_id, starts_at);

CREATE TABLE public.lesson_notes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  session_id UUID NOT NULL REFERENCES public.class_sessions(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  note TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE TABLE public.student_progress_notes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES public.students(id),
  subject_id UUID REFERENCES public.subjects(id),
  teacher_id UUID NOT NULL REFERENCES public.teachers(id),
  summary TEXT NOT NULL,
  shared_with_parent_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE public.notification_outbox (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  recipient_user_id UUID REFERENCES public.users(id),
  recipient_contact TEXT NOT NULL,
  channel TEXT NOT NULL CHECK (channel IN ('email','whatsapp')),
  template_key TEXT NOT NULL,
  payload JSONB NOT NULL,
  status public.notification_status NOT NULL DEFAULT 'queued',
  provider_message_id TEXT,
  attempts SMALLINT NOT NULL DEFAULT 0,
  last_error TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  sent_at TIMESTAMPTZ
);
CREATE INDEX notification_outbox_queue_idx ON public.notification_outbox(status, created_at)
  WHERE status IN ('queued','failed');
CREATE TABLE public.audit_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID REFERENCES public.users(id),
  action TEXT NOT NULL,
  entity_type TEXT NOT NULL,
  entity_id UUID,
  metadata JSONB NOT NULL DEFAULT '{}',
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX audit_events_entity_idx ON public.audit_events(entity_type, entity_id, occurred_at DESC);

CREATE FUNCTION public.rise_teacher_id() RETURNS UUID
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT t.id FROM public.teachers t
  JOIN public.users u ON u.id=t.user_id AND u.status='active'
  JOIN public.user_roles ur ON ur.user_id=u.id JOIN public.roles r ON r.id=ur.role_id AND r.role_key='teacher'
  WHERE t.user_id = auth.uid() LIMIT 1
$$;
CREATE FUNCTION public.rise_parent_id() RETURNS UUID
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT p.id FROM public.parents p
  JOIN public.users u ON u.id=p.user_id AND u.status='active'
  JOIN public.user_roles ur ON ur.user_id=u.id JOIN public.roles r ON r.id=ur.role_id AND r.role_key='parent'
  WHERE p.user_id = auth.uid() LIMIT 1
$$;
CREATE FUNCTION public.rise_teacher_has_student(target_student UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.teacher_assignments a
    WHERE a.student_id = target_student AND a.teacher_id = public.rise_teacher_id() AND a.status = 'active')
$$;
CREATE FUNCTION public.rise_teacher_has_subject(target_student UUID, target_subject UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.teacher_assignments a
    WHERE a.student_id = target_student AND a.subject_id = target_subject
      AND a.teacher_id = public.rise_teacher_id() AND a.status = 'active')
$$;
CREATE FUNCTION public.rise_parent_owns_student(target_student UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.students s
    WHERE s.id = target_student AND s.parent_id = public.rise_parent_id())
$$;
REVOKE ALL ON FUNCTION public.rise_teacher_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rise_parent_id() FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rise_teacher_has_student(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rise_teacher_has_subject(UUID, UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rise_parent_owns_student(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.rise_teacher_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_parent_id() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_teacher_has_student(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_teacher_has_subject(UUID, UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_parent_owns_student(UUID) TO authenticated;

ALTER TABLE public.subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_levels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.syllabuses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_class_levels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_syllabuses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.students ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enquiries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enquiry_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_subject_enrolments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_availability ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.teacher_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.assignment_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.demo_bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lesson_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_progress_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notification_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_events ENABLE ROW LEVEL SECURITY;

CREATE POLICY curriculum_read ON public.subjects FOR SELECT TO anon, authenticated USING (active);
CREATE POLICY class_levels_read ON public.class_levels FOR SELECT TO anon, authenticated USING (active);
CREATE POLICY syllabuses_read ON public.syllabuses FOR SELECT TO anon, authenticated USING (active);
CREATE POLICY teacher_subjects_self_or_admin_read ON public.teacher_subjects FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id());
CREATE POLICY teacher_subjects_admin_write ON public.teacher_subjects FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY teacher_class_levels_self_or_admin_read ON public.teacher_class_levels FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id());
CREATE POLICY teacher_class_levels_admin_write ON public.teacher_class_levels FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY teacher_syllabuses_self_or_admin_read ON public.teacher_syllabuses FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id());
CREATE POLICY teacher_syllabuses_admin_write ON public.teacher_syllabuses FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY students_scoped_read ON public.students FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR parent_id = public.rise_parent_id() OR public.rise_teacher_has_student(id));
CREATE POLICY students_admin_write ON public.students FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY enquiries_scoped_read ON public.enquiries FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR parent_id = public.rise_parent_id());
CREATE POLICY enquiries_admin_write ON public.enquiries FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY enquiry_subjects_scoped_read ON public.enquiry_subjects FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR EXISTS (SELECT 1 FROM public.enquiries e
    WHERE e.id = enquiry_id AND e.parent_id = public.rise_parent_id()));
CREATE POLICY enquiry_subjects_admin_write ON public.enquiry_subjects FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY student_subjects_scoped_read ON public.student_subject_enrolments FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR public.rise_teacher_has_subject(student_id, subject_id)
    OR public.rise_parent_owns_student(student_id));
CREATE POLICY student_subjects_admin_write ON public.student_subject_enrolments FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY availability_teacher_admin ON public.teacher_availability FOR ALL TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id())
  WITH CHECK (public.rise_is_admin() OR teacher_id = public.rise_teacher_id());
CREATE POLICY assignments_scoped_read ON public.teacher_assignments FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR public.rise_parent_owns_student(student_id));
CREATE POLICY assignments_admin_write ON public.teacher_assignments FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY assignment_history_scoped_read ON public.assignment_history FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR public.rise_parent_owns_student(student_id));
CREATE POLICY assignment_history_admin_insert ON public.assignment_history FOR INSERT TO authenticated
  WITH CHECK (public.rise_is_admin());
CREATE POLICY demos_scoped_read ON public.demo_bookings FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR requested_by_parent_id = public.rise_parent_id()
    OR (student_id IS NOT NULL AND public.rise_parent_owns_student(student_id)));
CREATE POLICY demos_admin_write ON public.demo_bookings FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY lesson_notes_teacher_admin ON public.lesson_notes FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id());
CREATE POLICY lesson_notes_admin_write ON public.lesson_notes FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY progress_notes_scoped_read ON public.student_progress_notes FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR teacher_id = public.rise_teacher_id()
    OR (shared_with_parent_at IS NOT NULL AND public.rise_parent_owns_student(student_id)));
CREATE POLICY progress_notes_admin_write ON public.student_progress_notes FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY notification_outbox_admin_only ON public.notification_outbox FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY audit_events_admin_read ON public.audit_events FOR SELECT TO authenticated
  USING (public.rise_is_admin());
CREATE POLICY audit_events_admin_insert ON public.audit_events FOR INSERT TO authenticated
  WITH CHECK (public.rise_is_admin());

CREATE FUNCTION public.rise_block_audit_mutation() RETURNS trigger
LANGUAGE plpgsql SET search_path = '' AS $$
BEGIN
  RAISE EXCEPTION 'audit/history records are append-only';
END
$$;
CREATE TRIGGER assignment_history_append_only BEFORE UPDATE OR DELETE ON public.assignment_history
  FOR EACH ROW EXECUTE FUNCTION public.rise_block_audit_mutation();
CREATE TRIGGER audit_events_append_only BEFORE UPDATE OR DELETE ON public.audit_events
  FOR EACH ROW EXECUTE FUNCTION public.rise_block_audit_mutation();

-- No broad table grants are issued. Future API work must add least-privilege
-- grants only after its endpoint/RPC and column-access model has been reviewed.
REVOKE ALL ON TABLE public.subjects, public.class_levels, public.syllabuses,
  public.teacher_subjects, public.teacher_class_levels, public.teacher_syllabuses,
  public.students, public.enquiries, public.enquiry_subjects, public.student_subject_enrolments,
  public.teacher_availability, public.teacher_assignments, public.assignment_history,
  public.demo_bookings, public.class_sessions, public.lesson_notes, public.student_progress_notes,
  public.notification_outbox, public.audit_events FROM anon, authenticated;
