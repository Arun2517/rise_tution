-- RISE payment proof workflow. Depends on migrations 001-009.
-- Browser roles retain no direct privileges on finance tables. Proof files use
-- the existing private rise-payment-proofs bucket and its ownership policies.

DO $preflight$
BEGIN
  IF to_regclass('public.payment_settings') IS NULL
     OR to_regclass('public.invoices') IS NULL
     OR to_regclass('public.payments') IS NULL
     OR to_regclass('public.payment_proofs') IS NULL
     OR to_regclass('public.payment_verifications') IS NULL
     OR to_regclass('public.payment_receipts') IS NULL
     OR to_regclass('storage.objects') IS NULL
     OR to_regclass('storage.buckets') IS NULL
     OR to_regprocedure('public.rise_parent_id()') IS NULL
     OR to_regprocedure('public.rise_parent_owns_payment(uuid)') IS NULL
     OR to_regprocedure('public.rise_pilot_active_role(text)') IS NULL
     OR to_regprocedure('public.rise_is_admin()') IS NULL
     OR to_regprocedure('public.rise_parent_owns_payment_path(text)') IS NULL THEN
    RAISE EXCEPTION 'Migration 010 requires migrations 001-009 and the private payment proof bucket';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM storage.buckets
    WHERE id='rise-payment-proofs' AND public=false
      AND file_size_limit=10485760
      AND allowed_mime_types @> ARRAY['image/jpeg','image/png','application/pdf']::TEXT[]
      AND ARRAY['image/jpeg','image/png','application/pdf']::TEXT[] @> allowed_mime_types
  ) THEN
    RAISE EXCEPTION 'Migration 010 requires the configured private rise-payment-proofs bucket';
  END IF;

  IF NOT coalesce((SELECT c.relrowsecurity FROM pg_catalog.pg_class c
    WHERE c.oid=to_regclass('storage.objects')),false) THEN
    RAISE EXCEPTION 'Migration 010 requires RLS on storage.objects';
  END IF;

  IF EXISTS (
    SELECT 1 FROM unnest(ARRAY[
      'public.payment_settings','public.invoices','public.payments',
      'public.payment_proofs','public.payment_verifications','public.payment_receipts'
    ]) AS r(relation_name)
    WHERE NOT coalesce((SELECT c.relrowsecurity FROM pg_catalog.pg_class c
      WHERE c.oid=to_regclass(r.relation_name)),false)
  ) THEN
    RAISE EXCEPTION 'Migration 010 requires RLS to remain enabled on every payment table';
  END IF;

  IF EXISTS (
    SELECT 1 FROM unnest(ARRAY[
      'public.payment_settings','public.invoices','public.payments',
      'public.payment_proofs','public.payment_verifications','public.payment_receipts'
    ]) AS r(relation_name)
    WHERE has_table_privilege('anon',to_regclass(r.relation_name),'SELECT')
       OR has_table_privilege('anon',to_regclass(r.relation_name),'INSERT')
       OR has_table_privilege('anon',to_regclass(r.relation_name),'UPDATE')
       OR has_table_privilege('anon',to_regclass(r.relation_name),'DELETE')
       OR has_table_privilege('anon',to_regclass(r.relation_name),'TRUNCATE')
       OR has_table_privilege('anon',to_regclass(r.relation_name),'REFERENCES')
       OR has_table_privilege('anon',to_regclass(r.relation_name),'TRIGGER')
       OR has_table_privilege('authenticated',to_regclass(r.relation_name),'SELECT')
       OR has_table_privilege('authenticated',to_regclass(r.relation_name),'INSERT')
       OR has_table_privilege('authenticated',to_regclass(r.relation_name),'UPDATE')
       OR has_table_privilege('authenticated',to_regclass(r.relation_name),'DELETE')
       OR has_table_privilege('authenticated',to_regclass(r.relation_name),'TRUNCATE')
       OR has_table_privilege('authenticated',to_regclass(r.relation_name),'REFERENCES')
       OR has_table_privilege('authenticated',to_regclass(r.relation_name),'TRIGGER')
  ) THEN
    RAISE EXCEPTION 'Migration 010 will not proceed with direct browser privileges on payment tables';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM unnest(ARRAY[
      'public.payment_settings','public.invoices','public.payments',
      'public.payment_proofs','public.payment_verifications','public.payment_receipts'
    ]) AS r(relation_name)
    JOIN pg_catalog.pg_attribute a ON a.attrelid=to_regclass(r.relation_name)
    WHERE a.attnum>0 AND NOT a.attisdropped
      AND (has_column_privilege('anon',to_regclass(r.relation_name),a.attname,'SELECT')
        OR has_column_privilege('anon',to_regclass(r.relation_name),a.attname,'INSERT')
        OR has_column_privilege('anon',to_regclass(r.relation_name),a.attname,'UPDATE')
        OR has_column_privilege('anon',to_regclass(r.relation_name),a.attname,'REFERENCES')
        OR has_column_privilege('authenticated',to_regclass(r.relation_name),a.attname,'SELECT')
        OR has_column_privilege('authenticated',to_regclass(r.relation_name),a.attname,'INSERT')
        OR has_column_privilege('authenticated',to_regclass(r.relation_name),a.attname,'UPDATE')
        OR has_column_privilege('authenticated',to_regclass(r.relation_name),a.attname,'REFERENCES'))
  ) THEN
    RAISE EXCEPTION 'Migration 010 will not proceed with direct browser column privileges on payment tables';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies p WHERE p.schemaname='storage' AND p.tablename='objects'
      AND p.policyname='rise_payment_proof_parent_insert'
      AND p.roles=ARRAY['authenticated']::NAME[] AND p.cmd='INSERT'
      AND p.with_check LIKE '%rise-payment-proofs%'
      AND p.with_check LIKE '%foldername(name)%'
      AND p.with_check LIKE '%[1]%' AND p.with_check LIKE '%[2]%'
      AND p.with_check LIKE '%[3]%' AND p.with_check LIKE '%[4]%'
      AND p.with_check LIKE '%parents%' AND p.with_check LIKE '%payments%'
      AND p.with_check LIKE '%rise_parent_id()%'
      AND p.with_check LIKE '%rise_parent_owns_payment_path%'
      AND position(' OR ' IN upper(p.with_check))=0
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies p WHERE p.schemaname='storage' AND p.tablename='objects'
      AND p.policyname='rise_payment_proof_parent_read'
      AND p.roles=ARRAY['authenticated']::NAME[] AND p.cmd='SELECT'
      AND p.qual LIKE '%rise-payment-proofs%'
      AND p.qual LIKE '%foldername(name)%'
      AND p.qual LIKE '%[1]%' AND p.qual LIKE '%[2]%'
      AND p.qual LIKE '%[3]%' AND p.qual LIKE '%[4]%'
      AND p.qual LIKE '%parents%' AND p.qual LIKE '%payments%'
      AND p.qual LIKE '%rise_parent_id()%'
      AND p.qual LIKE '%rise_parent_owns_payment_path%'
      AND position(' OR ' IN upper(p.qual))=0
  ) OR NOT EXISTS (
    SELECT 1 FROM pg_policies p WHERE p.schemaname='storage' AND p.tablename='objects'
      AND p.policyname='rise_payment_proof_admin_all'
      AND p.roles=ARRAY['authenticated']::NAME[] AND p.cmd='ALL'
      AND p.qual LIKE '%rise-payment-proofs%' AND p.qual LIKE '%rise_is_admin()%'
      AND p.with_check LIKE '%rise-payment-proofs%' AND p.with_check LIKE '%rise_is_admin()%'
      AND position(' OR ' IN upper(p.qual))=0
      AND position(' OR ' IN upper(p.with_check))=0
  ) THEN
    RAISE EXCEPTION 'Migration 010 requires the reviewed parent/admin payment proof storage policies';
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies p
    WHERE p.schemaname='storage' AND p.tablename='objects'
      AND p.policyname NOT IN (
        'rise_payment_proof_parent_read','rise_payment_proof_parent_insert','rise_payment_proof_admin_all',
        'rise_receipt_parent_read','rise_receipt_admin_all','rise_payment_settings_admin_all',
        'rise_teacher_media_self_read','rise_teacher_media_admin_all'
      )
  ) THEN
    RAISE EXCEPTION 'Migration 010 found an unreviewed storage.objects policy; inspect it before enabling payment proofs';
  END IF;
