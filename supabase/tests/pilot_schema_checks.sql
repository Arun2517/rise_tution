-- One SELECT-only post-deployment inventory/check report for migrations 001-008.
-- Safe to run with `supabase db query --remote --read-only --file ...` after
-- verifying the linked target is the development project. No fixture data is read.
WITH
required_relations(name) AS (VALUES
  ('public.users'),('public.user_roles'),('public.parents'),('public.teachers'),
  ('public.students'),('public.teacher_assignments'),('public.class_sessions'),
  ('public.class_attendance'),('public.invoices'),('public.payments'),
  ('public.student_consent_events'),('public.demo_entitlements'),('public.demo_repeat_approvals')
),
required_rpcs(name) AS (VALUES
  ('public.rise_pilot_context()'),('public.rise_pilot_admin_snapshot()'),
  ('public.rise_pilot_teacher_snapshot()'),('public.rise_pilot_parent_snapshot()'),
  ('public.rise_pilot_admin_link_parent(uuid,text,text,text)'),
  ('public.rise_pilot_admin_link_teacher(uuid,text,text,numeric,smallint,time without time zone,time without time zone,text)'),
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
  ('public.rise_pilot_admin_create_invoice(uuid,date,numeric,date)')
),
relation_checks AS (
  SELECT 'relation' AS section,r.name AS item,
    to_regclass(r.name) IS NOT NULL AS passed,
    CASE WHEN to_regclass(r.name) IS NULL THEN 'missing'
      WHEN NOT c.relrowsecurity THEN 'RLS disabled'
      ELSE 'present; RLS enabled' END AS detail
  FROM required_relations r LEFT JOIN pg_class c ON c.oid=to_regclass(r.name)
),
rpc_checks AS (
  SELECT 'rpc' AS section,r.name AS item,to_regprocedure(r.name) IS NOT NULL AS passed,
    CASE WHEN to_regprocedure(r.name) IS NULL THEN 'missing' ELSE 'present' END AS detail
  FROM required_rpcs r
),
table_privilege_checks AS (
  SELECT 'browser table privilege' AS section,r.name AS item,
    NOT (has_table_privilege('anon',to_regclass(r.name),'SELECT')
      OR has_table_privilege('anon',to_regclass(r.name),'INSERT')
      OR has_table_privilege('anon',to_regclass(r.name),'UPDATE')
      OR has_table_privilege('anon',to_regclass(r.name),'DELETE')
      OR has_table_privilege('authenticated',to_regclass(r.name),'SELECT')
      OR has_table_privilege('authenticated',to_regclass(r.name),'INSERT')
      OR has_table_privilege('authenticated',to_regclass(r.name),'UPDATE')
      OR has_table_privilege('authenticated',to_regclass(r.name),'DELETE')) AS passed,
    'anon/authenticated must have no direct SELECT/INSERT/UPDATE/DELETE' AS detail
  FROM required_relations r WHERE to_regclass(r.name) IS NOT NULL
),
pilot_function_checks AS (
  SELECT 'rpc security' AS section,p.oid::regprocedure::text AS item,
    p.prosecdef
      AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))
      AND has_function_privilege('authenticated',p.oid,'EXECUTE')
      AND NOT has_function_privilege('anon',p.oid,'EXECUTE')
      AND NOT EXISTS (
        SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f'::"char",p.oid))) a
        WHERE a.grantee=0 AND a.privilege_type='EXECUTE'
      ) AS passed,
    'SECURITY DEFINER; empty search_path; authenticated only; no PUBLIC EXECUTE' AS detail
  FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
  WHERE n.nspname='public' AND p.proname LIKE 'rise_pilot_%'
),
bucket_checks AS (
  SELECT 'storage bucket' AS section,b.id AS item,
    NOT b.public AND b.file_size_limit=10485760
      AND CASE b.id
        WHEN 'rise-payment-proofs' THEN b.allowed_mime_types @> ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] AND ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] @> b.allowed_mime_types
        WHEN 'rise-payment-receipts' THEN b.allowed_mime_types @> ARRAY['application/pdf']::TEXT[] AND ARRAY['application/pdf']::TEXT[] @> b.allowed_mime_types
        WHEN 'rise-payment-settings' THEN b.allowed_mime_types @> ARRAY['image/png','image/jpeg']::TEXT[] AND ARRAY['image/png','image/jpeg']::TEXT[] @> b.allowed_mime_types
        WHEN 'rise-teacher-media' THEN b.allowed_mime_types @> ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] AND ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] @> b.allowed_mime_types
        ELSE false END AS passed,
    format('public=%s; max_bytes=%s; mime=%s',b.public,b.file_size_limit,b.allowed_mime_types) AS detail
  FROM storage.buckets b
  WHERE b.id IN ('rise-payment-proofs','rise-payment-receipts','rise-payment-settings','rise-teacher-media')
),
expected_buckets(id) AS (VALUES
  ('rise-payment-proofs'),('rise-payment-receipts'),('rise-payment-settings'),('rise-teacher-media')
),
missing_bucket_checks AS (
  SELECT 'storage bucket' AS section,e.id AS item,false AS passed,'missing bucket' AS detail
  FROM expected_buckets e WHERE NOT EXISTS (SELECT 1 FROM storage.buckets b WHERE b.id=e.id)
),
expected_storage_policies(name) AS (VALUES
  ('rise_payment_proof_parent_read'),('rise_payment_proof_parent_insert'),('rise_payment_proof_admin_all'),
  ('rise_receipt_parent_read'),('rise_receipt_admin_all'),('rise_payment_settings_admin_all'),
  ('rise_teacher_media_self_read'),('rise_teacher_media_admin_all')
),
storage_policy_checks AS (
  SELECT 'storage policy' AS section,e.name AS item,
    EXISTS (SELECT 1 FROM pg_policies p WHERE p.schemaname='storage' AND p.tablename='objects' AND p.policyname=e.name) AS passed,
    'ownership-scoped policy must exist' AS detail
  FROM expected_storage_policies e
)
SELECT * FROM relation_checks
UNION ALL SELECT * FROM rpc_checks
UNION ALL SELECT * FROM table_privilege_checks
UNION ALL SELECT * FROM pilot_function_checks
UNION ALL SELECT * FROM bucket_checks
UNION ALL SELECT * FROM missing_bucket_checks
UNION ALL SELECT * FROM storage_policy_checks
ORDER BY section,item;
