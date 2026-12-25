-- 03: user-defined enums, domains, ranges and standalone custom types.
SELECT n.nspname AS schema_name, t.typname AS type_name,
       CASE t.typtype WHEN 'e' THEN 'enum' WHEN 'd' THEN 'domain'
         WHEN 'r' THEN 'range' WHEN 'm' THEN 'multirange'
         WHEN 'c' THEN 'composite' WHEN 'b' THEN 'base type'
         ELSE t.typtype::text END AS type_kind,
       pg_get_userbyid(t.typowner) AS owner,
       CASE WHEN t.typtype = 'e' THEN (
         SELECT string_agg(e.enumlabel, ', ' ORDER BY e.enumsortorder)
         FROM pg_enum e WHERE e.enumtypid = t.oid
       ) END AS enum_values
FROM pg_type t JOIN pg_namespace n ON n.oid = t.typnamespace
WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
  AND t.typcategory <> 'A'
  AND (t.typtype IN ('e','d','r','m','b') OR (t.typtype = 'c' AND t.typrelid = 0))
ORDER BY n.nspname, t.typname;
