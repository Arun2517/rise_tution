-- 07: index definitions and validity state.
SELECT n.nspname AS schema_name, t.relname AS table_name,
       i.relname AS index_name, x.indisprimary AS is_primary,
       x.indisunique AS is_unique, x.indisvalid AS is_valid,
       pg_get_indexdef(i.oid) AS definition
FROM pg_index x JOIN pg_class i ON i.oid = x.indexrelid
JOIN pg_class t ON t.oid = x.indrelid
JOIN pg_namespace n ON n.oid = t.relnamespace
WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
ORDER BY n.nspname, t.relname, i.relname;
