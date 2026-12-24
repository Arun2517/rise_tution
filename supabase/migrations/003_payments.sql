-- RISE migration 003: manual tuition billing and verification records.
-- Depends on 001_core_schema.sql and 002_admissions_and_assignments.sql.
-- This is schema only: no payment gateway, storage bucket, or API is created.
CREATE TYPE public.invoice_status AS ENUM
  ('unpaid','awaiting_payment_proof','verification_pending','paid','rejected','partially_paid','overdue');
CREATE TYPE public.payment_method AS ENUM ('bank_transfer','upi_qr');
CREATE TYPE public.manual_payment_status AS ENUM ('verification_pending','approved','rejected');
CREATE TYPE public.payment_decision AS ENUM ('approved','rejected');

CREATE TABLE public.payment_settings (
  singleton BOOLEAN PRIMARY KEY DEFAULT true CHECK (singleton),
  bank_transfer_enabled BOOLEAN NOT NULL DEFAULT false,
  upi_enabled BOOLEAN NOT NULL DEFAULT false,
  partial_payments_enabled BOOLEAN NOT NULL DEFAULT false,
  account_holder_name TEXT,
  bank_name TEXT,
  account_number_ciphertext BYTEA,
  ifsc_code TEXT,
  branch_name TEXT,
  upi_id TEXT,
  upi_qr_object_key TEXT,
  payment_instructions TEXT NOT NULL DEFAULT '',
  updated_by UUID REFERENCES public.users(id),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (NOT bank_transfer_enabled OR
    (account_holder_name IS NOT NULL AND bank_name IS NOT NULL AND account_number_ciphertext IS NOT NULL
      AND ifsc_code IS NOT NULL AND branch_name IS NOT NULL)),
  CHECK (NOT upi_enabled OR (upi_id IS NOT NULL AND upi_qr_object_key IS NOT NULL))
);

CREATE TABLE public.tuition_fee_rates (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  subject_id UUID NOT NULL REFERENCES public.subjects(id),
  class_level_id UUID NOT NULL REFERENCES public.class_levels(id),
  monthly_amount NUMERIC(12,2) NOT NULL CHECK (monthly_amount >= 0),
  currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  effective_from DATE NOT NULL,
  effective_until DATE,
  active BOOLEAN NOT NULL DEFAULT true,
  created_by UUID NOT NULL REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (effective_until IS NULL OR effective_until >= effective_from)
);
CREATE INDEX fee_rates_lookup_idx ON public.tuition_fee_rates(subject_id, class_level_id, effective_from DESC) WHERE active;

CREATE TABLE public.invoices (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_number TEXT NOT NULL UNIQUE,
  student_id UUID NOT NULL REFERENCES public.students(id),
  parent_id UUID NOT NULL REFERENCES public.parents(id),
  academic_month DATE NOT NULL CHECK (academic_month = date_trunc('month', academic_month)::date),
  currency CHAR(3) NOT NULL DEFAULT 'INR' CHECK (currency = 'INR'),
  subtotal_amount NUMERIC(12,2) NOT NULL CHECK (subtotal_amount >= 0),
  discount_amount NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
  payable_amount NUMERIC(12,2) GENERATED ALWAYS AS (subtotal_amount - discount_amount) STORED,
  paid_amount NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (paid_amount >= 0),
  balance_amount NUMERIC(12,2) GENERATED ALWAYS AS (greatest(subtotal_amount - discount_amount - paid_amount, 0)) STORED,
  due_date DATE NOT NULL,
  status public.invoice_status NOT NULL DEFAULT 'unpaid',
  notes TEXT NOT NULL DEFAULT '',
  generated_by UUID NOT NULL REFERENCES public.users(id),
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  UNIQUE (student_id, academic_month),
  UNIQUE (id, parent_id),
  UNIQUE (id, parent_id, student_id),
  CHECK (discount_amount <= subtotal_amount),
  CHECK (paid_amount <= subtotal_amount - discount_amount),
  FOREIGN KEY (student_id, parent_id) REFERENCES public.students(id, parent_id)
);
CREATE INDEX invoices_parent_month_idx ON public.invoices(parent_id, academic_month DESC);
CREATE INDEX invoices_status_due_idx ON public.invoices(status, due_date);

