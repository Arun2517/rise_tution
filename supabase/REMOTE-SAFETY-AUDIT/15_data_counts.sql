-- 15: exact aggregate row counts only; no personal fields are returned.
-- Missing tables are reported with a NULL row_count.
WITH targets(schema_name, table_name) AS (
  VALUES ('auth','users'), ('public','users'), ('public','user_roles'),
         ('public','parents'), ('public','teachers'), ('public','students'),
         ('public','enquiries'), ('public','demo_bookings'),
         ('public','teacher_assignments'), ('public','class_sessions'),
         ('public','invoices'), ('public','payments'), ('public','payment_proofs'),
         ('public','fee_quotations'), ('storage','objects')
)
SELECT schema_name, table_name,
       CASE WHEN to_regclass(format('%I.%I', schema_name, table_name)) IS NULL THEN NULL
         ELSE array_to_string(
           xpath('/table/row/row_count/text()', query_to_xml(
             format('SELECT count(*) AS row_count FROM %I.%I', schema_name, table_name),
             true, false, ''
           )), ''
         )::bigint
       END AS row_count
FROM targets
ORDER BY schema_name, table_name;
