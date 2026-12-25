-- 04: user-defined functions/procedures and execution security metadata.
SELECT n.nspname AS schema_name, p.proname AS routine_name,
       CASE p.prokind WHEN 'p' THEN 'procedure' ELSE 'function' END AS routine_kind,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       pg_get_userbyid(p.proowner) AS owner,
       p.prosecdef AS security_definer, l.lanname AS language,
       p.proconfig AS function_settings, p.proacl AS access_control_list
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
JOIN pg_language l ON l.oid = p.prolang
WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
  AND p.prokind IN ('f','p')
ORDER BY n.nspname, p.proname, pg_get_function_identity_arguments(p.oid);
