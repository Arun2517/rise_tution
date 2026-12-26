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

-- One canonical root can have an enquiry alias, a student alias, or both after
-- admission. Merges redirect identities; booking rows keep their original ID.
CREATE TABLE public.demo_entitlements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  enquiry_id UUID UNIQUE REFERENCES public.enquiries(id) ON DELETE RESTRICT,
  student_id UUID UNIQUE REFERENCES public.students(id) ON DELETE RESTRICT,
  merged_into UUID REFERENCES public.demo_entitlements(id) ON DELETE RESTRICT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp(),
  CHECK ((enquiry_id IS NOT NULL) <> (student_id IS NOT NULL)),
  CHECK (merged_into IS NULL OR merged_into <> id)
);
ALTER TABLE public.demo_entitlements ENABLE ROW LEVEL SECURITY;
INSERT INTO public.demo_entitlements(enquiry_id) SELECT id FROM public.enquiries;
INSERT INTO public.demo_entitlements(student_id) SELECT id FROM public.students;

CREATE FUNCTION public.rise_create_demo_entitlement_alias() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
BEGIN
  IF TG_TABLE_NAME='enquiries' THEN
    INSERT INTO public.demo_entitlements(enquiry_id) VALUES(NEW.id);
  ELSIF TG_TABLE_NAME='students' THEN
    INSERT INTO public.demo_entitlements(student_id) VALUES(NEW.id);
  ELSE
    RAISE EXCEPTION 'Unsupported demo entitlement alias table';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER enquiry_demo_entitlement_create AFTER INSERT ON public.enquiries
  FOR EACH ROW EXECUTE FUNCTION public.rise_create_demo_entitlement_alias();
CREATE TRIGGER student_demo_entitlement_create AFTER INSERT ON public.students
  FOR EACH ROW EXECUTE FUNCTION public.rise_create_demo_entitlement_alias();
REVOKE ALL ON FUNCTION public.rise_create_demo_entitlement_alias() FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.rise_demo_entitlement_root(target_id UUID) RETURNS UUID
LANGUAGE sql STABLE SECURITY INVOKER SET search_path = '' AS $$
  WITH RECURSIVE chain(id, merged_into) AS (
    SELECT e.id,e.merged_into FROM public.demo_entitlements e WHERE e.id=target_id
    UNION ALL
    SELECT parent.id,parent.merged_into FROM public.demo_entitlements parent
      JOIN chain child ON parent.id=child.merged_into
  )
  SELECT id FROM chain WHERE merged_into IS NULL LIMIT 1
$$;
REVOKE ALL ON FUNCTION public.rise_demo_entitlement_root(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.rise_demo_entitlement_root(UUID) TO service_role;

-- Existing admitted enquiry/student pairs start with one root. New admissions
-- use the same redirect operation in migration 008.
UPDATE public.demo_entitlements AS student_alias
SET merged_into=enquiry_alias.id
FROM public.enquiries e
JOIN public.demo_entitlements enquiry_alias ON enquiry_alias.enquiry_id=e.id
WHERE student_alias.student_id=e.admitted_student_id AND student_alias.merged_into IS NULL;

ALTER TABLE public.demo_bookings
  ADD COLUMN demo_entitlement_id UUID,
  ADD COLUMN attendance TEXT NOT NULL DEFAULT 'not_recorded',
  ADD COLUMN parent_feedback TEXT NOT NULL DEFAULT '',
  ADD COLUMN follow_up_status TEXT NOT NULL DEFAULT 'not_started',
  ADD COLUMN google_meet_url TEXT,
  ADD COLUMN is_free_introductory BOOLEAN NOT NULL DEFAULT true,
  ADD COLUMN repeat_approval_id UUID,
  ADD CONSTRAINT demo_attendance_status CHECK (attendance IN ('not_recorded','attended','student_absent','teacher_absent','cancelled')),
  ADD CONSTRAINT demo_followup_status CHECK (follow_up_status IN ('not_started','contacted','awaiting_parent','converted','closed')),
  ADD CONSTRAINT demo_meet_https CHECK (google_meet_url IS NULL OR google_meet_url ~ '^https://meet\.google\.com/');

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.demo_bookings d
    JOIN public.demo_entitlements e ON e.enquiry_id=d.enquiry_id
    JOIN public.demo_entitlements s ON s.student_id=d.student_id
    WHERE public.rise_demo_entitlement_root(e.id) IS DISTINCT FROM public.rise_demo_entitlement_root(s.id)
  ) THEN
    RAISE EXCEPTION 'A demo enquiry/student pair has separate entitlement roots; review before migration 006';
  END IF;
