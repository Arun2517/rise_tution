-- 12: whether migration history exists and applied version/name metadata only.
-- Dynamic SQL avoids a parse error when the history table has not been created.
SELECT to_regclass('supabase_migrations.schema_migrations') AS history_table,
       CASE WHEN to_regclass('supabase_migrations.schema_migrations') IS NULL THEN NULL
         ELSE query_to_xml(
           'SELECT version, name FROM supabase_migrations.schema_migrations ORDER BY version',
           true, false, ''
         )::text
       END AS applied_versions_and_names;
