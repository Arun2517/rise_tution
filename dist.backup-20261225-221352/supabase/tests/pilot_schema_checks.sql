-- Read-only post-deployment structural/security checks for migrations 001-008.
-- This file does not create fixtures or change database state.
DO $$
DECLARE
  v_missing TEXT[] := ARRAY[]::TEXT[];
  v_table TEXT;
  v_function TEXT;
  v_oid OID;
BEGIN
  FOREACH v_table IN ARRAY ARRAY[
    'public.users','public.user_roles','public.parents','public.teachers',
    'public.students','public.teacher_assignments','public.class_sessions',
    'public.class_attendance','public.invoices','public.student_consent_events',
    'public.demo_entitlements','public.demo_repeat_approvals'
  ] LOOP
    IF to_regclass(v_table) IS NULL THEN v_missing:=array_append(v_missing,v_table); END IF;
  END LOOP;
  IF cardinality(v_missing)>0 THEN RAISE EXCEPTION 'Missing required relations: %',v_missing; END IF;

  FOREACH v_function IN ARRAY ARRAY[
    'public.rise_pilot_context()','public.rise_pilot_admin_snapshot()',
    'public.rise_pilot_teacher_snapshot()','public.rise_pilot_parent_snapshot()',
    'public.rise_pilot_admin_link_parent(uuid,text,text,text)',
    'public.rise_pilot_admin_link_teacher(uuid,text,text,numeric,smallint,time without time zone,time without time zone,text)',
    'public.rise_pilot_admin_create_student(uuid,text,uuid,uuid,text,text)',
    'public.rise_pilot_admin_assign_teacher(uuid,uuid,uuid,smallint,time without time zone,time without time zone,text)',
    'public.rise_pilot_admin_schedule_class(uuid,timestamp without time zone,timestamp without time zone,text,text)',
    'public.rise_pilot_teacher_mark_attendance(uuid,text)',
    'public.rise_pilot_teacher_set_meet_link(uuid,text)',
    'public.rise_pilot_admin_create_invoice(uuid,date,numeric,date)',
    'public.rise_pilot_parent_record_consent(uuid,text)'
  ] LOOP
    IF to_regprocedure(v_function) IS NULL THEN v_missing:=array_append(v_missing,v_function); END IF;
  END LOOP;
  IF cardinality(v_missing)>0 THEN RAISE EXCEPTION 'Missing required RPCs: %',v_missing; END IF;

  FOREACH v_table IN ARRAY ARRAY[
    'public.users','public.user_roles','public.parents','public.teachers',
    'public.students','public.teacher_assignments','public.class_sessions',
    'public.class_attendance','public.invoices','public.payments',
    'public.student_consent_events','public.demo_entitlements','public.demo_repeat_approvals'
  ] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid=to_regclass(v_table)) THEN
      RAISE EXCEPTION 'RLS is disabled on %',v_table;
    END IF;
    IF has_table_privilege('anon',to_regclass(v_table),'SELECT,INSERT,UPDATE,DELETE')
       OR has_table_privilege('authenticated',to_regclass(v_table),'SELECT,INSERT,UPDATE,DELETE') THEN
      RAISE EXCEPTION 'Browser table privileges are present on %',v_table;
    END IF;
  END LOOP;

  FOR v_oid IN SELECT p.oid FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname LIKE 'rise_pilot_%'
  LOOP
    IF NOT has_function_privilege('authenticated',v_oid,'EXECUTE') THEN
      RAISE EXCEPTION 'Authenticated role cannot execute expected pilot RPC %',v_oid::regprocedure;
    END IF;
    IF has_function_privilege('anon',v_oid,'EXECUTE') THEN
      RAISE EXCEPTION 'Anonymous role can execute pilot RPC %',v_oid::regprocedure;
    END IF;
    IF EXISTS (SELECT 1 FROM aclexplode(coalesce((SELECT proacl FROM pg_proc WHERE oid=v_oid),acldefault('f'::"char",v_oid))) a
      WHERE a.grantee=0 AND a.privilege_type='EXECUTE') THEN
      RAISE EXCEPTION 'PUBLIC can execute pilot RPC %',v_oid::regprocedure;
    END IF;
    IF NOT (SELECT prosecdef FROM pg_proc WHERE oid=v_oid) THEN
      RAISE EXCEPTION 'Pilot RPC is not SECURITY DEFINER: %',v_oid::regprocedure;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_proc p, unnest(coalesce(p.proconfig,ARRAY[]::TEXT[])) cfg
      WHERE p.oid=v_oid AND cfg='search_path=""') THEN
      RAISE EXCEPTION 'Pilot RPC does not pin an empty search_path: %',v_oid::regprocedure;
    END IF;
  END LOOP;
END
$$;

SELECT 'RISE pilot schema/security catalog checks passed' AS result;

-- Storage inventory only: confirms the four target buckets exist and are private.
SELECT id,name,public,file_size_limit,allowed_mime_types
FROM storage.buckets
WHERE id IN ('rise-payment-proofs','rise-payment-receipts','rise-payment-settings','rise-teacher-media')
ORDER BY id;