END
$preflight$;

CREATE TRIGGER payment_proofs_append_only
  BEFORE UPDATE OR DELETE ON public.payment_proofs
  FOR EACH ROW EXECUTE FUNCTION public.rise_block_audit_mutation();

CREATE TABLE public.payment_status_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
  old_status TEXT CHECK (old_status IS NULL OR old_status IN ('verification_pending','approved','rejected')),
  new_status TEXT NOT NULL CHECK (new_status IN ('verification_pending','approved','rejected')),
  transaction_reference_snapshot TEXT NOT NULL,
  payment_method_snapshot TEXT NOT NULL CHECK (payment_method_snapshot IN ('bank_transfer','upi_qr')),
  amount_claimed_inr_snapshot NUMERIC(12,2) NOT NULL CHECK (amount_claimed_inr_snapshot>0),
  amount_verified_inr_snapshot NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (amount_verified_inr_snapshot>=0),
  actual_inr_credited_snapshot NUMERIC(12,2),
  transfer_charges_inr_snapshot NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (transfer_charges_inr_snapshot>=0),
  actor_user_id UUID NOT NULL REFERENCES public.users(id),
  reason_snapshot TEXT NOT NULL DEFAULT '',
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);
CREATE INDEX payment_status_events_payment_idx ON public.payment_status_events(payment_id,occurred_at DESC,id DESC);
ALTER TABLE public.payment_status_events ENABLE ROW LEVEL SECURITY;
CREATE POLICY payment_status_events_admin_read ON public.payment_status_events FOR SELECT TO authenticated
  USING (public.rise_is_admin());
