# RISE operations guide

## Current operating boundary

The public website is available at `/`. The admin, teacher and parent pages are static frontend prototypes. They do not have Supabase Auth, a deployed API, a live database, private file storage or role enforcement. The admin's older admissions workspace uses this browser's `localStorage`; that is not a shared or protected business record system. Do not enter real personal, student, teacher or payment information in these pages. Dashboard admissions and class counts are prototype-only; revenue and payment totals stay unavailable until the authenticated payment API is live.

Until the launch checklist is complete, handle enquiries through the published RISE WhatsApp number **+91 94008 10717** or **info.riseonline@gmail.com** and keep operational records in an access-controlled business system. Share information only with staff who need it. Do not use this repository, browser storage, public links or personal chat exports as the student register.

## Daily workflow

1. Review new parent enquiries and acknowledge them. Capture the parent/guardian, student, country, city, student IANA time zone, class (1–12), CBSE or Kerala State syllabus, requested subjects, learning requirements and parent-local availability.
2. Check that each requested subject, class and syllabus has a verified, active teacher with a matching availability window. Do not promise a subject until staffing is confirmed.
3. Offer one free introductory demo per student. Record the agreed subject, verified teacher, date/time and the student's time zone. A repeat free demo requires a recorded admin approval.
4. After the demo, record attendance, parent feedback and the follow-up outcome. If accepted, complete consent and admission details and assign one teacher independently for each subject.
5. Agree a separate timetable and session duration for each subject with the parent. Resolve teacher and student conflicts before confirming. Use the student's local time on parent-facing schedules; store an IANA zone and the corresponding instants.
6. The teacher creates a Google Meet manually and enters its URL into an authorised system. RISE does not currently create Google Calendar events or Meet rooms automatically.
7. Prepare and send an INR quotation. Once accepted, create the monthly INR invoice and record only payments confirmed by an authorised administrator.
8. Review attendance and teacher lesson notes. Approve progress reports before a parent can see them. Reconcile monthly tuition and teacher compensation in INR.

## Staff access and records

Use individual Supabase Auth identities when the backend is deployed. Assign roles through a trusted admin process, require MFA for administrators, and promptly disable departing staff. Parents may see only their own family's data. Teachers may see records for their active assignments only. A teacher assignment is one student plus one subject plus one approved teacher; different subjects may have different teachers.

Record administrative changes with the acting user, time, reason and relevant before/after values. Keep payment proof files in private storage and provide short-lived, authorised access only. Never put service-role keys, database credentials or private storage URLs in browser configuration.

## Escalation

Pause a booking if teacher verification, availability, time zone, consent or a conflict is uncertain. Pause payment confirmation if the credited INR amount, transfer reference or proof is unclear. Ask an administrator to resolve the record before staff make a promise to a parent.

See [Admissions guide](ADMISSIONS-GUIDE.md), [Teacher onboarding](TEACHER-ONBOARDING.md), [Fees and payments](FEES-AND-PAYMENTS.md), and [Launch checklist](LAUNCH-CHECKLIST.md).
