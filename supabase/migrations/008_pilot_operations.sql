-- RISE pilot RPC boundary. Requires migrations 001-007.
-- Direct application-table privileges remain revoked from browser roles.

DO $$
BEGIN
  IF to_regclass('public.users') IS NULL
     OR to_regclass('public.user_roles') IS NULL
     OR to_regclass('public.students') IS NULL
     OR to_regclass('public.teacher_assignments') IS NULL
     OR to_regclass('public.class_sessions') IS NULL
     OR to_regclass('public.class_attendance') IS NULL
     OR to_regclass('public.invoices') IS NULL
     OR to_regprocedure('public.rise_is_admin()') IS NULL
     OR to_regprocedure('public.rise_teacher_id()') IS NULL
     OR to_regprocedure('public.rise_parent_id()') IS NULL THEN
    RAISE EXCEPTION 'RISE pilot requires migrations 001-007 in order';
  END IF;
END
$$;

INSERT INTO public.class_levels(code,display_name,grade_number)
SELECT n::text,'Class '||n,n FROM generate_series(1,12) AS n
ON CONFLICT(code) DO NOTHING;
INSERT INTO public.syllabuses(name,active)
VALUES ('CBSE',true),('Kerala State',true)
ON CONFLICT(name) DO NOTHING;

CREATE FUNCTION public.rise_pilot_active_role(p_role TEXT) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.users u
    JOIN public.user_roles ur ON ur.user_id=u.id
    JOIN public.roles r ON r.id=ur.role_id
    WHERE u.id=auth.uid() AND u.status='active' AND r.role_key=p_role
  )
$$;
REVOKE ALL ON FUNCTION public.rise_pilot_active_role(TEXT) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.rise_pilot_active_role(TEXT) TO authenticated;

CREATE TABLE public.teacher_subject_syllabuses (
  teacher_id UUID NOT NULL REFERENCES public.teachers(id) ON DELETE CASCADE,
  subject_id UUID NOT NULL REFERENCES public.subjects(id) ON DELETE CASCADE,
  syllabus_id UUID NOT NULL REFERENCES public.syllabuses(id),
  PRIMARY KEY (teacher_id,subject_id,syllabus_id),
  FOREIGN KEY (teacher_id,subject_id) REFERENCES public.teacher_subjects(teacher_id,subject_id) ON DELETE CASCADE
);
ALTER TABLE public.teacher_subject_syllabuses ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.teacher_subject_syllabuses FROM anon,authenticated;

CREATE TABLE public.student_consent_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  student_id UUID NOT NULL REFERENCES public.students(id) ON DELETE RESTRICT,
  parent_id UUID NOT NULL REFERENCES public.parents(id) ON DELETE RESTRICT,
  consent_status TEXT NOT NULL CHECK (consent_status IN ('granted','declined','withdrawn')),
  terms_version TEXT NOT NULL CHECK (length(btrim(terms_version))>0),
  evidence_ref TEXT NOT NULL CHECK (length(btrim(evidence_ref))>0),
  recorded_by UUID NOT NULL REFERENCES public.users(id),
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE public.student_consent_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.student_consent_events FROM anon,authenticated;
CREATE TRIGGER student_consent_events_append_only BEFORE UPDATE OR DELETE ON public.student_consent_events
  FOR EACH ROW EXECUTE FUNCTION public.rise_block_audit_mutation();

ALTER TABLE public.students
  DROP CONSTRAINT students_consent_status,
  DROP CONSTRAINT students_consent_timestamp,
  ADD CONSTRAINT students_consent_status
    CHECK (parent_consent_status IN ('not_recorded','granted','declined','withdrawn')),
  ADD CONSTRAINT students_consent_timestamp
    CHECK ((parent_consent_status='not_recorded')=(parent_consent_recorded_at IS NULL));

CREATE FUNCTION public.rise_check_consent_snapshot() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE v_student UUID; v_status TEXT; v_at TIMESTAMPTZ; v_snapshot TEXT; v_snapshot_at TIMESTAMPTZ;
BEGIN
  IF TG_TABLE_NAME='student_consent_events' THEN v_student:=NEW.student_id; ELSE v_student:=NEW.id; END IF;
  SELECT s.parent_consent_status,s.parent_consent_recorded_at INTO v_snapshot,v_snapshot_at
    FROM public.students s WHERE s.id=v_student;
  SELECT e.consent_status,e.recorded_at INTO v_status,v_at
    FROM public.student_consent_events e WHERE e.student_id=v_student
    ORDER BY e.recorded_at DESC,e.id DESC LIMIT 1;
  IF NOT FOUND THEN
    IF v_snapshot IS DISTINCT FROM 'not_recorded' OR v_snapshot_at IS NOT NULL THEN
      RAISE EXCEPTION 'Consent snapshot has no matching consent event';
    END IF;
  ELSIF v_snapshot IS DISTINCT FROM v_status OR v_snapshot_at IS DISTINCT FROM v_at THEN
    RAISE EXCEPTION 'Student consent snapshot must match the latest append-only event';
  END IF;
  RETURN NULL;
END
$$;
CREATE CONSTRAINT TRIGGER consent_event_snapshot_check
  AFTER INSERT ON public.student_consent_events DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.rise_check_consent_snapshot();
CREATE CONSTRAINT TRIGGER student_consent_snapshot_check
  AFTER UPDATE ON public.students DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.rise_check_consent_snapshot();