CREATE POLICY payment_status_events_parent_read ON public.payment_status_events FOR SELECT TO authenticated
  USING (public.rise_parent_owns_payment(payment_id));
REVOKE ALL ON public.payment_status_events FROM anon,authenticated;

CREATE FUNCTION public.rise_log_payment_status_event() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
BEGIN
  IF TG_OP='INSERT' THEN
    INSERT INTO public.payment_status_events(
      payment_id,old_status,new_status,transaction_reference_snapshot,payment_method_snapshot,
      amount_claimed_inr_snapshot,amount_verified_inr_snapshot,actual_inr_credited_snapshot,
      transfer_charges_inr_snapshot,actor_user_id,reason_snapshot
    ) VALUES (
      NEW.id,NULL,NEW.status::TEXT,NEW.transaction_reference,NEW.payment_method::TEXT,
      NEW.amount_claimed,NEW.amount_verified,NEW.actual_inr_credited,NEW.transfer_charges_inr,
      auth.uid(),left(coalesce(NEW.rejection_reason,''),1000)
    );
  ELSIF OLD.status IS DISTINCT FROM NEW.status THEN
    INSERT INTO public.payment_status_events(
      payment_id,old_status,new_status,transaction_reference_snapshot,payment_method_snapshot,
      amount_claimed_inr_snapshot,amount_verified_inr_snapshot,actual_inr_credited_snapshot,
      transfer_charges_inr_snapshot,actor_user_id,reason_snapshot
    ) VALUES (
      NEW.id,OLD.status::TEXT,NEW.status::TEXT,NEW.transaction_reference,NEW.payment_method::TEXT,
      NEW.amount_claimed,NEW.amount_verified,NEW.actual_inr_credited,NEW.transfer_charges_inr,
      auth.uid(),left(coalesce(NEW.rejection_reason,''),1000)
    );
  END IF;
  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.rise_log_payment_status_event() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER payment_status_audit
  AFTER INSERT OR UPDATE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.rise_log_payment_status_event();
