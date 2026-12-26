-- 10: explicit table/view/sequence ACL entries, including PUBLIC grants.
SELECT n.nspname AS schema_name, c.relname AS relation_name,
       CASE WHEN a.grantee = 0 THEN 'PUBLIC' ELSE grantee_role.rolname END AS grantee,
       grantor_role.rolname AS grantor, a.privilege_type, a.is_grantable
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN LATERAL aclexplode(
  COALESCE(c.relacl, acldefault(
    CASE WHEN c.relkind = 'S' THEN 'S'::"char" ELSE 'r'::"char" END,
    c.relowner
  ))
) a
LEFT JOIN pg_roles grantee_role ON grantee_role.oid = a.grantee
LEFT JOIN pg_roles grantor_role ON grantor_role.oid = a.grantor
WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
  AND c.relkind IN ('r','p','v','m','f','S')
ORDER BY n.nspname, c.relname, grantee, a.privilege_type;