REVOKE ALL ON FUNCTION public.rise_check_consent_snapshot() FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.rise_pilot_context()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_uid UUID := auth.uid();
BEGIN
  IF v_uid IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users u WHERE u.id = v_uid AND u.status = 'active'
  ) THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  IF public.rise_pilot_active_role('admin') THEN RETURN jsonb_build_object('role','admin'); END IF;
  IF public.rise_pilot_active_role('teacher') AND public.rise_teacher_id() IS NOT NULL THEN RETURN jsonb_build_object('role','teacher'); END IF;
  IF public.rise_pilot_active_role('parent') AND public.rise_parent_id() IS NOT NULL THEN RETURN jsonb_build_object('role','parent'); END IF;
  RAISE EXCEPTION 'No active RISE portal role is assigned' USING ERRCODE = '42501';
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_link_parent(
  p_auth_user_id UUID, p_full_name TEXT, p_phone_e164 TEXT, p_email TEXT
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_parent UUID; v_email TEXT;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE = '42501'; END IF;
  SELECT au.email INTO v_email FROM auth.users au WHERE au.id = p_auth_user_id;
  IF v_email IS NULL THEN RAISE EXCEPTION 'Provision this Auth user before linking a parent profile'; END IF;
  INSERT INTO public.users(id,email,phone_e164,status)
    VALUES (p_auth_user_id,v_email,p_phone_e164,'active')
    ON CONFLICT (id) DO UPDATE SET email=EXCLUDED.email, phone_e164=EXCLUDED.phone_e164;
  INSERT INTO public.user_roles(user_id,role_id,granted_by)
    SELECT p_auth_user_id,r.id,auth.uid() FROM public.roles r WHERE r.role_key='parent'
    ON CONFLICT (user_id,role_id) DO NOTHING;
  INSERT INTO public.parents(user_id,full_name,phone_e164,email)
    VALUES (p_auth_user_id,btrim(p_full_name),p_phone_e164,coalesce(nullif(btrim(p_email),''),v_email))
    ON CONFLICT (user_id) DO UPDATE SET full_name=EXCLUDED.full_name,phone_e164=EXCLUDED.phone_e164,email=EXCLUDED.email
    RETURNING id INTO v_parent;
  RETURN v_parent;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_link_teacher(
  p_auth_user_id UUID, p_full_name TEXT, p_qualifications TEXT, p_experience_years NUMERIC,
  p_weekday SMALLINT, p_available_from TIME, p_available_until TIME, p_timezone TEXT
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_teacher UUID; v_email TEXT;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE = '42501'; END IF;
  SELECT au.email INTO v_email FROM auth.users au WHERE au.id = p_auth_user_id;
  IF v_email IS NULL THEN RAISE EXCEPTION 'Provision this Auth user before linking a teacher profile'; END IF;
  IF p_experience_years < 0 THEN RAISE EXCEPTION 'Experience cannot be negative'; END IF;
  INSERT INTO public.users(id,email,status) VALUES (p_auth_user_id,v_email,'active')
    ON CONFLICT (id) DO UPDATE SET email=EXCLUDED.email;
  INSERT INTO public.user_roles(user_id,role_id,granted_by)
    SELECT p_auth_user_id,r.id,auth.uid() FROM public.roles r WHERE r.role_key='teacher'
    ON CONFLICT (user_id,role_id) DO NOTHING;
  INSERT INTO public.teachers(user_id,full_name,qualifications_summary,experience_years,status)
    VALUES (p_auth_user_id,btrim(p_full_name),coalesce(p_qualifications,''),coalesce(p_experience_years,0),'pending_approval')
    ON CONFLICT (user_id) DO UPDATE SET full_name=EXCLUDED.full_name,
      qualifications_summary=EXCLUDED.qualifications_summary,experience_years=EXCLUDED.experience_years
    RETURNING id INTO v_teacher;
  IF p_weekday NOT BETWEEN 0 AND 6 OR p_available_from IS NULL OR p_available_until IS NULL
     OR p_available_from>=p_available_until OR NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name=p_timezone) THEN
    RAISE EXCEPTION 'Enter one valid weekly availability window and IANA time zone';
  END IF;
  DELETE FROM public.teacher_availability WHERE teacher_id=v_teacher AND weekday=p_weekday;
  INSERT INTO public.teacher_availability(teacher_id,weekday,starts_at_local,ends_at_local,timezone)
    VALUES(v_teacher,p_weekday,p_available_from,p_available_until,p_timezone);
  RETURN v_teacher;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_add_subject(p_name TEXT)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_id UUID;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501'; END IF;
  IF length(btrim(p_name)) NOT BETWEEN 2 AND 100 THEN RAISE EXCEPTION 'Subject name must be 2 to 100 characters'; END IF;
  INSERT INTO public.subjects(name,active) VALUES(btrim(p_name),true)
    ON CONFLICT(name) DO UPDATE SET active=true RETURNING id INTO v_id;
  RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_set_teacher_scope(
  p_teacher_id UUID, p_subject_name TEXT, p_class_codes TEXT[], p_syllabus_names TEXT[]
) RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_subject UUID; v_class UUID; v_syllabus UUID; v_count INTEGER;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.teachers WHERE id=p_teacher_id) THEN RAISE EXCEPTION 'Teacher not found'; END IF;
  SELECT id INTO v_subject FROM public.subjects WHERE name=btrim(p_subject_name) AND active;
  IF v_subject IS NULL THEN RAISE EXCEPTION 'Active subject not found'; END IF;
  DELETE FROM public.teacher_subject_class_levels WHERE teacher_id=p_teacher_id AND subject_id=v_subject;
  DELETE FROM public.teacher_subject_syllabuses WHERE teacher_id=p_teacher_id AND subject_id=v_subject;
  INSERT INTO public.teacher_subjects(teacher_id,subject_id) VALUES (p_teacher_id,v_subject) ON CONFLICT DO NOTHING;
  FOREACH v_class IN ARRAY ARRAY(
    SELECT c.id FROM public.class_levels c WHERE c.code=ANY(coalesce(p_class_codes,'{}')) AND c.active
  ) LOOP
    INSERT INTO public.teacher_class_levels(teacher_id,class_level_id) VALUES (p_teacher_id,v_class) ON CONFLICT DO NOTHING;
    INSERT INTO public.subject_class_levels(subject_id,class_level_id) VALUES(v_subject,v_class) ON CONFLICT DO NOTHING;
    INSERT INTO public.teacher_subject_class_levels(teacher_id,subject_id,class_level_id)
      VALUES(p_teacher_id,v_subject,v_class);
  END LOOP;
  FOREACH v_syllabus IN ARRAY ARRAY(
    SELECT y.id FROM public.syllabuses y WHERE y.name=ANY(coalesce(p_syllabus_names,'{}')) AND y.active
  ) LOOP
    INSERT INTO public.teacher_syllabuses(teacher_id,syllabus_id) VALUES (p_teacher_id,v_syllabus) ON CONFLICT DO NOTHING;
    INSERT INTO public.subject_syllabuses(subject_id,syllabus_id) VALUES(v_subject,v_syllabus) ON CONFLICT DO NOTHING;
    INSERT INTO public.teacher_subject_syllabuses(teacher_id,subject_id,syllabus_id)
      VALUES(p_teacher_id,v_subject,v_syllabus);
  END LOOP;
  SELECT count(*) INTO v_count FROM public.teacher_subject_class_levels WHERE teacher_id=p_teacher_id AND subject_id=v_subject;
  IF v_count<>cardinality(coalesce(p_class_codes,'{}')) THEN
    RAISE EXCEPTION 'Every class code must match one active class';
  END IF;
  SELECT count(*) INTO v_count FROM public.teacher_subject_syllabuses WHERE teacher_id=p_teacher_id AND subject_id=v_subject;
  IF v_count<>cardinality(coalesce(p_syllabus_names,'{}')) THEN
    RAISE EXCEPTION 'Every syllabus name must match one active syllabus';
  END IF;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_approve_teacher(p_teacher_id UUID)
