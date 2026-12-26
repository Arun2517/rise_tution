-- 06: check, foreign-key, primary-key, unique and exclusion constraints.
SELECT n.nspname AS schema_name, c.relname AS table_name,
       con.conname AS constraint_name,
       CASE con.contype WHEN 'f' THEN 'foreign key' WHEN 'p' THEN 'primary key'
         WHEN 'u' THEN 'unique' WHEN 'c' THEN 'check' WHEN 'x' THEN 'exclusion'
         ELSE con.contype::text END AS constraint_type,
       pg_get_constraintdef(con.oid, true) AS definition
FROM pg_constraint con JOIN pg_class c ON c.oid = con.conrelid
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname NOT LIKE 'pg_%' AND n.nspname <> 'information_schema'
ORDER BY n.nspname, c.relname, con.conname;
