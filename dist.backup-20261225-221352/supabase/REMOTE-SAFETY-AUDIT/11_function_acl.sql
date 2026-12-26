-- 11: explicit routine execute ACL entries, including PUBLIC grants.
SELECT n.nspname AS schema_name, p.proname AS routine_name,
       pg_get_function_identity_arguments(p.oid) AS arguments,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE grantee_role.rolname END AS grantee,
       grantor_role.rolname AS grantor, a.privilege_type, a.is_grantable
FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
CROSS JOIN LATERAL aclexplode(COALESCE(p.proacl, acldefault('f'::"char", p.proowner))) a
LEFT JOIN pg_roles grantee_role ON grantee_role.oid = a.grantee
LEFT JOIN pg_roles grantor_role ON grantor_role.oid = a.grantor
WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
  AND p.prokind IN ('f','p')
ORDER BY n.nspname, p.proname, arguments, grantee;