RETURNS VOID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.teacher_subject_class_levels tc
    JOIN public.teacher_subject_syllabuses ty
      ON ty.teacher_id=tc.teacher_id AND ty.subject_id=tc.subject_id
    WHERE tc.teacher_id=p_teacher_id
  ) THEN
    RAISE EXCEPTION 'Set and verify teacher subject, class and syllabus eligibility before approval';
  END IF;
  UPDATE public.teachers SET status='approved',approved_by=auth.uid(),approved_at=clock_timestamp(),updated_at=clock_timestamp()
  WHERE id=p_teacher_id AND status='pending_approval';
  IF NOT FOUND THEN RAISE EXCEPTION 'Teacher is missing or not awaiting approval'; END IF;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_create_student(
  p_parent_id UUID, p_full_name TEXT, p_class_level_id UUID, p_syllabus_id UUID,
  p_timezone TEXT, p_learning_requirements TEXT, p_enquiry_id UUID DEFAULT NULL
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_student UUID; v_enquiry public.enquiries%ROWTYPE;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.parents WHERE id=p_parent_id AND user_id IS NOT NULL) THEN RAISE EXCEPTION 'Linked parent profile required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.class_levels WHERE id=p_class_level_id AND active)
     OR NOT EXISTS (SELECT 1 FROM public.syllabuses WHERE id=p_syllabus_id AND active) THEN RAISE EXCEPTION 'Active class and syllabus required'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name=p_timezone) THEN RAISE EXCEPTION 'Invalid IANA time zone'; END IF;
  IF p_enquiry_id IS NOT NULL THEN
    SELECT * INTO v_enquiry FROM public.enquiries WHERE id=p_enquiry_id FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Source enquiry not found'; END IF;
    IF v_enquiry.admitted_student_id IS NOT NULL THEN RAISE EXCEPTION 'Source enquiry is already admitted'; END IF;
    IF (v_enquiry.parent_id IS NOT NULL AND v_enquiry.parent_id IS DISTINCT FROM p_parent_id)
       OR v_enquiry.class_level_id IS DISTINCT FROM p_class_level_id
       OR v_enquiry.syllabus_id IS DISTINCT FROM p_syllabus_id THEN
      RAISE EXCEPTION 'Student admission does not match the source enquiry parent, class and syllabus';
    END IF;
  END IF;
  INSERT INTO public.students(parent_id,full_name,class_level_id,syllabus_id,timezone,learning_requirements,status)
    VALUES(p_parent_id,btrim(p_full_name),p_class_level_id,p_syllabus_id,p_timezone,coalesce(p_learning_requirements,''),'pending')
    RETURNING id INTO v_student;
  IF p_enquiry_id IS NOT NULL THEN
    PERFORM public.rise_merge_student_demo_entitlement(p_enquiry_id,v_student);
  END IF;
  RETURN v_student;
END
$$;