CREATE TABLE public.invoice_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES public.invoices(id) ON DELETE CASCADE,
  subject_id UUID REFERENCES public.subjects(id),
  teacher_assignment_id UUID REFERENCES public.teacher_assignments(id),
  subject_name_snapshot TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT 'Monthly tuition',
  quantity NUMERIC(8,2) NOT NULL DEFAULT 1 CHECK (quantity > 0),
  unit_amount NUMERIC(12,2) NOT NULL CHECK (unit_amount >= 0),
  line_amount NUMERIC(12,2) GENERATED ALWAYS AS (quantity * unit_amount) STORED,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX invoice_items_invoice_idx ON public.invoice_items(invoice_id);

CREATE TABLE public.payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  invoice_id UUID NOT NULL REFERENCES public.invoices(id),
  parent_id UUID NOT NULL REFERENCES public.parents(id),
  payment_method public.payment_method NOT NULL,
  amount_claimed NUMERIC(12,2) NOT NULL CHECK (amount_claimed > 0),
  amount_verified NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (amount_verified >= 0 AND amount_verified <= amount_claimed),
  transaction_reference TEXT NOT NULL,
  payment_date DATE NOT NULL,
  status public.manual_payment_status NOT NULL DEFAULT 'verification_pending',
  parent_remarks TEXT NOT NULL DEFAULT '',
  verified_by UUID REFERENCES public.users(id),
  verified_at TIMESTAMPTZ,
  rejection_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK ((status = 'approved') = (verified_by IS NOT NULL AND verified_at IS NOT NULL)),
  CHECK ((verified_by IS NULL) = (verified_at IS NULL)),
  CHECK (status <> 'approved' OR amount_verified > 0),
  CHECK (status <> 'rejected' OR rejection_reason IS NOT NULL),
  UNIQUE (id, parent_id),
  FOREIGN KEY (invoice_id, parent_id) REFERENCES public.invoices(id, parent_id)
);
CREATE UNIQUE INDEX payment_transaction_dedupe_idx ON public.payments(payment_method, lower(transaction_reference));
CREATE INDEX payments_invoice_status_idx ON public.payments(invoice_id, status, created_at DESC);
CREATE INDEX payments_parent_idx ON public.payments(parent_id, created_at DESC);

CREATE TABLE public.payment_proofs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL,
  storage_bucket TEXT NOT NULL DEFAULT 'rise-payment-proofs' CHECK (storage_bucket = 'rise-payment-proofs'),
  object_key TEXT NOT NULL UNIQUE,
  original_filename TEXT NOT NULL,
  detected_mime_type TEXT NOT NULL CHECK (detected_mime_type IN ('image/jpeg','image/png','application/pdf')),
  byte_size BIGINT NOT NULL CHECK (byte_size > 0 AND byte_size <= 10485760),
  sha256_hex TEXT NOT NULL CHECK (sha256_hex ~ '^[0-9a-f]{64}$'),
  uploaded_by_parent_id UUID NOT NULL REFERENCES public.parents(id),
  uploaded_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  FOREIGN KEY (payment_id, uploaded_by_parent_id) REFERENCES public.payments(id, parent_id) ON DELETE CASCADE
);
CREATE INDEX payment_proofs_payment_idx ON public.payment_proofs(payment_id, uploaded_at DESC);

CREATE TABLE public.payment_verifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES public.payments(id),
  decision public.payment_decision NOT NULL,
  amount_verified NUMERIC(12,2) NOT NULL DEFAULT 0 CHECK (amount_verified >= 0),
  internal_note TEXT NOT NULL DEFAULT '',
  rejection_reason TEXT,
  admin_user_id UUID NOT NULL REFERENCES public.users(id),
  verified_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  CHECK (decision <> 'approved' OR amount_verified > 0),
  CHECK (decision <> 'rejected' OR rejection_reason IS NOT NULL)
);
CREATE INDEX payment_verifications_payment_idx ON public.payment_verifications(payment_id, verified_at DESC);