END
$$;

UPDATE public.demo_bookings d
SET demo_entitlement_id=coalesce(
  (SELECT e.id FROM public.demo_entitlements e WHERE e.enquiry_id=d.enquiry_id),
  (SELECT s.id FROM public.demo_entitlements s WHERE s.student_id=d.student_id)
);
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM public.demo_bookings WHERE demo_entitlement_id IS NULL) THEN
    RAISE EXCEPTION 'A demo booking could not be assigned an entitlement';
  END IF;
END $$;
ALTER TABLE public.demo_bookings
  ALTER COLUMN demo_entitlement_id SET NOT NULL,
  ADD CONSTRAINT demo_booking_entitlement_fk FOREIGN KEY (demo_entitlement_id)
    REFERENCES public.demo_entitlements(id) ON DELETE RESTRICT;

CREATE TABLE public.demo_repeat_approvals (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  demo_booking_id UUID NOT NULL UNIQUE REFERENCES public.demo_bookings(id) DEFERRABLE INITIALLY DEFERRED,
  entitlement_id UUID NOT NULL REFERENCES public.demo_entitlements(id) ON DELETE RESTRICT,
  approved_by UUID NOT NULL REFERENCES public.users(id),
  approved_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE public.demo_repeat_approvals ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.demo_entitlements, public.demo_repeat_approvals FROM anon, authenticated;
ALTER TABLE public.demo_bookings
  ADD CONSTRAINT demo_booking_repeat_approval_fk FOREIGN KEY (repeat_approval_id)
    REFERENCES public.demo_repeat_approvals(id) DEFERRABLE INITIALLY DEFERRED;
CREATE UNIQUE INDEX demo_one_unapproved_free_intro_per_identity
  ON public.demo_bookings(demo_entitlement_id)
  WHERE is_free_introductory AND repeat_approval_id IS NULL
    AND status IN ('requested','confirmed','rescheduled','completed');
CREATE INDEX demo_free_entitlement_history_idx
  ON public.demo_bookings(demo_entitlement_id,starts_at)
  WHERE is_free_introductory AND status IN ('requested','confirmed','rescheduled','completed');

CREATE FUNCTION public.rise_validate_demo_repeat_approval() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.users u
    JOIN public.user_roles ur ON ur.user_id=u.id
    JOIN public.roles r ON r.id=ur.role_id
    WHERE u.id=NEW.approved_by AND u.status='active' AND r.role_key='admin'
  ) THEN RAISE EXCEPTION 'Repeat-demo approval requires an active administrator'; END IF;
  NEW.approved_at:=clock_timestamp();
  RETURN NEW;
END
$$;
CREATE TRIGGER demo_repeat_approval_admin_check BEFORE INSERT ON public.demo_repeat_approvals
  FOR EACH ROW EXECUTE FUNCTION public.rise_validate_demo_repeat_approval();
CREATE TRIGGER demo_repeat_approvals_append_only BEFORE UPDATE OR DELETE ON public.demo_repeat_approvals
  FOR EACH ROW EXECUTE FUNCTION public.rise_block_audit_mutation();