-- Shared transaction body for both admin demo paths. The helper itself is not
-- executable by browser roles; the two distinct RPCs below choose whether an
-- approval is created. Entitlement row locking serializes first/repeat calls.
-- Booking rows receive their canonical entitlement once on INSERT; admission
-- merges redirect entitlement aliases and never rewrite historical bookings.
CREATE FUNCTION public.rise_create_demo_internal(
  p_is_repeat BOOLEAN,p_enquiry_id UUID,p_student_id UUID,p_subject_id UUID,p_teacher_id UUID,
  p_starts_at TIMESTAMP,p_ends_at TIMESTAMP,p_timezone TEXT
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE
  v_enquiry_entitlement UUID; v_student_entitlement UUID; v_root UUID;
  v_parent UUID; v_enquiry_parent UUID; v_student_parent UUID;
  v_class UUID; v_syllabus UUID; v_enquiry_class UUID; v_enquiry_syllabus UUID;
  v_booking UUID:=gen_random_uuid(); v_approval UUID;
  v_weekday SMALLINT; v_start_local TIMESTAMP; v_end_local TIMESTAMP;
  v_prior BOOLEAN;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  IF p_starts_at IS NULL OR p_ends_at IS NULL OR p_starts_at>=p_ends_at
     OR p_ends_at-p_starts_at<interval '15 minutes' OR p_ends_at-p_starts_at>interval '4 hours'
     OR NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name=p_timezone) THEN
    RAISE EXCEPTION 'Enter a valid demo time, duration and IANA time zone';
  END IF;
  IF p_enquiry_id IS NULL AND p_student_id IS NULL THEN
    RAISE EXCEPTION 'A demo must identify an enquiry or student';
  END IF;
  IF p_enquiry_id IS NOT NULL THEN
    SELECT id INTO v_enquiry_entitlement FROM public.demo_entitlements WHERE enquiry_id=p_enquiry_id;
    SELECT parent_id,class_level_id,syllabus_id INTO v_enquiry_parent,v_enquiry_class,v_enquiry_syllabus
      FROM public.enquiries WHERE id=p_enquiry_id;
    IF v_enquiry_entitlement IS NULL THEN RAISE EXCEPTION 'Enquiry entitlement not found'; END IF;
  END IF;
  IF p_student_id IS NOT NULL THEN
    SELECT id INTO v_student_entitlement FROM public.demo_entitlements WHERE student_id=p_student_id;
    SELECT parent_id,class_level_id,syllabus_id INTO v_student_parent,v_class,v_syllabus
      FROM public.students WHERE id=p_student_id;
    IF v_student_entitlement IS NULL THEN RAISE EXCEPTION 'Student entitlement not found'; END IF;
  ELSE
    v_class:=v_enquiry_class;
    v_syllabus:=v_enquiry_syllabus;
  END IF;
  v_parent:=coalesce(v_student_parent,v_enquiry_parent);
  IF v_enquiry_entitlement IS NOT NULL THEN
    IF v_student_entitlement IS NOT NULL AND
       public.rise_demo_entitlement_root(v_enquiry_entitlement)<>public.rise_demo_entitlement_root(v_student_entitlement) THEN
      RAISE EXCEPTION 'Enquiry and student do not share a demo entitlement';
    END IF;
    v_root:=public.rise_demo_entitlement_root(v_enquiry_entitlement);
  ELSE
    v_root:=public.rise_demo_entitlement_root(v_student_entitlement);
  END IF;
  -- This row lock serializes all requests through either identity alias.
  PERFORM 1 FROM public.demo_entitlements WHERE id=v_root FOR UPDATE;
  IF p_student_id IS NOT NULL AND p_enquiry_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.enquiries WHERE id=p_enquiry_id AND admitted_student_id=p_student_id
  ) THEN RAISE EXCEPTION 'Enquiry is not linked to this student'; END IF;
  IF p_student_id IS NOT NULL AND p_enquiry_id IS NOT NULL AND
     ((v_enquiry_parent IS NOT NULL AND v_enquiry_parent IS DISTINCT FROM v_student_parent)
       OR v_enquiry_class IS DISTINCT FROM v_class OR v_enquiry_syllabus IS DISTINCT FROM v_syllabus) THEN
    RAISE EXCEPTION 'Enquiry and student parent/curriculum details do not match';
  END IF;
  IF v_syllabus IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.teachers t JOIN public.users u ON u.id=t.user_id AND u.status='active'
    JOIN public.user_roles ur ON ur.user_id=u.id JOIN public.roles r ON r.id=ur.role_id AND r.role_key='teacher'
    WHERE t.id=p_teacher_id AND t.status='approved'
  ) THEN RAISE EXCEPTION 'An active, approved teacher is required'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.teacher_subject_class_levels tc
    JOIN public.teacher_subject_syllabuses ty ON ty.teacher_id=tc.teacher_id AND ty.subject_id=tc.subject_id
    WHERE tc.teacher_id=p_teacher_id AND tc.subject_id=p_subject_id AND tc.class_level_id=v_class
      AND ty.syllabus_id=v_syllabus
  ) THEN RAISE EXCEPTION 'Teacher is not eligible for this student, subject, class and syllabus'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.subjects s WHERE s.id=p_subject_id AND s.active)
     OR NOT EXISTS (SELECT 1 FROM public.subject_class_levels sc WHERE sc.subject_id=p_subject_id AND sc.class_level_id=v_class)
     OR NOT EXISTS (SELECT 1 FROM public.subject_syllabuses sy WHERE sy.subject_id=p_subject_id AND sy.syllabus_id=v_syllabus) THEN
    RAISE EXCEPTION 'Subject is not active for this class and syllabus';
  END IF;
  IF p_student_id IS NOT NULL AND p_timezone IS DISTINCT FROM
      (SELECT timezone FROM public.students WHERE id=p_student_id) THEN
    RAISE EXCEPTION 'Demo time zone must be the student time zone';
  END IF;
  v_start_local:=p_starts_at;
  v_end_local:=p_ends_at;
  v_weekday:=(extract(isodow FROM v_start_local)::integer-1)::smallint;
  IF v_start_local::date<>v_end_local::date THEN RAISE EXCEPTION 'Demo must stay within one local calendar day'; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.teacher_availability av
    WHERE av.teacher_id=p_teacher_id AND av.active AND av.weekday=v_weekday AND av.timezone=p_timezone
      AND (av.valid_from IS NULL OR av.valid_from<=v_start_local::date)
      AND (av.valid_until IS NULL OR av.valid_until>=v_start_local::date)
      AND av.starts_at_local<=v_start_local::time AND av.ends_at_local>=v_end_local::time
      AND NOT EXISTS (SELECT 1 FROM public.teacher_availability_breaks b
        WHERE b.availability_id=av.id AND b.starts_at_local<v_end_local::time AND b.ends_at_local>v_start_local::time)
  ) THEN RAISE EXCEPTION 'Teacher is not available at the requested local time'; END IF;
  IF EXISTS (SELECT 1 FROM public.teacher_unavailability u WHERE u.teacher_id=p_teacher_id
      AND tstzrange(u.starts_at,u.ends_at,'[)') &&
          tstzrange(p_starts_at AT TIME ZONE p_timezone,p_ends_at AT TIME ZONE p_timezone,'[)')) THEN
    RAISE EXCEPTION 'Teacher is unavailable at the requested time';
  END IF;

  WITH RECURSIVE members(id) AS (
    SELECT v_root UNION ALL
    SELECT e.id FROM public.demo_entitlements e JOIN members m ON e.merged_into=m.id
  )
  SELECT EXISTS (SELECT 1 FROM public.demo_bookings d JOIN members m ON m.id=d.demo_entitlement_id
    WHERE d.is_free_introductory AND d.status IN ('requested','confirmed','rescheduled','completed'))
    INTO v_prior;
  IF p_is_repeat AND NOT v_prior THEN RAISE EXCEPTION 'A repeat demo requires a prior free demo'; END IF;
  IF NOT p_is_repeat AND v_prior THEN RAISE EXCEPTION 'This identity already used its free introductory demo'; END IF;

  IF p_is_repeat THEN
    v_approval:=gen_random_uuid();
    -- Deferred FK allows the exact booking and its approval to be created in
    -- this same transaction; neither record can be detached or reused.
    INSERT INTO public.demo_repeat_approvals(id,demo_booking_id,entitlement_id,approved_by)
      VALUES(v_approval,v_booking,v_root,auth.uid());
  END IF;
  INSERT INTO public.demo_bookings(
    id,enquiry_id,student_id,subject_id,teacher_id,starts_at,ends_at,timezone,status,
    requested_by_parent_id,confirmed_by,is_free_introductory,repeat_approval_id
  ) VALUES (
    v_booking,p_enquiry_id,p_student_id,p_subject_id,p_teacher_id,
    p_starts_at AT TIME ZONE p_timezone,p_ends_at AT TIME ZONE p_timezone,p_timezone,'confirmed',
    v_parent,auth.uid(),true,v_approval
  );
  RETURN v_booking;
