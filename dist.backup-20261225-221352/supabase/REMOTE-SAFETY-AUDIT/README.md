# Read-only remote audit queries

The Supabase CLI displayed only the final result set when `db query` received the earlier multi-statement file. That is why the former file showed only `migration_history_table = NULL`; it did not mean that other schemas/tables were absent. The `NULL` was the value returned by the former file’s final `to_regclass` query, so it indicates the migration history table was absent at that time. It says nothing about other application objects or data. Query 14 rechecks the table and returns version/name metadata if present.

Every file in this directory is one labelled `SELECT`, and should be executed separately in a read-only transaction. From the repository root:

```sh
scripts/run-supabase-readonly-audit.sh
```

The script stops on the first query error. No file selects application row contents. Query 15 returns aggregate counts only. Query 14 returns migration version/name metadata only. Review query 13's bucket settings alongside query 08's `storage.objects` policies. If an expected schema (especially `storage`) is absent, report that instead of creating it.
