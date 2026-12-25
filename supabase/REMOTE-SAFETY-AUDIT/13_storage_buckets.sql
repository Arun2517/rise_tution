-- 11: bucket privacy and upload configuration; no object or user data.
SELECT id, name, public, file_size_limit, allowed_mime_types
FROM storage.buckets
ORDER BY id;