CREATE TRIGGER payment_status_events_append_only
  BEFORE UPDATE OR DELETE ON public.payment_status_events
  FOR EACH ROW EXECUTE FUNCTION public.rise_block_audit_mutation();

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
        'weekday',a.weekday,'startsAt',a.starts_at_local,'endsAt',a.ends_at_local,
        'timezone',a.timezone,'validFrom',a.valid_from,'validUntil',a.valid_until,
        'breaks',coalesce((
          SELECT jsonb_agg(jsonb_build_object('startsAt',b.starts_at_local,'endsAt',b.ends_at_local))
          FROM public.teacher_availability_breaks b WHERE b.availability_id=a.id
        ),'[]'::jsonb)
      ) ORDER BY a.weekday,a.starts_at_local)
      FROM public.teacher_availability a
      WHERE a.teacher_id=p_teacher_id AND a.active
        AND (a.valid_from IS NULL OR a.valid_from<=CURRENT_DATE)
        AND (a.valid_until IS NULL OR a.valid_until>=CURRENT_DATE)
    ),'[]'::jsonb)
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_parent_begin_payment_proof(
  p_invoice_id UUID,
  p_amount_claimed NUMERIC,
  p_payment_method public.payment_method,
  p_transaction_reference TEXT,
  p_payment_date DATE,
  p_parent_remarks TEXT DEFAULT '',
  p_retry_payment_id UUID DEFAULT NULL
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_parent UUID;
  v_balance NUMERIC(12,2);
  v_partial BOOLEAN;
  v_method_enabled BOOLEAN;
  v_existing UUID;
  v_existing_status public.manual_payment_status;
  v_latest_review TIMESTAMPTZ;
  v_reference TEXT := btrim(coalesce(p_transaction_reference,''));
BEGIN
  IF NOT public.rise_pilot_active_role('parent') THEN
    RAISE EXCEPTION 'Active parent role required' USING ERRCODE='42501';
  END IF;
  v_parent := public.rise_parent_id();
  IF v_parent IS NULL THEN RAISE EXCEPTION 'Linked parent profile required' USING ERRCODE='42501'; END IF;
  IF v_reference='' OR length(v_reference)>160 THEN
    RAISE EXCEPTION 'Enter a payment reference of 1 to 160 characters';
  END IF;
  IF p_payment_date IS NULL OR p_payment_date>CURRENT_DATE THEN
    RAISE EXCEPTION 'Payment date must not be in the future';
  END IF;

  SELECT i.balance_amount INTO v_balance
  FROM public.invoices i
  WHERE i.id=p_invoice_id AND i.parent_id=v_parent AND i.currency='INR'
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Invoice not found for this parent' USING ERRCODE='42501'; END IF;
  IF v_balance<=0 THEN RAISE EXCEPTION 'This invoice has no outstanding INR balance'; END IF;
  IF p_amount_claimed IS NULL OR p_amount_claimed<=0 OR p_amount_claimed>v_balance THEN
    RAISE EXCEPTION 'Claimed INR amount must be positive and no greater than the outstanding balance';
  END IF;

  SELECT coalesce(ps.partial_payments_enabled,false),
    CASE p_payment_method
      WHEN 'bank_transfer' THEN coalesce(ps.bank_transfer_enabled,false)
      WHEN 'upi_qr' THEN coalesce(ps.upi_enabled,false)
      ELSE false
    END
  INTO v_partial,v_method_enabled
  FROM public.payment_settings ps WHERE ps.singleton=true;
  IF NOT FOUND OR NOT v_method_enabled THEN
    RAISE EXCEPTION 'This payment method is not enabled by RISE';
  END IF;
  IF NOT v_partial AND p_amount_claimed<>v_balance THEN
    RAISE EXCEPTION 'Partial payments are not enabled; submit the full outstanding INR balance';
  END IF;

  IF p_retry_payment_id IS NOT NULL THEN
    SELECT p.id,p.status INTO v_existing,v_existing_status
    FROM public.payments p
    WHERE p.id=p_retry_payment_id AND p.invoice_id=p_invoice_id
      AND p.parent_id=v_parent AND p.status IN ('rejected','verification_pending')
    FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Rejected payment submission not found'; END IF;
    IF v_existing_status='verification_pending' THEN
      SELECT max(v.verified_at) INTO v_latest_review
      FROM public.payment_verifications v WHERE v.payment_id=v_existing;
      IF EXISTS (SELECT 1 FROM public.payment_proofs pr WHERE pr.payment_id=v_existing
        AND (v_latest_review IS NULL OR pr.uploaded_at>v_latest_review)) THEN
        RAISE EXCEPTION 'A current proof is already submitted for this payment';
      END IF;
    END IF;
    UPDATE public.payments p
    SET payment_method=p_payment_method,amount_claimed=p_amount_claimed,
        transaction_reference=v_reference,payment_date=p_payment_date,
        parent_remarks=left(coalesce(p_parent_remarks,''),1000),
        status='verification_pending',amount_verified=0,verified_by=NULL,
        verified_at=NULL,rejection_reason=NULL,updated_at=clock_timestamp()
    WHERE p.id=v_existing;
    RETURN v_existing;
  END IF;

  SELECT p.id INTO v_existing
  FROM public.payments p
  WHERE p.invoice_id=p_invoice_id AND p.parent_id=v_parent
    AND p.status='verification_pending'
  ORDER BY p.created_at DESC,p.id DESC
  LIMIT 1 FOR UPDATE;
  IF FOUND THEN
    IF p_payment_method=(SELECT p.payment_method FROM public.payments p WHERE p.id=v_existing)
       AND lower(v_reference)=(SELECT lower(p.transaction_reference) FROM public.payments p WHERE p.id=v_existing)
       AND NOT EXISTS (SELECT 1 FROM public.payment_proofs pr WHERE pr.payment_id=v_existing) THEN
      RETURN v_existing;
    END IF;
    RAISE EXCEPTION 'A payment submission for this invoice is already awaiting proof or review';
  END IF;

  INSERT INTO public.payments(
    invoice_id,parent_id,payment_method,amount_claimed,transaction_reference,
    payment_date,parent_remarks,status
  ) VALUES (
    p_invoice_id,v_parent,p_payment_method,p_amount_claimed,v_reference,
    p_payment_date,left(coalesce(p_parent_remarks,''),1000),'verification_pending'
  ) RETURNING id INTO v_existing;
  RETURN v_existing;
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_parent_attach_payment_proof(
  p_payment_id UUID,
  p_object_key TEXT,
  p_original_filename TEXT,
  p_mime_type TEXT,
  p_byte_size BIGINT,
  p_sha256_hex TEXT
) RETURNS UUID
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_parent UUID;
  v_status public.manual_payment_status;
  v_invoice UUID;
  v_invoice_balance NUMERIC(12,2);
  v_prefix TEXT;
  v_latest_review TIMESTAMPTZ;
  v_proof UUID;
BEGIN
  IF NOT public.rise_pilot_active_role('parent') THEN
    RAISE EXCEPTION 'Active parent role required' USING ERRCODE='42501';
  END IF;
  v_parent := public.rise_parent_id();
  SELECT p.invoice_id INTO v_invoice
  FROM public.payments p WHERE p.id=p_payment_id AND p.parent_id=v_parent;
  IF NOT FOUND THEN RAISE EXCEPTION 'Pending payment submission not found for this parent' USING ERRCODE='42501'; END IF;
  SELECT i.balance_amount INTO v_invoice_balance
  FROM public.invoices i WHERE i.id=v_invoice AND i.parent_id=v_parent FOR UPDATE;
  IF NOT FOUND OR v_invoice_balance<=0 THEN RAISE EXCEPTION 'Invoice is not payable by this parent' USING ERRCODE='42501'; END IF;
  SELECT p.status INTO v_status
  FROM public.payments p WHERE p.id=p_payment_id AND p.parent_id=v_parent FOR UPDATE;
  IF NOT FOUND OR v_status<>'verification_pending' THEN
    RAISE EXCEPTION 'Pending payment submission not found for this parent' USING ERRCODE='42501';
  END IF;
  IF p_mime_type IS NULL OR p_mime_type NOT IN ('image/jpeg','image/png','application/pdf')
     OR p_byte_size IS NULL OR p_byte_size<=0 OR p_byte_size>10485760
     OR p_sha256_hex IS NULL OR p_sha256_hex !~ '^[0-9a-f]{64}$'
     OR p_original_filename IS NULL OR length(p_original_filename)=0
     OR length(p_original_filename)>255 OR position('/' IN p_original_filename)>0
     OR position(chr(92) IN p_original_filename)>0 OR p_original_filename ~ '[[:cntrl:]]' THEN
    RAISE EXCEPTION 'Payment proof metadata is invalid';
  END IF;
  v_prefix := 'parents/'||v_parent::TEXT||'/payments/'||p_payment_id::TEXT||'/';
  IF p_object_key IS NULL OR left(p_object_key,length(v_prefix))<>v_prefix OR length(p_object_key)>512 THEN
    RAISE EXCEPTION 'Payment proof object path is invalid for this parent and payment';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM storage.objects o
    WHERE o.bucket_id='rise-payment-proofs' AND o.name=p_object_key
  ) THEN
    RAISE EXCEPTION 'Uploaded private payment proof was not found';
  END IF;

  SELECT max(v.verified_at) INTO v_latest_review
  FROM public.payment_verifications v WHERE v.payment_id=p_payment_id;
  IF EXISTS (
    SELECT 1 FROM public.payment_proofs pr
    WHERE pr.payment_id=p_payment_id
      AND (v_latest_review IS NULL OR pr.uploaded_at>v_latest_review)
  ) THEN
    RAISE EXCEPTION 'A current proof is already submitted for this payment';
  END IF;

  INSERT INTO public.payment_proofs(
    payment_id,object_key,original_filename,detected_mime_type,byte_size,
    sha256_hex,uploaded_by_parent_id
  ) VALUES (
    p_payment_id,p_object_key,p_original_filename,p_mime_type,p_byte_size,
    p_sha256_hex,v_parent
  ) RETURNING id INTO v_proof;

  UPDATE public.invoices i SET status='verification_pending',updated_at=clock_timestamp()
  WHERE i.id=v_invoice AND i.parent_id=v_parent AND i.balance_amount>0;
  RETURN v_proof;
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_parent_payment_snapshot()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $function$
DECLARE v_parent UUID;
BEGIN
  IF NOT public.rise_pilot_active_role('parent') THEN
    RAISE EXCEPTION 'Active parent role required' USING ERRCODE='42501';
  END IF;
  v_parent := public.rise_parent_id();
  IF v_parent IS NULL THEN RAISE EXCEPTION 'Linked parent profile required' USING ERRCODE='42501'; END IF;

  RETURN jsonb_build_object(
    'parentId',v_parent,
    'paymentInstructions',coalesce((SELECT ps.payment_instructions FROM public.payment_settings ps WHERE ps.singleton=true),''),
    'bankTransferEnabled',coalesce((SELECT ps.bank_transfer_enabled FROM public.payment_settings ps WHERE ps.singleton=true),false),
    'upiEnabled',coalesce((SELECT ps.upi_enabled FROM public.payment_settings ps WHERE ps.singleton=true),false),
    'upiId',coalesce((SELECT ps.upi_id FROM public.payment_settings ps WHERE ps.singleton=true AND ps.upi_enabled),''),
    'partialPaymentsEnabled',coalesce((SELECT ps.partial_payments_enabled FROM public.payment_settings ps WHERE ps.singleton=true),false),
    'payments',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id',p.id,'invoiceId',p.invoice_id,'method',p.payment_method::TEXT,
        'amountClaimed',p.amount_claimed,'amountVerified',p.amount_verified,
        'transactionReference',p.transaction_reference,'paymentDate',p.payment_date,
        'status',p.status::TEXT,'rejectionReason',p.rejection_reason,'createdAt',p.created_at,
        'proofs',coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'id',pr.id,'objectKey',pr.object_key,'filename',pr.original_filename,
            'mimeType',pr.detected_mime_type,'byteSize',pr.byte_size,'uploadedAt',pr.uploaded_at
          ) ORDER BY pr.uploaded_at DESC,pr.id DESC)
          FROM public.payment_proofs pr WHERE pr.payment_id=p.id
            AND (p.status<>'verification_pending' OR pr.uploaded_at>coalesce((
              SELECT max(v.verified_at) FROM public.payment_verifications v WHERE v.payment_id=p.id
            ),'-infinity'::TIMESTAMPTZ))
        ),'[]'::jsonb),
        'verificationHistory',coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'decision',v.decision::TEXT,'amountVerified',v.amount_verified,
            'rejectionReason',v.rejection_reason,'verifiedAt',v.verified_at
          ) ORDER BY v.verified_at DESC,v.id DESC)
          FROM public.payment_verifications v WHERE v.payment_id=p.id
        ),'[]'::jsonb),
        'statusHistory',coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'oldStatus',e.old_status,'newStatus',e.new_status,
            'transactionReference',e.transaction_reference_snapshot,'method',e.payment_method_snapshot,
            'amountClaimed',e.amount_claimed_inr_snapshot,'amountVerified',e.amount_verified_inr_snapshot,
            'reason',e.reason_snapshot,'occurredAt',e.occurred_at
          ) ORDER BY e.occurred_at DESC,e.id DESC)
          FROM public.payment_status_events e WHERE e.payment_id=p.id
        ),'[]'::jsonb)
      ) ORDER BY p.created_at DESC,p.id DESC)
      FROM public.payments p
      JOIN public.invoices i ON i.id=p.invoice_id AND i.parent_id=v_parent
      WHERE p.parent_id=v_parent
    ),'[]'::jsonb)
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_payment_snapshot()
RETURNS JSONB
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $function$
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;

  RETURN jsonb_build_object(
    'payments',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id',p.id,'status',p.status::TEXT,'method',p.payment_method::TEXT,
        'amountClaimed',p.amount_claimed,'amountVerified',p.amount_verified,
        'transactionReference',p.transaction_reference,'paymentDate',p.payment_date,
        'createdAt',p.created_at,'rejectionReason',p.rejection_reason,
        'invoiceId',i.id,'invoiceNumber',i.invoice_number,'academicMonth',i.academic_month,
        'invoiceAmount',i.payable_amount,'invoicePaid',i.paid_amount,'invoiceBalance',i.balance_amount,
        'parentName',pa.full_name,'studentName',s.full_name,
        'hasCurrentProof',EXISTS (
          SELECT 1 FROM public.payment_proofs current_proof
          WHERE current_proof.payment_id=p.id AND current_proof.uploaded_at>coalesce((
            SELECT max(v.verified_at) FROM public.payment_verifications v WHERE v.payment_id=p.id
          ),'-infinity'::TIMESTAMPTZ)
        ),
        'proofs',coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'id',pr.id,'objectKey',pr.object_key,'filename',pr.original_filename,
            'mimeType',pr.detected_mime_type,'byteSize',pr.byte_size,'uploadedAt',pr.uploaded_at
          ) ORDER BY pr.uploaded_at DESC,pr.id DESC)
          FROM public.payment_proofs pr WHERE pr.payment_id=p.id
        ),'[]'::jsonb),
        'verificationHistory',coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'decision',v.decision::TEXT,'amountVerified',v.amount_verified,
            'rejectionReason',v.rejection_reason,'internalNote',v.internal_note,
            'verifier',u.email,'verifiedAt',v.verified_at
          ) ORDER BY v.verified_at DESC,v.id DESC)
          FROM public.payment_verifications v
          JOIN public.users u ON u.id=v.admin_user_id
          WHERE v.payment_id=p.id
        ),'[]'::jsonb),
        'statusHistory',coalesce((
          SELECT jsonb_agg(jsonb_build_object(
            'oldStatus',e.old_status,'newStatus',e.new_status,'reason',e.reason_snapshot,
            'transactionReference',e.transaction_reference_snapshot,'method',e.payment_method_snapshot,
            'amountClaimed',e.amount_claimed_inr_snapshot,'amountVerified',e.amount_verified_inr_snapshot,
            'actor',u.email,'occurredAt',e.occurred_at
          ) ORDER BY e.occurred_at DESC,e.id DESC)
          FROM public.payment_status_events e JOIN public.users u ON u.id=e.actor_user_id
          WHERE e.payment_id=p.id
        ),'[]'::jsonb)
      ) ORDER BY p.created_at DESC,p.id DESC)
      FROM public.payments p
      JOIN public.invoices i ON i.id=p.invoice_id
      JOIN public.students s ON s.id=i.student_id
      JOIN public.parents pa ON pa.id=i.parent_id
      WHERE EXISTS (SELECT 1 FROM public.payment_proofs pr WHERE pr.payment_id=p.id)
    ),'[]'::jsonb)
  );
