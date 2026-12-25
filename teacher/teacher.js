(() => {
  'use strict';
  const base = String(window.RISE_CONFIG?.platformApiBaseUrl || window.RISE_CONFIG?.paymentApiBaseUrl || '').replace(/\/$/, '');
  const $ = (s, root = document) => root.querySelector(s);
  const $$ = (s, root = document) => [...root.querySelectorAll(s)];
  const login = $('#teacher-login'); const app = $('#teacher-app'); const alertBox = $('#teacher-alert');
  let csrfToken = ''; let currentTeacher = null; let classCache = [];
  const esc = value => String(value ?? '').replace(/[&<>"']/g, ch => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[ch]));
  const money = value => new Intl.NumberFormat('en-IN', { style:'currency', currency:'INR' }).format(Number(value || 0));
  const date = (value, timezone = 'Asia/Kolkata') => value ? new Date(value).toLocaleDateString('en-IN', { timeZone:timezone, weekday:'short', day:'numeric', month:'short', year:'numeric' }) : '—';
  const time = (value, timezone = 'Asia/Kolkata') => value ? new Date(value).toLocaleTimeString('en-IN', { timeZone:timezone, hour:'2-digit', minute:'2-digit' }) : '—';
  const message = (text, error = false) => { alertBox.textContent = text; alertBox.hidden = !text; alertBox.classList.toggle('error', error); };
  const tellLogin = (text, error = false) => { const node = $('#login-alert'); node.textContent = text; node.classList.toggle('error', error); };
  const toast = text => { let node = $('#teacher-toast'); if (!node) { node = document.createElement('div'); node.id = 'teacher-toast'; node.className = 'teacher-toast'; node.setAttribute('role','status'); document.body.append(node); } node.textContent = text; node.classList.add('show'); setTimeout(() => node.classList.remove('show'), 3600); };
  function meetUrl(value) { try { const url = new URL(value); return url.protocol === 'https:' && url.hostname === 'meet.google.com' ? url.href : ''; } catch { return ''; } }
  async function api(path, options = {}) {
    if (!base) throw new Error('Teacher services are not configured.');
    const headers = new Headers(options.headers || {}); if (csrfToken && options.method && options.method !== 'GET') headers.set('X-CSRF-Token', csrfToken);
    if (options.body && typeof options.body === 'string') headers.set('Content-Type','application/json');
    const response = await fetch(`${base}${path}`, { ...options, headers, credentials:'same-origin' });
    if (!response.ok) { let body = {}; try { body = await response.json(); } catch {} throw new Error(body.message || `Teacher service returned ${response.status}.`); }
    if (response.status === 204) return null; return response.json();
  }
  const rows = (selector, entries, render, empty) => { const body=$(selector); body.innerHTML=entries.map(render).join(''); $(empty).hidden=entries.length>0; };
  function setView(name) {
    $$('.teacher-view').forEach(el => el.classList.toggle('active', el.id === `teacher-view-${name}`));
    $$('.teacher-nav').forEach(el => el.classList.toggle('active', el.dataset.view === name));
    $('#teacher-view-label').textContent = ({ students:'My students', subjects:'My subjects', timetable:'My timetable', classes:'My classes', attendance:'Attendance', progress:'Student progress', availability:'My availability', earnings:'My earnings', profile:'Profile' })[name] || name[0].toUpperCase()+name.slice(1);
    $('#teacher-sidebar').classList.remove('open'); $('#teacher-menu-toggle').setAttribute('aria-expanded','false');
    loadView(name).catch(error => message(error.message, true));
  }
  async function loadDashboard() {
    const data=await api('/teacher/dashboard'); const m=data.metrics||{};
    Object.entries({students:m.assignedStudents,today:m.todayClasses,upcoming:m.upcomingClasses,completed:m.completedClasses,reports:m.pendingReports}).forEach(([k,v])=>{const el=$(`[data-stat="${k}"]`);el.textContent=v??0;});
    const list=data.upcomingClasses||[];
    rows('#dashboard-classes',list,c=>`<tr><td>${date(c.startsAt,c.studentTimezone||c.timezone||'Asia/Kolkata')}<span class="secondary-cell">${time(c.startsAt,c.studentTimezone||c.timezone||'Asia/Kolkata')}–${time(c.endsAt,c.studentTimezone||c.timezone||'Asia/Kolkata')} · ${esc(c.studentTimezone||c.timezone||'Asia/Kolkata')}</span></td><td>${esc(c.studentName)}</td><td>${esc(c.subjectName)}</td><td>${esc(c.classLevelName||'')}</td><td>${meetUrl(c.googleMeetUrl)?`<a class="join-btn" href="${esc(meetUrl(c.googleMeetUrl))}" target="_blank" rel="noopener noreferrer">Join Google Meet ↗</a>`:'Not added'}</td><td>${esc(c.status)}</td></tr>`,'#dashboard-empty');
  }
  async function loadStudents() {
    const data=await api('/teacher/students'); const list=data.students||[];
    rows('#students-table',list,s=>`<tr><td class="primary-cell">${esc(s.studentName)}<span class="secondary-cell">${esc(s.studentReference||'')}</span></td><td>${esc(s.classLevelName)}<span class="secondary-cell">${esc(s.syllabusName||'')}</span></td><td>${esc(s.subjectName)}</td><td>${s.parentContact?esc(s.parentContact):'Not authorised'}</td><td class="requirement-cell">${esc(s.learningRequirements||'—')}</td><td><span class="teacher-status">${esc(s.enrolmentStatus||'Active')}</span></td></tr>`,'#students-empty');
  }
  async function loadSubjects() {
    const data=await api('/teacher/subjects'); const list=data.subjects||[]; $('#subjects-list').innerHTML=list.length?list.map(s=>`<article class="subject-card"><span class="subject-mark">${esc((s.subjectName||'?').slice(0,1))}</span><div><h2>${esc(s.subjectName)}</h2><p>${esc((s.classLevels||[]).join(' · ')||'Assigned class level')}</p><small>${esc((s.syllabuses||[]).join(' · ')||'Syllabus details available in student records')}</small></div></article>`).join(''):'<div class="empty-state">No subject assignments were returned.</div>';
  }
  async function getClasses(view='weekly') {
    const params=new URLSearchParams({view}); if($('#timetable-date').value) params.set('date',$('#timetable-date').value);
    const data=await api(`/teacher/classes?${params}`); classCache=data.classes||[]; return classCache;
  }
  function classTime(c) { const zone=c.studentTimezone||c.timezone||'Asia/Kolkata'; return `${date(c.startsAt,zone)}<span class="secondary-cell">${time(c.startsAt,zone)}–${time(c.endsAt,zone)} · ${esc(zone)}</span>`; }
  function joinLink(c) { const safe=meetUrl(c.googleMeetUrl); return safe?`<a class="join-btn" href="${esc(safe)}" target="_blank" rel="noopener noreferrer">Join Google Meet ↗</a>`:'<span class="quiet-cell">Link not added</span>'; }
  async function loadTimetable(view='weekly') {
    const list=await getClasses(view); rows('#timetable-table',list,c=>`<tr><td>${classTime(c)}</td><td>${esc(c.studentName)}</td><td>${esc(c.subjectName)}</td><td>${esc(c.durationMinutes||Math.round((new Date(c.endsAt)-new Date(c.startsAt))/60000))} min</td><td>${joinLink(c)}</td><td>${esc(c.status)}</td></tr>`,'#timetable-empty');
  }
  async function loadClasses() {
    const list=await getClasses('all');
    rows('#my-classes-table',list,c=>`<tr><td class="primary-cell">${esc(c.classId||c.id)}</td><td>${esc(c.studentName)}<span class="secondary-cell">${esc(c.subjectName)}</span></td><td>${classTime(c)}</td><td>${joinLink(c)}<button class="mini-btn" data-class-action="edit-meet" data-id="${esc(c.id)}">${c.googleMeetUrl?'Edit link':'Add link'}</button></td><td>${esc(c.attendanceStatus||'Not recorded')}<button class="mini-btn" data-open-view="attendance">Record</button></td><td>${esc(c.lessonReportStatus||'Pending')}<button class="mini-btn" data-open-view="progress">Write report</button></td></tr>`,'#my-classes-empty');
  }
  async function loadAttendance() {
    const list=await getClasses('attendance'); rows('#attendance-table',list,c=>`<tr><td>${classTime(c)}</td><td>${esc(c.studentName)}</td><td>${esc(c.subjectName)}</td><td>${esc(c.attendanceStatus||'Not recorded')}</td><td><form class="attendance-inline" data-attendance-form="${esc(c.id)}"><select name="status" aria-label="Attendance for ${esc(c.studentName)}"><option value="present">Present</option><option value="absent">Absent</option><option value="late">Late</option><option value="class_cancelled">Class cancelled</option></select><input name="remarks" placeholder="Remarks" maxlength="500"><button class="mini-btn" type="submit">Save</button></form></td></tr>`,'#attendance-empty');
  }
  async function loadProgress() {
    const data=await api('/teacher/lesson-reports'); const reports=data.reports||[]; const classes=await getClasses('reportable');
    $('#report-session').innerHTML='<option value="">Choose a class</option>'+classes.map(c=>`<option value="${esc(c.id)}">${esc(c.studentName)} · ${esc(c.subjectName)} · ${date(c.startsAt)}</option>`).join('');
    $('#report-history').innerHTML=reports.length?reports.map(r=>`<article class="report-entry"><b>${esc(r.studentName)} · ${esc(r.subjectName)}</b><span>${date(r.createdAt)} · ${esc(r.status)}</span><p>${esc(r.topicsCovered||'')}</p>${r.reviewNote?`<small>RISE review: ${esc(r.reviewNote)}</small>`:''}</article>`).join(''):'<p class="helper-note">No lesson reports submitted yet.</p>';
  }
  function availabilityRow(row={}) { const template=$('#availability-row-template').content.cloneNode(true); const root=template.querySelector('.availability-row'); if(row.weekday!==undefined) root.querySelector('[name=weekday]').value=String(row.weekday); for(const key of ['startsAtLocal','endsAtLocal','breakStartsAtLocal','breakEndsAtLocal']) if(row[key]) root.querySelector(`[name=${key}]`).value=row[key].slice(0,5); $('#availability-rows').append(template); }
  async function loadAvailability() {
    const data=await api('/teacher/availability'); $('#teacher-timezone').value=data.timezone||currentTeacher?.timezone||'Asia/Kolkata'; $('#availability-rows').replaceChildren(); (data.windows||[]).forEach(availabilityRow); if(!(data.windows||[]).length) availabilityRow();
    $('#unavailability-list').innerHTML=(data.unavailable||[]).map(x=>`<article class="report-entry"><b>${date(x.startsAt)} · ${time(x.startsAt)} to ${time(x.endsAt)}</b><span>${esc(x.reason||'Unavailable')}</span></article>`).join('')||'<p class="helper-note">No unavailable dates recorded.</p>';
  }
  async function loadEarnings() {
    const d=await api('/teacher/earnings'); const m=d.summary||{}; const vals={completed:m.completedClasses,model:m.compensationModel,earned:money(m.monthlyEarnings),pending:money(m.pendingPayout),paid:money(m.paidPayout)}; Object.entries(vals).forEach(([k,v])=>$(`[data-earning="${k}"]`).textContent=v??'—');
    const payouts=d.payouts||[]; $('#payout-history').innerHTML=payouts.length?payouts.map(p=>`<article class="report-entry"><b>${esc(p.periodMonth)} · ${money(p.amount)}</b><span>${esc(p.status)}${p.paidAt?` · ${date(p.paidAt)}`:''}</span></article>`).join(''):'<p class="helper-note">No payout history available.</p>';
  }
  async function loadProfile() { const d=await api('/teacher/profile'); const p=d.profile||{}; $('#teacher-name').textContent=p.fullName||'Teacher'; $('#profile-card').innerHTML=`<div class="profile-avatar">${esc((p.fullName||'T').slice(0,1))}</div><div><h2>${esc(p.fullName||'Teacher')}</h2><p>${esc(p.email||'')} · ${esc(p.phone||'')}</p><p><b>Qualifications:</b> ${esc(p.qualifications||'')}</p><p><b>Experience:</b> ${esc(p.experience||'Not listed')}</p><p><b>Approval:</b> ${esc(p.status||'')}</p><p class="helper-note">Contact RISE administration for profile or teaching eligibility changes.</p></div>`; }
  async function loadView(name) {
    if(name==='dashboard') return loadDashboard(); if(name==='students') return loadStudents(); if(name==='subjects') return loadSubjects(); if(name==='timetable') return loadTimetable($('[data-timetable].active')?.dataset.timetable||'weekly'); if(name==='classes') return loadClasses(); if(name==='attendance') return loadAttendance(); if(name==='progress') return loadProgress(); if(name==='availability') return loadAvailability(); if(name==='earnings') return loadEarnings(); if(name==='profile') return loadProfile();
  }
  async function establishSession() {
    const session=await api('/teacher/session'); if(!session.authenticated||session.role!=='teacher') throw new Error('Use an approved RISE teacher account to sign in.'); csrfToken=session.csrfToken||''; currentTeacher=session; login.hidden=true; app.hidden=false; $('#teacher-name').textContent=session.displayName||'Teacher'; await loadDashboard();
  }
  $('#teacher-login-form').addEventListener('submit',async event=>{
    event.preventDefault(); if(!base){tellLogin('Teacher sign-in is unavailable until the secure RISE API is configured.',true);return;}
    const button=event.currentTarget.querySelector('button'); button.disabled=true;
    try {const data=Object.fromEntries(new FormData(event.currentTarget));const response=await api('/auth/login',{method:'POST',body:JSON.stringify(data)});csrfToken=response.csrfToken||'';await establishSession();}
    catch(error){tellLogin(error.message,true);} finally{button.disabled=false;}
  });
  $('#teacher-logout').addEventListener('click',async()=>{try{await api('/auth/logout',{method:'POST',body:'{}'});}catch{}currentTeacher=null;csrfToken='';app.hidden=true;login.hidden=false;tellLogin('You have been signed out.');});
  $$('.teacher-nav').forEach(button=>button.addEventListener('click',()=>setView(button.dataset.view)));
  document.addEventListener('click',event=>{
    const open=event.target.closest('[data-open-view]');if(open){setView(open.dataset.openView);return;}
    const edit=event.target.closest('[data-class-action="edit-meet"]');if(edit){const c=classCache.find(x=>x.id===edit.dataset.id);$('#meet-link-form').elements.classId.value=c.id;$('#meet-link-form').elements.googleMeetUrl.value=c.googleMeetUrl||'';$('#meet-link-dialog').showModal();}
    const close=event.target.closest('[data-close-dialog]');if(close)$('#meet-link-dialog').close();
  });
  $('#meet-link-form').addEventListener('submit',async event=>{event.preventDefault();const f=event.currentTarget;const url=meetUrl(f.elements.googleMeetUrl.value.trim());if(!url){toast('Enter a secure link from the meet.google.com domain.');return;}try{await api(`/teacher/classes/${encodeURIComponent(f.elements.classId.value)}/meet-link`,{method:'PATCH',body:JSON.stringify({googleMeetUrl:url})});$('#meet-link-dialog').close();await loadClasses();toast('Google Meet link saved for authorised class participants.');}catch(error){toast(error.message);}});
  $('#meet-link-dialog').addEventListener('click',event=>{if(event.target===event.currentTarget)event.currentTarget.close();});
  $$('[data-timetable]').forEach(button=>button.addEventListener('click',()=>{$$('[data-timetable]').forEach(x=>x.classList.toggle('active',x===button));loadTimetable(button.dataset.timetable).catch(e=>message(e.message,true));}));
  $('#timetable-date').addEventListener('change',()=>loadTimetable($('[data-timetable].active')?.dataset.timetable||'weekly').catch(e=>message(e.message,true)));
  document.addEventListener('submit',async event=>{
    const attendance=event.target.closest('[data-attendance-form]');if(attendance){event.preventDefault();const payload=Object.fromEntries(new FormData(attendance));try{await api(`/teacher/classes/${encodeURIComponent(attendance.dataset.attendanceForm)}/attendance`,{method:'PUT',body:JSON.stringify(payload)});toast('Attendance recorded.');await loadAttendance();}catch(e){toast(e.message);}return;}
  });
  $('#lesson-report-form').addEventListener('submit',async event=>{event.preventDefault();const data=Object.fromEntries(new FormData(event.currentTarget));data.understandingLevel=data.understandingLevel?Number(data.understandingLevel):null;try{await api('/teacher/lesson-reports',{method:'POST',body:JSON.stringify(data)});event.currentTarget.reset();toast('Lesson report submitted for RISE review.');await loadProgress();}catch(e){toast(e.message);}});
  $('#add-availability-row').addEventListener('click',()=>availabilityRow());
  $('#availability-rows').addEventListener('click',event=>{if(event.target.closest('[data-remove-window]'))event.target.closest('.availability-row').remove();});
  $('#availability-form').addEventListener('submit',async event=>{event.preventDefault();const timezone=$('#teacher-timezone').value.trim();try{new Intl.DateTimeFormat('en',{timeZone:timezone}).format(new Date());}catch{toast('Enter a valid IANA time-zone identifier.');return;}const windows=[...$$('.availability-row')].map(row=>Object.fromEntries(new FormData(row))).map(x=>({...x,weekday:Number(x.weekday),timezone}));try{await api('/teacher/availability',{method:'PUT',body:JSON.stringify({timezone,windows})});toast('Availability saved. Existing classes remain as scheduled.');await loadAvailability();}catch(e){toast(e.message);}});
  $('#unavailable-form').addEventListener('submit',async event=>{event.preventDefault();const f=event.currentTarget;const data=Object.fromEntries(new FormData(f));data.timezone=$('#teacher-timezone').value.trim()||'Asia/Kolkata';try{await api('/teacher/unavailability',{method:'POST',body:JSON.stringify(data)});toast('Unavailable time added. RISE will review any existing class conflicts.');f.reset();await loadAvailability();}catch(e){toast(e.message);}});
  $('#teacher-menu-toggle').addEventListener('click',()=>{const side=$('#teacher-sidebar');const open=!side.classList.contains('open');side.classList.toggle('open',open);$('#teacher-menu-toggle').setAttribute('aria-expanded',String(open));});
  async function boot(){if(!base){tellLogin('Teacher sign-in requires a configured authenticated API. No teacher or student records are stored in this browser.',true);return;}try{await establishSession();}catch(error){tellLogin(error.message,true);}}
  boot();
})();
