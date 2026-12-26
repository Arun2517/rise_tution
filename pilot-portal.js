(() => {
  'use strict';
  const DEVELOPMENT_PROJECT_REF='ozwwfhqrfanmulxjdhpb';
  function isDevelopmentProject(){
    try{const url=new URL(window.RISE_CONFIG?.supabaseUrl||'');return url.protocol==='https:'&&url.hostname===`${DEVELOPMENT_PROJECT_REF}.supabase.co`&&!url.username&&!url.password;}catch{return false;}
  }
  const app = document.createElement('div'); app.id = 'pilot-app'; document.body.append(app); document.body.classList.add('pilot-mode');
  const esc = v => String(v ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
  const money = v => new Intl.NumberFormat('en-IN',{style:'currency',currency:'INR'}).format(Number(v || 0));
  const date = v => v ? new Date(v).toLocaleString('en-IN',{dateStyle:'medium',timeStyle:'short'}) : '—';
  const q = s => app.querySelector(s); const qa = s => [...app.querySelectorAll(s)];
  const rolePath = location.pathname.startsWith('/admin') ? 'admin' : location.pathname.startsWith('/teacher') ? 'teacher' : location.pathname.startsWith('/parent') ? 'parent' : '';
  function shell(title, subtitle, role) {
    app.innerHTML = `<header class="pilot-top"><div style="display:flex;align-items:center;gap:14px"><img src="/public/assets/rise-logo.png" alt="RISE Online Tuition"><div><h1>${esc(title)}</h1><p>${esc(subtitle)}</p></div></div><button id="pilot-logout" type="button">Log out</button></header><main class="pilot-main"><div id="pilot-notice" class="pilot-notice" role="status" aria-live="polite"></div><div id="pilot-content"></div></main>`;
    q('#pilot-logout').addEventListener('click', async () => { await window.RISE_PILOT.signOut(); location.href='/login/'; });
  }
  function notice(message, error=false) { const n=q('#pilot-notice'); if (!n) return; n.textContent=message; n.classList.toggle('error',error); }
  function setButtonDisabled(button, disabled) {
    if (button && typeof button === 'object' && 'disabled' in button) button.disabled=disabled;
  }
  function field(label,name,type='text',extra='') { return `<label>${label}<input name="${name}" type="${type}" ${extra} required></label>`; }
  function select(label,name,items,empty='Select') { return `<label>${label}<select name="${name}" required><option value="">${empty}</option>${(items||[]).map(x=>`<option value="${esc(x.id)}">${esc(x.label)}</option>`).join('')}</select></label>`; }
  function options(list, key='id', label='name') { return (list||[]).map(x=>({id:x[key],label:x[label]})); }
  function fmtTime(v,tz) { if(!v) return '—'; try { return new Date(v).toLocaleString('en-IN',{dateStyle:'medium',timeStyle:'short',timeZone:tz||'Asia/Kolkata'}); } catch { return date(v); } }
  async function loadSnapshot(role, session) {
    const data=await window.RISE_PILOT.rpc(`rise_pilot_${role}_snapshot`,{},session);
    if(role==='parent'||role==='admin'){
      try{
        data.paymentPortal=await window.RISE_PILOT.rpc(role==='parent'?'rise_pilot_parent_payment_snapshot':'rise_pilot_admin_payment_snapshot',{},session);
      }catch(err){data.paymentPortalError=err.message;}
    }
    if(role==='parent'){
      try{data.paymentReceipts=await window.RISE_PILOT.rpc('rise_pilot_parent_payment_receipts',{},session);}
      catch(err){data.paymentReceiptsError=err.message;}
    }
    if(role==='admin'){
      if(!isDevelopmentProject())data.paymentSettingsError='Payment settings are disabled unless this portal is configured for the approved Development Supabase project.';
      else try{data.paymentSettings=await window.RISE_PILOT.rpc('rise_pilot_admin_payment_settings',{},session);}
      catch(err){data.paymentSettingsError=err.message;}
    }
    return data;
  }
  async function submit(form, rpc, map, validate=()=>true, options={}) {
    let inFlight=false;
    form.addEventListener('submit',async e=>{
      if(options.singleFlight&&inFlight){e.preventDefault();return;}
      e.preventDefault();
      if(options.singleFlight)inFlight=true;
      const btn=e.submitter||form.querySelector('button[type="submit"],input[type="submit"]');
      setButtonDisabled(btn,true);
      let blocked=false;
      try {
        const data=Object.fromEntries(new FormData(form));
        if(!validate(data)){blocked=true;return;}
        await window.RISE_PILOT.rpc(rpc,map(data));
        form.reset();
        try { await refresh(); notice('Saved to the RISE development database.'); }
        catch(err) { notice(`The record was saved, but the portal could not refresh: ${err.message}`,true); }
      } catch(err) { notice(`Save failed: ${err.message}`,true); }
      finally { if(options.singleFlight)inFlight=false;setButtonDisabled(btn,blocked); }
    });
  }
  let activeSession=null, snapshot={};
  async function refresh(){ snapshot=await loadSnapshot(rolePath,activeSession); renderPortal(); }
  function renderAdminPayments(data,error){
    if(error)return `<section class="pilot-card"><h2>Payment verification</h2><p class="pilot-notice error">Secure payment review is unavailable: ${esc(error)}. The payment workflow migration must be deployed before this screen can be used.</p></section>`;
    const payments=data?.payments||[];
    const block=(label,value)=>`<div class="payment-data-line"><strong>${esc(label)}:</strong> ${esc(value)}</div>`;
    const stack=lines=>`<div class="payment-stack">${lines.join('')}</div>`;
    return `<section class="pilot-card"><h2>Payment verification</h2><p>Review the proof and verify the transfer independently before approving. Screenshot upload never marks an invoice paid.</p>${table(['Status','Invoice and family','INR amounts','Transaction','Submitted proofs','Verification history','Admin decision'],payments.map(p=>{
      const status=p.status==='verification_pending'?(p.hasCurrentProof?'Under Review':'Awaiting replacement proof'):p.status==='approved'?'Verified':'Rejected';
      const proofHtml=(p.proofs||[]).map(pr=>`<div class="proof-file"><span>${esc(pr.filename)} · ${esc(pr.mimeType)} · ${(Number(pr.byteSize||0)/1048576).toFixed(2)} MiB · ${esc(date(pr.uploadedAt))}</span><button type="button" class="pilot-button secondary" data-download-payment-proof="${esc(pr.objectKey)}" data-proof-filename="${esc(pr.filename)}">View / download</button></div>`).join('')||'<span>No proof</span>';
      const reviewHistory=(p.verificationHistory||[]).map(v=>`<div class="payment-history-entry">${block('Decision',v.decision)}${block('Verified amount',money(v.amountVerified))}${block('Verifier',v.verifier||'')}${block('Date',date(v.verifiedAt))}${v.rejectionReason?block('Reason',v.rejectionReason):''}</div>`).join('')||'<div class="payment-history-entry">No admin decisions recorded.</div>';
      const statusHistory=(p.statusHistory||[]).map(v=>`<div class="payment-history-entry">${block('Status',`${v.oldStatus||'New'} → ${v.newStatus}`)}${block('Actor',v.actor||'')}${block('Date',date(v.occurredAt))}${block('Method',v.method||'')}${block('Transaction',v.transactionReference||'')}${block('Claimed',money(v.amountClaimed))}${block('Verified',money(v.amountVerified))}${v.reason?block('Reason',v.reason):''}</div>`).join('')||'<div class="payment-history-entry">No status events recorded.</div>';
      const history=`<div class="payment-history"><strong>Admin decisions</strong>${reviewHistory}<strong>Status audit</strong>${statusHistory}</div>`;
      const decisionForm=p.status==='verification_pending'&&p.hasCurrentProof?`<form class="payment-review-form" data-payment-id="${esc(p.id)}"><label>INR amount verified<input name="amountVerified" type="number" min="0.01" step="0.01" value="${esc(p.amountClaimed)}" required></label><label>INR transfer charges<input name="transferCharges" type="number" min="0" step="0.01" value="0"></label><label>Rejection reason (required to reject)<textarea name="rejectionReason" maxlength="1000"></textarea></label><label>Internal audit note<textarea name="internalNote" maxlength="2000"></textarea></label><div class="payment-review-actions"><button type="button" class="pilot-button" data-payment-decision="approved">Verify payment and mark invoice paid</button><button type="button" class="pilot-button danger" data-payment-decision="rejected">Reject proof</button></div></form>`:`<span>${esc(status)}</span>`;
      return [status,stack([block('Invoice',p.invoiceNumber),block('Parent',p.parentName),block('Student',p.studentName),block('Billing month',p.academicMonth)]),stack([block('Invoice total',money(p.invoiceAmount)),block('Paid',money(p.invoicePaid)),block('Balance',money(p.invoiceBalance)),block('Claimed',money(p.amountClaimed))]),stack([block('Transaction reference',p.transactionReference),block('Method',p.method),block('Payment date',p.paymentDate)]),proofHtml,history,decisionForm];
    }), 'pilot-table payment-review-table')}</section>`;
  }
  function renderAdminPaymentSettings(settings,error){
    const disabled=!isDevelopmentProject()||Boolean(error);
    const message=error||'Settings are stored in the Development database. Parent uploads remain available only when a method is enabled and an invoice has an outstanding balance.';
    const instructions=settings?.paymentInstructions||'DEVELOPMENT TEST ONLY: Do not transfer real money. Use fictional test values for portal verification.';
    return `<section class="pilot-card payment-settings-card"><h2>Payment Settings · Development only</h2><p>Enable bank transfer and UPI independently for testing. The server also checks the authenticated Development project before saving.</p>${error?`<p class="pilot-notice error" role="alert">${esc(message)}</p>`:`<p class="payment-settings-status" id="payment-settings-status" role="status" aria-live="polite">${esc(message)}</p>`}<form class="pilot-form payment-settings-form" id="payment-settings-form"><label class="payment-setting-toggle"><span>Bank transfer</span><input type="checkbox" name="bankTransferEnabled" ${settings?.bankTransferEnabled?'checked':''} ${disabled?'disabled':''}></label><label class="payment-setting-toggle"><span>UPI</span><input type="checkbox" name="upiEnabled" ${settings?.upiEnabled?'checked':''} ${disabled?'disabled':''}></label><label class="payment-settings-instructions wide">Development payment instructions<textarea name="paymentInstructions" rows="4" maxlength="2000" required ${disabled?'disabled':''}>${esc(instructions)}</textarea><small>Must begin with “DEVELOPMENT TEST ONLY:”. The Parent portal displays this text and the enabled methods.</small></label><button type="submit" class="pilot-button wide" ${disabled?'disabled':''}>Save Development payment settings</button></form></section>`;
  }
  function attachAdminPaymentSettings(){
    const form=q('#payment-settings-form');if(!form||form.elements.bankTransferEnabled.disabled)return;
    let inFlight=false;
    form.addEventListener('submit',async e=>{
      e.preventDefault();if(inFlight)return;inFlight=true;
      const button=form.querySelector('button[type="submit"]'),status=q('#payment-settings-status'),instructions=form.elements.paymentInstructions.value.trim();
      if(!instructions.startsWith('DEVELOPMENT TEST ONLY:')){status.textContent='Instructions must begin with “DEVELOPMENT TEST ONLY:”.';status.classList.add('is-error');inFlight=false;return;}
      button.disabled=true;status.classList.remove('is-error');status.textContent='Saving Development payment settings…';
      try{
        await window.RISE_PILOT.rpc('rise_pilot_admin_save_payment_settings',{p_bank_transfer_enabled:form.elements.bankTransferEnabled.checked,p_upi_enabled:form.elements.upiEnabled.checked,p_payment_instructions:instructions},activeSession);
        await refresh();notice('Development payment settings saved.');
      }catch(err){status.textContent=`Could not save payment settings: ${err.message}`;status.classList.add('is-error');button.disabled=false;inFlight=false;}
    });
  }
  function attachAdminPaymentHandlers(){
    qa('[data-download-payment-proof]').forEach(button=>button.addEventListener('click',async()=>{
      setButtonDisabled(button,true);
      try{const blob=await window.RISE_PILOT.downloadPaymentProof(button.dataset.downloadPaymentProof,activeSession);const objectUrl=URL.createObjectURL(blob);const link=document.createElement('a');link.href=objectUrl;link.download=button.dataset.proofFilename||'payment-proof';document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(objectUrl),30000);notice('Private payment proof opened for the signed-in administrator.');}
      catch(err){notice(`Could not retrieve the private proof: ${err.message}`,true);}
      finally{setButtonDisabled(button,false);}
    }));
    qa('[data-payment-decision]').forEach(button=>button.addEventListener('click',async()=>{
      const form=button.closest('.payment-review-form'),decision=button.dataset.paymentDecision;
      const data=Object.fromEntries(new FormData(form));
      if(decision==='rejected'&&!String(data.rejectionReason||'').trim()){notice('Enter a rejection reason before rejecting proof.',true);form.querySelector('[name="rejectionReason"]').focus();return;}
      if(decision==='approved'&&!confirm('Confirm that you independently verified this transfer and want to apply the INR amount to the invoice?'))return;
      setButtonDisabled(button,true);
      try{
        await window.RISE_PILOT.rpc('rise_pilot_admin_verify_payment',{p_payment_id:form.dataset.paymentId,p_decision:decision,p_amount_verified:Number(data.amountVerified||0),p_transfer_charges_inr:Number(data.transferCharges||0),p_rejection_reason:String(data.rejectionReason||'').trim()||null,p_internal_note:String(data.internalNote||'').trim()},activeSession);
        try{await refresh();notice(decision==='approved'?'Payment verified. The invoice and audit history were updated.':'Proof rejected. The reason and audit history were recorded.');}
        catch(err){notice(`The payment decision was saved, but the Admin snapshot could not refresh: ${err.message}`,true);}
      }catch(err){notice(`Payment decision failed: ${err.message}`,true);setButtonDisabled(button,false);}
    }));
  }
  function renderAdmin(){
    const c=q('#pilot-content'), parents=options(snapshot.parents), teachers=options(snapshot.teachers), approvedTeachers=options((snapshot.teachers||[]).filter(t=>t.status==='approved')), students=options(snapshot.students), subjects=options(snapshot.subjects), classes=options(snapshot.classLevels,'id','display_name'), syllabuses=options(snapshot.syllabuses);
    const demoIdentities=[...(snapshot.enquiries||[]).map(x=>({id:`e:${x.id}`,label:`Enquiry ${x.referenceCode} · ${x.studentName}`})),...(snapshot.students||[]).map(x=>({id:`s:${x.id}`,label:`Student · ${x.name}`}))];
    c.innerHTML=`<section class="pilot-card"><h2>Development pilot</h2><p>Live records are read from Supabase. New student accounts stay pending until valid guardian consent is recorded. Fee records are INR invoices; no payment is marked received here.</p></section>
      <div class="pilot-grid">
      <section class="pilot-card"><h2>Link a parent account</h2><p class="pilot-small">Create the parent’s Auth account in Supabase Dashboard first, with public sign-up disabled. Enter its user UUID here.</p><form class="pilot-form" id="parent-form">${field('Auth user ID','userId')}${field('Parent / guardian name','name')}${field('WhatsApp with country code','phone','tel')}${field('Email','email','email')}<button type="submit" class="pilot-button wide">Save parent profile</button></form></section>
      <section class="pilot-card"><h2>Link a teacher account</h2><p class="pilot-small">Provision the Auth account in Supabase Dashboard. Teacher stays unapproved until the admin records verified subject scope and approves the profile.</p><form class="pilot-form" id="teacher-form">${field('Auth user ID','userId')}${field('Teacher name','name')}${field('Qualifications','qualifications')}${field('Experience in years','experience','number','min="0" step="0.5"')}${field('Weekly availability weekday (0 Monday–6 Sunday)','weekday','number','min="0" max="6"')}${field('Available from','availableFrom','time')}${field('Available until','availableUntil','time')}${field('Availability IANA time zone','availabilityTimezone','text','value="Asia/Kolkata"')}<button type="submit" class="pilot-button wide">Save teacher profile</button></form></section>
      <section class="pilot-card"><h2>Add a subject to the catalogue</h2><p class="pilot-small">Catalogue presence does not mean a teacher is available. Assignment still requires an approved teacher and matching eligibility.</p><form class="pilot-form" id="subject-form">${field('Subject name','name')}<button type="submit" class="pilot-button wide">Add subject</button></form></section>
      <section class="pilot-card"><h2>Set verified teacher scope</h2><p class="pilot-small">Enter one exact active subject, its eligible class codes, and its eligible syllabus names. Repeat for each subject. Verify these against the teacher’s records before approval.</p><form class="pilot-form" id="teacher-scope-form">${select('Teacher','teacherId',teachers)}${field('Subject name','subjectName')}${field('Class codes (for example 1, 2, 3)','classCodes')}${field('Syllabus names','syllabuses')}<button type="submit" class="pilot-button wide">Save verified scope</button></form></section>
      <section class="pilot-card"><h2>Create student</h2><form class="pilot-form" id="student-form">${select('Parent','parentId',parents)}${field('Student name','name')}${select('Class','classLevelId',classes)}${select('Syllabus','syllabusId',syllabuses)}<label>Source enquiry (optional)<select name="sourceEnquiryId"><option value="">No source enquiry</option>${(snapshot.enquiries||[]).filter(x=>!x.admittedStudentId).map(x=>`<option value="${esc(x.id)}">${esc(x.referenceCode)} · ${esc(x.studentName)}</option>`).join('')}</select></label>${field('Student time zone (IANA)','timezone','text','value="Asia/Kolkata"')}${field('Learning requirements','learningRequirements')}<button type="submit" class="pilot-button wide">Create pending student</button></form></section>
      <section class="pilot-card"><h2>Book a free introductory demo</h2><p class="pilot-small">Choose the enquiry or student identity. The database protects one free demo across linked identities and checks the teacher’s eligibility and availability.</p><form class="pilot-form" id="demo-form">${select('Enquiry or student','identity',demoIdentities)}${select('Subject','subjectId',subjects)}${select('Approved teacher','teacherId',approvedTeachers)}${field('Starts at (student local time)','startsAt','datetime-local')}${field('Ends at (student local time)','endsAt','datetime-local')}${field('Student IANA time zone','timezone','text','value="Asia/Kolkata"')}<button class="pilot-button wide" type="submit" data-demo-action="first">Book first free demo</button><button class="pilot-button wide" type="submit" data-demo-action="repeat">Book admin-approved repeat demo</button></form></section>
      <section class="pilot-card"><h2>Assign teacher by subject</h2><form class="pilot-form" id="assignment-form">${select('Student','studentId',students)}${select('Subject','subjectId',subjects)}${select('Approved teacher','teacherId',approvedTeachers)}<div class="pilot-availability" id="assignment-availability" role="status" aria-live="polite">Choose a teacher to load their current weekly availability.</div>${field('Weekday (0 Monday–6 Sunday)','weekday','number','min="0" max="6"')}${field('Starts at (student local time)','startsAt','time')}${field('Ends at (student local time)','endsAt','time')}${field('IANA time zone','timezone','text','value="Asia/Kolkata"')}<button type="submit" class="pilot-button wide" id="assign-teacher-button" disabled>Assign teacher</button></form></section>
      <section class="pilot-card"><h2>Schedule one class</h2><form class="pilot-form" id="schedule-form">${select('Active assignment','assignmentId',options(snapshot.assignments))}${field('Starts at','startsAt','datetime-local')}${field('Ends at','endsAt','datetime-local')}${field('Student IANA time zone','timezone','text','value="Asia/Kolkata"')}<div class="pilot-availability" id="schedule-availability" role="status" aria-live="polite">Choose an assignment to load the teacher’s availability.</div>${field('Google Meet URL (teacher created)','meetUrl','url')}<button type="submit" class="pilot-button wide" id="schedule-submit" disabled>Create class</button></form></section>
      <section class="pilot-card"><h2>Create INR fee record</h2><form class="pilot-form" id="invoice-form">${select('Student','studentId',students)}${field('Billing month','academicMonth','month')}${field('Amount (₹)','amount','number','min="0.01" step="0.01"')}${field('Due date','dueDate','date')}<button type="submit" class="pilot-button wide">Create invoice</button></form></section></div>
      <section class="pilot-card"><h2>Students and parents</h2>${table(['Student','Class / syllabus','Parent','Status','Consent','Admin action'],(snapshot.students||[]).map(s=>[s.name,`${s.className||''} · ${s.syllabusName||''}`,s.parentName,s.status,s.parentConsentStatus,s.status!=='active'&&s.parentConsentStatus==='granted'?`<button class="pilot-button" data-activate-student="${esc(s.id)}">Activate after consent</button>`:'—']))}</section>
      <section class="pilot-card"><h2>Teachers</h2>${table(['Teacher','Subjects','Status','Admin action'],(snapshot.teachers||[]).map(t=>[t.name,(t.subjects||[]).join(', '),t.status,t.status==='pending_approval'?`<button class="pilot-button" data-approve-teacher="${esc(t.id)}">Approve verified teacher</button>`:'Approved']))}</section>
      <section class="pilot-card"><h2>Teacher Availability Management</h2><p>Manage approved teachers’ recurring weekly windows, time zones, and breaks. Saving an empty list removes all current windows.</p><form class="pilot-form" id="availability-management-form"><label>Approved teacher<select name="teacherId" required><option value="">Choose an approved teacher</option>${(snapshot.teachers||[]).filter(t=>t.status==='approved').map(t=>`<option value="${esc(t.id)}">${esc(t.name)}</option>`).join('')}</select></label><div class="availability-management-message" id="availability-management-message" role="status" aria-live="polite">Choose a teacher to load availability.</div><div class="availability-window-list" id="availability-window-list"></div><div class="availability-management-actions wide"><button type="button" class="pilot-button secondary" id="add-availability-window" disabled>＋ Add weekly window</button><button type="submit" class="pilot-button" id="save-availability" disabled>Save availability</button></div></form></section>
      <section class="pilot-card"><h2>Timetable and attendance</h2>${table(['Date','Student','Teacher','Subject','Status','Meet','Attendance'],(snapshot.classes||[]).map(x=>[fmtTime(x.startsAt,x.timezone),x.studentName,x.teacherName,x.subjectName,x.status,x.googleMeetUrl?`<a class="pilot-link" href="${esc(safeMeet(x.googleMeetUrl))}" target="_blank" rel="noopener">Open Meet</a>`:'Not entered',x.attendanceStatus||'Not marked']))}</section>
      <section class="pilot-card"><h2>INR fee records</h2>${table(['Invoice','Student','Month','Total','Paid','Balance','Status'],(snapshot.invoices||[]).map(i=>[i.invoiceNumber,i.studentName,i.academicMonth,money(i.payableAmount),money(i.paidAmount),money(i.balanceAmount),i.status]))}</section>
      ${renderAdminPayments(snapshot.paymentPortal,snapshot.paymentPortalError)}
      ${renderAdminPaymentSettings(snapshot.paymentSettings,snapshot.paymentSettingsError)}
      <section class="pilot-card"><h2>Demo bookings</h2>${table(['Date · local time','Identity','Subject','Teacher','Status','Repeat approval'],(snapshot.demos||[]).map(d=>[fmtTime(d.startsAt,d.timezone),d.studentId?((snapshot.students||[]).find(s=>s.id===d.studentId)?.name||'Student'):((snapshot.enquiries||[]).find(x=>x.id===d.enquiryId)?.referenceCode||'Enquiry'),d.subjectName,d.teacherName,d.status,d.hasRepeatApproval?'Approved':'—']))}</section>`;
    submit(q('#parent-form'),'rise_pilot_admin_link_parent',d=>({p_auth_user_id:d.userId,p_full_name:d.name,p_phone_e164:d.phone,p_email:d.email}));
    submit(q('#teacher-form'),'rise_pilot_admin_link_teacher',d=>({p_auth_user_id:d.userId,p_full_name:d.name,p_qualifications:d.qualifications,p_experience_years:Number(d.experience||0),p_weekday:Number(d.weekday),p_available_from:d.availableFrom,p_available_until:d.availableUntil,p_timezone:d.availabilityTimezone}));
    submit(q('#subject-form'),'rise_pilot_admin_add_subject',d=>({p_name:d.name}));
    submit(q('#teacher-scope-form'),'rise_pilot_admin_set_teacher_scope',d=>({p_teacher_id:d.teacherId,p_subject_name:d.subjectName.trim(),p_class_codes:d.classCodes.split(',').map(x=>x.trim()).filter(Boolean),p_syllabus_names:d.syllabuses.split(',').map(x=>x.trim()).filter(Boolean)}));
    qa('[data-approve-teacher]').forEach(button=>button.addEventListener('click',async()=>{setButtonDisabled(button,true);try{await window.RISE_PILOT.rpc('rise_pilot_admin_approve_teacher',{p_teacher_id:button.dataset.approveTeacher},activeSession);notice('Teacher approved.');await refresh();}catch(err){notice(err.message,true);}finally{setButtonDisabled(button,false);}}));
    qa('[data-activate-student]').forEach(button=>button.addEventListener('click',async()=>{setButtonDisabled(button,true);try{await window.RISE_PILOT.rpc('rise_pilot_admin_activate_student',{p_student_id:button.dataset.activateStudent},activeSession);notice('Student activated after recorded guardian consent.');await refresh();}catch(err){notice(err.message,true);}finally{setButtonDisabled(button,false);}}));
    attachAdminPaymentHandlers();
    attachAdminPaymentSettings();
    attachAvailabilityManagement();
    attachScheduleCompatibility();
    submit(q('#student-form'),'rise_pilot_admin_create_student',d=>({p_parent_id:d.parentId,p_full_name:d.name,p_class_level_id:d.classLevelId,p_syllabus_id:d.syllabusId,p_timezone:d.timezone,p_learning_requirements:d.learningRequirements,p_enquiry_id:d.sourceEnquiryId||null}));
    q('#demo-form').addEventListener('submit',async e=>{
      e.preventDefault();const form=e.currentTarget,button=e.submitter,action=button?.dataset.demoAction;
      if(!['first','repeat'].includes(action))return;
      const d=Object.fromEntries(new FormData(form));
      const selected=d.identity||'',identityId=selected.slice(2);
      const enquiry=selected.startsWith('e:')?(snapshot.enquiries||[]).find(x=>x.id===identityId):null;
      const student=selected.startsWith('s:')?(snapshot.students||[]).find(x=>x.id===identityId):null;
      const linkedEnquiry=enquiry||(student?(snapshot.enquiries||[]).find(x=>x.admittedStudentId===student.id):null);
      const studentId=enquiry?enquiry.admittedStudentId||null:student?.id||null;
      if(!enquiry&&!student){notice('Select a valid enquiry or student.',true);return;}
      if(action==='repeat'&&!confirm('This creates one repeat demo with your administrator approval. Continue?'))return;
      setButtonDisabled(button,true);
      const rpc=action==='first'?'rise_pilot_admin_create_first_demo':'rise_pilot_admin_create_repeat_demo';
      try{
        await window.RISE_PILOT.rpc(rpc,{p_enquiry_id:linkedEnquiry?.id||null,p_student_id:studentId,p_subject_id:d.subjectId,p_teacher_id:d.teacherId,p_starts_at:d.startsAt.replace('T',' '),p_ends_at:d.endsAt.replace('T',' '),p_timezone:d.timezone},activeSession);
      }catch(err){notice(`Demo booking failed: ${err.message}`,true);setButtonDisabled(button,false);return;}
      form.reset();
      try{
        await refresh();
        notice(action==='first'?'First free demo booked.':'Admin-approved repeat demo booked.');
      }catch(err){
        notice(`The demo booking was created, but the portal could not refresh its snapshot: ${err.message}`,true);
      }finally{setButtonDisabled(button,false);}
    });
    const assignmentForm=q('#assignment-form'),availabilityBox=q('#assignment-availability'),assignmentButton=q('#assign-teacher-button');
    let selectedAvailability=null,availabilityRequest=0;
    const dayNames=['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
    const assignmentFits=(d,show=true,updateButton=true)=>{
      const windows=selectedAvailability?.windows||[];
      const day=Number(d.weekday),start=d.startsAt,end=d.endsAt,tz=d.timezone;
      const validInterval=Number.isInteger(day)&&day>=0&&day<=6&&start&&end&&start<end&&tz;
      const today=selectedAvailability?.serverDate||new Date().toISOString().slice(0,10);
      const fits=Boolean(validInterval&&windows.some(w=>(!w.validFrom||today>=w.validFrom)&&(!w.validUntil||today<=w.validUntil)&&Number(w.weekday)===day&&w.timezone===tz&&start>=String(w.startsAt).slice(0,5)&&end<=String(w.endsAt).slice(0,5)&&!(w.breaks||[]).some(b=>String(b.startsAt).slice(0,5)<end&&String(b.endsAt).slice(0,5)>start)));
      if(updateButton&&assignmentButton)assignmentButton.disabled=!fits;
      if(show&&availabilityBox){
        availabilityBox.classList.toggle('is-fit',fits);availabilityBox.classList.toggle('is-conflict',Boolean(validInterval&&!fits));
        availabilityBox.dataset.valid=fits?'true':'false';
        availabilityBox.querySelector('[data-availability-result]')?.remove();
        if(validInterval){const result=document.createElement('p');result.dataset.availabilityResult='';result.textContent=fits?'Requested day and time fit the selected teacher’s availability.':'Conflict: requested day, time, or timezone is outside the selected teacher’s availability.';availabilityBox.append(result);}
      }
      return fits;
    };
    const showAvailability=()=>{
      if(!availabilityBox)return;
      const windows=selectedAvailability?.windows||[];
      availabilityBox.replaceChildren();
      if(!selectedAvailability){availabilityBox.textContent=snapshot.paymentPortalError?'Availability service is unavailable until the reviewed backend migration is deployed.':'Choose a teacher to load their current weekly availability.';assignmentFits(Object.fromEntries(new FormData(assignmentForm)),false);return;}
      const title=document.createElement('strong');title.textContent='Teacher availability';availabilityBox.append(title);
      if(!windows.length){const empty=document.createElement('p');empty.textContent='No active weekly availability is recorded for this teacher.';availabilityBox.append(empty);}
      else {const list=document.createElement('ul');for(const w of windows){const row=document.createElement('li');const breaks=(w.breaks||[]).map(b=>`${String(b.startsAt).slice(0,5)}–${String(b.endsAt).slice(0,5)} break`).join(', ');row.textContent=`${dayNames[Number(w.weekday)]||'Day'} · ${String(w.startsAt).slice(0,5)}–${String(w.endsAt).slice(0,5)} · ${w.timezone}${breaks?` · ${breaks}`:''}`;list.append(row);}availabilityBox.append(list);}
      assignmentFits(Object.fromEntries(new FormData(assignmentForm)),true);
    };
    assignmentForm.querySelector('[name="teacherId"]').addEventListener('change',async e=>{
      const requestId=++availabilityRequest;selectedAvailability=null;assignmentButton.disabled=true;
      if(!e.target.value){showAvailability();return;}
      availabilityBox.textContent='Loading teacher availability…';
      try{selectedAvailability=await window.RISE_PILOT.rpc('rise_pilot_admin_teacher_availability',{p_teacher_id:e.target.value},activeSession);if(requestId===availabilityRequest)showAvailability();}
      catch(err){if(requestId===availabilityRequest){selectedAvailability=null;availabilityBox.textContent=`Could not load availability: ${err.message}`;assignmentButton.disabled=true;}}
    });
    assignmentForm.querySelectorAll('[name="weekday"],[name="startsAt"],[name="endsAt"],[name="timezone"]').forEach(input=>input.addEventListener('input',()=>assignmentFits(Object.fromEntries(new FormData(assignmentForm)))));
    submit(assignmentForm,'rise_pilot_admin_assign_teacher',d=>({p_student_id:d.studentId,p_subject_id:d.subjectId,p_teacher_id:d.teacherId,p_weekday:Number(d.weekday),p_starts_at_local:d.startsAt,p_ends_at_local:d.endsAt,p_timezone:d.timezone}),d=>assignmentFits(d,true,false));
    submit(q('#invoice-form'),'rise_pilot_admin_create_invoice',d=>({p_student_id:d.studentId,p_academic_month:`${d.academicMonth}-01`,p_amount:Number(d.amount),p_due_date:d.dueDate}));
  }
  const WEEKDAYS=['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
  const timeMinutes=value=>{const match=String(value||'').match(/^(\d{2}):(\d{2})/);return match?Number(match[1])*60+Number(match[2]):-1;};
  function windowMarkup(value={}){
    const weekdays=WEEKDAYS.map((name,index)=>`<option value="${index}" ${Number(value.weekday)===index?'selected':''}>${name}</option>`).join('');
    const breaks=(value.breaks||[]).map(b=>breakMarkup(b)).join('');
    return `<article class="availability-window" data-window-id="${esc(value.id||'')}"><div class="availability-window-heading"><strong>Weekly window</strong><button type="button" class="pilot-button danger availability-remove" data-remove-window>Remove window</button></div><div class="availability-window-fields"><label>Weekday<select name="weekday" required>${weekdays}</select></label><label>Starts at<input name="startsAt" type="time" value="${esc(String(value.startsAt||'').slice(0,5))}" required></label><label>Ends at<input name="endsAt" type="time" value="${esc(String(value.endsAt||'').slice(0,5))}" required></label><label>Time zone (IANA)<input name="timezone" value="${esc(value.timezone||'')}" placeholder="Asia/Kolkata" required></label><label>Valid from (optional)<input name="validFrom" type="date" value="${esc(value.validFrom||'')}"></label><label>Valid until (optional)<input name="validUntil" type="date" value="${esc(value.validUntil||'')}"></label></div><div class="availability-breaks"><div class="availability-break-heading"><b>Breaks</b><button type="button" class="pilot-button secondary availability-add-break" data-add-break>Add break</button></div><div class="availability-break-list">${breaks||'<p class="availability-no-breaks">No breaks in this window.</p>'}</div></div></article>`;
  }
  function breakMarkup(value={}){
    return `<div class="availability-break"><label>Break starts<input name="breakStartsAt" type="time" value="${esc(String(value.startsAt||'').slice(0,5))}" required></label><label>Break ends<input name="breakEndsAt" type="time" value="${esc(String(value.endsAt||'').slice(0,5))}" required></label><label>Label<input name="breakLabel" value="${esc(value.label||'Break')}" maxlength="80"></label><button type="button" class="pilot-button danger availability-remove-break" data-remove-break>Remove break</button></div>`;
  }
  function readAvailabilityRows(){
    return [...qa('.availability-window','#availability-window-list')].map(row=>({
      id:row.dataset.windowId||null,
      weekday:Number(row.querySelector('[name="weekday"]').value),
      startsAt:row.querySelector('[name="startsAt"]').value,
      endsAt:row.querySelector('[name="endsAt"]').value,
      timezone:row.querySelector('[name="timezone"]').value.trim(),
      validFrom:row.querySelector('[name="validFrom"]').value||null,
      validUntil:row.querySelector('[name="validUntil"]').value||null,
      breaks:[...row.querySelectorAll('.availability-break')].map(b=>({
        startsAt:b.querySelector('[name="breakStartsAt"]').value,
        endsAt:b.querySelector('[name="breakEndsAt"]').value,
        label:b.querySelector('[name="breakLabel"]').value.trim()||'Break'
      }))
    }));
  }
  function validateAvailabilityRows(windows){
    for(const w of windows){
      if(!w.startsAt||!w.endsAt||timeMinutes(w.startsAt)>=timeMinutes(w.endsAt))return 'Each availability window needs an end time after its start time.';
      try{new Intl.DateTimeFormat('en',{timeZone:w.timezone}).format(new Date());}catch{return 'Enter a valid IANA time zone for every window.';}
      if(w.validFrom&&w.validUntil&&w.validUntil<w.validFrom)return 'A window’s valid-until date cannot be before its valid-from date.';
      const ranges=[];
      for(const b of w.breaks){
        if(!b.startsAt||!b.endsAt||timeMinutes(b.startsAt)>=timeMinutes(b.endsAt))return 'Each break needs an end time after its start time.';
        if(timeMinutes(b.startsAt)<timeMinutes(w.startsAt)||timeMinutes(b.endsAt)>timeMinutes(w.endsAt))return 'Every break must fit inside its availability window.';
        ranges.push([timeMinutes(b.startsAt),timeMinutes(b.endsAt)]);
      }
      ranges.sort((a,b)=>a[0]-b[0]);
      if(ranges.some((range,index)=>index&&range[0]<ranges[index-1][1]))return 'Breaks inside one window cannot overlap.';
    }
    for(let i=0;i<windows.length;i++)for(let j=i+1;j<windows.length;j++){
      const a=windows[i],b=windows[j];
      const datesOverlap=(!a.validUntil||!b.validFrom||a.validUntil>=b.validFrom)&&(!b.validUntil||!a.validFrom||b.validUntil>=a.validFrom);
      if(a.weekday===b.weekday&&a.timezone===b.timezone&&datesOverlap&&timeMinutes(a.startsAt)<timeMinutes(b.endsAt)&&timeMinutes(b.startsAt)<timeMinutes(a.endsAt))return 'Availability windows cannot overlap on the same weekday and time zone.';
    }
    return '';
  }
  function attachAvailabilityManagement(){
    const form=q('#availability-management-form'),teacher=form.elements.teacherId,list=q('#availability-window-list');
    const message=q('#availability-management-message'),add=q('#add-availability-window'),save=q('#save-availability');
    let generation=0,loading=false;
    const updateValidity=()=>{
      const error=validateAvailabilityRows(readAvailabilityRows());
      message.textContent=error||`${readAvailabilityRows().length} weekly window${readAvailabilityRows().length===1?'':'s'} ready to save.`;
      message.classList.toggle('is-error',Boolean(error));message.classList.toggle('is-success',!error&&Boolean(teacher.value));
      save.disabled=!teacher.value||loading||Boolean(error);
    };
    teacher.addEventListener('change',async()=>{
      const requestId=++generation;list.replaceChildren();loading=Boolean(teacher.value);add.disabled=!teacher.value||loading;save.disabled=true;
      if(!teacher.value){message.textContent='Choose a teacher to load availability.';message.classList.remove('is-error','is-success');loading=false;return;}
      message.textContent='Loading current weekly availability…';message.classList.remove('is-error','is-success');
      try{
        const data=await window.RISE_PILOT.rpc('rise_pilot_admin_teacher_availability',{p_teacher_id:teacher.value},activeSession);
        if(requestId!==generation)return;
        list.innerHTML=(data.windows||[]).map(windowMarkup).join('');
        if(!data.windows?.length)message.textContent='No weekly windows are recorded. Add one to make this teacher available.';
        loading=false;add.disabled=false;updateValidity();
      }catch(err){if(requestId===generation){loading=false;add.disabled=true;message.textContent=`Could not load availability: ${err.message}`;message.classList.add('is-error');}}
    });
    add.addEventListener('click',()=>{list.insertAdjacentHTML('beforeend',windowMarkup({weekday:0,timezone:'Asia/Kolkata'}));list.lastElementChild.querySelector('[name="timezone"]').value='Asia/Kolkata';updateValidity();});
    list.addEventListener('click',event=>{
      const removeWindow=event.target.closest('[data-remove-window]');
      const removeBreak=event.target.closest('[data-remove-break]');
      const addBreak=event.target.closest('[data-add-break]');
      if(removeWindow){removeWindow.closest('.availability-window').remove();updateValidity();}
      else if(removeBreak){const row=removeBreak.closest('.availability-break');row.remove();const host=list.querySelector('.availability-break-list');if(!host.querySelector('.availability-break'))host.innerHTML='<p class="availability-no-breaks">No breaks in this window.</p>';updateValidity();}
      else if(addBreak){const host=addBreak.closest('.availability-window').querySelector('.availability-break-list');host.querySelector('.availability-no-breaks')?.remove();host.insertAdjacentHTML('beforeend',breakMarkup());updateValidity();}
    });
    list.addEventListener('input',updateValidity);list.addEventListener('change',updateValidity);
    form.addEventListener('submit',async event=>{
      event.preventDefault();if(!teacher.value||loading)return;
      const windows=readAvailabilityRows(),error=validateAvailabilityRows(windows);
      if(error){message.textContent=error;message.classList.add('is-error');return;}
      if(!windows.length&&!confirm('Remove all weekly availability for this teacher?'))return;
      save.disabled=true;add.disabled=true;message.textContent='Saving availability securely…';message.classList.remove('is-error','is-success');
      try{
        const payload=windows.map(({id,weekday,startsAt,endsAt,timezone,validFrom,validUntil,breaks})=>({id,weekday,startsAt,endsAt,timezone,validFrom,validUntil,breaks}));
        await window.RISE_PILOT.rpc('rise_pilot_admin_save_teacher_availability',{p_teacher_id:teacher.value,p_windows:payload},activeSession);
        notice('Teacher availability saved.');
        teacher.dispatchEvent(new Event('change'));
      }catch(err){message.textContent=`Could not save availability: ${err.message}`;message.classList.add('is-error');save.disabled=false;add.disabled=false;}
    });
  }
  function dateWeekday(date){const day=new Date(`${date}T12:00:00Z`).getUTCDay();return (day+6)%7;}
  function assignmentWindowText(context){
    const windows=context?.windows||[];
    if(!windows.length)return 'The assigned teacher has no active availability windows.';
    return windows.map(w=>`${WEEKDAYS[Number(w.weekday)]||'Day'} · ${String(w.startsAt).slice(0,5)}–${String(w.endsAt).slice(0,5)} · ${w.timezone}${w.validFrom||w.validUntil?` · ${w.validFrom||'ongoing'} to ${w.validUntil||'ongoing'}`:''}${(w.breaks||[]).length?` · ${(w.breaks||[]).map(b=>`${String(b.startsAt).slice(0,5)}–${String(b.endsAt).slice(0,5)} break`).join(', ')}`:''}`).join('\n');
  }
  function attachScheduleCompatibility(){
    const form=q('#schedule-form'),select=form.elements.assignmentId,state=q('#schedule-availability'),button=q('#schedule-submit');
    let context=null,requestId=0,loading=false;
    const fit=()=>{
      const value=Object.fromEntries(new FormData(form)),start=value.startsAt,end=value.endsAt;
      if(!value.assignmentId||loading||!context){state.textContent='Choose an assignment to load the teacher’s availability.';state.classList.remove('is-fit','is-conflict');button.disabled=true;return false;}
      state.textContent=`Teacher availability\n${assignmentWindowText(context)}`;
      const parts=start.match(/^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})$/),endParts=end.match(/^(\d{4}-\d{2}-\d{2})T(\d{2}:\d{2})$/);
      if(!parts||!endParts){state.classList.remove('is-fit','is-conflict');button.disabled=true;return false;}
      const day=dateWeekday(parts[1]),startMinute=timeMinutes(parts[2]),endMinute=timeMinutes(endParts[2]);
      const duration=endMinute-startMinute;
      const valid=parts[1]===endParts[1]&&duration>=15&&duration<=240&&value.timezone===context.timezone&&day===Number(context.weekday)&&parts[1]>=String(context.serverDate||'0000-01-01')&&startMinute>=timeMinutes(context.startsAt)&&endMinute<=timeMinutes(context.endsAt);
      const available=valid&&(context.windows||[]).some(w=>{
        const inDates=(!w.validFrom||parts[1]>=w.validFrom)&&(!w.validUntil||parts[1]<=w.validUntil);
        return inDates&&Number(w.weekday)===day&&w.timezone===value.timezone&&startMinute>=timeMinutes(w.startsAt)&&endMinute<=timeMinutes(w.endsAt)&&!(w.breaks||[]).some(b=>timeMinutes(b.startsAt)<endMinute&&timeMinutes(b.endsAt)>startMinute);
      });
      state.classList.toggle('is-fit',available);state.classList.toggle('is-conflict',!available);
      state.dataset.valid=available?'true':'false';
      state.querySelector('[data-schedule-result]')?.remove();
      const result=document.createElement('strong');result.dataset.scheduleResult='';result.textContent=available?'Available: this class fits the assigned teacher’s weekday, time zone, availability window, and breaks.':'Outside availability: check the weekday, time zone, start/end time, date range, and breaks.';state.append(result);
      button.disabled=!available;return available;
    };
    select.addEventListener('change',async()=>{
      const current=++requestId;context=null;loading=Boolean(select.value);button.disabled=true;
      if(!select.value){state.textContent='Choose an assignment to load the teacher’s availability.';state.classList.remove('is-fit','is-conflict');return;}
      state.textContent='Loading the assigned teacher’s availability…';state.classList.remove('is-fit','is-conflict');
      try{const loaded=await window.RISE_PILOT.rpc('rise_pilot_admin_assignment_availability',{p_assignment_id:select.value},activeSession);if(current===requestId){context=loaded;loading=false;form.elements.timezone.value=context.timezone||'';fit();}}
      catch(err){if(current===requestId){loading=false;context=null;state.textContent=`Could not load schedule availability: ${err.message}`;state.classList.add('is-conflict');button.disabled=true;}}
    });
    form.addEventListener('input',fit);form.addEventListener('change',fit);
    submit(form,'rise_pilot_admin_schedule_class',d=>({p_assignment_id:d.assignmentId,p_starts_at:d.startsAt.replace('T',' '),p_ends_at:d.endsAt.replace('T',' '),p_timezone:d.timezone,p_google_meet_url:d.meetUrl||null}),()=>fit(),{singleFlight:true});
  }
  function renderTeacher(){
    const c=q('#pilot-content'); c.innerHTML=`<section class="pilot-card"><h2>Assigned classes</h2><p>Only sessions assigned to your teacher profile are returned.</p>${table(['Date · local time','Student','Subject','Status','Google Meet','Attendance'],(snapshot.classes||[]).map(x=>[fmtTime(x.startsAt,x.timezone),x.studentName,x.subjectName,x.status,x.googleMeetUrl?`<a class="pilot-link" href="${esc(safeMeet(x.googleMeetUrl))}" target="_blank" rel="noopener">Open Meet</a>`:'Not entered',`<form class="att-form" data-session="${esc(x.id)}"><select name="status" aria-label="Attendance"><option value="present">Present</option><option value="absent">Absent</option><option value="late">Late</option></select><button class="pilot-button" type="submit">Save</button></form>`]))}</section><section class="pilot-card"><h2>Add or update a Google Meet link</h2><p>The teacher creates the meeting manually, then enters the URL here.</p><form class="pilot-form" id="meet-form">${select('Assigned class','sessionId',options(snapshot.classes,'id','studentSubjectLabel'))}${field('Google Meet URL','url','url')}<button type="submit" class="pilot-button wide">Save Meet link</button></form></section>`;
    qa('.att-form').forEach(f=>f.addEventListener('submit',async e=>{e.preventDefault();try{await window.RISE_PILOT.rpc('rise_pilot_teacher_mark_attendance',{p_class_session_id:f.dataset.session,p_status:new FormData(f).get('status')},activeSession);notice('Attendance saved.');await refresh();}catch(err){notice(err.message,true);}}));
    submit(q('#meet-form'),'rise_pilot_teacher_set_meet_link',d=>({p_class_session_id:d.sessionId,p_google_meet_url:d.url}));
  }
  function renderParent(){
    const c=q('#pilot-content'),portal=snapshot.paymentPortal,payments=portal?.payments||[],methods=[...(portal?.bankTransferEnabled?['bank_transfer']:[]),...(portal?.upiEnabled?['upi_qr']:[])];
    const invoices=(snapshot.invoices||[]).map(i=>{
      const history=payments.filter(p=>p.invoiceId===i.id).sort((a,b)=>String(b.createdAt).localeCompare(String(a.createdAt)));
      const latest=history[0],proofs=latest?.proofs||[],hasProof=proofs.length>0;
      const status=i.status==='paid'?'Verified/Paid':latest?.status==='rejected'?'Rejected':latest?.status==='verification_pending'&&hasProof?'Proof Submitted':latest?.status==='verification_pending'?'Upload Incomplete':latest?.status==='approved'?'Verified (balance remains)':'Unpaid';
      const proofSummary=latest?`<p><strong>Status:</strong> ${esc(status)} · <strong>Reference:</strong> ${esc(latest.transactionReference)}${hasProof?` · <strong>Submitted:</strong> ${esc(date(proofs[0].uploadedAt))}`:''}</p>${latest.rejectionReason?`<p class="payment-rejection">Reason: ${esc(latest.rejectionReason)}</p>`:''}${proofs.map(pr=>`<button type="button" class="pilot-button secondary" data-parent-proof="${esc(pr.objectKey)}" data-proof-filename="${esc(pr.filename)}">View my submitted proof</button>`).join('')}`:`<p><strong>Status:</strong> ${esc(status)}</p>`;
      const waiting=latest?.status==='verification_pending'&&hasProof;
      const receiptCards=(snapshot.paymentReceipts||[]).filter(r=>r.invoiceId===i.id).map(r=>`<section class="payment-receipt"><h4>Receipt ${esc(r.receiptNumber)}</h4><div class="payment-receipt-lines"><div><strong>Invoice:</strong> ${esc(r.invoiceNumber)}</div><div><strong>Student:</strong> ${esc(r.studentName)}</div><div><strong>Payment date:</strong> ${esc(r.paymentDate)}</div><div><strong>Amount received:</strong> ${money(r.amountReceivedInr)}</div><div><strong>Payment method:</strong> ${esc(r.paymentMethod==='upi_qr'?'UPI':r.paymentMethod==='bank_transfer'?'Bank transfer':r.paymentMethod)}</div><div><strong>Remaining balance:</strong> ${money(r.remainingBalanceInr)}</div></div></section>`).join('');
      const upload=Number(i.balanceAmount)>0&&methods.length&&!waiting?`<form class="payment-submit-form" data-invoice-id="${esc(i.id)}" data-retry-payment="${latest?.status==='rejected'?esc(latest.id):''}"><div class="payment-submit-fields"><label>Payment method<select name="paymentMethod" required>${methods.map(m=>`<option value="${m}">${m==='upi_qr'?'UPI':'Bank transfer'}</option>`).join('')}</select></label><label>Amount paid (₹, INR)<input name="amountClaimed" type="number" min="0.01" max="${esc(i.balanceAmount)}" step="0.01" value="${esc(i.balanceAmount)}" required></label><label>Transaction reference / UTR<input name="transactionReference" maxlength="160" autocomplete="off" required value="${esc(latest?.status==='rejected'?latest.transactionReference:'')}"></label><label>Payment date<input name="paymentDate" type="date" max="${new Date().toISOString().slice(0,10)}" required></label><label class="payment-file-label">Upload payment screenshot or PDF<input name="proofFile" type="file" accept=".jpg,.jpeg,.png,.pdf,image/jpeg,image/png,application/pdf" required><span class="payment-file-name" data-file-name>No file selected · max 10 MiB</span></label><button type="submit" class="pilot-button wide">${latest?.status==='rejected'?'Submit replacement proof':'Upload payment proof'}</button></div></form>`:'';
      return `<article class="payment-invoice-card"><div class="payment-invoice-heading"><div><h3>${esc(i.invoiceNumber)}</h3><p>${esc(i.studentName)} · Billing month ${esc(i.academicMonth)}</p></div><span class="payment-status ${status==='Rejected'?'is-rejected':status.startsWith('Verified')?'is-paid':hasProof?'is-review':'is-unpaid'}">${esc(status)}</span></div><dl class="payment-amounts"><div><dt>Invoice total</dt><dd>${money(i.payableAmount)}</dd></div><div><dt>Amount paid</dt><dd>${money(i.paidAmount)}</dd></div><div><dt>Outstanding balance</dt><dd>${money(i.balanceAmount)}</dd></div></dl>${proofSummary}${receiptCards}${upload}</article>`;
    }).join('');
    const instructions=portal?.paymentInstructions?.trim()||'Payment instructions have not been configured. Contact RISE before transferring money. Do not use payment details from an unofficial source.';
    const receiptEmptyState=Array.isArray(snapshot.paymentReceipts)&&snapshot.paymentReceipts.length===0?'<p class="payment-receipts-empty">No payment receipts available yet. Once your payment is verified by the administrator, your receipt will appear here.</p>':'';
    c.innerHTML=`<section class="pilot-card"><h2>Your linked child</h2><p>Consent is never inferred. Granting consent records your signed-in parent account, the terms version and a timestamp; RISE activates the student separately.</p>${table(['Student','Class','Syllabus','Status','Consent action'],(snapshot.children||[]).map(s=>[s.name,s.className,s.syllabusName,s.status,`<form class="consent-form" data-student="${esc(s.id)}"><select name="decision" aria-label="Consent decision"><option value="granted">I grant consent</option><option value="declined">I decline consent</option><option value="withdrawn">Withdraw consent</option></select><button type="submit" class="pilot-button">Record decision</button></form>`]))}</section><section class="pilot-card"><h2>Timetable</h2>${table(['Date · local time','Student','Teacher','Subject','Status','Google Meet'],(snapshot.classes||[]).map(x=>[fmtTime(x.startsAt,x.timezone),x.studentName,x.teacherName,x.subjectName,x.status,x.googleMeetUrl?`<a class="pilot-link" href="${esc(safeMeet(x.googleMeetUrl))}" target="_blank" rel="noopener">Open Meet</a>`:'Not entered']))}</section><section class="pilot-card"><h2>INR fee records</h2>${snapshot.paymentPortalError?`<p class="pilot-notice error">Secure payment submission is not active yet. Invoice viewing remains available; contact RISE for payment instructions.</p>`:''}${snapshot.paymentReceiptsError?`<p class="pilot-notice error">Receipt details are unavailable: ${esc(snapshot.paymentReceiptsError)}</p>`:''}<div class="payment-instructions"><strong>Payment instructions</strong><p>${esc(instructions)}</p>${portal?.upiEnabled&&portal.upiId?`<p><strong>UPI ID:</strong> ${esc(portal.upiId)}</p>`:''}<p>Enabled methods: ${methods.length?methods.map(m=>m==='upi_qr'?'UPI':'Bank transfer').join(', '):'None configured'}. Amounts are recorded in INR. Uploading proof does not mark an invoice paid.</p></div>${receiptEmptyState}<div class="payment-invoice-list">${invoices||'<p class="pilot-empty">No INR invoices are available.</p>'}</div></section>`;
    qa('.consent-form').forEach(f=>f.addEventListener('submit',async e=>{e.preventDefault();if(!confirm('Record this consent decision for your linked child?'))return;try{await window.RISE_PILOT.rpc('rise_pilot_parent_record_consent',{p_student_id:f.dataset.student,p_consent_status:new FormData(f).get('decision')},activeSession);notice('Your consent decision was recorded. RISE will review student activation.');await refresh();}catch(err){notice(err.message,true);}}));
    qa('.payment-file-label input[type="file"]').forEach(input=>input.addEventListener('change',()=>{const label=input.closest('.payment-file-label');label.querySelector('[data-file-name]').textContent=input.files?.[0]?.name||'No file selected · max 10 MiB';}));
    qa('.payment-submit-form').forEach(form=>form.addEventListener('submit',submitParentPayment));
    qa('[data-parent-proof]').forEach(button=>button.addEventListener('click',downloadParentProof));
  }
  function paymentProofType(file){
    const extension=String(file.name||'').split('.').pop().toLowerCase();
    const types={jpg:'image/jpeg',jpeg:'image/jpeg',png:'image/png',pdf:'application/pdf'};
    const expected=types[extension];
    if(!expected)throw new Error('Choose a JPG, JPEG, PNG or PDF file.');
    if(file.type&&file.type!=='application/octet-stream'&&file.type!==expected)throw new Error('The selected file type does not match its filename.');
    if(!file.size||file.size>10485760)throw new Error('Payment proof must be between 1 byte and 10 MiB.');
    return {mime:expected,extension};
  }
  function randomObjectName(){
    if(globalThis.crypto?.randomUUID)return crypto.randomUUID();
    if(!globalThis.crypto?.getRandomValues)throw new Error('Secure browser randomness is unavailable.');
    const bytes=crypto.getRandomValues(new Uint8Array(16));bytes[6]=(bytes[6]&15)|64;bytes[8]=(bytes[8]&63)|128;
    return [...bytes].map((v,i)=>`${[4,6,8,10].includes(i)?'-':''}${v.toString(16).padStart(2,'0')}`).join('');
  }
  async function fileSha256(file){
    if(!globalThis.crypto?.subtle)throw new Error('Secure file hashing is unavailable in this browser.');
    const digest=await crypto.subtle.digest('SHA-256',await file.arrayBuffer());
    return [...new Uint8Array(digest)].map(v=>v.toString(16).padStart(2,'0')).join('');
  }
  async function submitParentPayment(e){
    e.preventDefault();
    const form=e.currentTarget,button=form.querySelector('button[type="submit"]'),data=Object.fromEntries(new FormData(form)),file=form.querySelector('[name="proofFile"]')?.files?.[0];
    if(form.dataset.submitting==='true')return;
    const invoice=(snapshot.invoices||[]).find(item=>item.id===form.dataset.invoiceId),amount=Number(data.amountClaimed),balance=Number(invoice?.balanceAmount);
    if(!invoice||!Number.isFinite(balance)||balance<=0){notice('This invoice has no current outstanding balance. Refresh and try again.',true);return;}
    if(!Number.isFinite(amount)||amount<=0||amount>balance||Math.abs(amount*100-Math.round(amount*100))>1e-7){notice('Enter a valid INR amount no greater than the current outstanding balance, with at most two decimal places.',true);return;}
    const reference=String(data.transactionReference||'').trim();
    if(reference.length<1||reference.length>160){notice('Enter a transaction reference between 1 and 160 characters.',true);return;}
    const paymentDate=String(data.paymentDate||''),parsedPaymentDate=new Date(`${paymentDate}T00:00:00.000Z`),today=new Date().toISOString().slice(0,10);
    if(!/^\d{4}-\d{2}-\d{2}$/.test(paymentDate)||Number.isNaN(parsedPaymentDate.getTime())||parsedPaymentDate.toISOString().slice(0,10)!==paymentDate||paymentDate>today){notice('Enter a valid payment date that is not in the future.',true);return;}
    const enabledMethods=[...(snapshot.paymentPortal?.bankTransferEnabled?['bank_transfer']:[]),...(snapshot.paymentPortal?.upiEnabled?['upi_qr']:[])];
    if(!enabledMethods.includes(data.paymentMethod)){notice('Choose a currently enabled payment method.',true);return;}
    if(!file){notice('Choose a payment screenshot or PDF first.',true);return;}
    let kind;
    try{kind=paymentProofType(file);}catch(err){notice(err.message,true);return;}
    const parentId=snapshot.paymentPortal?.parentId;
    if(!parentId){notice('The secure parent payment profile is unavailable. Refresh and try again.',true);return;}
    form.dataset.submitting='true';setButtonDisabled(button,true);
    let paymentId=null,uploaded=false,attached=false;
    try{
      notice('Preparing your payment submission…');
      const result=await window.RISE_PILOT.rpc('rise_pilot_parent_begin_payment_proof',{
        p_invoice_id:form.dataset.invoiceId,p_amount_claimed:amount,
        p_payment_method:data.paymentMethod,p_transaction_reference:reference,
        p_payment_date:paymentDate,p_parent_remarks:'',p_retry_payment_id:form.dataset.retryPayment||null
      },activeSession);
      paymentId=typeof result==='string'?result:result?.payment_id||result?.id||null;
      if(!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(String(paymentId||'')))throw new Error('The secure payment operation did not return a valid payment ID.');
      const objectKey=`parents/${parentId}/payments/${paymentId}/${randomObjectName()}.${kind.extension}`;
      const sha256=await fileSha256(file);
      notice('Uploading proof to private RISE storage…');
      await window.RISE_PILOT.uploadPaymentProof(objectKey,file,kind.mime,activeSession);uploaded=true;
      notice('Finishing the proof submission for administrator review…');
      await window.RISE_PILOT.rpc('rise_pilot_parent_attach_payment_proof',{
        p_payment_id:paymentId,p_object_key:objectKey,p_original_filename:file.name,
        p_mime_type:kind.mime,p_byte_size:file.size,p_sha256_hex:sha256
      },activeSession);attached=true;
      form.reset();
      form.querySelector('[data-file-name]').textContent='No file selected · max 10 MiB';
      try{await refresh();notice('Payment proof submitted securely. The invoice remains unpaid until an administrator verifies the transfer.');}
      catch(err){notice(`Payment proof was submitted, but the invoice view could not refresh: ${err.message}`,true);}
    }catch(err){
      const prefix=attached?'The proof was submitted, but the portal reported an error':uploaded?'The file reached private storage, but its submission record could not be completed. It is not approved or marked paid. Retry the submission or contact RISE.':'Payment proof submission failed';
      notice(`${prefix}: ${err.message}`,true);
    }finally{delete form.dataset.submitting;setButtonDisabled(button,false);}
  }
  async function downloadParentProof(e){
    const button=e.currentTarget;setButtonDisabled(button,true);
    try{const blob=await window.RISE_PILOT.downloadPaymentProof(button.dataset.parentProof,activeSession);const objectUrl=URL.createObjectURL(blob);const link=document.createElement('a');link.href=objectUrl;link.download=button.dataset.proofFilename||'payment-proof';document.body.append(link);link.click();link.remove();setTimeout(()=>URL.revokeObjectURL(objectUrl),30000);}
    catch(err){notice(`Could not retrieve your private payment proof: ${err.message}`,true);}
    finally{setButtonDisabled(button,false);}
  }
  function table(headers,rows,tableClass='pilot-table'){if(!rows.length)return '<div class="pilot-empty">No records available.</div>';return `<div class="pilot-table-wrap"><table class="${tableClass}"><thead><tr>${headers.map(h=>`<th>${esc(h)}</th>`).join('')}</tr></thead><tbody>${rows.map(row=>`<tr>${row.map(cell=>`<td>${cell instanceof Node?'':String(cell).startsWith('<')?cell:esc(cell)}</td>`).join('')}</tr>`).join('')}</tbody></table></div>`;}
  function safeMeet(value){try{const u=new URL(value);return u.protocol==='https:'&&u.hostname==='meet.google.com'?u.href:'';}catch{return '';}}
  function renderPortal(){rolePath==='admin'?renderAdmin():rolePath==='teacher'?renderTeacher():renderParent();}
  async function loginPage(){
    app.innerHTML=`<main class="pilot-main pilot-login"><section class="pilot-card"><div style="text-align:center"><img src="/public/assets/rise-logo.png" alt="RISE Online Tuition" style="width:126px;height:84px;object-fit:contain"><h1 style="color:#10265c">Secure portal sign in</h1><p>RISE provisions every account. Public registration is not available here.</p></div><div id="pilot-notice" class="pilot-notice" role="status" aria-live="polite"></div><form class="pilot-form" id="login-form"><label>Email<input name="email" type="email" autocomplete="username" required></label><label>Password<input name="password" type="password" autocomplete="current-password" required></label><button class="pilot-button" type="submit">Sign in</button></form><p class="pilot-small">Use the portal link assigned to your account. Contact RISE if you need access.</p></section></main>`;
    const choosePortal = async session => { try { const context=await window.RISE_PILOT.rpc('rise_pilot_context',{},session); const path={admin:'/admin/',teacher:'/teacher/',parent:'/parent/'}[context?.role]; if(path){const next=new URLSearchParams(location.search).get('next');location.href=['/admin/','/teacher/','/parent/'].includes(next)?next:path;return;} notice('This account has no RISE portal role. Contact the administrator.',true); } catch(err){notice(err.message,true);} };
    const prior=await window.RISE_PILOT.session(); if(prior) await choosePortal(prior);
    q('#login-form').addEventListener('submit',async e=>{e.preventDefault();const d=Object.fromEntries(new FormData(e.currentTarget));try{const session=await window.RISE_PILOT.signIn(d.email,d.password);await choosePortal(session);}catch(err){notice(err.message,true);}});
  }
  async function start(){
    if(!rolePath)return loginPage();
    shell(rolePath==='admin'?'RISE operations':rolePath==='teacher'?'Teacher portal':'Parent portal','Secure development pilot',rolePath);
    try{activeSession=await window.RISE_PILOT.session();if(!activeSession){location.href=`/login/?next=/${rolePath}/`;return;}const context=await window.RISE_PILOT.rpc('rise_pilot_context',{},activeSession);if(context?.role!==rolePath){await window.RISE_PILOT.signOut();app.innerHTML='<main class="pilot-main pilot-denied"><section class="pilot-card"><h1>Portal access denied</h1><p>This account is not assigned to this portal.</p><a class="pilot-link" href="/login/">Return to sign in</a></section></main>';return;}await refresh();notice('Authenticated with Supabase. Data is loaded from the development database.');}
    catch(err){notice(`Pilot backend is not active yet: ${err.message}`,true);q('#pilot-content').innerHTML='<section class="pilot-card"><h2>Portal not activated</h2><p>This screen requires the reviewed RISE development migration and role-provisioned Auth accounts. No browser-local student records are used.</p></section>';}
  }
  start();
})();
