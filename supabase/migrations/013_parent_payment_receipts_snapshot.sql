-- RISE migration 013: expose issued receipt details to their own Parent portal.
-- Read-only RPC. Receipt creation remains inside migration 010's atomic Admin approval.

DO $preflight$
BEGIN
  IF to_regclass('public.payment_receipts') IS NULL
     OR to_regclass('public.payments') IS NULL
     OR to_regclass('public.invoices') IS NULL
     OR to_regclass('public.students') IS NULL
     OR to_regprocedure('public.rise_parent_id()') IS NULL
     OR to_regprocedure('public.rise_pilot_active_role(text)') IS NULL
     OR to_regprocedure('public.rise_pilot_parent_payment_snapshot()') IS NULL THEN
    RAISE EXCEPTION 'Migration 013 requires migrations 001-010 and the Parent payment workflow';
  END IF;
END
$preflight$;

CREATE OR REPLACE FUNCTION public.rise_pilot_parent_payment_receipts()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_parent UUID;
BEGIN
  IF auth.uid() IS NULL OR NOT public.rise_pilot_active_role('parent') THEN
    RAISE EXCEPTION 'Active parent role required' USING ERRCODE='42501';
  END IF;
  IF coalesce(auth.jwt()->>'iss','') <> 'https://ozwwfhqrfanmulxjdhpb.supabase.co/auth/v1' THEN
    RAISE EXCEPTION 'Parent receipt details are available only in the approved Development project' USING ERRCODE='42501';
  END IF;
  v_parent := public.rise_parent_id();
  IF v_parent IS NULL THEN RAISE EXCEPTION 'Linked parent profile required' USING ERRCODE='42501'; END IF;

  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'id',r.id,
      'invoiceId',r.invoice_id,
      'receiptNumber',r.receipt_number,
      'invoiceNumber',i.invoice_number,
      'studentName',s.full_name,
      'paymentDate',p.payment_date,
      'amountReceivedInr',r.verified_amount,
      'paymentMethod',p.payment_method::TEXT,
      'remainingBalanceInr',r.remaining_balance,
      'issuedAt',r.issued_at
    ) ORDER BY r.issued_at DESC,r.id DESC)
    FROM public.payment_receipts r
    JOIN public.payments p ON p.id=r.payment_id AND p.parent_id=v_parent
    JOIN public.invoices i ON i.id=r.invoice_id AND i.parent_id=v_parent
    JOIN public.students s ON s.id=r.student_id AND s.id=i.student_id AND s.parent_id=v_parent
    WHERE r.parent_id=v_parent
  ),'[]'::JSONB);
END
$function$;

DO $owner_check$
DECLARE v_owner OID; v_parent_owner OID;
BEGIN
  SELECT p.proowner INTO v_owner
  FROM pg_catalog.pg_proc p
  WHERE p.oid=pg_catalog.to_regprocedure('public.rise_pilot_parent_payment_receipts()');
  SELECT p.proowner INTO v_parent_owner
  FROM pg_catalog.pg_proc p
  WHERE p.oid=pg_catalog.to_regprocedure('public.rise_pilot_parent_payment_snapshot()');
  IF v_owner IS NULL OR v_owner<>v_parent_owner
     OR NOT EXISTS (
       SELECT 1 FROM pg_catalog.pg_proc p
       WHERE p.oid=pg_catalog.to_regprocedure('public.rise_pilot_parent_payment_receipts()')
         AND p.prosecdef AND 'search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))
     ) THEN
    RAISE EXCEPTION 'Migration 013 requires the receipt RPC to use the trusted Parent payment RPC owner, SECURITY DEFINER, and an empty search_path';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles r WHERE r.oid=v_owner AND (r.rolsuper OR r.rolbypassrls))
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_receipts','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payments','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.invoices','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.students','SELECT') THEN
    RAISE EXCEPTION 'Migration 013 trusted RPC owner lacks required receipt read privileges';
  END IF;
END
$owner_check$;

REVOKE ALL ON FUNCTION public.rise_pilot_parent_payment_receipts() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_parent_payment_receipts() TO authenticated;