END
$$;
REVOKE ALL ON FUNCTION public.rise_create_demo_internal(BOOLEAN,UUID,UUID,UUID,UUID,TIMESTAMP,TIMESTAMP,TEXT) FROM PUBLIC,anon,authenticated;

-- First-demo RPC deliberately creates no approval. The database trigger and
-- entitlement lock reject a duplicate active/completed free demo.
CREATE FUNCTION public.rise_pilot_admin_create_first_demo(
  p_enquiry_id UUID,p_student_id UUID,p_subject_id UUID,p_teacher_id UUID,
  p_starts_at TIMESTAMP,p_ends_at TIMESTAMP,p_timezone TEXT
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  RETURN public.rise_create_demo_internal(false,p_enquiry_id,p_student_id,p_subject_id,p_teacher_id,p_starts_at,p_ends_at,p_timezone);
END
$$;

-- Repeat-demo RPC is separate and always creates one admin-approved repeat.
CREATE FUNCTION public.rise_pilot_admin_create_repeat_demo(
  p_enquiry_id UUID,p_student_id UUID,p_subject_id UUID,p_teacher_id UUID,
  p_starts_at TIMESTAMP,p_ends_at TIMESTAMP,p_timezone TEXT
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  RETURN public.rise_create_demo_internal(true,p_enquiry_id,p_student_id,p_subject_id,p_teacher_id,p_starts_at,p_ends_at,p_timezone);
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_parent_record_consent(p_student_id UUID,p_consent_status TEXT)
RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_parent UUID:=public.rise_parent_id(); v_event UUID; v_now TIMESTAMPTZ:=clock_timestamp();
BEGIN
  IF v_parent IS NULL OR NOT public.rise_pilot_active_role('parent') OR p_consent_status NOT IN ('granted','declined','withdrawn') THEN
    RAISE EXCEPTION 'A linked parent account and valid consent decision are required' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS(SELECT 1 FROM public.students WHERE id=p_student_id AND parent_id=v_parent FOR UPDATE) THEN
    RAISE EXCEPTION 'This child is not linked to the signed-in parent' USING ERRCODE='42501';
  END IF;
  INSERT INTO public.student_consent_events(student_id,parent_id,consent_status,terms_version,evidence_ref,recorded_by,recorded_at)
    VALUES(p_student_id,v_parent,p_consent_status,'RISE-PILOT-CONSENT-1','parent-portal:'||gen_random_uuid()::text,auth.uid(),v_now)
    RETURNING id INTO v_event;
  UPDATE public.students
    SET parent_consent_status=p_consent_status,parent_consent_recorded_at=v_now,
        status=CASE WHEN p_consent_status IN ('declined','withdrawn') AND status='active' THEN 'paused'::public.student_status ELSE status END,
        updated_at=v_now
    WHERE id=p_student_id AND parent_id=v_parent;
  RETURN v_event;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_activate_student(p_student_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.student_consent_events e
    JOIN public.students s ON s.id=e.student_id AND s.parent_id=e.parent_id
    WHERE e.student_id=p_student_id AND e.consent_status='granted'
      AND e.id=(SELECT latest.id FROM public.student_consent_events latest WHERE latest.student_id=p_student_id ORDER BY latest.recorded_at DESC,latest.id DESC LIMIT 1)) THEN
    RAISE EXCEPTION 'Cannot activate without current, matching parent consent';
  END IF;
  UPDATE public.students SET status='active',admitted_at=coalesce(admitted_at,clock_timestamp()),updated_at=clock_timestamp()
    WHERE id=p_student_id AND parent_consent_status='granted';
  IF NOT FOUND THEN RAISE EXCEPTION 'Student not found or consent is not granted'; END IF;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_assign_teacher(
  p_student_id UUID,p_subject_id UUID,p_teacher_id UUID,p_weekday SMALLINT,
  p_starts_at_local TIME,p_ends_at_local TIME,p_timezone TEXT
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_id UUID; v_class UUID; v_syllabus UUID; v_student_timezone TEXT;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE = '42501'; END IF;
  SELECT class_level_id,syllabus_id,timezone INTO v_class,v_syllabus,v_student_timezone FROM public.students WHERE id=p_student_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Student not found'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.students WHERE id=p_student_id AND status='active' AND parent_consent_status='granted') THEN
    RAISE EXCEPTION 'Student must have current parent consent and be active before assignment';
  END IF;
  IF p_timezone IS DISTINCT FROM v_student_timezone THEN RAISE EXCEPTION 'Assignment time zone must be the student time zone'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.teachers WHERE id=p_teacher_id AND status='approved' AND approved_by IS NOT NULL AND approved_at IS NOT NULL)
     OR NOT EXISTS (SELECT 1 FROM public.teacher_subject_class_levels WHERE teacher_id=p_teacher_id AND subject_id=p_subject_id AND class_level_id=v_class)
     OR NOT EXISTS (SELECT 1 FROM public.teacher_subject_syllabuses WHERE teacher_id=p_teacher_id AND subject_id=p_subject_id AND syllabus_id=v_syllabus)
     OR NOT EXISTS (SELECT 1 FROM public.subject_class_levels WHERE subject_id=p_subject_id AND class_level_id=v_class)
     OR NOT EXISTS (SELECT 1 FROM public.subject_syllabuses WHERE subject_id=p_subject_id AND syllabus_id=v_syllabus) THEN
    RAISE EXCEPTION 'Teacher is not approved and eligible for this student, subject, class and syllabus';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.teacher_availability a
    WHERE a.teacher_id=p_teacher_id AND a.active AND a.weekday=p_weekday AND a.timezone=p_timezone
      AND (a.valid_from IS NULL OR a.valid_from<=current_date)
      AND (a.valid_until IS NULL OR a.valid_until>=current_date)
      AND a.starts_at_local<=p_starts_at_local AND a.ends_at_local>=p_ends_at_local
      AND NOT EXISTS (SELECT 1 FROM public.teacher_availability_breaks b
        WHERE b.availability_id=a.id AND b.starts_at_local<p_ends_at_local AND b.ends_at_local>p_starts_at_local)
  ) THEN RAISE EXCEPTION 'Requested time is outside teacher availability'; END IF;
  INSERT INTO public.student_subject_enrolments(student_id,subject_id)
    VALUES(p_student_id,p_subject_id) ON CONFLICT(student_id,subject_id) DO NOTHING;
  INSERT INTO public.teacher_assignments(student_id,subject_id,teacher_id,weekday,starts_at_local,ends_at_local,timezone,assigned_by)
    VALUES(p_student_id,p_subject_id,p_teacher_id,p_weekday,p_starts_at_local,p_ends_at_local,p_timezone,auth.uid())
    RETURNING id INTO v_id;
  INSERT INTO public.assignment_history(assignment_id,student_id,subject_id,teacher_id,event_type,actor_user_id)
    VALUES(v_id,p_student_id,p_subject_id,p_teacher_id,'assigned',auth.uid());
  RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_schedule_class(
  p_assignment_id UUID,p_starts_at TIMESTAMP,p_ends_at TIMESTAMP,
  p_timezone TEXT,p_google_meet_url TEXT DEFAULT NULL
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE a public.teacher_assignments%ROWTYPE; v_id UUID; v_local_start TIMESTAMP; v_local_end TIMESTAMP; v_student_timezone TEXT;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE = '42501'; END IF;
  SELECT * INTO a FROM public.teacher_assignments WHERE id=p_assignment_id AND status='active' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Active assignment not found'; END IF;
  SELECT s.timezone INTO v_student_timezone FROM public.students s WHERE s.id=a.student_id;
  IF p_timezone IS DISTINCT FROM v_student_timezone THEN RAISE EXCEPTION 'Class must use the student time zone'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name=p_timezone) THEN RAISE EXCEPTION 'Invalid IANA time zone'; END IF;
  IF p_google_meet_url IS NOT NULL AND p_google_meet_url !~ '^https://meet\.google\.com/[A-Za-z0-9-]+$' THEN
    RAISE EXCEPTION 'Enter a valid Google Meet URL';
  END IF;
  IF p_starts_at>=p_ends_at OR p_ends_at-p_starts_at<interval '15 minutes' OR p_ends_at-p_starts_at>interval '4 hours' THEN RAISE EXCEPTION 'Class duration must be 15 minutes to 4 hours'; END IF;
  v_local_start:=p_starts_at; v_local_end:=p_ends_at;
  IF extract(isodow FROM v_local_start)::int-1<>a.weekday
     OR v_local_start::time<a.starts_at_local OR v_local_end::time>a.ends_at_local THEN
    RAISE EXCEPTION 'Class does not fit the assigned weekly local time';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.teacher_availability av
    WHERE av.teacher_id=a.teacher_id AND av.active AND av.weekday=a.weekday
      AND av.timezone=p_timezone AND (av.valid_from IS NULL OR av.valid_from<=v_local_start::date)
      AND (av.valid_until IS NULL OR av.valid_until>=v_local_start::date)
      AND av.starts_at_local<=v_local_start::time
      AND av.ends_at_local>=v_local_end::time
      AND NOT EXISTS (SELECT 1 FROM public.teacher_availability_breaks b
        WHERE b.availability_id=av.id AND b.starts_at_local<v_local_end::time AND b.ends_at_local>v_local_start::time)
  ) THEN RAISE EXCEPTION 'Teacher is not available for this class date and time'; END IF;
  IF EXISTS (SELECT 1 FROM public.teacher_unavailability u WHERE u.teacher_id=a.teacher_id AND tstzrange(u.starts_at,u.ends_at,'[)') && tstzrange(p_starts_at AT TIME ZONE p_timezone,p_ends_at AT TIME ZONE p_timezone,'[)')) THEN RAISE EXCEPTION 'Teacher is unavailable at this time'; END IF;
  INSERT INTO public.class_sessions(assignment_id,student_id,subject_id,teacher_id,starts_at,ends_at,timezone,google_meet_url,created_by)
    VALUES(a.id,a.student_id,a.subject_id,a.teacher_id,p_starts_at AT TIME ZONE p_timezone,p_ends_at AT TIME ZONE p_timezone,p_timezone,p_google_meet_url,auth.uid())
    RETURNING id INTO v_id;
  RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_teacher_set_meet_link(p_class_session_id UUID,p_google_meet_url TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_teacher UUID:=public.rise_teacher_id();
BEGIN
  IF v_teacher IS NULL OR NOT public.rise_pilot_active_role('teacher') OR NOT EXISTS(SELECT 1 FROM public.class_sessions WHERE id=p_class_session_id AND teacher_id=v_teacher) THEN RAISE EXCEPTION 'Teacher is not assigned to this class' USING ERRCODE='42501'; END IF;
  IF p_google_meet_url !~ '^https://meet\.google\.com/[A-Za-z0-9-]+$' THEN RAISE EXCEPTION 'Enter a valid Google Meet URL'; END IF;
  UPDATE public.class_sessions SET google_meet_url=p_google_meet_url,updated_by=auth.uid(),updated_at=clock_timestamp() WHERE id=p_class_session_id AND teacher_id=v_teacher;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_teacher_mark_attendance(p_class_session_id UUID,p_status TEXT)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_teacher UUID:=public.rise_teacher_id(); v_session public.class_sessions%ROWTYPE;
BEGIN
  IF v_teacher IS NULL OR NOT public.rise_pilot_active_role('teacher') OR p_status NOT IN ('present','absent','late','class_cancelled') THEN RAISE EXCEPTION 'Invalid attendance request' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_session FROM public.class_sessions WHERE id=p_class_session_id AND teacher_id=v_teacher FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Teacher is not assigned to this class' USING ERRCODE='42501'; END IF;
  INSERT INTO public.class_attendance(class_session_id,student_id,teacher_id,status,marked_by)
    VALUES(v_session.id,v_session.student_id,v_session.teacher_id,p_status::public.attendance_status,auth.uid())
  ON CONFLICT(class_session_id) DO UPDATE SET status=EXCLUDED.status,updated_by=auth.uid(),updated_at=clock_timestamp();
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_create_invoice(
  p_student_id UUID,p_academic_month DATE,p_amount NUMERIC,p_due_date DATE
) RETURNS UUID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_id UUID; v_student public.students%ROWTYPE;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501'; END IF;
  IF p_amount<=0 OR p_academic_month<>date_trunc('month',p_academic_month)::date THEN RAISE EXCEPTION 'Use a positive INR amount and first day of billing month'; END IF;
  SELECT * INTO v_student FROM public.students WHERE id=p_student_id FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Student not found'; END IF;
  INSERT INTO public.invoices(invoice_number,student_id,parent_id,academic_month,currency,subtotal_amount,discount_amount,due_date,generated_by)
    VALUES('RISE-'||to_char(p_academic_month,'YYYYMM')||'-'||upper(substr(replace(gen_random_uuid()::text,'-',''),1,8)),p_student_id,v_student.parent_id,p_academic_month,'INR',p_amount,0,p_due_date,auth.uid())
    RETURNING id INTO v_id;
  INSERT INTO public.invoice_items(invoice_id,subject_name_snapshot,description,quantity,unit_amount)
    VALUES(v_id,'Tuition','Agreed monthly tuition',1,p_amount);
  RETURN v_id;
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_snapshot()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'parents',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'name',p.full_name,'userId',p.user_id)) FROM public.parents p),'[]'::jsonb),
    'teachers',coalesce((SELECT jsonb_agg(jsonb_build_object('id',t.id,'name',t.full_name,'status',t.status::text,'subjects',coalesce((SELECT jsonb_agg(s.name) FROM public.teacher_subjects ts JOIN public.subjects s ON s.id=ts.subject_id WHERE ts.teacher_id=t.id),'[]'::jsonb))) FROM public.teachers t),'[]'::jsonb),
    'students',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.full_name,'className',c.display_name,'syllabusName',y.name,'parentName',p.full_name,'status',s.status::text,'parentConsentStatus',s.parent_consent_status)) FROM public.students s JOIN public.class_levels c ON c.id=s.class_level_id LEFT JOIN public.syllabuses y ON y.id=s.syllabus_id JOIN public.parents p ON p.id=s.parent_id),'[]'::jsonb),
    'enquiries',coalesce((SELECT jsonb_agg(jsonb_build_object('id',e.id,'referenceCode',e.reference_code,'studentName',e.student_name,'className',c.display_name,'syllabusName',y.name,'admittedStudentId',e.admitted_student_id)) FROM public.enquiries e JOIN public.class_levels c ON c.id=e.class_level_id LEFT JOIN public.syllabuses y ON y.id=e.syllabus_id),'[]'::jsonb),
    'demos',coalesce((SELECT jsonb_agg(jsonb_build_object('id',d.id,'enquiryId',d.enquiry_id,'studentId',d.student_id,'startsAt',d.starts_at,'endsAt',d.ends_at,'timezone',d.timezone,'status',d.status::text,'subjectName',su.name,'teacherName',t.full_name,'isFreeIntroductory',d.is_free_introductory,'hasRepeatApproval',d.repeat_approval_id IS NOT NULL)) FROM public.demo_bookings d JOIN public.subjects su ON su.id=d.subject_id JOIN public.teachers t ON t.id=d.teacher_id),'[]'::jsonb),
    'subjects',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.name)) FROM public.subjects s WHERE s.active),'[]'::jsonb),
    'classLevels',coalesce((SELECT jsonb_agg(jsonb_build_object('id',c.id,'display_name',c.display_name,'code',c.code)) FROM public.class_levels c WHERE c.active),'[]'::jsonb),
    'syllabuses',coalesce((SELECT jsonb_agg(jsonb_build_object('id',y.id,'name',y.name)) FROM public.syllabuses y WHERE y.active),'[]'::jsonb),
    'assignments',coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'name',s.full_name||' · '||su.name||' · '||t.full_name)) FROM public.teacher_assignments a JOIN public.students s ON s.id=a.student_id JOIN public.subjects su ON su.id=a.subject_id JOIN public.teachers t ON t.id=a.teacher_id WHERE a.status='active'),'[]'::jsonb),
    'classes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',cs.id,'startsAt',cs.starts_at,'endsAt',cs.ends_at,'timezone',cs.timezone,'studentName',s.full_name,'teacherName',t.full_name,'subjectName',su.name,'status',cs.status::text,'googleMeetUrl',cs.google_meet_url,'attendanceStatus',ca.status::text)) FROM public.class_sessions cs JOIN public.students s ON s.id=cs.student_id JOIN public.teachers t ON t.id=cs.teacher_id JOIN public.subjects su ON su.id=cs.subject_id LEFT JOIN public.class_attendance ca ON ca.class_session_id=cs.id),'[]'::jsonb),
    'invoices',coalesce((SELECT jsonb_agg(jsonb_build_object('id',i.id,'invoiceNumber',i.invoice_number,'studentName',s.full_name,'academicMonth',i.academic_month,'payableAmount',i.payable_amount,'paidAmount',i.paid_amount,'balanceAmount',i.balance_amount,'status',i.status::text)) FROM public.invoices i JOIN public.students s ON s.id=i.student_id),'[]'::jsonb)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_teacher_snapshot()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_teacher UUID:=public.rise_teacher_id();
