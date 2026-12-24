(() => {
  'use strict';
  const base = String(window.RISE_CONFIG?.platformApiBaseUrl || window.RISE_CONFIG?.paymentApiBaseUrl || '').replace(/\/$/, '');
  const $ = (s, root = document) => root.querySelector(s);
  const $$ = (s, root = document) => [...root.querySelectorAll(s)];
  let invoices = []; let selected = null; let paymentOptions = null; let chosenMethod = 'bank_transfer';
  let csrfToken = '';
  const notice = (text, error = false) => { const node = $('#portal-notice'); node.textContent = text; node.classList.toggle('error', error); };
  const esc = value => String(value ?? '').replace(/[&<>"']/g, ch => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[ch]));
  const money = n => new Intl.NumberFormat('en-IN', { style:'currency', currency:'INR' }).format(Number(n || 0));
  const date = v => v ? new Date(v).toLocaleDateString('en-IN', { timeZone:'Asia/Kolkata' }) : '—';
  async function get(path) { const response = await fetch(`${base}${path}`, { credentials:'same-origin' }); if (!response.ok) throw new Error(response.status === 401 ? 'Sign in to the secure parent portal to view payment information.' : `Payment service returned ${response.status}.`); return response.json(); }
  async function postProof(invoice, formData, progress) {
    return new Promise((resolve, reject) => {
      const xhr = new XMLHttpRequest(); xhr.open('POST', `${base}/parent/invoices/${encodeURIComponent(invoice.id)}/payments`); xhr.withCredentials = true; if (csrfToken) xhr.setRequestHeader('X-CSRF-Token', csrfToken);
      xhr.upload.onprogress = event => { if (event.lengthComputable) { progress.value = Math.round(event.loaded / event.total * 100); progress.hidden = false; } };
      xhr.onload = () => { let body = {}; try { body = JSON.parse(xhr.responseText); } catch {} if (xhr.status >= 200 && xhr.status < 300) resolve(body); else reject(new Error(body.message || `Upload failed (${xhr.status}).`)); };
      xhr.onerror = () => reject(new Error('Upload could not reach the payment service.')); xhr.send(formData);
    });
  }
  function copy(value, button) { navigator.clipboard?.writeText(value).then(() => { const old = button.textContent; button.textContent = 'Copied'; setTimeout(() => button.textContent = old, 1200); }).catch(() => {}); }
  function renderInvoices() {
    const host = $('#invoice-list');
    if (!invoices.length) { host.innerHTML = '<div class="empty-card">No invoices are available for this parent account.</div>'; return; }
    host.innerHTML = invoices.map(i => `<button class="invoice-card ${selected?.id === i.id ? 'chosen' : ''}" type="button" data-invoice-id="${esc(i.id)}"><span><b>${esc(i.invoiceNumber)}</b><small>${esc(i.studentName)} · ${esc(i.academicMonth)}</small></span><span><b>${money(i.balanceAmount)}</b><small>${esc(String(i.status).replaceAll('_',' '))}</small></span></button>`).join('');
    host.querySelectorAll('[data-invoice-id]').forEach(button => button.addEventListener('click', () => selectInvoice(button.dataset.invoiceId)));
  }
  function renderSelected() {
    const host = $('#selected-summary');
    if (!selected) { $('#selected-number').textContent = 'Choose an invoice'; host.textContent = 'Invoice details appear here after sign-in.'; return; }
    $('#selected-number').textContent = selected.invoiceNumber;
    host.innerHTML = `<p><b>Student:</b> ${esc(selected.studentName)}<br><b>Billing month:</b> ${esc(selected.academicMonth)}<br><b>Due:</b> ${date(selected.dueDate)}<br><b>Status:</b> ${esc(String(selected.status).replaceAll('_',' '))}</p><ul>${(selected.items || []).map(i => `<li>${esc(i.subjectName)} <b>${money(i.amount)}</b></li>`).join('')}</ul><div class="amount-line"><span>Invoice total</span><b>${money(selected.payableAmount)}</b></div><div class="amount-line"><span>Verified payments</span><b>${money(selected.paidAmount)}</b></div><div class="amount-line balance"><span>Balance due</span><b>${money(selected.balanceAmount)}</b></div>`;
    const form = $('#proof-form'); const paymentReady = paymentOptions && (paymentOptions.bankTransferEnabled || paymentOptions.upiEnabled); form.querySelectorAll('input,select,textarea,button').forEach(el => { el.disabled = !(selected.balanceAmount > 0 && paymentReady); });
    if (form.elements.amountPaid) { form.elements.amountPaid.max = selected.balanceAmount; form.elements.amountPaid.value = selected.balanceAmount > 0 ? selected.balanceAmount : ''; }
    form.elements.paymentMethod.value = chosenMethod; renderPaymentOptions();
  }
  function selectInvoice(id) { selected = invoices.find(i => i.id === id) || null; renderInvoices(); renderSelected(); }
  function renderPaymentOptions() {
    const bank = paymentOptions?.bankTransferEnabled; const upi = paymentOptions?.upiEnabled;
    if (chosenMethod === 'bank_transfer' && !bank && upi) chosenMethod = 'upi_qr';
    if (chosenMethod === 'upi_qr' && !upi && bank) chosenMethod = 'bank_transfer';
    $('#bank-details').innerHTML = bank ? [ ['Account holder',paymentOptions.accountHolderName],['Bank',paymentOptions.bankName],['Account number',paymentOptions.accountNumber],['IFSC',paymentOptions.ifscCode],['Branch',paymentOptions.branchName] ].map(([label,value]) => `<div class="detail-row"><dt>${esc(label)}</dt><dd>${esc(value || '—')}${['Account number','IFSC'].includes(label) ? `<button type="button" class="copy-button" data-copy="${esc(value)}">Copy</button>` : ''}</dd></div>`).join('') : '<p class="unconfigured">Bank transfer is not currently available.</p>';
    $('#upi-details').innerHTML = upi ? `<p><b>UPI ID:</b> ${esc(paymentOptions.upiId)} <button type="button" class="copy-button" data-copy="${esc(paymentOptions.upiId)}">Copy</button></p><p>Pay exactly <b>${money(selected?.balanceAmount)}</b></p>${esc(paymentOptions.paymentInstructions || '')}` : '<p class="unconfigured">UPI payment is not currently available.</p>';
    const slot = $('#upi-qr-slot'); slot.replaceChildren(); if (upi && paymentOptions.qrImageUrl) { const img = new Image(); img.src = paymentOptions.qrImageUrl; img.alt = 'RISE configured UPI QR code. Scan with your UPI app and pay the displayed amount.'; slot.append(img); } else slot.textContent = 'RISE UPI QR appears here when configured.';
    $$('.method-tab').forEach(button => { button.disabled = !(button.dataset.method === 'bank_transfer' ? bank : upi); button.classList.toggle('active', button.dataset.method === chosenMethod); });
    const methodSelect = $('#proof-form').elements.paymentMethod;
    [...methodSelect.options].forEach(option => { option.disabled = option.value === 'bank_transfer' ? !bank : !upi; });
    methodSelect.value = chosenMethod;
    $('#bank-panel').hidden = chosenMethod !== 'bank_transfer'; $('#upi-panel').hidden = chosenMethod !== 'upi_qr';
  }
  document.addEventListener('click', event => { const button = event.target.closest('[data-copy]'); if (button) copy(button.dataset.copy, button); });
  $$('.method-tab').forEach(button => button.addEventListener('click', () => { chosenMethod = button.dataset.method; $('#proof-form').elements.paymentMethod.value = chosenMethod; renderPaymentOptions(); }));
  $('#proof-file').addEventListener('change', event => {
    const file = event.target.files[0]; const host = $('#file-preview'); host.replaceChildren(); if (!file) return;
    const allowed = ['image/jpeg','image/png','application/pdf']; if (!allowed.includes(file.type) || file.size > 10 * 1024 * 1024) { event.target.value = ''; host.textContent = 'Choose a JPG, JPEG, PNG, or PDF file up to 10 MB.'; return; }
    if (file.type.startsWith('image/')) { const img = new Image(); img.alt = `Selected payment proof: ${file.name}`; img.src = URL.createObjectURL(file); img.onload = () => URL.revokeObjectURL(img.src); host.append(img); }
    else host.textContent = `Selected PDF: ${file.name}`;
  });
  $('#proof-form').addEventListener('submit', async event => {
    event.preventDefault(); if (!selected || !base) return;
    const form = event.currentTarget; const file = form.elements.proof.files[0]; const amount = Number(form.elements.amountPaid.value);
    if (!file || !amount || amount > Number(selected.balanceAmount) || (!paymentOptions.partialPaymentsEnabled && amount < Number(selected.balanceAmount))) { notice(paymentOptions.partialPaymentsEnabled ? 'Choose proof and enter an amount no greater than the current invoice balance.' : 'Enter the full invoice balance. Partial payments are currently disabled.', true); return; }
    const data = new FormData(form); data.delete('proof'); data.append('proof', file); data.append('invoiceId', selected.id);
    const submit = form.querySelector('[type="submit"]'); submit.disabled = true;
    try { await postProof(selected, data, $('#upload-progress')); form.reset(); $('#file-preview').replaceChildren(); try { await refresh(); } catch {} notice('Your payment proof has been submitted successfully. RISE will verify your payment and update your invoice status.'); }
    catch (error) { notice(error.message, true); }
    finally { renderSelected(); }
  });
  async function refresh() {
    const [invoiceData, optionsData, historyData] = await Promise.all([get('/parent/invoices'), get('/parent/payment-options'), get('/parent/payments')]);
    invoices = Array.isArray(invoiceData) ? invoiceData : invoiceData.invoices || []; paymentOptions = optionsData; selected = invoices.find(i => i.id === selected?.id) || invoices[0] || null;
    $('#total-payable').textContent = money(invoices.reduce((sum, item) => sum + Number(item.payableAmount || 0), 0));
    $('#total-paid').textContent = money(invoices.reduce((sum, item) => sum + Number(item.paidAmount || 0), 0));
    $('#total-balance').textContent = money(invoices.reduce((sum, item) => sum + Number(item.balanceAmount || 0), 0));
    renderInvoices(); renderSelected();
    const history = Array.isArray(historyData) ? historyData : historyData.payments || [];
    $('#payment-history').innerHTML = history.length ? history.map(p => `<article class="history-entry"><div><b>${esc(p.invoiceNumber)} · ${money(p.claimedAmount)}</b><span>${date(p.submittedAt)} · ${esc(p.paymentMethod)} · ${esc(p.status.replaceAll('_',' '))}</span>${p.rejectionReason ? `<p>RISE response: ${esc(p.rejectionReason)}</p>` : ''}</div>${p.receipt?.downloadUrl ? `<a class="receipt-link" href="${esc(p.receipt.downloadUrl)}" target="_blank" rel="noopener">Download receipt</a>` : ''}</article>`).join('') : '<p>No payment submissions yet.</p>';
    notice('You are viewing invoices and payment details linked to your parent account.');
  }
  function safeMeet(value) { try { const url = new URL(value); return url.protocol === 'https:' && url.hostname === 'meet.google.com' ? url.href : ''; } catch { return ''; } }
  async function loadParentSchedule(view) {
    const params = new URLSearchParams({ view }); if ($('#parent-timetable-date').value) params.set('date', $('#parent-timetable-date').value);
    const data = await get(`/parent/classes?${params}`); const list = data.classes || [];
    $('#parent-classes-table').innerHTML = list.map(c => {
      const safe = safeMeet(c.googleMeetUrl);
      return `<tr><td>${date(c.startsAt)}<span class="parent-secondary">${new Date(c.startsAt).toLocaleTimeString('en-IN',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit'})}–${new Date(c.endsAt).toLocaleTimeString('en-IN',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit'})} IST</span></td><td>${esc(c.studentName)}</td><td>${esc(c.teacherName)}</td><td>${esc(c.subjectName)}</td><td>${esc(c.status)}</td><td>${safe ? `<a class="join-class" href="${esc(safe)}" target="_blank" rel="noopener noreferrer">Join class ↗</a>` : 'Link not available'}</td></tr>`;
    }).join(''); $('#parent-classes-empty').hidden = list.length > 0;
    const reports = await get('/parent/progress-reports'); const items = reports.reports || [];
    $('#parent-progress-list').innerHTML = items.length ? items.map(r => `<article class="history-entry"><div><b>${esc(r.studentName)} · ${esc(r.subjectName)}</b><span>${date(r.createdAt)} · Approved</span><p>${esc(r.topicsCovered || '')}</p>${r.homeworkAssigned ? `<p><b>Homework:</b> ${esc(r.homeworkAssigned)}</p>` : ''}</div></article>`).join('') : '<p>No approved progress reports have been shared yet.</p>';
  }
  $$('[data-parent-view]').forEach(button => button.addEventListener('click', async () => {
    const schedule = button.dataset.parentView === 'schedule'; $$('[data-parent-view]').forEach(item => item.classList.toggle('active', item === button));
    $('.parent-totals').hidden = schedule; $('.portal-grid').hidden = schedule; $('#parent-view-schedule').hidden = !schedule;
    if (schedule) try { await loadParentSchedule($('[data-parent-timetable].active')?.dataset.parentTimetable || 'weekly'); } catch (error) { notice(error.message, true); }
  }));
  $$('[data-parent-timetable]').forEach(button => button.addEventListener('click', async () => {
    $$('[data-parent-timetable]').forEach(item => item.classList.toggle('active', item === button));
    try { const params = new URLSearchParams({ view: button.dataset.parentTimetable }); if ($('#parent-timetable-date').value) params.set('date', $('#parent-timetable-date').value); const data = await get(`/parent/classes?${params}`); const list = data.classes || []; $('#parent-classes-table').innerHTML = list.map(c => { const safe=safeMeet(c.googleMeetUrl); return `<tr><td>${date(c.startsAt)}<span class="parent-secondary">${new Date(c.startsAt).toLocaleTimeString('en-IN',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit'})}–${new Date(c.endsAt).toLocaleTimeString('en-IN',{timeZone:'Asia/Kolkata',hour:'2-digit',minute:'2-digit'})} IST</span></td><td>${esc(c.studentName)}</td><td>${esc(c.teacherName)}</td><td>${esc(c.subjectName)}</td><td>${esc(c.status)}</td><td>${safe?`<a class="join-class" href="${esc(safe)}" target="_blank" rel="noopener noreferrer">Join class ↗</a>`:'Link not available'}</td></tr>`; }).join(''); $('#parent-classes-empty').hidden=list.length>0; } catch(error) { notice(error.message,true); }
  }));
  $('#parent-timetable-date').addEventListener('change', () => { const view=$('[data-parent-timetable].active')?.dataset.parentTimetable||'weekly'; const button=$(`[data-parent-timetable="${view}"]`); button?.click(); });
  async function init() {
    if (!base) return;
    notice('Checking secure parent access…');
    try { const session = await get('/parent/session'); if (!session.authenticated || session.role !== 'parent') throw new Error('Sign in with your RISE parent account to continue.'); csrfToken = session.csrfToken || ''; await refresh(); }
    catch (error) { notice(error.message, true); }
  }
  init();
})();