REVOKE ALL ON FUNCTION public.rise_validate_demo_repeat_approval() FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.rise_guard_demo_entitlement() RETURNS trigger
LANGUAGE plpgsql SECURITY INVOKER SET search_path = '' AS $$
DECLARE v_enquiry UUID; v_student UUID; v_root UUID; v_locked UUID; v_prior BOOLEAN; v_approval UUID;
BEGIN
  IF TG_OP='UPDATE' THEN
    IF NEW.enquiry_id IS DISTINCT FROM OLD.enquiry_id OR NEW.student_id IS DISTINCT FROM OLD.student_id
       OR NEW.demo_entitlement_id IS DISTINCT FROM OLD.demo_entitlement_id
       OR NEW.is_free_introductory IS DISTINCT FROM OLD.is_free_introductory THEN
      RAISE EXCEPTION 'Demo identity, entitlement and free-introductory status are immutable';
    END IF;
    IF NEW.repeat_approval_id IS DISTINCT FROM OLD.repeat_approval_id THEN
      RAISE EXCEPTION 'A repeat approval cannot be changed or removed';
    END IF;
    IF OLD.status='completed' AND NEW.status<>'completed' THEN
      RAISE EXCEPTION 'A completed demo cannot be reopened or cancelled';
    END IF;
  END IF;
  IF NEW.enquiry_id IS NOT NULL THEN
    SELECT public.rise_demo_entitlement_root(e.id) INTO v_enquiry
    FROM public.demo_entitlements e WHERE e.enquiry_id=NEW.enquiry_id;
    IF v_enquiry IS NULL THEN RAISE EXCEPTION 'Enquiry has no demo entitlement'; END IF;
  END IF;
  IF NEW.student_id IS NOT NULL THEN
    SELECT public.rise_demo_entitlement_root(s.id) INTO v_student
    FROM public.demo_entitlements s WHERE s.student_id=NEW.student_id;
    IF v_student IS NULL THEN RAISE EXCEPTION 'Student has no demo entitlement'; END IF;
  END IF;
  IF v_enquiry IS NOT NULL AND v_student IS NOT NULL AND v_enquiry<>v_student THEN
    RAISE EXCEPTION 'Enquiry and student resolve to different demo entitlements';
  END IF;
  v_root:=coalesce(v_enquiry,v_student);
  IF v_root IS NULL THEN RAISE EXCEPTION 'Demo must identify an enquiry or student'; END IF;
  LOOP
    v_root:=public.rise_demo_entitlement_root(v_root);
    SELECT id INTO v_locked FROM public.demo_entitlements WHERE id=v_root FOR UPDATE;
    IF v_locked IS NULL THEN RAISE EXCEPTION 'Demo entitlement no longer exists'; END IF;
    IF public.rise_demo_entitlement_root(v_locked)=v_locked THEN EXIT; END IF;
    v_root:=public.rise_demo_entitlement_root(v_locked);
  END LOOP;
  IF TG_OP='INSERT' THEN NEW.demo_entitlement_id:=v_root;
  ELSIF public.rise_demo_entitlement_root(OLD.demo_entitlement_id)<>v_root THEN
    -- Existing booking identity stays immutable across later entitlement merges.
    IF public.rise_demo_entitlement_root(OLD.demo_entitlement_id)<>public.rise_demo_entitlement_root(v_root) THEN
      RAISE EXCEPTION 'Existing demo identity cannot be reassigned';
    END IF;
  END IF;
  IF NEW.is_free_introductory AND NEW.status IN ('requested','confirmed','rescheduled','completed') THEN
    WITH RECURSIVE members(id) AS (
      SELECT v_root UNION ALL
      SELECT e.id FROM public.demo_entitlements e JOIN members m ON e.merged_into=m.id
    )
    SELECT EXISTS (
      SELECT 1 FROM public.demo_bookings d JOIN members m ON m.id=d.demo_entitlement_id
      WHERE d.id IS DISTINCT FROM NEW.id AND d.is_free_introductory
        AND d.status IN ('requested','confirmed','rescheduled','completed')
    ) INTO v_prior;
    IF v_prior AND NEW.repeat_approval_id IS NULL THEN
      RAISE EXCEPTION 'A repeat free demo requires one-time administrator approval';
    ELSIF NOT v_prior AND NEW.repeat_approval_id IS NOT NULL THEN
      RAISE EXCEPTION 'The first free demo cannot consume repeat approval';
    END IF;
    IF NEW.repeat_approval_id IS NOT NULL THEN
      SELECT a.id INTO v_approval FROM public.demo_repeat_approvals a
      JOIN public.users u ON u.id=a.approved_by
      JOIN public.user_roles ur ON ur.user_id=u.id
      JOIN public.roles r ON r.id=ur.role_id
      WHERE a.id=NEW.repeat_approval_id AND a.demo_booking_id=NEW.id
        AND public.rise_demo_entitlement_root(a.entitlement_id)=v_root
        AND u.status='active' AND r.role_key='admin';
      IF v_approval IS NULL THEN RAISE EXCEPTION 'Approval is invalid, reused, or not from an active administrator'; END IF;
    END IF;
  ELSIF NEW.repeat_approval_id IS NOT NULL THEN
    RAISE EXCEPTION 'Repeat approval may only be attached to a free introductory demo';
  END IF;
  RETURN NEW;