END
$function$;

CREATE OR REPLACE FUNCTION public.rise_pilot_admin_verify_payment(
  p_payment_id UUID,
  p_decision public.payment_decision,
  p_amount_verified NUMERIC DEFAULT 0,
  p_transfer_charges_inr NUMERIC DEFAULT 0,
  p_rejection_reason TEXT DEFAULT NULL,
  p_internal_note TEXT DEFAULT ''
) RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $function$
DECLARE
  v_parent UUID;
  v_invoice UUID;
  v_status public.manual_payment_status;
  v_claimed NUMERIC(12,2);
  v_balance NUMERIC(12,2);
  v_paid NUMERIC(12,2);
  v_partial BOOLEAN;
  v_latest_review TIMESTAMPTZ;
  v_receipt TEXT;
  v_invoice_status public.invoice_status;
BEGIN
  IF NOT public.rise_pilot_active_role('admin') THEN
    RAISE EXCEPTION 'Active admin role required' USING ERRCODE='42501';
  END IF;
  SELECT p.parent_id,p.invoice_id INTO v_parent,v_invoice
  FROM public.payments p WHERE p.id=p_payment_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Payment submission not found'; END IF;

  SELECT i.balance_amount,i.paid_amount INTO v_balance,v_paid
  FROM public.invoices i WHERE i.id=v_invoice AND i.parent_id=v_parent AND i.currency='INR'
  FOR UPDATE;
  IF NOT FOUND OR v_balance<=0 THEN RAISE EXCEPTION 'Invoice is not eligible for payment verification'; END IF;
  SELECT p.status,p.amount_claimed INTO v_status,v_claimed
  FROM public.payments p WHERE p.id=p_payment_id AND p.invoice_id=v_invoice AND p.parent_id=v_parent
  FOR UPDATE;
  IF NOT FOUND OR v_status<>'verification_pending' THEN
    RAISE EXCEPTION 'Payment submission is not awaiting verification';
  END IF;
  SELECT max(v.verified_at) INTO v_latest_review
  FROM public.payment_verifications v WHERE v.payment_id=p_payment_id;
  IF NOT EXISTS (
    SELECT 1 FROM public.payment_proofs pr
    WHERE pr.payment_id=p_payment_id
      AND (v_latest_review IS NULL OR pr.uploaded_at>v_latest_review)
  ) THEN
    RAISE EXCEPTION 'A current private payment proof is required before verification';
  END IF;

  IF p_decision='rejected' THEN
    IF length(btrim(coalesce(p_rejection_reason,'')))<3 OR length(p_rejection_reason)>1000 THEN
      RAISE EXCEPTION 'Enter a rejection reason of 3 to 1000 characters';
    END IF;
    UPDATE public.payments p SET status='rejected',amount_verified=0,
      verified_by=NULL,verified_at=NULL,rejection_reason=btrim(p_rejection_reason),
      transfer_charges_inr=0,actual_inr_credited=NULL,updated_at=clock_timestamp()
    WHERE p.id=p_payment_id;
    v_invoice_status := CASE WHEN v_paid>0 THEN 'partially_paid'::public.invoice_status
      ELSE 'rejected'::public.invoice_status END;
    UPDATE public.invoices i SET status=v_invoice_status,updated_at=clock_timestamp()
    WHERE i.id=v_invoice;
    INSERT INTO public.payment_verifications(
      payment_id,decision,amount_verified,internal_note,rejection_reason,admin_user_id
    ) VALUES (
      p_payment_id,'rejected',0,left(coalesce(p_internal_note,''),2000),
      btrim(p_rejection_reason),auth.uid()
    );
    RETURN jsonb_build_object('paymentId',p_payment_id,'decision','rejected','invoiceStatus',v_invoice_status::TEXT);
  ELSIF p_decision='approved' THEN
    IF p_amount_verified IS NULL OR p_amount_verified<=0 OR p_amount_verified>v_claimed OR p_amount_verified>v_balance THEN
      RAISE EXCEPTION 'Verified INR amount must be positive and no greater than the claim or outstanding balance';
    END IF;
    IF p_transfer_charges_inr IS NULL OR p_transfer_charges_inr<0 THEN
      RAISE EXCEPTION 'Transfer charges must be zero or a positive INR amount';
    END IF;
    SELECT coalesce(ps.partial_payments_enabled,false) INTO v_partial
    FROM public.payment_settings ps WHERE ps.singleton=true;
    IF NOT coalesce(v_partial,false) AND p_amount_verified<>v_balance THEN
      RAISE EXCEPTION 'Partial payments are not enabled; verify the full outstanding INR balance';
    END IF;

    UPDATE public.payments p SET status='approved',amount_verified=p_amount_verified,
      verified_by=auth.uid(),verified_at=clock_timestamp(),rejection_reason=NULL,
      actual_inr_credited=p_amount_verified,transfer_charges_inr=p_transfer_charges_inr,
      updated_at=clock_timestamp()
    WHERE p.id=p_payment_id;
    UPDATE public.invoices i SET paid_amount=i.paid_amount+p_amount_verified,
      status=CASE WHEN i.paid_amount+p_amount_verified>=i.payable_amount
        THEN 'paid'::public.invoice_status ELSE 'partially_paid'::public.invoice_status END,
      updated_at=clock_timestamp()
    WHERE i.id=v_invoice;
    SELECT i.status INTO v_invoice_status FROM public.invoices i WHERE i.id=v_invoice;
    INSERT INTO public.payment_verifications(
      payment_id,decision,amount_verified,internal_note,admin_user_id
    ) VALUES (
      p_payment_id,'approved',p_amount_verified,left(coalesce(p_internal_note,''),2000),auth.uid()
    );
    v_receipt := 'RISE-R-'||upper(replace(p_payment_id::TEXT,'-',''));
    INSERT INTO public.payment_receipts(
      receipt_number,payment_id,invoice_id,parent_id,student_id,verified_amount,
      remaining_balance,issued_by
    ) SELECT v_receipt,p.id,i.id,i.parent_id,i.student_id,p_amount_verified,
        greatest(i.balance_amount,0),auth.uid()
      FROM public.payments p JOIN public.invoices i ON i.id=p.invoice_id
      WHERE p.id=p_payment_id;
    RETURN jsonb_build_object('paymentId',p_payment_id,'decision','approved',
      'invoiceStatus',v_invoice_status::TEXT,'receiptNumber',v_receipt);
  END IF;
  RAISE EXCEPTION 'Unsupported payment decision';
