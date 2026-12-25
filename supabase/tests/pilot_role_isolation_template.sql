-- Read-only isolation checks. Run only against a disposable DEV database after
-- migrations and fictional fixture accounts/records exist.
-- Replace the five UUID literals below with those DEV fixture IDs. This test
-- reads existing rows only and performs no writes.
BEGIN;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true); -- parent A auth user
SELECT set_config('rise.test.parent_a_student','00000000-0000-0000-0000-000000000002',true);
SELECT set_config('rise.test.parent_b_student','00000000-0000-0000-0000-000000000003',true);

DO $$
DECLARE v_snapshot JSONB;
BEGIN
  v_snapshot:=public.rise_pilot_parent_snapshot();
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_snapshot->'children') AS child(item)
      WHERE item->>'id'=current_setting('rise.test.parent_a_student')) THEN
    RAISE EXCEPTION 'Parent A cannot see their linked child';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_snapshot->'children') AS child(item)
      WHERE item->>'id'=current_setting('rise.test.parent_b_student')) THEN
    RAISE EXCEPTION 'Parent A can see Parent B child';
  END IF;
END
$$;

-- Switch the session claim and verify teacher A only receives its fixture student.
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true); -- teacher A auth user
SELECT set_config('rise.test.teacher_a_student','00000000-0000-0000-0000-000000000002',true);
SELECT set_config('rise.test.teacher_b_student','00000000-0000-0000-0000-000000000005',true);
DO $$
DECLARE v_snapshot JSONB;
BEGIN
  v_snapshot:=public.rise_pilot_teacher_snapshot();
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(v_snapshot->'students') AS student(item)
      WHERE item->>'id'=current_setting('rise.test.teacher_a_student')) THEN
    RAISE EXCEPTION 'Teacher A cannot see an assigned fixture student';
  END IF;
  IF EXISTS (SELECT 1 FROM jsonb_array_elements(v_snapshot->'students') AS student(item)
      WHERE item->>'id'=current_setting('rise.test.teacher_b_student')) THEN
    RAISE EXCEPTION 'Teacher A can see Teacher B student';
  END IF;
END
$$;

-- In a separate run, set the claim to Parent A and a Parent B child UUID here.
-- The consent function must raise 42501 before inserting a consent event.
-- In another run, use Teacher A and a Teacher B class UUID; Meet-link and
-- attendance functions must reject the request before changing the session.
-- These latter calls are intentionally kept as an operator test matrix so no
-- arbitrary fixture IDs are embedded in executable write requests.

ROLLBACK;