BEGIN
  IF v_teacher IS NULL OR NOT public.rise_pilot_active_role('teacher') THEN RAISE EXCEPTION 'Teacher role required' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'classes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',cs.id,'startsAt',cs.starts_at,'endsAt',cs.ends_at,'timezone',cs.timezone,'studentName',s.full_name,'subjectName',su.name,'studentSubjectLabel',s.full_name||' · '||su.name,'status',cs.status::text,'googleMeetUrl',cs.google_meet_url,'attendanceStatus',ca.status::text)) FROM public.class_sessions cs JOIN public.students s ON s.id=cs.student_id JOIN public.subjects su ON su.id=cs.subject_id LEFT JOIN public.class_attendance ca ON ca.class_session_id=cs.id WHERE cs.teacher_id=v_teacher),'[]'::jsonb),
    'students',coalesce((SELECT jsonb_agg(DISTINCT jsonb_build_object('id',s.id,'name',s.full_name,'className',c.display_name)) FROM public.teacher_assignments a JOIN public.students s ON s.id=a.student_id JOIN public.class_levels c ON c.id=s.class_level_id WHERE a.teacher_id=v_teacher AND a.status='active'),'[]'::jsonb)
  );
END
$$;

CREATE OR REPLACE FUNCTION public.rise_pilot_parent_snapshot()
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_parent UUID:=public.rise_parent_id();
BEGIN
  IF v_parent IS NULL OR NOT public.rise_pilot_active_role('parent') THEN RAISE EXCEPTION 'Parent role required' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object(
    'children',coalesce((SELECT jsonb_agg(jsonb_build_object('id',s.id,'name',s.full_name,'className',c.display_name,'syllabusName',y.name,'status',s.status::text)) FROM public.students s JOIN public.class_levels c ON c.id=s.class_level_id LEFT JOIN public.syllabuses y ON y.id=s.syllabus_id WHERE s.parent_id=v_parent),'[]'::jsonb),
    'classes',coalesce((SELECT jsonb_agg(jsonb_build_object('id',cs.id,'startsAt',cs.starts_at,'endsAt',cs.ends_at,'timezone',cs.timezone,'studentName',s.full_name,'teacherName',t.full_name,'subjectName',su.name,'status',cs.status::text,'googleMeetUrl',cs.google_meet_url)) FROM public.class_sessions cs JOIN public.students s ON s.id=cs.student_id JOIN public.teachers t ON t.id=cs.teacher_id JOIN public.subjects su ON su.id=cs.subject_id WHERE s.parent_id=v_parent),'[]'::jsonb),
    'invoices',coalesce((SELECT jsonb_agg(jsonb_build_object('id',i.id,'invoiceNumber',i.invoice_number,'studentName',s.full_name,'academicMonth',i.academic_month,'payableAmount',i.payable_amount,'paidAmount',i.paid_amount,'balanceAmount',i.balance_amount,'status',i.status::text)) FROM public.invoices i JOIN public.students s ON s.id=i.student_id WHERE i.parent_id=v_parent),'[]'::jsonb)
  );