CREATE TABLE public.payment_receipts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  receipt_number TEXT NOT NULL UNIQUE,
  payment_id UUID NOT NULL UNIQUE,
  invoice_id UUID NOT NULL,
  parent_id UUID NOT NULL REFERENCES public.parents(id),
  student_id UUID NOT NULL REFERENCES public.students(id),
  verified_amount NUMERIC(12,2) NOT NULL CHECK (verified_amount > 0),
  remaining_balance NUMERIC(12,2) NOT NULL CHECK (remaining_balance >= 0),
  issued_by UUID NOT NULL REFERENCES public.users(id),
  issued_at TIMESTAMPTZ NOT NULL DEFAULT now(),
  pdf_object_key TEXT,
  FOREIGN KEY (payment_id, parent_id) REFERENCES public.payments(id, parent_id),
  FOREIGN KEY (invoice_id, parent_id, student_id) REFERENCES public.invoices(id, parent_id, student_id)
);
CREATE INDEX receipts_parent_idx ON public.payment_receipts(parent_id, issued_at DESC);

CREATE FUNCTION public.rise_parent_owns_invoice(target_invoice UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.invoices i
    WHERE i.id = target_invoice AND i.parent_id = public.rise_parent_id())
$$;
CREATE FUNCTION public.rise_parent_owns_payment(target_payment UUID) RETURNS BOOLEAN
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.payments p
    WHERE p.id = target_payment AND p.parent_id = public.rise_parent_id())
$$;
REVOKE ALL ON FUNCTION public.rise_parent_owns_invoice(UUID) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.rise_parent_owns_payment(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.rise_parent_owns_invoice(UUID) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rise_parent_owns_payment(UUID) TO authenticated;

ALTER TABLE public.payment_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.tuition_fee_rates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invoice_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_proofs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_receipts ENABLE ROW LEVEL SECURITY;

CREATE POLICY payment_settings_admin_only ON public.payment_settings FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY fee_rates_admin_only ON public.tuition_fee_rates FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY invoices_parent_read ON public.invoices FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR parent_id = public.rise_parent_id());
CREATE POLICY invoices_admin_write ON public.invoices FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY invoice_items_parent_read ON public.invoice_items FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR public.rise_parent_owns_invoice(invoice_id));
CREATE POLICY invoice_items_admin_write ON public.invoice_items FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY payments_parent_read ON public.payments FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR parent_id = public.rise_parent_id());
CREATE POLICY payments_parent_pending_insert ON public.payments FOR INSERT TO authenticated
  WITH CHECK (parent_id = public.rise_parent_id() AND public.rise_parent_owns_invoice(invoice_id)
    AND status = 'verification_pending' AND amount_verified = 0 AND verified_by IS NULL AND verified_at IS NULL);
CREATE POLICY payments_admin_write ON public.payments FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY payment_proofs_parent_read ON public.payment_proofs FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR uploaded_by_parent_id = public.rise_parent_id());
CREATE POLICY payment_proofs_parent_insert ON public.payment_proofs FOR INSERT TO authenticated
  WITH CHECK (uploaded_by_parent_id = public.rise_parent_id() AND public.rise_parent_owns_payment(payment_id));
CREATE POLICY payment_proofs_admin_write ON public.payment_proofs FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY payment_verifications_admin_only ON public.payment_verifications FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE POLICY payment_receipts_parent_read ON public.payment_receipts FOR SELECT TO authenticated
  USING (public.rise_is_admin() OR parent_id = public.rise_parent_id());
CREATE POLICY payment_receipts_admin_write ON public.payment_receipts FOR ALL TO authenticated
  USING (public.rise_is_admin()) WITH CHECK (public.rise_is_admin());
CREATE TRIGGER payment_verifications_append_only BEFORE UPDATE OR DELETE ON public.payment_verifications
  FOR EACH ROW EXECUTE FUNCTION public.rise_block_audit_mutation();

-- No direct browser table privileges are granted in the database-foundation phase.
REVOKE ALL ON TABLE public.payment_settings, public.tuition_fee_rates, public.invoices,
  public.invoice_items, public.payments, public.payment_proofs,
  public.payment_verifications, public.payment_receipts FROM anon, authenticated;
