-- 09: effective privileges for browser/service roles and explicit relation ACL entries.
SELECT n.nspname AS schema_name, c.relname AS relation_name,
       r.rolname AS role_name,
       has_table_privilege(r.rolname, c.oid, 'SELECT') AS can_select,
       has_table_privilege(r.rolname, c.oid, 'INSERT') AS can_insert,
       has_table_privilege(r.rolname, c.oid, 'UPDATE') AS can_update,
       has_table_privilege(r.rolname, c.oid, 'DELETE') AS can_delete,
       has_table_privilege(r.rolname, c.oid, 'TRUNCATE') AS can_truncate,
       has_table_privilege(r.rolname, c.oid, 'REFERENCES') AS can_reference,
       has_table_privilege(r.rolname, c.oid, 'TRIGGER') AS can_create_trigger
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
CROSS JOIN pg_roles r
WHERE r.rolname IN ('anon','authenticated','service_role')
  AND n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
  AND c.relkind IN ('r','p','v','m','f')
ORDER BY n.nspname, c.relname, r.rolname;
