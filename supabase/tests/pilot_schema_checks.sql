-- One SELECT-only post-deployment report for migrations 001-010.
-- Run with `supabase db query --remote --read-only --file ...` only after
-- confirming the linked target is the development project. No business rows
-- or Storage object names are selected.
WITH
required_relations(name) AS (VALUES
  ('public.users'),('public.user_roles'),('public.parents'),('public.teachers'),
  ('public.students'),('public.enquiries'),('public.demo_bookings'),
  ('public.demo_entitlements'),('public.demo_repeat_approvals'),
  ('public.teacher_assignments'),('public.class_sessions'),('public.class_attendance'),
  ('public.payment_settings'),('public.invoices'),('public.payments'),
  ('public.payment_proofs'),('public.payment_verifications'),('public.payment_receipts'),
  ('public.payment_status_events'),
  ('public.student_consent_events')
),
required_rpcs(name) AS (VALUES
  ('public.rise_pilot_context()'),('public.rise_pilot_admin_snapshot()'),
  ('public.rise_pilot_teacher_snapshot()'),('public.rise_pilot_parent_snapshot()'),
  ('public.rise_pilot_admin_link_parent(uuid,text,text,text)'),
  ('public.rise_pilot_admin_link_teacher(uuid,text,text,numeric,smallint,time without time zone,time without time zone,text)'),
  ('public.rise_pilot_admin_add_subject(text)'),
  ('public.rise_pilot_admin_set_teacher_scope(uuid,text,text[],text[])'),
  ('public.rise_pilot_admin_approve_teacher(uuid)'),
  ('public.rise_pilot_admin_create_student(uuid,text,uuid,uuid,text,text,uuid)'),
  ('public.rise_pilot_admin_create_first_demo(uuid,uuid,uuid,uuid,timestamp without time zone,timestamp without time zone,text)'),
  ('public.rise_pilot_admin_create_repeat_demo(uuid,uuid,uuid,uuid,timestamp without time zone,timestamp without time zone,text)'),
  ('public.rise_pilot_parent_record_consent(uuid,text)'),
  ('public.rise_pilot_admin_activate_student(uuid)'),
  ('public.rise_pilot_admin_assign_teacher(uuid,uuid,uuid,smallint,time without time zone,time without time zone,text)'),
  ('public.rise_pilot_admin_schedule_class(uuid,timestamp without time zone,timestamp without time zone,text,text)'),
  ('public.rise_pilot_teacher_mark_attendance(uuid,text)'),
  ('public.rise_pilot_teacher_set_meet_link(uuid,text)'),
  ('public.rise_pilot_admin_create_invoice(uuid,date,numeric,date)'),
  ('public.rise_pilot_admin_teacher_availability(uuid)'),
  ('public.rise_pilot_parent_begin_payment_proof(uuid,numeric,public.payment_method,text,date,text,uuid)'),
  ('public.rise_pilot_parent_attach_payment_proof(uuid,text,text,text,bigint,text)'),
  ('public.rise_pilot_parent_payment_snapshot()'),
  ('public.rise_pilot_admin_payment_snapshot()'),
  ('public.rise_pilot_admin_verify_payment(uuid,public.payment_decision,numeric,numeric,text,text)')
),
expected_buckets(id) AS (VALUES
  ('rise-payment-proofs'),('rise-payment-receipts'),('rise-payment-settings'),('rise-teacher-media')
),
required_storage_policies(name,cmd,qual_terms,check_terms) AS (VALUES
  ('rise_payment_proof_parent_read','SELECT',ARRAY['rise-payment-proofs','foldername(name)','parents','rise_parent_id()','payments','rise_parent_owns_payment_path'],ARRAY[]::TEXT[]),
  ('rise_payment_proof_parent_insert','INSERT',ARRAY[]::TEXT[],ARRAY['rise-payment-proofs','foldername(name)','parents','rise_parent_id()','payments','rise_parent_owns_payment_path']),
  ('rise_payment_proof_admin_all','ALL',ARRAY['rise-payment-proofs','rise_is_admin()'],ARRAY['rise-payment-proofs','rise_is_admin()']),
  ('rise_receipt_parent_read','SELECT',ARRAY['rise-payment-receipts','foldername(name)','parents','rise_parent_id()','invoices','rise_parent_owns_invoice_path'],ARRAY[]::TEXT[]),
  ('rise_receipt_admin_all','ALL',ARRAY['rise-payment-receipts','rise_is_admin()'],ARRAY['rise-payment-receipts','rise_is_admin()']),
  ('rise_payment_settings_admin_all','ALL',ARRAY['rise-payment-settings','rise_is_admin()'],ARRAY['rise-payment-settings','rise_is_admin()']),
  ('rise_teacher_media_self_read','SELECT',ARRAY['rise-teacher-media','foldername(name)','teachers','rise_teacher_id()'],ARRAY[]::TEXT[]),
  ('rise_teacher_media_admin_all','ALL',ARRAY['rise-teacher-media','rise_is_admin()'],ARRAY['rise-teacher-media','rise_is_admin()'])
),
relation_checks AS (
  SELECT 'relation'::TEXT AS section,r.name::TEXT AS item,
    to_regclass(r.name) IS NOT NULL AS passed,
    CASE WHEN to_regclass(r.name) IS NULL THEN 'missing' ELSE 'present' END::TEXT AS detail
  FROM required_relations r
),
rls_checks AS (
  SELECT 'RLS'::TEXT AS section,r.name::TEXT AS item,
    coalesce(c.relrowsecurity,false) AS passed,
    CASE WHEN c.oid IS NULL THEN 'relation missing'
      WHEN c.relrowsecurity THEN 'RLS enabled' ELSE 'RLS disabled' END::TEXT AS detail
  FROM required_relations r LEFT JOIN pg_class c ON c.oid=to_regclass(r.name)
),
rpc_checks AS (
  SELECT 'RPC exists'::TEXT AS section,r.name::TEXT AS item,
    to_regprocedure(r.name) IS NOT NULL AS passed,
    CASE WHEN to_regprocedure(r.name) IS NULL THEN 'missing' ELSE 'present' END::TEXT AS detail
  FROM required_rpcs r
),
internal_demo_helper_check AS (
  SELECT 'internal helper security'::TEXT AS section,
    'public.rise_create_demo_internal(boolean,uuid,uuid,uuid,uuid,timestamp without time zone,timestamp without time zone,text)'::TEXT AS item,
    CASE WHEN p.oid IS NULL THEN false ELSE
      p.prosecdef
      AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))
      AND NOT has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f'::"char",p.oid))) a
        WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
      ) END AS passed,
    'must exist; SECURITY DEFINER; empty search_path; no EXECUTE for PUBLIC, anon, or authenticated'::TEXT AS detail
  FROM (VALUES (to_regprocedure('public.rise_create_demo_internal(boolean,uuid,uuid,uuid,uuid,timestamp without time zone,timestamp without time zone,text)'))) expected(oid)
  LEFT JOIN pg_proc p ON p.oid=expected.oid
),
payment_proof_append_only_check AS (
  SELECT 'payment proof audit'::TEXT AS section,'payment_proofs_append_only'::TEXT AS item,
    EXISTS (
      SELECT 1 FROM pg_trigger t
      WHERE t.tgrelid=to_regclass('public.payment_proofs')
        AND t.tgname='payment_proofs_append_only'
        AND NOT t.tgisinternal AND t.tgenabled<>'D'
        AND (t.tgtype & 1)=1 AND (t.tgtype & 2)=2
        AND (t.tgtype & 8)=8 AND (t.tgtype & 16)=16
        AND t.tgfoid=to_regprocedure('public.rise_block_audit_mutation()')
    ) AS passed,
    'payment proof records must have an enabled BEFORE UPDATE OR DELETE append-only trigger'::TEXT AS detail
),
payment_status_audit_check AS (
  SELECT 'payment status audit'::TEXT AS section,'payment_status_audit'::TEXT AS item,
    p.oid IS NOT NULL AND p.prosecdef
      AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))
      AND NOT has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f'::"char",p.oid))) a
        WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
      )
      AND EXISTS (
        SELECT 1 FROM pg_trigger t WHERE t.tgrelid=to_regclass('public.payments')
          AND t.tgname='payment_status_audit' AND NOT t.tgisinternal AND t.tgenabled<>'D'
          AND (t.tgtype & 1)=1 AND (t.tgtype & 2)=0
          AND (t.tgtype & 4)=4 AND (t.tgtype & 16)=16
          AND t.tgfoid=p.oid
      )
      AND EXISTS (
        SELECT 1 FROM pg_trigger t WHERE t.tgrelid=to_regclass('public.payment_status_events')
          AND t.tgname='payment_status_events_append_only' AND NOT t.tgisinternal AND t.tgenabled<>'D'
          AND (t.tgtype & 1)=1 AND (t.tgtype & 2)=2
          AND (t.tgtype & 8)=8 AND (t.tgtype & 16)=16
          AND t.tgfoid=to_regprocedure('public.rise_block_audit_mutation()')
      ) AS passed,
    'status trigger must be SECURITY DEFINER, fixed search_path, non-callable by browser roles; status audit and append-only triggers must exist'::TEXT AS detail
  FROM (VALUES (to_regprocedure('public.rise_log_payment_status_event()'))) expected(oid)
  LEFT JOIN pg_proc p ON p.oid=expected.oid
),
consent_trigger_security_check AS (
  SELECT 'consent trigger security'::TEXT AS section,
    'public.rise_check_consent_snapshot()'::TEXT AS item,
    CASE WHEN p.oid IS NULL OR students.oid IS NULL OR events.oid IS NULL THEN false ELSE
      p.prosecdef
      AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))
      AND p.proowner=students.relowner
      AND p.proowner=events.relowner
      AND has_schema_privilege(p.proowner,'public','USAGE')
      AND has_table_privilege(p.proowner,students.oid,'SELECT')
      AND has_table_privilege(p.proowner,events.oid,'SELECT')
      AND NOT students.relforcerowsecurity
      AND NOT events.relforcerowsecurity
      AND NOT has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f'::"char",p.oid))) a
        WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
      ) END AS passed,
    'must be SECURITY DEFINER with empty search_path; owned by both consent table owner; owner can SELECT; no FORCE RLS; no PUBLIC/anon/authenticated EXECUTE'::TEXT AS detail
  FROM (VALUES (to_regprocedure('public.rise_check_consent_snapshot()'))) expected(oid)
  LEFT JOIN pg_proc p ON p.oid=expected.oid
  LEFT JOIN pg_class students ON students.oid=to_regclass('public.students')
  LEFT JOIN pg_class events ON events.oid=to_regclass('public.student_consent_events')
),
table_privilege_checks AS (
  SELECT 'direct table privileges'::TEXT AS section,r.name::TEXT AS item,
    NOT (has_table_privilege('anon',to_regclass(r.name),'SELECT')
      OR has_table_privilege('anon',to_regclass(r.name),'INSERT')
      OR has_table_privilege('anon',to_regclass(r.name),'UPDATE')
      OR has_table_privilege('anon',to_regclass(r.name),'DELETE')
      OR has_table_privilege('anon',to_regclass(r.name),'TRUNCATE')
      OR has_table_privilege('anon',to_regclass(r.name),'REFERENCES')
      OR has_table_privilege('anon',to_regclass(r.name),'TRIGGER')
      OR has_table_privilege('authenticated',to_regclass(r.name),'SELECT')
      OR has_table_privilege('authenticated',to_regclass(r.name),'INSERT')
      OR has_table_privilege('authenticated',to_regclass(r.name),'UPDATE')
      OR has_table_privilege('authenticated',to_regclass(r.name),'DELETE')
      OR has_table_privilege('authenticated',to_regclass(r.name),'TRUNCATE')
      OR has_table_privilege('authenticated',to_regclass(r.name),'REFERENCES')
      OR has_table_privilege('authenticated',to_regclass(r.name),'TRIGGER')) AS passed,
    'anon and authenticated must have no direct table privileges'::TEXT AS detail
  FROM required_relations r WHERE to_regclass(r.name) IS NOT NULL
),
column_privilege_checks AS (
  SELECT 'direct column privileges'::TEXT AS section,r.name||'.'||a.attname AS item,
    NOT (has_column_privilege('anon',to_regclass(r.name),a.attname,'SELECT')
      OR has_column_privilege('anon',to_regclass(r.name),a.attname,'INSERT')
      OR has_column_privilege('anon',to_regclass(r.name),a.attname,'UPDATE')
      OR has_column_privilege('anon',to_regclass(r.name),a.attname,'REFERENCES')
      OR has_column_privilege('authenticated',to_regclass(r.name),a.attname,'SELECT')
      OR has_column_privilege('authenticated',to_regclass(r.name),a.attname,'INSERT')
      OR has_column_privilege('authenticated',to_regclass(r.name),a.attname,'UPDATE')
      OR has_column_privilege('authenticated',to_regclass(r.name),a.attname,'REFERENCES')) AS passed,
    'anon and authenticated must have no direct column SELECT/INSERT/UPDATE/REFERENCES'::TEXT AS detail
  FROM required_relations r JOIN pg_attribute a ON a.attrelid=to_regclass(r.name)
  WHERE a.attnum>0 AND NOT a.attisdropped
),
function_security_checks AS (
  SELECT 'RPC security'::TEXT AS section,p.oid::regprocedure::TEXT AS item,
    p.prosecdef
      AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))
      AND has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f'::"char",p.oid))) a
        WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
      ) AS passed,
    'SECURITY DEFINER; empty search_path; authenticated only; no PUBLIC EXECUTE'::TEXT AS detail
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname LIKE 'rise_pilot_%'
),
bucket_checks AS (
  SELECT 'storage bucket'::TEXT AS section,e.id::TEXT AS item,
    coalesce(b.id IS NOT NULL AND NOT b.public AND b.file_size_limit=10485760
      AND CASE e.id
        WHEN 'rise-payment-proofs' THEN b.allowed_mime_types @> ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] AND ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] @> b.allowed_mime_types
        WHEN 'rise-payment-receipts' THEN b.allowed_mime_types @> ARRAY['application/pdf']::TEXT[] AND ARRAY['application/pdf']::TEXT[] @> b.allowed_mime_types
        WHEN 'rise-payment-settings' THEN b.allowed_mime_types @> ARRAY['image/png','image/jpeg']::TEXT[] AND ARRAY['image/png','image/jpeg']::TEXT[] @> b.allowed_mime_types
        WHEN 'rise-teacher-media' THEN b.allowed_mime_types @> ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] AND ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] @> b.allowed_mime_types
        ELSE false END,false) AS passed,
    CASE WHEN b.id IS NULL THEN 'missing'
      ELSE format('public=%s; max_bytes=%s; mime=%s',b.public,b.file_size_limit,b.allowed_mime_types) END::TEXT AS detail
  FROM expected_buckets e LEFT JOIN storage.buckets b ON b.id=e.id
),
storage_policy_checks AS (
  SELECT 'storage policy'::TEXT AS section,e.name::TEXT AS item,
    coalesce(p.roles=ARRAY['authenticated']::NAME[] AND p.cmd=e.cmd
      AND NOT EXISTS (SELECT 1 FROM unnest(e.qual_terms) AS qterm(term) WHERE lower(coalesce(p.qual,'')) NOT LIKE '%'||term||'%')
      AND NOT EXISTS (SELECT 1 FROM unnest(e.check_terms) AS cterm(term) WHERE lower(coalesce(p.with_check,'')) NOT LIKE '%'||term||'%')
      AND (cardinality(e.qual_terms)=0 OR p.qual IS NOT NULL)
      AND (cardinality(e.check_terms)=0 OR p.with_check IS NOT NULL),false) AS passed,
    CASE WHEN p.policyname IS NULL THEN 'missing'
      ELSE format('roles=%s; cmd=%s; qual=%s; with_check=%s',p.roles,p.cmd,p.qual,p.with_check) END::TEXT AS detail
  FROM required_storage_policies e
  LEFT JOIN pg_policies p ON p.schemaname='storage' AND p.tablename='objects' AND p.policyname=e.name
),
extra_storage_policy_check AS (
  SELECT 'storage policy set'::TEXT AS section,'unreviewed policies'::TEXT AS item,
    NOT EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname='storage' AND p.tablename='objects'
      AND NOT EXISTS (SELECT 1 FROM required_storage_policies e WHERE e.name=p.policyname)) AS passed,
    'no additional storage.objects policies may broaden bucket access'::TEXT AS detail
),
all_checks AS (
  SELECT * FROM relation_checks
  UNION ALL SELECT * FROM rls_checks
  UNION ALL SELECT * FROM rpc_checks
  UNION ALL SELECT * FROM internal_demo_helper_check
  UNION ALL SELECT * FROM payment_proof_append_only_check
  UNION ALL SELECT * FROM payment_status_audit_check
  UNION ALL SELECT * FROM consent_trigger_security_check
  UNION ALL SELECT * FROM table_privilege_checks
  UNION ALL SELECT * FROM column_privilege_checks
  UNION ALL SELECT * FROM function_security_checks
  UNION ALL SELECT * FROM bucket_checks
  UNION ALL SELECT * FROM storage_policy_checks
  UNION ALL SELECT * FROM extra_storage_policy_check
)
SELECT section,item,passed,detail FROM all_checks
UNION ALL
SELECT 'overall','required checks',bool_and(passed),
  CASE WHEN bool_and(passed) THEN 'PASS: every required check passed' ELSE 'FAIL: one or more required checks failed' END
FROM all_checks
ORDER BY section,item;
