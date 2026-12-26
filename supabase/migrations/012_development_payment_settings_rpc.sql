-- RISE migration 012: secure Development-only manual payment settings.
-- Depends on migrations 001-011, especially payment_settings and the 010 RPCs.
-- The generated bank/UPI details are fictional and must never be used for a real transfer.

DO $preflight$
BEGIN
  IF to_regclass('public.payment_settings') IS NULL
     OR to_regprocedure('public.rise_pilot_active_role(text)') IS NULL
     OR to_regprocedure('public.rise_pilot_admin_verify_payment(uuid,public.payment_decision,numeric,numeric,text,text)') IS NULL
     OR to_regnamespace('extensions') IS NULL THEN
    RAISE EXCEPTION 'Migration 012 requires migrations 001-011 and the Supabase extensions schema';
  END IF;
END
$preflight$;

CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;

DO $crypto_preflight$
BEGIN
  IF to_regprocedure('extensions.pgp_sym_encrypt(text,text)') IS NULL THEN
    RAISE EXCEPTION 'Migration 012 requires pgcrypto pgp_sym_encrypt(text,text) in the extensions schema';
  END IF;
END
$crypto_preflight$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_payment_settings()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_settings public.payment_settings%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL OR NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  IF coalesce(auth.jwt()->>'iss','') <> 'https://ozwwfhqrfanmulxjdhpb.supabase.co/auth/v1' THEN
    RAISE EXCEPTION 'Payment settings are available only in the approved Development project' USING ERRCODE='42501';
  END IF;

  SELECT ps.* INTO v_settings
  FROM public.payment_settings ps
  WHERE ps.singleton=true;
  RETURN jsonb_build_object(
    'bankTransferEnabled',coalesce(v_settings.bank_transfer_enabled,false),
    'upiEnabled',coalesce(v_settings.upi_enabled,false),
    'paymentInstructions',coalesce(v_settings.payment_instructions,''),
    'updatedAt',v_settings.updated_at
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_save_payment_settings(
  p_bank_transfer_enabled BOOLEAN,
  p_upi_enabled BOOLEAN,
  p_payment_instructions TEXT
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_instructions TEXT := btrim(coalesce(p_payment_instructions,''));
BEGIN
  IF auth.uid() IS NULL OR NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  IF coalesce(auth.jwt()->>'iss','') <> 'https://ozwwfhqrfanmulxjdhpb.supabase.co/auth/v1' THEN
    RAISE EXCEPTION 'Payment settings are available only in the approved Development project' USING ERRCODE='42501';
  END IF;
  IF p_bank_transfer_enabled IS NULL OR p_upi_enabled IS NULL THEN
    RAISE EXCEPTION 'Choose an explicit enabled or disabled state for each payment method';
  END IF;
  IF length(v_instructions)<25 OR length(v_instructions)>2000
     OR left(v_instructions,22)<>'DEVELOPMENT TEST ONLY:' THEN
    RAISE EXCEPTION 'Instructions must be 25 to 2000 characters and begin with DEVELOPMENT TEST ONLY:';
  END IF;

  INSERT INTO public.payment_settings(
    singleton,bank_transfer_enabled,upi_enabled,
    account_holder_name,bank_name,account_number_ciphertext,ifsc_code,branch_name,
    upi_id,upi_qr_object_key,payment_instructions,updated_by,updated_at
  ) VALUES (
    true,p_bank_transfer_enabled,p_upi_enabled,
    'RISE Development Test Account','Fictional Test Bank',
    extensions.pgp_sym_encrypt('000000000000','RISE DEVELOPMENT FICTIONAL TEST DATA'),
    'TEST0000000','Fictional Test Branch',
    'rise.development.test@upi','development-test/no-real-qr.png',
    v_instructions,auth.uid(),clock_timestamp()
  )
  ON CONFLICT (singleton) DO UPDATE SET
    bank_transfer_enabled=EXCLUDED.bank_transfer_enabled,
    upi_enabled=EXCLUDED.upi_enabled,
    account_holder_name=EXCLUDED.account_holder_name,
    bank_name=EXCLUDED.bank_name,
    account_number_ciphertext=EXCLUDED.account_number_ciphertext,
    ifsc_code=EXCLUDED.ifsc_code,
    branch_name=EXCLUDED.branch_name,
    upi_id=EXCLUDED.upi_id,
    upi_qr_object_key=EXCLUDED.upi_qr_object_key,
    payment_instructions=EXCLUDED.payment_instructions,
    updated_by=EXCLUDED.updated_by,
    updated_at=EXCLUDED.updated_at;

  RETURN public.rise_pilot_admin_payment_settings();
END
$function$;

DO $owner_check$
DECLARE v_owner OID; v_admin_owner OID;
BEGIN
  SELECT p.proowner INTO v_owner
  FROM pg_catalog.pg_proc p
  WHERE p.oid=pg_catalog.to_regprocedure('public.rise_pilot_admin_payment_settings()');
  SELECT p.proowner INTO v_admin_owner
  FROM pg_catalog.pg_proc p
  WHERE p.oid=pg_catalog.to_regprocedure('public.rise_pilot_admin_verify_payment(uuid,public.payment_decision,numeric,numeric,text,text)');
  IF v_owner IS NULL OR v_owner<>v_admin_owner
     OR EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc p
       WHERE p.oid IN (
         pg_catalog.to_regprocedure('public.rise_pilot_admin_payment_settings()'),
         pg_catalog.to_regprocedure('public.rise_pilot_admin_save_payment_settings(boolean,boolean,text)')
       ) AND (NOT p.prosecdef OR NOT ('search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))))
     ) THEN
    RAISE EXCEPTION 'Migration 012 requires both settings RPCs to use the trusted payment RPC owner, SECURITY DEFINER, and an empty search_path';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles r WHERE r.oid=v_owner AND (r.rolsuper OR r.rolbypassrls))
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_settings','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_settings','INSERT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_settings','UPDATE') THEN
    RAISE EXCEPTION 'Migration 012 trusted RPC owner lacks required payment_settings privileges';
  END IF;
END
$owner_check$;

REVOKE ALL ON FUNCTION public.rise_pilot_admin_payment_settings() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_save_payment_settings(BOOLEAN,BOOLEAN,TEXT) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_payment_settings() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_save_payment_settings(BOOLEAN,BOOLEAN,TEXT) TO authenticated;
