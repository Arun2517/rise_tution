# RISE launch checklist

## Before accepting student records in a system

- [ ] Select and provision a Supabase project; confirm whether it is fresh or contains existing data. Back up and inspect any existing schema before choosing a migration path.
- [ ] Review `supabase/README.md`, `MIGRATION-PLAN.md`, and `SECURITY-REVIEW.md`; apply canonical migrations `001` through `006` only through a reviewed migration workflow. Do not apply `backend/schema.sql` or historical backend migrations alongside them.
- [ ] Run the migrations against a disposable local Supabase project first. Run synthetic admin, teacher and parent access tests, including cross-family and cross-teacher denial tests, direct table privilege checks, and schedule conflict checks. Record actual results.
- [ ] Build and deploy the authenticated same-origin API. Configure Supabase Auth, role provisioning, administrator MFA, session/CSRF/origin protections, rate limits, least-privilege grants/RPCs and transactional audit writes. Never expose `service_role` to the browser.
- [ ] Implement and test role-scoped API operations for admissions, teacher verification/assignments, demos, quotations, invoices, payment verification, scheduling, attendance and progress review.
- [ ] Configure private payment-proof and receipt storage policies. Test ownership isolation, file signature/size validation, signed URLs and deletion/retention.
- [ ] Configure organisation-owned business payment instructions outside this repository. Reconcile international transfers to the INR amount and verify all receipts/reports use INR only.
- [ ] Configure parent/teacher notification provider only if notifications are required; verify delivery and failure handling. Google Meet links remain teacher-created and manually entered.
- [ ] Configure backups, restore checks, monitoring, incident handling and data retention. Complete applicable privacy/consent review for families in India and overseas.
- [ ] Set `platformApiBaseUrl` and `paymentApiBaseUrl` only to the deployed trusted API; configure `enquiryApiUrl` only after the public endpoint has spam controls and validation. Keep secrets server-side.
- [ ] Test public website, WhatsApp contact, admin, parent and teacher roles on supported mobile and desktop browsers. Confirm no portal reveals another family's or teacher's records.
- [ ] Verify real verified teacher coverage for every subject/class/syllabus before advertising it as available.

## Until every applicable gate is complete

- Do not enter real student, parent, teacher or payment information into the static prototypes.
- Receive enquiries using WhatsApp **+91 94008 10717** or **info.riseonline@gmail.com** and use an organisation-approved access-controlled manual register.
- Do not accept payment proofs through the prototype, publish unverified payment details, or promise a confirmed admission, teacher slot or portal access from a local browser record.
- The public site, WhatsApp link and static portal designs can be reviewed, but they do not constitute production operations or payment infrastructure.
