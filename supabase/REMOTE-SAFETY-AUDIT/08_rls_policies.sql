-- 08: RLS state plus policy definitions. Relation query also lists RLS-enabled tables.
SELECT schemaname, tablename, policyname, permissive, roles, cmd, qual, with_check
FROM pg_policies
WHERE schemaname NOT LIKE 'pg_%'
ORDER BY schemaname, tablename, policyname;
