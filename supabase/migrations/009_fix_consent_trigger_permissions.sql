-- Run after migrations 001-008. This migration changes only the execution
-- security and ownership of the deferred consent snapshot trigger function.
-- It intentionally does not change RLS, table grants, or trigger definitions.

DO $preflight$
DECLARE
  v_students_owner OID;
  v_events_owner OID;
  v_function_oid OID;
BEGIN
  SELECT c.relowner INTO v_students_owner
  FROM pg_catalog.pg_class c
  WHERE c.oid = pg_catalog.to_regclass('public.students')
    AND c.relkind IN ('r', 'p');

  SELECT c.relowner INTO v_events_owner
  FROM pg_catalog.pg_class c
  WHERE c.oid = pg_catalog.to_regclass('public.student_consent_events')
    AND c.relkind IN ('r', 'p');

  v_function_oid := pg_catalog.to_regprocedure('public.rise_check_consent_snapshot()');

  IF v_students_owner IS NULL OR v_events_owner IS NULL OR v_function_oid IS NULL THEN
    RAISE EXCEPTION 'Migration 009 requires public.students, public.student_consent_events, and public.rise_check_consent_snapshot()';
  END IF;

  IF v_students_owner <> v_events_owner THEN
    RAISE EXCEPTION 'Migration 009 requires public.students and public.student_consent_events to have the same owner';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_class c
    WHERE c.oid IN (
      pg_catalog.to_regclass('public.students'),
      pg_catalog.to_regclass('public.student_consent_events')
    )
      AND c.relforcerowsecurity
  ) THEN
    RAISE EXCEPTION 'Migration 009 will not proceed while either consent table has FORCE ROW LEVEL SECURITY enabled';
  END IF;
END
$preflight$;

CREATE OR REPLACE FUNCTION public.rise_check_consent_snapshot() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_student UUID;
  v_status TEXT;
  v_at TIMESTAMPTZ;
  v_snapshot TEXT;
  v_snapshot_at TIMESTAMPTZ;
BEGIN
  IF TG_TABLE_NAME = 'student_consent_events' THEN
    v_student := NEW.student_id;
  ELSE
    v_student := NEW.id;
  END IF;

  SELECT s.parent_consent_status, s.parent_consent_recorded_at
    INTO v_snapshot, v_snapshot_at
  FROM public.students AS s
  WHERE s.id = v_student;

  SELECT e.consent_status, e.recorded_at
    INTO v_status, v_at
  FROM public.student_consent_events AS e
  WHERE e.student_id = v_student
  ORDER BY e.recorded_at DESC, e.id DESC
  LIMIT 1;

  IF NOT FOUND THEN
    IF v_snapshot IS DISTINCT FROM 'not_recorded' OR v_snapshot_at IS NOT NULL THEN
      RAISE EXCEPTION 'Consent snapshot has no matching consent event';
    END IF;
  ELSIF v_snapshot IS DISTINCT FROM v_status OR v_snapshot_at IS DISTINCT FROM v_at THEN
    RAISE EXCEPTION 'Student consent snapshot must match the latest append-only event';
  END IF;

  RETURN NULL;
END
$function$;

DO $owner$
DECLARE
  v_owner_name NAME;
  v_function_oid OID;
BEGIN
  SELECT r.rolname INTO v_owner_name
  FROM pg_catalog.pg_class students
  JOIN pg_catalog.pg_class events
    ON events.oid = pg_catalog.to_regclass('public.student_consent_events')
  JOIN pg_catalog.pg_roles r ON r.oid = students.relowner
  WHERE students.oid = pg_catalog.to_regclass('public.students')
    AND students.relowner = events.relowner;

  IF v_owner_name IS NULL THEN
    RAISE EXCEPTION 'Could not resolve the common owner of the consent tables';
  END IF;

  EXECUTE format(
    'ALTER FUNCTION public.rise_check_consent_snapshot() OWNER TO %I',
    v_owner_name
  );

  v_function_oid := pg_catalog.to_regprocedure('public.rise_check_consent_snapshot()');

  IF NOT EXISTS (
    SELECT 1
    FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_class students
      ON students.oid = pg_catalog.to_regclass('public.students')
    JOIN pg_catalog.pg_class events
      ON events.oid = pg_catalog.to_regclass('public.student_consent_events')
    WHERE p.oid = v_function_oid
      AND p.proowner = students.relowner
      AND p.proowner = events.relowner
      AND p.prosecdef
      AND 'search_path=""' = ANY (coalesce(p.proconfig, ARRAY[]::TEXT[]))
      AND pg_catalog.has_schema_privilege(p.proowner, 'public', 'USAGE')
      AND pg_catalog.has_table_privilege(p.proowner, students.oid, 'SELECT')
      AND pg_catalog.has_table_privilege(p.proowner, events.oid, 'SELECT')
      AND NOT students.relforcerowsecurity
      AND NOT events.relforcerowsecurity
  ) THEN
    RAISE EXCEPTION 'Consent trigger function owner/security verification failed';
  END IF;
END
$owner$;

REVOKE ALL ON FUNCTION public.rise_check_consent_snapshot()
  FROM PUBLIC, anon, authenticated;
