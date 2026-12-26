-- RISE migration 011: Admin-managed weekly teacher availability.
-- Depends on migrations 001-010. Browser roles use scoped RPCs only; no table
-- privileges are granted by this migration.

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_teacher_availability(p_teacher_id UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $function$
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.teachers t
    WHERE t.id=p_teacher_id AND t.status='approved'
      AND t.approved_by IS NOT NULL AND t.approved_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Approved teacher not found' USING ERRCODE='P0002';
  END IF;

  RETURN jsonb_build_object(
    'serverDate',CURRENT_DATE,
    'windows',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id',a.id,'weekday',a.weekday,'startsAt',a.starts_at_local,'endsAt',a.ends_at_local,
        'timezone',a.timezone,'validFrom',a.valid_from,'validUntil',a.valid_until,
        'breaks',coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'id',b.id,'startsAt',b.starts_at_local,'endsAt',b.ends_at_local,'label',b.label
          ) ORDER BY b.starts_at_local,b.id)
          FROM public.teacher_availability_breaks b WHERE b.availability_id=a.id
        ),'[]'::jsonb)
      ) ORDER BY a.weekday,a.starts_at_local,a.id)
      FROM public.teacher_availability a
      WHERE a.teacher_id=p_teacher_id AND a.active
    ),'[]'::jsonb)
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_save_teacher_availability(
  p_teacher_id UUID,
  p_windows JSONB
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_window JSONB;
  v_break JSONB;
  v_id UUID;
  v_weekday SMALLINT;
  v_starts TIME;
  v_ends TIME;
  v_timezone TEXT;
  v_valid_from DATE;
  v_valid_until DATE;
  v_break_starts TIME;
  v_break_ends TIME;
  v_saved INTEGER := 0;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.teachers t
    WHERE t.id=p_teacher_id AND t.status='approved'
      AND t.approved_by IS NOT NULL AND t.approved_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'Approved teacher not found' USING ERRCODE='P0002';
  END IF;
  IF jsonb_typeof(p_windows) IS DISTINCT FROM 'array' THEN
    RAISE EXCEPTION 'Availability must be an array with no more than 100 windows';
  END IF;
  IF jsonb_array_length(p_windows)>100 THEN
    RAISE EXCEPTION 'Availability must be an array with no more than 100 windows';
  END IF;
  PERFORM 1 FROM public.teachers t WHERE t.id=p_teacher_id FOR UPDATE;

  -- Validate every submitted window and break before changing stored records.
  FOR v_window IN SELECT value FROM jsonb_array_elements(p_windows)
  LOOP
    IF jsonb_typeof(v_window) IS DISTINCT FROM 'object'
       OR coalesce(v_window->>'weekday','') !~ '^[0-6]$'
       OR coalesce(v_window->>'startsAt','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
       OR coalesce(v_window->>'endsAt','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
       OR coalesce(v_window->>'timezone','')='' THEN
      RAISE EXCEPTION 'Each availability window needs a weekday, valid start and end time, and IANA time zone';
    END IF;
    v_weekday := (v_window->>'weekday')::SMALLINT;
    v_starts := (v_window->>'startsAt')::TIME;
    v_ends := (v_window->>'endsAt')::TIME;
    v_timezone := v_window->>'timezone';
    v_valid_from := nullif(v_window->>'validFrom','')::DATE;
    v_valid_until := nullif(v_window->>'validUntil','')::DATE;
    IF v_starts>=v_ends THEN RAISE EXCEPTION 'Availability end time must be after start time'; END IF;
    IF v_valid_from IS NOT NULL AND v_valid_until IS NOT NULL AND v_valid_until<v_valid_from THEN
      RAISE EXCEPTION 'Availability end date must not be before its start date';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_timezone_names z WHERE z.name=v_timezone) THEN
      RAISE EXCEPTION 'Enter a valid IANA time-zone identifier';
    END IF;
    IF jsonb_typeof(coalesce(v_window->'breaks','[]'::JSONB)) IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'Breaks must be a list of time windows';
    END IF;
    FOR v_break IN SELECT value FROM jsonb_array_elements(coalesce(v_window->'breaks','[]'::JSONB))
    LOOP
      IF jsonb_typeof(v_break) IS DISTINCT FROM 'object'
         OR coalesce(v_break->>'startsAt','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
         OR coalesce(v_break->>'endsAt','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' THEN
        RAISE EXCEPTION 'Each break needs a valid start and end time';
      END IF;
      v_break_starts := (v_break->>'startsAt')::TIME;
      v_break_ends := (v_break->>'endsAt')::TIME;
      IF v_break_starts>=v_break_ends OR v_break_starts<v_starts OR v_break_ends>v_ends THEN
        RAISE EXCEPTION 'Breaks must fit inside their availability window';
      END IF;
    END LOOP;
  END LOOP;

  -- Windows on the same weekday and in the same time zone may not overlap
  -- while their effective date ranges overlap. Breaks may not overlap either.
  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_windows) WITH ORDINALITY AS x(value,ordinality)
    JOIN jsonb_array_elements(p_windows) WITH ORDINALITY AS y(value,ordinality) ON x.ordinality<y.ordinality
    WHERE (x.value->>'weekday')::SMALLINT=(y.value->>'weekday')::SMALLINT
      AND x.value->>'timezone'=y.value->>'timezone'
      AND (nullif(x.value->>'validFrom','')::DATE IS NULL
        OR nullif(y.value->>'validUntil','')::DATE IS NULL
        OR nullif(x.value->>'validFrom','')::DATE<=nullif(y.value->>'validUntil','')::DATE)
      AND (nullif(y.value->>'validFrom','')::DATE IS NULL
        OR nullif(x.value->>'validUntil','')::DATE IS NULL
        OR nullif(y.value->>'validFrom','')::DATE<=nullif(x.value->>'validUntil','')::DATE)
      AND (x.value->>'startsAt')::TIME<(y.value->>'endsAt')::TIME
      AND (y.value->>'startsAt')::TIME<(x.value->>'endsAt')::TIME
  ) THEN
    RAISE EXCEPTION 'Availability windows cannot overlap on the same weekday and time zone';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_windows) WITH ORDINALITY AS w(value,window_order)
    CROSS JOIN LATERAL jsonb_array_elements(coalesce(w.value->'breaks','[]'::JSONB)) WITH ORDINALITY AS b(value,ordinality)
    CROSS JOIN LATERAL jsonb_array_elements(coalesce(w.value->'breaks','[]'::JSONB)) WITH ORDINALITY AS c(value,ordinality)
    WHERE b.ordinality<c.ordinality
      AND (b.value->>'startsAt')::TIME<(c.value->>'endsAt')::TIME
      AND (c.value->>'startsAt')::TIME<(b.value->>'endsAt')::TIME
  ) THEN
    RAISE EXCEPTION 'Breaks within an availability window cannot overlap';
  END IF;

  -- Reject duplicate/foreign IDs and deactivate omitted windows rather than
  -- granting the browser direct table access or physically deleting records.
  IF EXISTS (
    SELECT 1 FROM jsonb_array_elements(p_windows) w
    WHERE nullif(w.value->>'id','') IS NOT NULL
      AND NOT EXISTS (
        SELECT 1 FROM public.teacher_availability a
        WHERE a.id=(w.value->>'id')::UUID AND a.teacher_id=p_teacher_id AND a.active
      )
  ) OR (SELECT count(*) FROM jsonb_array_elements(p_windows) w WHERE nullif(w.value->>'id','') IS NOT NULL)
       <> (SELECT count(DISTINCT w.value->>'id') FROM jsonb_array_elements(p_windows) w WHERE nullif(w.value->>'id','') IS NOT NULL) THEN
    RAISE EXCEPTION 'An availability window changed or does not belong to this teacher; reload and try again';
  END IF;

  UPDATE public.teacher_availability a SET active=false
  WHERE a.teacher_id=p_teacher_id AND a.active
    AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(p_windows) w WHERE w.value->>'id'=a.id::TEXT);

  FOR v_window IN SELECT value FROM jsonb_array_elements(p_windows)
  LOOP
    v_id := nullif(v_window->>'id','')::UUID;
    v_weekday := (v_window->>'weekday')::SMALLINT;
    v_starts := (v_window->>'startsAt')::TIME;
    v_ends := (v_window->>'endsAt')::TIME;
    v_timezone := v_window->>'timezone';
    v_valid_from := nullif(v_window->>'validFrom','')::DATE;
    v_valid_until := nullif(v_window->>'validUntil','')::DATE;
    IF v_id IS NULL THEN
      INSERT INTO public.teacher_availability(teacher_id,weekday,starts_at_local,ends_at_local,timezone,valid_from,valid_until,active)
      VALUES(p_teacher_id,v_weekday,v_starts,v_ends,v_timezone,v_valid_from,v_valid_until,true)
      RETURNING id INTO v_id;
    ELSE
      UPDATE public.teacher_availability SET weekday=v_weekday,starts_at_local=v_starts,ends_at_local=v_ends,
        timezone=v_timezone,valid_from=v_valid_from,valid_until=v_valid_until,active=true
      WHERE id=v_id AND teacher_id=p_teacher_id;
    END IF;
    DELETE FROM public.teacher_availability_breaks WHERE availability_id=v_id;
    FOR v_break IN SELECT value FROM jsonb_array_elements(coalesce(v_window->'breaks','[]'::JSONB))
    LOOP
      INSERT INTO public.teacher_availability_breaks(availability_id,starts_at_local,ends_at_local,label)
      VALUES(v_id,(v_break->>'startsAt')::TIME,(v_break->>'endsAt')::TIME,coalesce(nullif(v_break->>'label',''),'Break'));
    END LOOP;
    v_saved := v_saved+1;
  END LOOP;

  RETURN jsonb_build_object('teacherId',p_teacher_id,'windowCount',v_saved);
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_assignment_availability(p_assignment_id UUID)
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_assignment public.teacher_assignments%ROWTYPE;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  SELECT a.* INTO v_assignment FROM public.teacher_assignments a
  WHERE a.id=p_assignment_id AND a.status='active';
  IF NOT FOUND THEN RAISE EXCEPTION 'Active assignment not found' USING ERRCODE='P0002'; END IF;
  RETURN jsonb_build_object(
    'teacherId',v_assignment.teacher_id,
    'weekday',v_assignment.weekday,
    'startsAt',v_assignment.starts_at_local,
    'endsAt',v_assignment.ends_at_local,
    'timezone',v_assignment.timezone,
    'windows',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'weekday',av.weekday,'startsAt',av.starts_at_local,'endsAt',av.ends_at_local,
        'timezone',av.timezone,'validFrom',av.valid_from,'validUntil',av.valid_until,
        'breaks',coalesce((
          SELECT jsonb_agg(jsonb_build_object('startsAt',b.starts_at_local,'endsAt',b.ends_at_local))
          FROM public.teacher_availability_breaks b WHERE b.availability_id=av.id
        ),'[]'::JSONB)
      ) ORDER BY av.weekday,av.starts_at_local,av.id)
      FROM public.teacher_availability av
      WHERE av.teacher_id=v_assignment.teacher_id AND av.active
    ),'[]'::JSONB)
  );
END
$function$;

REVOKE ALL ON FUNCTION public.rise_pilot_admin_teacher_availability(UUID) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_save_teacher_availability(UUID,JSONB) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_assignment_availability(UUID) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_teacher_availability(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_save_teacher_availability(UUID,JSONB) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_assignment_availability(UUID) TO authenticated;