END
$function$;

DO $function_owner_check$
DECLARE v_owner OID;
BEGIN
  SELECT p.proowner INTO v_owner
  FROM pg_catalog.pg_proc p
  WHERE p.oid=pg_catalog.to_regprocedure('public.rise_pilot_admin_verify_payment(uuid,public.payment_decision,numeric,numeric,text,text)');
  IF v_owner IS NULL OR EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname IN (
      'rise_pilot_admin_teacher_availability','rise_pilot_parent_begin_payment_proof',
      'rise_pilot_parent_attach_payment_proof','rise_pilot_parent_payment_snapshot',
      'rise_pilot_admin_payment_snapshot','rise_pilot_admin_verify_payment',
      'rise_log_payment_status_event'
    ) AND p.proowner<>v_owner
  ) THEN
    RAISE EXCEPTION 'Migration 010 could not identify one trusted owner for its payment RPCs';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_catalog.pg_proc p
    JOIN pg_catalog.pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname='public' AND p.proname IN (
      'rise_pilot_admin_teacher_availability','rise_pilot_parent_begin_payment_proof',
      'rise_pilot_parent_attach_payment_proof','rise_pilot_parent_payment_snapshot',
      'rise_pilot_admin_payment_snapshot','rise_pilot_admin_verify_payment',
      'rise_log_payment_status_event'
    ) AND (NOT p.prosecdef OR NOT ('search_path=""'=ANY(coalesce(p.proconfig,ARRAY[]::TEXT[]))))
  ) THEN
    RAISE EXCEPTION 'Migration 010 requires SECURITY DEFINER functions with an empty search_path';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_roles r WHERE r.oid=v_owner AND (r.rolsuper OR r.rolbypassrls)) THEN
    RAISE EXCEPTION 'Migration 010 requires a payment RPC owner that bypasses RLS; it will not alter table RLS';
  END IF;
  IF NOT pg_catalog.has_schema_privilege(v_owner,'public','USAGE')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_settings','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.roles','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.user_roles','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.students','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.parents','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.teachers','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.subjects','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.class_levels','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.syllabuses','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.teacher_availability','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.teacher_availability_breaks','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.invoices','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.invoices','UPDATE')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payments','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payments','INSERT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payments','UPDATE')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_proofs','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_proofs','INSERT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_verifications','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_verifications','INSERT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_status_events','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_status_events','INSERT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_receipts','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.payment_receipts','INSERT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'public.users','SELECT')
     OR NOT pg_catalog.has_table_privilege(v_owner,'storage.objects','SELECT') THEN
    RAISE EXCEPTION 'Migration 010 payment RPC owner lacks required schema/table privileges';
  END IF;
END
$function_owner_check$;

REVOKE ALL ON FUNCTION public.rise_pilot_admin_teacher_availability(UUID) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_parent_begin_payment_proof(UUID,NUMERIC,public.payment_method,TEXT,DATE,TEXT,UUID) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_parent_attach_payment_proof(UUID,TEXT,TEXT,TEXT,BIGINT,TEXT) FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_parent_payment_snapshot() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_payment_snapshot() FROM PUBLIC,anon,authenticated;
REVOKE ALL ON FUNCTION public.rise_pilot_admin_verify_payment(UUID,public.payment_decision,NUMERIC,NUMERIC,TEXT,TEXT) FROM PUBLIC,anon,authenticated;

GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_teacher_availability(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_parent_begin_payment_proof(UUID,NUMERIC,public.payment_method,TEXT,DATE,TEXT,UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_parent_attach_payment_proof(UUID,TEXT,TEXT,TEXT,BIGINT,TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_parent_payment_snapshot() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_payment_snapshot() TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_pilot_admin_verify_payment(UUID,public.payment_decision,NUMERIC,NUMERIC,TEXT,TEXT) TO authenticated;