END
$$;
CREATE TRIGGER demo_booking_entitlement_guard BEFORE INSERT OR UPDATE ON public.demo_bookings
  FOR EACH ROW EXECUTE FUNCTION public.rise_guard_demo_entitlement();
REVOKE ALL ON FUNCTION public.rise_guard_demo_entitlement() FROM PUBLIC, anon, authenticated;

CREATE FUNCTION public.rise_merge_student_demo_entitlement(p_enquiry_id UUID,p_student_id UUID)
RETURNS VOID LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE v_enquiry UUID; v_student UUID; v_unapproved BIGINT;
BEGIN
  IF auth.uid() IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.users u JOIN public.user_roles ur ON ur.user_id=u.id
    JOIN public.roles r ON r.id=ur.role_id
    WHERE u.id=auth.uid() AND u.status='active' AND r.role_key='admin'
  ) THEN RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501'; END IF;
  SELECT id INTO v_enquiry FROM public.demo_entitlements WHERE enquiry_id=p_enquiry_id;
  SELECT id INTO v_student FROM public.demo_entitlements WHERE student_id=p_student_id;
  IF v_enquiry IS NULL OR v_student IS NULL THEN RAISE EXCEPTION 'Both enquiry and student entitlements must exist'; END IF;
  PERFORM 1 FROM public.demo_entitlements
    WHERE id IN (public.rise_demo_entitlement_root(v_enquiry),public.rise_demo_entitlement_root(v_student))
    ORDER BY id FOR UPDATE;
  v_enquiry:=public.rise_demo_entitlement_root(v_enquiry);
  v_student:=public.rise_demo_entitlement_root(v_student);
  UPDATE public.enquiries SET admitted_student_id=p_student_id
    WHERE id=p_enquiry_id AND (admitted_student_id IS NULL OR admitted_student_id=p_student_id);
  IF NOT FOUND THEN RAISE EXCEPTION 'Enquiry is already linked to a different student'; END IF;
  IF v_enquiry=v_student THEN RETURN; END IF;
  WITH RECURSIVE roots(id) AS (VALUES(v_enquiry),(v_student)),
  members(id) AS (
    SELECT id FROM roots
    UNION
    SELECT e.id FROM public.demo_entitlements e JOIN members m ON e.merged_into=m.id
  )
  SELECT count(*) INTO v_unapproved FROM public.demo_bookings d
  JOIN members m ON m.id=d.demo_entitlement_id
  WHERE d.is_free_introductory AND d.repeat_approval_id IS NULL
    AND d.status IN ('requested','confirmed','rescheduled','completed');
  IF v_unapproved>1 THEN RAISE EXCEPTION 'Resolve duplicate unapproved free demos before linking admission'; END IF;
  UPDATE public.demo_entitlements SET merged_into=v_enquiry WHERE id=v_student AND merged_into IS NULL;
  IF v_enquiry<>v_student AND NOT FOUND THEN RAISE EXCEPTION 'Student entitlement changed during admission; retry'; END IF;
END
$$;
REVOKE ALL ON FUNCTION public.rise_merge_student_demo_entitlement(UUID,UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rise_merge_student_demo_entitlement(UUID,UUID) TO authenticated;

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
