(() => {
  'use strict';
  const STORAGE_KEY = 'rise.admin.prototype.v1';
  const ENQUIRY_STATUSES = ['New', 'Contacted', 'Demo Scheduled', 'Demo Completed', 'Awaiting Confirmation', 'Admitted', 'Rejected'];
  const DAYS = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  const emptyData = () => ({ subjects: [], teachers: [], students: [], enquiries: [], assignments: [], assignmentHistory: [], demos: [], sessions: [], settings: { timezone: 'Asia/Kolkata' } });
  const $ = (selector, root = document) => root.querySelector(selector);
  const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];
  const dialog = $('#entity-dialog');
  const form = $('#entity-form');
  const fieldsRoot = $('#dialog-fields');
  const toast = $('#toast');
  let toastTimer;
  let currentEditor = null;
  let pendingPhoto = null;
  let data = loadData();

  function loadData() {
    try {
      const stored = localStorage.getItem(STORAGE_KEY);
      if (!stored) return emptyData();
      return { ...emptyData(), ...JSON.parse(stored) };
    } catch (error) {
      console.warn('RISE admin prototype data could not be read:', error);
      return emptyData();
    }
  }
  function saveData() {
    try {
      localStorage.setItem(STORAGE_KEY, JSON.stringify(data));
      renderAll();
      return true;
    } catch (error) {
      showToast('Browser storage is full or unavailable. No changes were saved.');
      return false;
    }
  }
  function id() { return globalThis.crypto?.randomUUID?.() || `local-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`; }
  function escape(value) {
    return String(value ?? '').replace(/[&<>"']/g, char => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[char]);
  }
  function csv(value) {
    if (Array.isArray(value)) return value;
    return String(value || '').split(',').map(part => part.trim()).filter(Boolean);
  }
  function titleCaseStatus(status) { return `status-${String(status || '').toLowerCase().replace(/[^a-z0-9]+/g, '-')}`; }
  function pill(status) { return `<span class="status-pill ${titleCaseStatus(status)}">${escape(status || 'Unknown')}</span>`; }
  function showToast(message) {
    toast.textContent = message;
    toast.classList.add('show');
    clearTimeout(toastTimer);
    toastTimer = setTimeout(() => toast.classList.remove('show'), 3400);
  }
  function formatDate(value) {
    if (!value) return '—';
    const date = new Date(value);
    if (Number.isNaN(date.getTime())) return escape(value);
    return new Intl.DateTimeFormat('en-IN', { dateStyle: 'medium', timeZone: 'Asia/Kolkata' }).format(date);
  }
  const formatInr = value => new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format(Number(value || 0));
  function formatDateTime(date, time) {
    if (!date || !time) return 'Time not set';
    return `${formatDate(`${date}T${time}:00+05:30`)} · ${escape(time)} IST`;
  }
  function makeRef() {
    const parts = new Intl.DateTimeFormat('en', { timeZone: 'Asia/Kolkata', year: 'numeric', month: '2-digit', day: '2-digit' }).formatToParts(new Date());
    const part = type => parts.find(item => item.type === type)?.value || '';
    const date = `${part('year')}${part('month')}${part('day')}`;
    return `RISE-${date}-${Math.random().toString(36).slice(2, 6).toUpperCase()}`;
  }
  function makeStudentRef() {
    const date = new Intl.DateTimeFormat('en', { timeZone: 'Asia/Kolkata', year: '2-digit', month: '2-digit' }).format(new Date()).replace('/', '');
    let reference;
    do { reference = `RISE-ST-${date}-${Math.random().toString(36).slice(2, 7).toUpperCase()}`; }
    while (data.students.some(student => student.studentReference === reference));
    return reference;
  }
  function studentSubjects(student) { return csv(student?.subjects); }
  function teacherName(teacherId) { return data.teachers.find(item => item.id === teacherId)?.name || 'Teacher not selected'; }
  function studentName(studentId, fallback = '') { return data.students.find(item => item.id === studentId)?.name || fallback || 'Enquiry student'; }
  function setView(name) {
    $$('.view-panel').forEach(panel => panel.classList.toggle('active', panel.id === `view-${name}`));
    $$('.nav-item').forEach(button => button.classList.toggle('active', button.dataset.view === name));
    $('#current-view-label').textContent = ({ assignments: 'Teacher assignments', demos: 'Demo bookings', invoices: 'Invoices', quotations: 'Fee quotations', 'payment-verification': 'Payment verification', 'financial-reports': 'Financial reports', 'payment-settings': 'Payment settings', 'class-operations': 'Class operations' })[name] || name[0].toUpperCase() + name.slice(1);
    $('#sidebar').classList.remove('open');
    $('#sidebar-toggle').setAttribute('aria-expanded', 'false');
    history.replaceState(null, '', `#${name}`);
  }
  function statusSelect(entity, record, statuses) {
    return `<select class="inline-status" data-status-entity="${entity}" data-id="${escape(record.id)}" aria-label="Update status">${statuses.map(status => `<option ${record.status === status ? 'selected' : ''}>${escape(status)}</option>`).join('')}</select>`;
  }
  function action(name, recordId, label, extra = '') {
    return `<button class="mini-action ${extra}" data-action="${name}" data-id="${escape(recordId)}">${escape(label)}</button>`;
  }
  function emptyRows() {
    ['dashboard-enquiries', 'dashboard-demos', 'dashboard-classes', 'teachers-table', 'subjects-table', 'students-table', 'enquiries-table', 'assignments-table', 'demos-table', 'sessions-table', 'assignment-history'].forEach(idName => {
      const empty = $(`[data-empty="${idName}"]`);
      const content = $(`#${idName}`);
      const hasVisibleRecords = Boolean(content?.children.length);
      if (empty) empty.hidden = hasVisibleRecords;
      if (content) content.hidden = !hasVisibleRecords;
    });
  }
  function renderAll() {
    renderMetrics(); renderTeachers(); renderSubjects(); renderStudents(); renderEnquiries(); renderAssignments(); renderDemos(); renderSessions(); renderDashboard(); renderHistory();
    emptyRows();
  }
  function renderMetrics() {
    const upcoming = data.sessions.filter(session => ['Scheduled', 'Rescheduled'].includes(session.status) && new Date(`${session.date}T${session.start}:00+05:30`) >= new Date());
    const metrics = {
      totalEnquiries: data.enquiries.length,
      enquiries: data.enquiries.filter(enquiry => ['New', 'Contacted', 'Awaiting Confirmation'].includes(enquiry.status)).length,
      activeStudents: data.students.filter(student => student.status === 'Active').length,
      demos: data.demos.filter(demo => demo.status === 'Confirmed').length,
      completedDemos: data.demos.filter(demo => demo.status === 'Completed').length,
      admissions: data.enquiries.filter(enquiry => enquiry.status === 'Admitted').length,
      activeTeachers: data.teachers.filter(teacher => teacher.status === 'Approved').length,
      upcomingClasses: upcoming.length,
      revenue: '—', pendingPayments: '—'
    };
    Object.entries(metrics).forEach(([key, value]) => { const target = $(`[data-metric="${key}"]`); if (target) target.textContent = value; });
    const count = $('[data-count="enquiries"]'); if (count) count.textContent = metrics.enquiries;
  }
  function renderTeachers() {
    const query = ($('[data-search="teachers"]')?.value || '').trim().toLowerCase();
    const filter = $('[data-filter="teacher-status"]')?.value || 'all';
    const items = data.teachers.filter(t => (!query || `${t.name} ${t.email} ${csv(t.subjects).join(' ')}`.toLowerCase().includes(query)) && (filter === 'all' || t.status === filter));
    $('#teachers-table').innerHTML = items.map(teacher => {
      const learnerCount = data.assignments.filter(a => a.teacherId === teacher.id && a.status === 'Active').length;
      const photo = teacher.photo ? `<img src="${teacher.photo}" alt="">` : `<span class="image-fallback">${escape((teacher.name || '?').slice(0, 1).toUpperCase())}</span>`;
      const compensation = teacher.compensationAmountInr === '' || teacher.compensationAmountInr == null ? 'Not configured' : `${formatInr(teacher.compensationAmountInr)} · ${teacher.compensationModel || 'Agreed'}`;
      return `<tr><td><div class="image-cell">${photo}<div><span class="cell-primary">${escape(teacher.name)}</span><span class="cell-secondary">${escape(teacher.email)}</span></div></div></td><td>${escape(csv(teacher.subjects).join(', ') || '—')}</td><td>${escape(csv(teacher.classes).join(', ') || '—')}</td><td>${escape(csv(teacher.syllabuses).join(', ') || '—')}</td><td>${escape(compensation)}</td><td>${pill(teacher.status)}</td><td><div class="table-actions">${action('edit-teacher', teacher.id, 'Edit')}${action(teacher.status === 'Approved' ? 'deactivate-teacher' : 'approve-teacher', teacher.id, teacher.status === 'Approved' ? 'Deactivate' : teacher.status === 'Inactive' ? 'Activate' : 'Approve')}${action('teacher-students', teacher.id, `Students (${learnerCount})`)}${action('teacher-schedule', teacher.id, 'Schedule')}</div></td></tr>`;
    }).join('');
  }
  function renderSubjects() {
    const target = $('#subjects-table');
    if (!target) return;
    target.innerHTML = data.subjects.map(subject => {
      const classes = csv(subject.classes).map(value => value.toLowerCase());
      const syllabuses = csv(subject.syllabuses).map(value => value.toLowerCase());
      const teachers = data.teachers.filter(teacher => teacher.status === 'Approved'
        && csv(teacher.subjects).some(value => value.toLowerCase() === subject.name.toLowerCase())
        && classes.length && classes.some(value => csv(teacher.classes).some(item => item.toLowerCase() === value))
        && (!syllabuses.length || syllabuses.some(value => csv(teacher.syllabuses).some(item => item.toLowerCase() === value || item.toLowerCase() === 'all'))));
      const coverage = !teachers.length ? 'No approved teacher mapped'
        : teachers.some(teacher => String(teacher.availability || '').trim())
          ? `${teachers.length} approved teacher${teachers.length === 1 ? '' : 's'} · check requested time`
          : `${teachers.length} approved teacher${teachers.length === 1 ? '' : 's'} · availability not entered`;
      return `<tr><td><span class="cell-primary">${escape(subject.name)}</span><span class="cell-secondary">${escape(subject.category || 'School subject')}</span></td><td>${escape(csv(subject.classes).join(', ') || 'Not set')}</td><td>${escape(csv(subject.syllabuses).join(', ') || 'Not set')}</td><td>${escape(coverage)}</td><td>${escape(subject.curriculum || 'Not set')}</td><td>${pill(subject.status || 'Active')}</td><td><div class="table-actions">${action('edit-subject', subject.id, 'Edit')}${action(subject.status === 'Active' ? 'deactivate-subject' : 'activate-subject', subject.id, subject.status === 'Active' ? 'Deactivate' : 'Activate')}</div></td></tr>`;
    }).join('');
  }
  function renderStudents() {
    const query = ($('[data-search="students"]')?.value || '').trim().toLowerCase();
    const filter = $('[data-filter="student-status"]')?.value || 'all';
    const items = data.students.filter(student => (!query || `${student.name} ${student.parentName} ${student.phone} ${student.subjects}`.toLowerCase().includes(query)) && (filter === 'all' || student.status === filter));
    $('#students-table').innerHTML = items.map(student => `<tr><td><span class="cell-primary">${escape(student.name)}</span><span class="cell-secondary">${escape(student.studentReference || 'Prototype ID not assigned')}</span></td><td>${escape(student.classLevel || '—')}<span class="cell-secondary">${escape(student.syllabus || 'Syllabus not set')}</span></td><td>${escape(csv(student.subjects).join(', ') || '—')}</td><td>${escape(student.programme || 'School tuition')}</td><td>${escape(student.parentName || '—')}<span class="cell-secondary">${escape(student.parentPhone || '')}</span></td><td>${pill(student.status)}</td><td><div class="table-actions">${action('edit-student', student.id, 'Edit')}${action(student.status === 'Active' ? 'pause-student' : 'activate-student', student.id, student.status === 'Active' ? 'Pause' : 'Activate')}</div></td></tr>`).join('');
  }
  function renderEnquiries() {
    const query = ($('[data-search="enquiries"]')?.value || '').trim().toLowerCase();
    const filter = $('[data-filter="enquiry-status"]')?.value || 'all';
    const items = data.enquiries.filter(item => (!query || `${item.reference} ${item.studentName} ${item.parentName} ${item.subjects}`.toLowerCase().includes(query)) && (filter === 'all' || item.status === filter));
    $('#enquiries-table').innerHTML = items.map(enquiry => `<tr><td><span class="cell-primary">${escape(enquiry.reference)}</span><span class="cell-secondary">${formatDate(enquiry.createdAt)}</span></td><td><span class="cell-primary">${escape(enquiry.parentName)}</span><span class="cell-secondary">${escape(enquiry.studentName)} · ${escape(enquiry.parentPhone)}</span></td><td>${escape(enquiry.classLevel)}<span class="cell-secondary">${escape(enquiry.syllabus || 'Syllabus not set')}</span></td><td>${escape(csv(enquiry.subjects).join(', ') || '—')}</td><td>${escape(enquiry.programme || 'School tuition')}</td><td>${statusSelect('enquiry', enquiry, ENQUIRY_STATUSES)}</td><td><div class="table-actions">${action('schedule-enquiry-demo', enquiry.id, 'Demo')}${action('admit-enquiry', enquiry.id, enquiry.status === 'Admitted' ? 'Admitted' : 'Admit')}${action('edit-enquiry', enquiry.id, 'Edit')}</div></td></tr>`).join('');
  }
  function renderAssignments() {
    const query = ($('[data-search="assignments"]')?.value || '').trim().toLowerCase();
    const filter = $('[data-filter="assignment-status"]')?.value || 'all';
    const items = data.assignments.filter(a => {
      const student = data.students.find(s => s.id === a.studentId);
      return (!query || `${student?.name || ''} ${teacherName(a.teacherId)} ${a.subject}`.toLowerCase().includes(query)) && (filter === 'all' || a.status === filter);
    });
    $('#assignments-table').innerHTML = items.map(a => {
      const student = data.students.find(s => s.id === a.studentId);
      return `<tr><td><span class="cell-primary">${escape(student?.name || 'Student record missing')}</span><span class="cell-secondary">${escape(student?.parentName || '')}</span></td><td>${escape(a.subject)}</td><td><span class="cell-primary">${escape(teacherName(a.teacherId))}</span><span class="cell-secondary">${escape(a.day)} · ${escape(a.start)}–${escape(a.end)}</span></td><td>${escape(student?.classLevel || '—')}<span class="cell-secondary">${escape(student?.syllabus || '—')}</span></td><td>${formatDate(a.createdAt)}</td><td>${pill(a.status)}</td><td>${a.status === 'Active' ? action('end-assignment', a.id, 'End assignment', 'danger') : '—'}</td></tr>`;
    }).join('');
  }
  function renderDemos() {
    const query = ($('[data-search="demos"]')?.value || '').trim().toLowerCase();
    const filter = $('[data-filter="demo-status"]')?.value || 'all';
    const items = data.demos.filter(d => (!query || `${studentName(d.studentId, d.studentName)} ${teacherName(d.teacherId)} ${d.subject}`.toLowerCase().includes(query)) && (filter === 'all' || d.status === filter));
    $('#demos-table').innerHTML = items.map(d => `<tr><td><span class="cell-primary">${escape(studentName(d.studentId, d.studentName))}</span><span class="cell-secondary">${escape(d.enquiryReference || '')}</span></td><td>${escape(d.subject)}</td><td>${escape(teacherName(d.teacherId))}</td><td>${formatDateTime(d.date, d.start)}<span class="cell-secondary">until ${escape(d.end)} IST</span></td><td>${escape(d.parentPhone || '—')}</td><td>${pill(d.status)}</td><td><div class="table-actions">${d.status === 'Confirmed' ? action('reschedule-demo', d.id, 'Reschedule') : ''}${d.status === 'Confirmed' ? action('demo-complete', d.id, 'Complete') + action('demo-cancel', d.id, 'Cancel', 'danger') : '—'}</div></td></tr>`).join('');
  }
  function renderSessions() {
    const query = ($('#session-search')?.value || '').trim().toLowerCase();
    const filter = $('[data-filter="session-status"]')?.value || 'all';
    const dateFilter = $('#timetable-date')?.value || '';
    const items = data.sessions.filter(s => (!query || `${studentName(s.studentId)} ${teacherName(s.teacherId)} ${s.subject}`.toLowerCase().includes(query)) && (filter === 'all' || s.status === filter) && (!dateFilter || s.date === dateFilter));
    $('#sessions-table').innerHTML = items.sort((a, b) => `${a.date} ${a.start}`.localeCompare(`${b.date} ${b.start}`)).map(s => `<tr><td>${formatDateTime(s.date, s.start)}<span class="cell-secondary">until ${escape(s.end)} IST</span></td><td>${escape(studentName(s.studentId))}</td><td>${escape(teacherName(s.teacherId))}</td><td>${escape(s.subject)}</td><td>${escape(s.recurrence || 'Once')}</td><td>${pill(s.status)}</td><td><div class="table-actions">${s.status === 'Scheduled' ? action('reschedule-session', s.id, 'Reschedule') : ''}${s.status === 'Scheduled' ? action('session-complete', s.id, 'Complete') + action('session-cancel', s.id, 'Cancel', 'danger') : '—'}</div></td></tr>`).join('');
  }
  function renderDashboard() {
    const enquiries = [...data.enquiries].sort((a, b) => String(b.createdAt).localeCompare(String(a.createdAt))).slice(0, 5);
    $('#dashboard-enquiries').innerHTML = enquiries.map(e => `<tr><td class="cell-primary">${escape(e.reference)}</td><td>${escape(e.studentName)}</td><td>${escape(e.classLevel)}</td><td>${escape(e.programme || 'School tuition')}</td><td>${pill(e.status)}</td></tr>`).join('');
    const demos = data.demos.filter(d => d.status === 'Confirmed').sort((a, b) => `${a.date}${a.start}`.localeCompare(`${b.date}${b.start}`)).slice(0, 5);
    $('#dashboard-demos').innerHTML = demos.map(d => `<div class="compact-item"><b>${escape(studentName(d.studentId, d.studentName))} · ${escape(d.subject)}</b><span>${formatDateTime(d.date, d.start)} with ${escape(teacherName(d.teacherId))}</span></div>`).join('');
    const upcoming = data.sessions.filter(s => ['Scheduled', 'Rescheduled'].includes(s.status) && new Date(`${s.date}T${s.start}:00+05:30`) >= new Date()).sort((a, b) => `${a.date} ${a.start}`.localeCompare(`${b.date} ${b.start}`)).slice(0, 6);
    $('#dashboard-classes').innerHTML = upcoming.map(s => `<div class="compact-item"><b>${escape(studentName(s.studentId))} · ${escape(s.subject)}</b><span>${formatDateTime(s.date, s.start)}–${escape(s.end)} IST · ${escape(teacherName(s.teacherId))}</span></div>`).join('');
  }
  function renderHistory() {
    const target = $('#assignment-history');
    target.innerHTML = [...data.assignmentHistory].reverse().slice(0, 30).map(event => `<div class="history-event"><b>${escape(event.message)}</b><div>${escape(event.reason || '')}</div><time>${escape(new Date(event.at).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata' }))} IST</time></div>`).join('');
  }
  function field(label, key, value = '', options = {}) {
    const type = options.type || 'text';
    const full = options.full ? ' full' : '';
    const required = options.required ? ' required' : '';
    const placeholder = options.placeholder ? ` placeholder="${escape(options.placeholder)}"` : '';
    let control;
    if (options.select) {
      control = `<select data-key="${key}"${required}>${options.select.map(item => `<option value="${escape(item.value)}" ${String(item.value) === String(value) ? 'selected' : ''}>${escape(item.label)}</option>`).join('')}</select>`;
    } else if (options.textarea) {
      control = `<textarea data-key="${key}"${required}${placeholder}>${escape(value)}</textarea>`;
    } else {
      control = `<input data-key="${key}" type="${type}" value="${type === 'file' ? '' : escape(value)}"${type === 'checkbox' && (options.checked || value === true || value === 'true') ? ' checked' : ''}${required}${placeholder}${options.accept ? ` accept="${options.accept}"` : ''} ${type === 'file' ? '' : 'autocomplete="off"'}>`;
    }
    return `<label class="field${full}">${escape(label)}${control}${options.help ? `<small>${escape(options.help)}</small>` : ''}</label>`;
  }
  const selectOptions = (items, emptyLabel = 'Choose') => [{ value: '', label: emptyLabel }, ...items.map(item => ({ value: item.value ?? item, label: item.label ?? item }))];
  function studentSelectOptions() { return selectOptions(data.students.map(s => ({ value: s.id, label: `${s.name} · ${s.classLevel}` })), 'Choose student'); }
  function studentOrEnquiryOptions() {
    return selectOptions([
      ...data.enquiries.filter(e => e.status !== 'Rejected').map(e => ({ value: `enq:${e.id}`, label: `${e.studentName} · Enquiry ${e.reference}` })),
      ...data.students.map(s => ({ value: `stu:${s.id}`, label: `${s.name} · ${s.classLevel}` }))
    ], 'Choose enquiry or student');
  }
  function statusOptions(statuses, current) { return selectOptions(statuses, current || 'Choose status'); }
  function openEditor(type, record = null, context = {}) {
    currentEditor = { type, id: record?.id || null, context };
    pendingPhoto = record?.photo || null;
    $('#dialog-title').textContent = record ? `Edit ${type}` : `Add ${type}`;
    $('#dialog-kicker').textContent = type === 'assignment' ? 'TEACHER MATCHING' : 'RISE ADMIN';
    $('#dialog-submit').textContent = type === 'assignment' ? 'Confirm assignment' : type === 'demo' ? 'Confirm demo booking' : type === 'session' ? 'Schedule class' : 'Save record';
    fieldsRoot.innerHTML = buildFields(type, record, context);
    $('#field-error')?.replaceChildren();
    dialog.showModal();
    if (type === 'assignment' || type === 'demo' || type === 'session') updateDynamicFields();
  }
  function buildFields(type, record = {}, context = {}) {
    if (type === 'teacher') return [
      field('Full name', 'name', record.name, { required: true }), field('Email', 'email', record.email, { type: 'email', required: true }),
      field('Phone number', 'phone', record.phone, { type: 'tel', required: true }), field('Qualifications', 'qualifications', record.qualifications, { placeholder: 'Degrees or relevant qualifications' }),
      field('Teaching experience (years)', 'experience', record.experience, { type: 'number' }),
      field('Teacher time zone (IANA)', 'timezone', record.timezone || 'Asia/Kolkata', { required: true, placeholder: 'Asia/Kolkata, Europe/London' }),
      field('Compensation model', 'compensationModel', record.compensationModel || '', { select: selectOptions([{ value: 'per_class', label: 'Per class' }, { value: 'per_hour', label: 'Per hour' }, { value: 'monthly_fixed', label: 'Monthly fixed' }], 'Not configured') }),
      field('Agreed compensation (₹)', 'compensationAmountInr', record.compensationAmountInr, { type: 'number', min: '0', step: '0.01' }),
      field('Compensation effective from', 'compensationEffectiveFrom', record.compensationEffectiveFrom, { type: 'date' }),
      field('Profile photograph', 'photoFile', '', { type: 'file', accept: 'image/*', help: record.photo ? 'Current photo is retained unless replaced.' : 'Optional. Prototype photo is stored in this browser only.' }),
      field('Subjects taught', 'subjects', csv(record.subjects).join(', '), { full: true, required: true, placeholder: 'Enter qualified subjects', help: 'Map the teacher to each matching subject name in the catalogue. Add only subjects supported by verified qualifications.' }),
      field('Eligible class levels', 'classes', csv(record.classes).join(', '), { full: true, required: true, placeholder: 'Classes 6–8, Classes 9–10' }),
      field('Syllabus expertise', 'syllabuses', csv(record.syllabuses).join(', '), { full: true, required: true, placeholder: 'CBSE, Kerala State' }),
      field('Availability', 'availability', record.availability, { full: true, textarea: true, required: true, placeholder: 'Monday 16:00-18:00\nWednesday 17:00-19:00', help: 'Use one line per weekly window in the teacher time zone.' }),
      field('Approval status', 'status', record.status || 'Pending approval', { select: selectOptions(['Pending approval', 'Approved', 'Inactive'], 'Choose status') })
    ].join('');
    if (type === 'subject') return [
      field('Subject name', 'name', record.name, { required: true, placeholder: 'Enter a configured subject name' }),
      field('Subject group', 'category', record.category, { placeholder: 'Languages, Science, Social Science, Computing' }),
      field('Eligible grades / classes', 'classes', csv(record.classes).join(', '), { full: true, required: true, placeholder: 'Classes 6–8, Classes 9–10', help: 'List only grades for which this subject is intended to be offered.' }),
      field('Syllabus scope', 'syllabuses', csv(record.syllabuses).join(', '), { full: true, placeholder: 'CBSE, Kerala State' }),
      field('Curriculum or syllabus notes', 'curriculum', record.curriculum, { full: true, textarea: true, placeholder: 'Optional curriculum scope or topic notes' }),
      field('Catalogue status', 'status', record.status || 'Active', { select: selectOptions(['Active', 'Inactive'], 'Choose status') })
    ].join('');
    if (type === 'student') return [
      field('Student name', 'name', record.name, { required: true }), field('Class level', 'classLevel', record.classLevel, { required: true, placeholder: 'Class 1–12' }),
      field('Parent / guardian name', 'parentName', record.parentName, { required: true }), field('Parent phone', 'parentPhone', record.parentPhone, { required: true }),
      field('Parent email', 'email', record.email, { type: 'email' }), field('Country', 'country', record.country, { required: true }),
      field('City', 'city', record.city, { required: true }), field('Student time zone (IANA)', 'timezone', record.timezone || 'Asia/Kolkata', { required: true, placeholder: 'Asia/Kolkata, Europe/London' }),
      field('Syllabus', 'syllabus', record.syllabus, { select: selectOptions(['CBSE', 'Kerala State'], 'Choose syllabus'), required: true }),
      field('Subjects required', 'subjects', csv(record.subjects).join(', '), { full: true, required: true, placeholder: 'Enter one or more subjects, separated by commas' }),
      field('Preferred sessions per week', 'sessionsPerWeek', record.sessionsPerWeek, { type: 'number', min: '1', max: '14' }),
      field('Preferred session duration (minutes)', 'sessionMinutes', record.sessionMinutes, { type: 'number', min: '15', max: '240' }),
      field('Preferred days and timings', 'preferredTimings', record.preferredTimings, { full: true, placeholder: 'Use the student local time zone' }),
      field('Learning requirements', 'requirements', record.requirements, { full: true, textarea: true }),
      field('Parent consent recorded', 'consentStatus', record.consentStatus || 'Not recorded', { select: selectOptions(['Not recorded', 'Granted', 'Declined'], 'Choose consent status'), required: true }),
      field('Programme', 'programme', record.programme || 'Regular School Tuition', { select: selectOptions(['Regular School Tuition', 'RISE AI Future Programme', 'Both'], 'Choose programme') }),
      field('Admission status', 'status', record.status || 'Pending', { select: selectOptions(['Pending', 'Active', 'Paused'], 'Choose status') })
    ].join('');
    if (type === 'enquiry') return [
      field('Parent / guardian name', 'parentName', record.parentName, { required: true }), field('Parent phone', 'parentPhone', record.parentPhone, { required: true }),
      field('Parent email', 'email', record.email, { type: 'email' }), field('Student name', 'studentName', record.studentName, { required: true }),
      field('Class level', 'classLevel', record.classLevel, { required: true, placeholder: 'Class 1–12' }), field('Preferred syllabus', 'syllabus', record.syllabus, { select: selectOptions(['CBSE', 'Kerala State'], 'Choose syllabus') }),
      field('Subjects required', 'subjects', csv(record.subjects).join(', '), { full: true, required: true, placeholder: 'Enter one or more requested subjects' }),
      field('Programme', 'programme', record.programme || 'Regular School Tuition', { select: selectOptions(['Regular School Tuition', 'RISE AI Future Programme', 'Both'], 'Choose programme') }),
      field('Preferred timings', 'preferredTimings', record.preferredTimings, { placeholder: 'Weekdays after 4 pm' }),
      field('Learning requirements', 'requirements', record.requirements, { full: true, textarea: true, placeholder: 'Topics, goals, or support requested' }),
      field('Status', 'status', record.status || 'New', { select: statusOptions(ENQUIRY_STATUSES, record.status || 'New') })
    ].join('');
    if (type === 'assignment') return [
      field('Student', 'studentId', context.studentId || '', { select: studentSelectOptions(), required: true }),
      field('Subject', 'subject', context.subject || '', { select: selectOptions(context.subjects || [], 'Choose subject'), required: true }),
      field('Preferred day', 'day', context.day || 'Monday', { select: selectOptions(DAYS, 'Choose day') }),
      field('Start time', 'start', context.start || '16:00', { type: 'time', required: true }), field('End time', 'end', context.end || '17:00', { type: 'time', required: true }),
      field('Suitable approved teacher', 'teacherId', '', { select: selectOptions([], 'Choose a student and slot first'), required: true, full: true }),
      '<div class="field full" id="match-results"><small>Matches must cover the subject, class, syllabus, and requested availability. Conflicting active assignments are excluded.</small></div>',
      '<p class="field-error full" id="field-error" role="alert"></p>'
    ].join('');
    if (type === 'demo') return [
      field('Enquiry or student', 'source', context.source || '', { select: studentOrEnquiryOptions(), required: true, full: true }),
      field('Subject', 'subject', context.subject || '', { select: selectOptions([], 'Choose a source first'), required: true }),
      field('Date (India time)', 'date', context.date || '', { type: 'date', required: true }),
      field('Start time', 'start', context.start || '16:00', { type: 'time', required: true }), field('End time', 'end', context.end || '16:45', { type: 'time', required: true }),
      field('Suitable approved teacher', 'teacherId', '', { select: selectOptions([], 'Choose a date and time first'), required: true, full: true }),
      field('Admin-approved repeat free demo', 'repeatFreeApproved', false, { type: 'checkbox', help: 'Select only after recording an administrator approval for an additional free demo.' }),
      '<div class="field full" id="match-results"><small>Parents and teachers are notified only after a communication provider is configured.</small></div><p class="field-error full" id="field-error" role="alert"></p>'
    ].join('');
    if (type === 'session') return [
      field('Active teacher assignment', 'assignmentId', context.assignmentId || '', { select: selectOptions(data.assignments.filter(a => a.status === 'Active').map(a => { const student = data.students.find(s => s.id === a.studentId); return { value: a.id, label: `${student?.name || 'Student'} · ${a.subject} · ${teacherName(a.teacherId)}` }; }), 'Choose assignment'), required: true, full: true }),
      field('Date (India time)', 'date', context.date || '', { type: 'date', required: true }),
      field('Start time', 'start', context.start || '16:00', { type: 'time', required: true }), field('End time', 'end', context.end || '17:00', { type: 'time', required: true }),
      field('Repeat', 'recurrence', context.recurrence || 'Once', { select: selectOptions(['Once', 'Weekly'], 'Choose recurrence') }),
      '<p class="field-error full" id="field-error" role="alert"></p>'
    ].join('');
    return '';
  }
  function readFields() {
    const record = {};
    $$('[data-key]', fieldsRoot).forEach(control => { if (control.type !== 'file') record[control.dataset.key] = control.type === 'checkbox' ? control.checked : control.value.trim(); });
    return record;
  }
  function setError(message) { const target = $('#field-error'); if (target) target.textContent = message; else showToast(message); }
  function readPhoto(file) {
    if (!file) return Promise.resolve(pendingPhoto);
    if (!file.type.startsWith('image/')) return Promise.reject(new Error('Choose an image file.'));
    if (file.size > 3 * 1024 * 1024) return Promise.reject(new Error('Choose an image smaller than 3 MB.'));
    return new Promise((resolve, reject) => {
      const reader = new FileReader();
      reader.onerror = () => reject(new Error('The profile photograph could not be read.'));
      reader.onload = () => {
        const image = new Image();
        image.onerror = () => reject(new Error('The profile photograph could not be opened.'));
        image.onload = () => {
          const scale = Math.min(1, 512 / Math.max(image.width, image.height));
          const canvas = document.createElement('canvas'); canvas.width = Math.round(image.width * scale); canvas.height = Math.round(image.height * scale);
          canvas.getContext('2d').drawImage(image, 0, 0, canvas.width, canvas.height);
          resolve(canvas.toDataURL('image/webp', .78));
        };
        image.src = reader.result;
      };
      reader.readAsDataURL(file);
    });
  }
  function overlap(aStart, aEnd, bStart, bEnd) { return aStart < bEnd && bStart < aEnd; }
  function timeFits(availability, day, start, end) {
    const dayKey = String(day || '').slice(0, 3).toLowerCase();
    return String(availability || '').split(/\n|,/).some(line => {
      const match = line.trim().match(/^(mon(?:day)?|tue(?:sday)?|wed(?:nesday)?|thu(?:rsday)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)\s+(\d{1,2}:\d{2})\s*[-–]\s*(\d{1,2}:\d{2})$/i);
      if (!match || !match[1].toLowerCase().startsWith(dayKey)) return false;
      return match[2] <= start && match[3] >= end;
    });
  }
  function slotConflicts({ teacherId, studentId, day, date, start, end, ignoreAssignmentId = '', ignoreDemoId = '', ignoreSessionId = '' }) {
    const weekday = date ? new Intl.DateTimeFormat('en-US', { weekday: 'long', timeZone: 'Asia/Kolkata' }).format(new Date(`${date}T12:00:00+05:30`)) : day;
    const assignments = data.assignments.filter(a => a.status === 'Active' && a.id !== ignoreAssignmentId && a.day === weekday && overlap(start, end, a.start, a.end) && (a.teacherId === teacherId || a.studentId === studentId));
    if (assignments.length) return 'This teacher or student already has an overlapping recurring assignment at that time.';
    const sameDate = item => item.date === date || (item.recurrence === 'Weekly' && date && new Intl.DateTimeFormat('en-US', { weekday: 'long', timeZone: 'Asia/Kolkata' }).format(new Date(`${item.date}T12:00:00+05:30`)) === weekday);
    const sessions = data.sessions.filter(s => s.id !== ignoreSessionId && ['Scheduled', 'Rescheduled'].includes(s.status) && sameDate(s) && overlap(start, end, s.start, s.end) && (s.teacherId === teacherId || s.studentId === studentId));
    if (sessions.length) return 'This teacher or student already has an overlapping scheduled class.';
    const demos = data.demos.filter(d => d.id !== ignoreDemoId && d.status === 'Confirmed' && d.date === date && overlap(start, end, d.start, d.end) && (d.teacherId === teacherId || d.studentId === studentId));
    if (demos.length) return 'This teacher or student already has an overlapping confirmed demo.';
    return '';
  }
  function baseForSource(source) {
    if (source.startsWith('enq:')) {
      const enquiry = data.enquiries.find(item => item.id === source.slice(4));
      if (!enquiry) return null;
      return { enquiry, student: data.students.find(s => s.enquiryId === enquiry.id) || { id: `enq:${enquiry.id}`, name: enquiry.studentName, classLevel: enquiry.classLevel, syllabus: enquiry.syllabus, subjects: enquiry.subjects }, studentId: data.students.find(s => s.enquiryId === enquiry.id)?.id || `enq:${enquiry.id}`,   studentName: enquiry.studentName, parentPhone: enquiry.parentPhone, parentName: enquiry.parentName, enquiryReference: enquiry.reference };
    }
    const student = data.students.find(item => item.id === source.slice(4));
    return student ? { student, studentId: student.id, studentName: student.name, parentPhone: student.parentPhone, parentName: student.parentName, enquiryReference: '' } : null;
  }
  function teacherMatches(student, subject, day, start, end, date = '') {
    const syllabus = String(student.syllabus || '').toLowerCase();
    const catalogue = data.subjects.find(item => item.name.toLowerCase() === String(subject).toLowerCase());
    if (data.subjects.length && (!catalogue || catalogue.status !== 'Active')) return [];
    if (catalogue && csv(catalogue.classes).length && !csv(catalogue.classes).some(item => item.toLowerCase() === String(student.classLevel || '').toLowerCase())) return [];
    if (catalogue && csv(catalogue.syllabuses).length && syllabus && !csv(catalogue.syllabuses).some(item => item.toLowerCase() === syllabus)) return [];
    return data.teachers.filter(teacher => {
      if (teacher.status !== 'Approved') return false;
      if (!csv(teacher.subjects).some(item => item.toLowerCase() === String(subject).toLowerCase())) return false;
      if (!csv(teacher.classes).some(item => item.toLowerCase() === String(student.classLevel || '').toLowerCase())) return false;
      if (syllabus && !csv(teacher.syllabuses).some(item => item.toLowerCase() === syllabus || item.toLowerCase() === 'all')) return false;
      if (!timeFits(teacher.availability, day, start, end)) return false;
      const conflict = slotConflicts({ teacherId: teacher.id, studentId: student.id || '', day, date, start, end });
      return !conflict;
    });
  }
  function updateDynamicFields() {
    if (!currentEditor || !['assignment', 'demo', 'session'].includes(currentEditor.type)) return;
    const type = currentEditor.type;
    const selects = $$('select[data-key]', fieldsRoot);
    if (type === 'session') return;
    const sourceSelect = $('[data-key="studentId"]', fieldsRoot) || $('[data-key="source"]', fieldsRoot);
    const subjectSelect = $('[data-key="subject"]', fieldsRoot);
    const teacherSelect = $('[data-key="teacherId"]', fieldsRoot);
    if (!sourceSelect || !subjectSelect || !teacherSelect) return;
    let student;
    if (type === 'assignment') student = data.students.find(s => s.id === sourceSelect.value);
    else student = baseForSource(sourceSelect.value)?.student;
    const requestedSubjects = type === 'assignment' ? studentSubjects(student) : csv(student?.subjects);
    const selected = subjectSelect.value;
    const previousTeacherId = teacherSelect.value;
    subjectSelect.innerHTML = selectOptions(requestedSubjects, 'Choose subject').map(item => `<option value="${escape(item.value)}">${escape(item.label)}</option>`).join('');
    if (requestedSubjects.includes(selected)) subjectSelect.value = selected;
    if (type === 'assignment' && !subjectSelect.value && currentEditor.context.subject && requestedSubjects.includes(currentEditor.context.subject)) subjectSelect.value = currentEditor.context.subject;
    if (type === 'demo' && currentEditor.context.subject && requestedSubjects.includes(currentEditor.context.subject)) subjectSelect.value = currentEditor.context.subject;
    const day = type === 'assignment' ? $('[data-key="day"]', fieldsRoot)?.value : student && $('[data-key="date"]', fieldsRoot)?.value ? new Intl.DateTimeFormat('en-US', { weekday: 'long', timeZone: 'Asia/Kolkata' }).format(new Date(`${$('[data-key="date"]', fieldsRoot).value}T12:00:00+05:30`)) : '';
    const start = $('[data-key="start"]', fieldsRoot)?.value || '';
    const end = $('[data-key="end"]', fieldsRoot)?.value || '';
    const date = type === 'demo' ? $('[data-key="date"]', fieldsRoot)?.value : '';
    const matches = student && subjectSelect.value && day && start && end ? teacherMatches(student, subjectSelect.value, day, start, end, date) : [];
    teacherSelect.innerHTML = selectOptions(matches.map(t => ({ value: t.id, label: `${t.name} · ${t.qualifications || 'Qualifications not listed'}` })), matches.length ? 'Choose suitable teacher' : 'No suitable teacher for this slot').map(item => `<option value="${escape(item.value)}">${escape(item.label)}</option>`).join('');
    if (matches.some(teacher => teacher.id === previousTeacherId)) teacherSelect.value = previousTeacherId;
    const results = $('#match-results');
    if (results) results.innerHTML = matches.length ? `<small>${matches.length} approved teacher${matches.length === 1 ? '' : 's'} match subject, class, syllabus, availability, and conflict checks.</small>` : '<small>Choose a compatible subject and time. Only approved, available, conflict-free teachers are shown.</small>';
  }
  function validTime(start, end) { return /^\d{2}:\d{2}$/.test(start) && /^\d{2}:\d{2}$/.test(end) && start < end; }
  function addHistory(message, reason = '') { data.assignmentHistory.push({ id: id(), message, reason, at: new Date().toISOString() }); }
  function admitEnquiry(enquiry) {
    if (data.students.some(s => s.enquiryId === enquiry.id)) return showToast('This enquiry already has a student record.');
    const student = { id: id(), studentReference: makeStudentRef(), enquiryId: enquiry.id, name: enquiry.studentName, classLevel: enquiry.classLevel, parentName: enquiry.parentName, parentPhone: enquiry.parentPhone, email: enquiry.email, syllabus: enquiry.syllabus, subjects: csv(enquiry.subjects), programme: enquiry.programme, status: 'Pending', consentStatus: 'Not recorded', timezone: 'Asia/Kolkata', createdAt: new Date().toISOString() };
    data.students.push(student); enquiry.status = 'Awaiting Confirmation';
    data.demos.filter(demo => demo.enquiryId === enquiry.id && demo.studentId === `enq:${enquiry.id}`).forEach(demo => { demo.studentId = student.id; demo.studentName = student.name; });
    addHistory(`${student.name} admitted from enquiry ${enquiry.reference}.`);
    if (saveData()) showToast(`${student.name} has a pending admission record. Complete the student details and consent before activation. Ref ${student.studentReference}.`);
  }
  async function submitEditor(event) {
    event.preventDefault();
    const controls = $$('[data-key]', fieldsRoot).filter(control => control.type !== 'file');
    const invalid = controls.find(control => control.required && !control.value.trim());
    if (invalid) { invalid.focus(); return setError('Complete the required fields.'); }
    const values = readFields();
    if (currentEditor.type === 'subject') {
      values.name = values.name.trim();
      const duplicate = data.subjects.some(subject => subject.id !== currentEditor.id && subject.name.toLowerCase() === values.name.toLowerCase());
      if (duplicate) return setError('A subject with this name is already in the catalogue.');
      values.classes = csv(values.classes);
      values.syllabuses = csv(values.syllabuses);
      if (currentEditor.id) Object.assign(data.subjects.find(subject => subject.id === currentEditor.id), values, { updatedAt: new Date().toISOString() });
      else data.subjects.push({ id: id(), ...values, createdAt: new Date().toISOString() });
      if (saveData()) { dialog.close(); showToast('Subject catalogue entry saved in this browser prototype.'); }
      return;
    }
    if (currentEditor.type === 'teacher') {
      const file = $('[data-key="photoFile"]', fieldsRoot)?.files?.[0];
      try { values.photo = await readPhoto(file); } catch (error) { return setError(error.message); }
      values.experience = Number(values.experience || 0);
      try { new Intl.DateTimeFormat('en', { timeZone: values.timezone }).format(new Date()); } catch { return setError('Enter a valid IANA time-zone identifier, such as Asia/Kolkata.'); }
      if (values.compensationAmountInr !== '') { values.compensationAmountInr = Number(values.compensationAmountInr); if (!values.compensationModel) return setError('Choose a compensation model for the agreed INR amount.'); }
      ['subjects', 'classes', 'syllabuses'].forEach(key => { values[key] = csv(values[key]); });
      if (currentEditor.id) Object.assign(data.teachers.find(t => t.id === currentEditor.id), values, { updatedAt: new Date().toISOString() });
      else data.teachers.push({ id: id(), ...values, createdAt: new Date().toISOString() });
      if (saveData()) { dialog.close(); showToast('Teacher profile saved in this browser prototype.'); }
      return;
    }
    if (currentEditor.type === 'student') {
      try { new Intl.DateTimeFormat('en', { timeZone: values.timezone }).format(new Date()); } catch { return setError('Enter a valid IANA time-zone identifier, such as Asia/Kolkata.'); }
      if (values.status === 'Active' && values.consentStatus !== 'Granted') return setError('Record granted parent consent before activating a student.');
      values.subjects = csv(values.subjects);
      if (currentEditor.id) Object.assign(data.students.find(s => s.id === currentEditor.id), values, { updatedAt: new Date().toISOString() });
      else data.students.push({ id: id(), studentReference: makeStudentRef(), ...values, createdAt: new Date().toISOString() });
      if (saveData()) { dialog.close(); showToast('Student record saved in this browser prototype.'); }
      return;
    }
    if (currentEditor.type === 'enquiry') {
      values.subjects = csv(values.subjects);
      if (currentEditor.id) Object.assign(data.enquiries.find(e => e.id === currentEditor.id), values, { updatedAt: new Date().toISOString() });
      else data.enquiries.push({ id: id(), reference: makeRef(), ...values, status: values.status || 'New', createdAt: new Date().toISOString() });
      if (saveData()) { dialog.close(); showToast('Enquiry saved.'); }
      return;
    }
    if (currentEditor.type === 'assignment') {
      const student = data.students.find(s => s.id === values.studentId);
      const teacher = data.teachers.find(t => t.id === values.teacherId);
      if (!student || !teacher) return setError('Choose a student and a suitable approved teacher.');
      if (!validTime(values.start, values.end)) return setError('The end time must be after the start time.');
      const existing = data.assignments.find(a => a.studentId === student.id && a.subject.toLowerCase() === values.subject.toLowerCase() && a.status === 'Active');
      if (existing) return setError('This student already has an active teacher for this subject. End that assignment before an authorised reassignment.');
      const conflict = slotConflicts({ teacherId: teacher.id, studentId: student.id, day: values.day, start: values.start, end: values.end });
      if (conflict) return setError(conflict);
      const assignment = { id: id(), studentId: student.id, teacherId: teacher.id, subject: values.subject, day: values.day, start: values.start, end: values.end, status: 'Active', createdAt: new Date().toISOString() };
      data.assignments.push(assignment); addHistory(`${student.name} · ${values.subject} assigned to ${teacher.name}.`, `${values.day} ${values.start}–${values.end} IST`);
      if (saveData()) { dialog.close(); showToast('One-to-one assignment confirmed.'); }
      return;
    }
    if (currentEditor.type === 'demo') {
      const source = baseForSource(values.source);
      const teacher = data.teachers.find(t => t.id === values.teacherId);
      if (!source || !teacher) return setError('Choose a valid enquiry or student and a suitable teacher.');
      const priorFreeDemo = data.demos.find(item => item.id !== currentEditor.context.rescheduleId && item.studentId === source.studentId && item.isFreeIntroductory !== false && ['Confirmed', 'Completed', 'Rescheduled'].includes(item.status));
      if (priorFreeDemo && !values.repeatFreeApproved) return setError('This student already used the free introductory demo. Record admin approval before scheduling another free demo.');
      if (!validTime(values.start, values.end)) return setError('The end time must be after the start time.');
      const dateDay = new Intl.DateTimeFormat('en-US', { weekday: 'long', timeZone: 'Asia/Kolkata' }).format(new Date(`${values.date}T12:00:00+05:30`));
      if (!timeFits(teacher.availability, dateDay, values.start, values.end)) return setError('The selected teacher is not available for this time.');
      const conflict = slotConflicts({ teacherId: teacher.id, studentId: source.studentId, date: values.date, start: values.start, end: values.end });
      if (conflict) return setError(conflict);
      const demo = { id: id(), enquiryId: source.enquiry?.id || '', enquiryReference: source.enquiryReference, studentId: source.studentId, studentName: source.studentName, parentName: source.parentName, parentPhone: source.parentPhone, teacherId: teacher.id, subject: values.subject, date: values.date, start: values.start, end: values.end, isFreeIntroductory: !values.repeatFreeApproved, repeatFreeApproved: Boolean(values.repeatFreeApproved), status: 'Confirmed', createdAt: new Date().toISOString() };
      if (values.repeatFreeApproved) addHistory(`Repeat free demo approved for ${source.studentName}.`, `${values.subject} · approval recorded in browser prototype`);
      data.demos.push(demo);
      if (currentEditor.context.rescheduleId) {
        const previousDemo = data.demos.find(item => item.id === currentEditor.context.rescheduleId);
        if (previousDemo) { previousDemo.status = 'Rescheduled'; previousDemo.rescheduledTo = demo.id; previousDemo.updatedAt = new Date().toISOString(); }
      }
      if (source.enquiry) source.enquiry.status = 'Demo Scheduled';
      if (saveData()) { dialog.close(); showToast('Demo confirmed locally. Parent and teacher notifications need an integration.'); }
      return;
    }
    if (currentEditor.type === 'session') {
      const assignment = data.assignments.find(a => a.id === values.assignmentId && a.status === 'Active');
      if (!assignment) return setError('Choose an active teacher assignment.');
      if (!validTime(values.start, values.end)) return setError('The end time must be after the start time.');
      const teacher = data.teachers.find(t => t.id === assignment.teacherId);
      const day = new Intl.DateTimeFormat('en-US', { weekday: 'long', timeZone: 'Asia/Kolkata' }).format(new Date(`${values.date}T12:00:00+05:30`));
      if (day !== assignment.day || values.start < assignment.start || values.end > assignment.end) return setError('Choose a time inside this assignment’s recurring day and slot.');
      if (!timeFits(teacher?.availability, day, values.start, values.end)) return setError(`${teacher?.name || 'Teacher'} is not available for this time.`);
      const conflict = slotConflicts({ teacherId: assignment.teacherId, studentId: assignment.studentId, date: values.date, start: values.start, end: values.end, ignoreAssignmentId: assignment.id, ignoreSessionId: currentEditor.id || '' });
      if (conflict) return setError(conflict);
      const record = { id: currentEditor.id || id(), assignmentId: assignment.id, studentId: assignment.studentId, teacherId: assignment.teacherId, subject: assignment.subject, date: values.date, start: values.start, end: values.end, recurrence: values.recurrence, status: currentEditor.id ? 'Rescheduled' : 'Scheduled', createdAt: currentEditor.id ? data.sessions.find(s => s.id === currentEditor.id)?.createdAt : new Date().toISOString(), updatedAt: new Date().toISOString() };
      if (currentEditor.id) Object.assign(data.sessions.find(s => s.id === currentEditor.id), record); else data.sessions.push(record);
      if (saveData()) { dialog.close(); showToast(currentEditor.id ? 'Class rescheduled.' : 'One-to-one class scheduled.'); }
    }
  }
  function closeAssignment(assignmentId) {
    const assignment = data.assignments.find(a => a.id === assignmentId);
    if (!assignment || assignment.status !== 'Active') return;
    const reason = prompt('Reason for ending/reassigning this teacher?');
    if (reason === null) return;
    if (!reason.trim()) return showToast('Add a reason to keep the assignment history useful.');
    assignment.status = 'Ended'; assignment.endedAt = new Date().toISOString(); assignment.endedReason = reason.trim();
    const student = data.students.find(s => s.id === assignment.studentId);
    addHistory(`${student?.name || 'Student'} · ${assignment.subject} assignment with ${teacherName(assignment.teacherId)} ended.`, reason.trim());
    if (saveData()) showToast('Assignment ended. You can now assign this subject to another teacher.');
  }
  function openDemoForEnquiry(enquiryId) { const enquiry = data.enquiries.find(e => e.id === enquiryId); if (!enquiry) return; openEditor('demo', null, { source: `enq:${enquiry.id}` }); }
  function setEnquiryStatus(idValue, status) {
    const enquiry = data.enquiries.find(e => e.id === idValue); if (!enquiry) return;
    if (status === 'Admitted') return admitEnquiry(enquiry);
    enquiry.status = status; enquiry.updatedAt = new Date().toISOString();
    if (saveData()) showToast(`Enquiry ${enquiry.reference} updated.`);
  }
  function teacherStudents(teacherId) {
    setView('assignments');
    const search = $('[data-search="assignments"]');
    if (search) { search.value = teacherName(teacherId); renderAssignments(); }
  }
  function teacherSchedule(teacherId) {
    setView('timetable');
    const search = $('#session-search'); if (search) { search.value = teacherName(teacherId); renderSessions(); }
  }
  function clickAction(button) {
    const actionName = button.dataset.action;
    const recordId = button.dataset.id;
    if (actionName === 'reset-prototype') { if (confirm('Clear all RISE local prototype records from this browser? This cannot be undone.')) { data = emptyData(); localStorage.removeItem(STORAGE_KEY); renderAll(); showToast('Local prototype records cleared.'); } return; }
    if (actionName === 'new-teacher') return openEditor('teacher');
    if (actionName === 'new-subject') return openEditor('subject');
    if (actionName === 'new-student') return openEditor('student');
    if (actionName === 'new-enquiry') return openEditor('enquiry');
    if (actionName === 'new-assignment') return openEditor('assignment');
    if (actionName === 'new-demo') return openEditor('demo');
    if (actionName === 'new-session') return openEditor('session');
    if (actionName === 'edit-teacher') return openEditor('teacher', data.teachers.find(t => t.id === recordId));
    if (actionName === 'edit-subject') return openEditor('subject', data.subjects.find(subject => subject.id === recordId));
    if (actionName === 'activate-subject' || actionName === 'deactivate-subject') { const subject = data.subjects.find(item => item.id === recordId); if (subject) { subject.status = actionName === 'activate-subject' ? 'Active' : 'Inactive'; saveData(); } return; }
    if (actionName === 'edit-student') return openEditor('student', data.students.find(s => s.id === recordId));
    if (actionName === 'edit-enquiry') return openEditor('enquiry', data.enquiries.find(e => e.id === recordId));
    if (actionName === 'approve-teacher') { const t = data.teachers.find(item => item.id === recordId); if (t) { t.status = 'Approved'; saveData(); showToast(`${t.name} approved.`); } return; }
    if (actionName === 'deactivate-teacher') { const t = data.teachers.find(item => item.id === recordId); if (t) { t.status = 'Inactive'; saveData(); showToast(`${t.name} deactivated.`); } return; }
    if (actionName === 'teacher-students') return teacherStudents(recordId);
    if (actionName === 'teacher-schedule') return teacherSchedule(recordId);
    if (actionName === 'admit-enquiry') { const e = data.enquiries.find(item => item.id === recordId); if (e) admitEnquiry(e); return; }
    if (actionName === 'schedule-enquiry-demo') return openDemoForEnquiry(recordId);
    if (actionName === 'end-assignment') return closeAssignment(recordId);
    if (actionName === 'activate-student' || actionName === 'pause-student') { const s = data.students.find(item => item.id === recordId); if (s) { if (actionName === 'activate-student' && s.consentStatus !== 'Granted') { showToast('Record parent consent before activating this student.'); return; } s.status = actionName === 'activate-student' ? 'Active' : 'Paused'; if (actionName === 'activate-student' && s.enquiryId) { const enquiry = data.enquiries.find(item => item.id === s.enquiryId); if (enquiry) enquiry.status = 'Admitted'; } saveData(); } return; }
    if (actionName === 'demo-cancel' || actionName === 'demo-complete') { const d = data.demos.find(item => item.id === recordId); if (d) { d.status = actionName === 'demo-cancel' ? 'Cancelled' : 'Completed'; d.updatedAt = new Date().toISOString(); if (d.status === 'Completed' && d.enquiryId) { const enquiry = data.enquiries.find(item => item.id === d.enquiryId); if (enquiry && enquiry.status !== 'Admitted') enquiry.status = 'Demo Completed'; } saveData(); showToast(`Demo ${d.status.toLowerCase()}.`); } return; }
    if (actionName === 'reschedule-demo') { const d = data.demos.find(item => item.id === recordId); if (!d) return; showToast('Choose a new slot. The old booking will be marked as rescheduled after the new slot is confirmed.'); return openEditor('demo', d, { source: String(d.studentId || '').startsWith('enq:') ? d.studentId : d.studentId ? `stu:${d.studentId}` : `enq:${d.enquiryId}`, subject: d.subject, date: d.date, start: d.start, end: d.end, rescheduleId: d.id }); }
    if (actionName === 'session-complete' || actionName === 'session-cancel') { const s = data.sessions.find(item => item.id === recordId); if (s) { s.status = actionName === 'session-complete' ? 'Completed' : 'Cancelled'; s.updatedAt = new Date().toISOString(); saveData(); } return; }
    if (actionName === 'reschedule-session') { const s = data.sessions.find(item => item.id === recordId); if (s) openEditor('session', s, { assignmentId: s.assignmentId, date: s.date, start: s.start, end: s.end, recurrence: s.recurrence }); }
  }

  document.addEventListener('click', event => {
    const nav = event.target.closest('[data-view]'); if (nav) return setView(nav.dataset.view);
    const viewLink = event.target.closest('[data-view-link]'); if (viewLink) return setView(viewLink.dataset.viewLink);
    const button = event.target.closest('[data-action]'); if (button) clickAction(button);
  });
  document.addEventListener('input', event => {
    if (event.target.matches('[data-search]')) {
      const key = event.target.dataset.search;
      ({ teachers: renderTeachers, subjects: renderSubjects, students: renderStudents, enquiries: renderEnquiries, assignments: renderAssignments, demos: renderDemos })[key]?.();
      if (key === 'sessions') renderSessions();
    }
  });
  document.addEventListener('change', event => {
    if (event.target.matches('[data-filter]')) renderAll();
    if (event.target.matches('[data-status-entity="enquiry"]')) setEnquiryStatus(event.target.dataset.id, event.target.value);
    if (event.target.matches('#timetable-date')) renderSessions();
    if (event.target.matches('[data-key]') && currentEditor && ['assignment', 'demo'].includes(currentEditor.type)) updateDynamicFields();
  });
  $('#sidebar-toggle').addEventListener('click', () => {
    const open = !$('#sidebar').classList.contains('open');
    $('#sidebar').classList.toggle('open', open);
    $('#sidebar-toggle').setAttribute('aria-expanded', String(open));
  });
  form.addEventListener('submit', submitEditor);
  dialog.addEventListener('click', event => { if (event.target === dialog) dialog.close(); });
  const apiState = $('[data-api-state]');
  if (apiState) apiState.textContent = window.RISE_CONFIG?.enquiryApiUrl ? 'Configured' : 'Not configured';
    const paymentApiState = $('#payment-api-state');
    if (paymentApiState) paymentApiState.textContent = (window.RISE_CONFIG?.platformApiBaseUrl || window.RISE_CONFIG?.paymentApiBaseUrl) ? 'Configured' : 'Not configured';
  const initialView = location.hash.slice(1);
  setView($(`#view-${initialView}`) ? initialView : 'dashboard');
  renderAll();
})();
