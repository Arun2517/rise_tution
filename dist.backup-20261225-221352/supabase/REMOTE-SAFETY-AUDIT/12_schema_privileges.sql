-- 10: schema usage/create privileges for browser/service roles.
SELECT n.nspname AS schema_name, r.rolname AS role_name,
       has_schema_privilege(r.rolname, n.oid, 'USAGE') AS can_use,
       has_schema_privilege(r.rolname, n.oid, 'CREATE') AS can_create
FROM pg_namespace n CROSS JOIN pg_roles r
WHERE r.rolname IN ('anon','authenticated','service_role')
  AND n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
ORDER BY n.nspname, r.rolname;