END
$$;

-- All callable functions have a fixed search_path and perform role checks.
REVOKE ALL ON FUNCTION public.rise_pilot_context() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_link_parent(UUID,TEXT,TEXT,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_link_teacher(UUID,TEXT,TEXT,NUMERIC,SMALLINT,TIME,TIME,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_add_subject(TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_set_teacher_scope(UUID,TEXT,TEXT[],TEXT[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_approve_teacher(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_create_student(UUID,TEXT,UUID,UUID,TEXT,TEXT,UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_create_first_demo(UUID,UUID,UUID,UUID,TIMESTAMP,TIMESTAMP,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_create_repeat_demo(UUID,UUID,UUID,UUID,TIMESTAMP,TIMESTAMP,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_parent_record_consent(UUID,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_activate_student(UUID) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_assign_teacher(UUID,UUID,UUID,SMALLINT,TIME,TIME,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_schedule_class(UUID,TIMESTAMP,TIMESTAMP,TEXT,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_teacher_set_meet_link(UUID,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_teacher_mark_attendance(UUID,TEXT) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_create_invoice(UUID,DATE,NUMERIC,DATE) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_snapshot() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_teacher_snapshot() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rise_pilot_parent_snapshot() FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.rise_pilot_context() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_link_parent(UUID,TEXT,TEXT,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_link_teacher(UUID,TEXT,TEXT,NUMERIC,SMALLINT,TIME,TIME,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_add_subject(TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_set_teacher_scope(UUID,TEXT,TEXT[],TEXT[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_approve_teacher(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_create_student(UUID,TEXT,UUID,UUID,TEXT,TEXT,UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_create_first_demo(UUID,UUID,UUID,UUID,TIMESTAMP,TIMESTAMP,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_create_repeat_demo(UUID,UUID,UUID,UUID,TIMESTAMP,TIMESTAMP,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_parent_record_consent(UUID,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_activate_student(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_assign_teacher(UUID,UUID,UUID,SMALLINT,TIME,TIME,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_schedule_class(UUID,TIMESTAMP,TIMESTAMP,TEXT,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_teacher_set_meet_link(UUID,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_teacher_mark_attendance(UUID,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_create_invoice(UUID,DATE,NUMERIC,DATE) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_snapshot() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_teacher_snapshot() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_parent_snapshot() TO authenticated;
