(() => {
  'use strict';
  const base = String(window.RISE_CONFIG?.platformApiBaseUrl || window.RISE_CONFIG?.paymentApiBaseUrl || '').replace(/\/$/, '');
  const $ = (s, root = document) => root.querySelector(s);
  const $$ = (s, root = document) => [...root.querySelectorAll(s)];
  const status = $('[data-payment-connection]');
  const form = $('#payment-settings-form');
  const dialog = $('#proof-review-dialog');
  let activeProof = null;
  let adminReady = false;
  let csrfToken = '';
  const money = n => new Intl.NumberFormat('en-IN', { style: 'currency', currency: 'INR' }).format(Number(n || 0));
  const esc = value => String(value ?? '').replace(/[&<>"']/g, ch => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[ch]));
  const message = (text, error = false) => { if (status) { status.textContent = text; status.classList.toggle('is-error', error); } };
  const toast = text => { const node = $('#toast'); if (node) { node.textContent = text; node.classList.add('show'); setTimeout(() => node.classList.remove('show'), 3600); } };
  const setEnabled = enabled => $$('[data-payment-action], #payment-settings-form input, #payment-settings-form textarea, #payment-settings-form button').forEach(el => { if (el.type !== 'file' || enabled) el.disabled = !enabled; });
  async function request(path, options = {}) {
    if (!base) throw new Error('Payment API is not configured.');
    const headers = new Headers(options.headers || {});
    if (csrfToken && options.method && options.method !== 'GET') headers.set('X-CSRF-Token', csrfToken);
    if (options.body && !(options.body instanceof FormData)) headers.set('Content-Type', 'application/json');
    const response = await fetch(`${base}${path}`, { ...options, headers, credentials: 'same-origin' });
    if (!response.ok) { let detail = ''; try { detail = (await response.json()).message || ''; } catch {} throw new Error(detail || `Request failed (${response.status}).`); }
    if (response.status === 204) return null;
    return response.json();
  }
  const rows = (selector, values, render, emptySelector) => {
    const body = $(selector); if (!body) return;
    body.innerHTML = values.map(render).join('');
    const empty = $(emptySelector); if (empty) empty.hidden = values.length > 0;
  };
  const fmtDate = v => v ? new Date(v).toLocaleDateString('en-IN', { timeZone: 'Asia/Kolkata' }) : '—';
  async function loadInvoices() {
    const params = new URLSearchParams(); if ($('#invoice-month')?.value) params.set('month', $('#invoice-month').value);
    if ($('#invoice-status-filter')?.value && $('#invoice-status-filter').value !== 'all') params.set('status', $('#invoice-status-filter').value);
    const result = await request(`/admin/invoices?${params}`);
    const list = Array.isArray(result) ? result : result.invoices || [];
    rows('#payment-invoices-table', list, i => `<tr><td class="cell-primary">${esc(i.invoiceNumber)}</td><td>${esc(i.studentName)}<span class="cell-secondary">${esc(i.parentName)}</span></td><td>${esc(i.academicMonth)}</td><td>${(i.items || []).map(x => `${esc(x.subjectName)} ${money(x.amount)}`).join('<br>')}</td><td>${money(i.payableAmount)}</td><td>${money(i.paidAmount)}</td><td>${money(i.balanceAmount)}</td><td>${fmtDate(i.dueDate)}</td><td><span class="status-pill status-${esc(i.status)}">${esc(String(i.status || '').replaceAll('_', ' '))}</span></td></tr>`, '[data-empty-invoices]');
  }
  async function loadFeeRates() {
    const result = await request('/admin/fee-rates'); const list = Array.isArray(result) ? result : result.feeRates || [];
    rows('#fee-rates-table', list, i => `<tr><td>${esc(i.subjectName)}</td><td>${esc(i.classLevelName)}</td><td>${money(i.monthlyAmount)}</td><td>${fmtDate(i.effectiveFrom)}</td><td>${fmtDate(i.effectiveUntil)}</td><td>${esc(i.active ? 'Active' : 'Inactive')}</td></tr>`, '[data-empty-fees]');
  }
  async function loadProofs() {
    const params = new URLSearchParams(); const filter = $('#proof-status-filter')?.value; if (filter && filter !== 'all') params.set('status', filter);
    const q = $('#proof-search')?.value.trim(); if (q) params.set('q', q);
    const result = await request(`/admin/payment-proofs?${params}`); const list = Array.isArray(result) ? result : result.proofs || [];
    const count = $('[data-count="payment-verification"]'); if (count) count.textContent = list.filter(p => p.status === 'verification_pending').length;
    rows('#payment-proofs-table', list, p => `<tr><td>${fmtDate(p.submittedAt)}</td><td>${esc(p.studentName)}<span class="cell-secondary">${esc(p.parentName)}</span></td><td class="cell-primary">${esc(p.invoiceNumber)}</td><td>${money(p.claimedAmount)}</td><td>${esc(p.paymentMethod)}</td><td>${esc(p.transactionReference)}</td><td><button class="mini-action" data-payment-action="review-proof" data-id="${esc(p.paymentId)}">Preview</button></td><td><span class="status-pill status-${esc(p.status)}">${esc(p.status.replaceAll('_', ' '))}</span></td><td><button class="mini-action" data-payment-action="review-proof" data-id="${esc(p.paymentId)}">Review</button></td></tr>`, '[data-empty-proofs]');
  }
  async function loadSettings() {
    const data = await request('/admin/payment-settings'); const f = form.elements;
    ['bankTransferEnabled','upiEnabled','partialPaymentsEnabled'].forEach(k => { if (f[k]) f[k].checked = Boolean(data[k]); });
    ['accountHolderName','bankName','accountNumber','ifscCode','branchName','upiId','paymentInstructions'].forEach(k => { if (f[k]) f[k].value = data[k] || ''; });
    const preview = $('#admin-qr-preview'); preview.replaceChildren();
    if (data.qrPreviewUrl) { const img = new Image(); img.src = data.qrPreviewUrl; img.alt = 'Configured UPI QR code'; preview.append(img); }
    else preview.textContent = 'No QR code configured';
    renderSettingsPreview();
  }
  function renderSettingsPreview() {
    const box = $('#payment-settings-preview'); if (!box || !form) return;
    const f = form.elements; const parts = [];
    if (f.bankTransferEnabled.checked) parts.push(`<b>Bank transfer</b><br>${esc(f.accountHolderName.value || 'Account holder')} · ${esc(f.bankName.value || 'Bank')}<br>Account ${esc(f.accountNumber.value || '—')} · IFSC ${esc(f.ifscCode.value || '—')}<br>${esc(f.branchName.value || '')}`);
    if (f.upiEnabled.checked) parts.push(`<b>UPI</b><br>${esc(f.upiId.value || 'UPI ID')}<br>${esc(f.paymentInstructions.value || '')}`);
    box.innerHTML = parts.length ? parts.join('<hr>') : 'Both payment methods are disabled. Parents will not see payment instructions.';
  }
  async function loadReport() {
    const month = $('#report-month')?.value; if (!month) throw new Error('Choose a month and year.');
    const data = await request(`/admin/financial-reports?month=${encodeURIComponent(month)}`);
    const map = { invoices: data.invoiceCount, collected: money(data.verifiedCollected), pending: money(data.pendingClaimed), outstanding: money(data.outstanding), overdue: data.overdueCount, rejected: data.rejectedCount };
    Object.entries(map).forEach(([key, value]) => { const el = $(`[data-payment-metric="${key}"]`); if (el) el.textContent = value ?? '0'; });
  }
  async function refreshAll() { await Promise.allSettled([loadInvoices(), loadFeeRates(), loadProofs()]); }
  async function openProof(id) {
    const data = await request(`/admin/payments/${encodeURIComponent(id)}`); activeProof = data.payment || data;
    const p = activeProof; $('#proof-dialog-title').textContent = `${p.invoiceNumber || 'Payment proof'} · ${money(p.claimedAmount)}`;
    const area = $('#proof-dialog-content'); area.replaceChildren();
    const link = document.createElement('a'); link.href = p.proof?.downloadUrl || p.proof?.previewUrl || '#'; link.target = '_blank'; link.rel = 'noopener'; link.textContent = 'Open or download private proof'; link.className = 'proof-download';
    if (p.proof?.mimeType?.startsWith('image/')) { const img = new Image(); img.src = p.proof.previewUrl; img.alt = `Payment proof for invoice ${p.invoiceNumber}`; img.className = 'proof-preview-image'; area.append(img); }
    else if (p.proof?.mimeType === 'application/pdf' && p.proof.previewUrl) { const frame = document.createElement('iframe'); frame.src = p.proof.previewUrl; frame.title = `Payment proof PDF for ${p.invoiceNumber}`; frame.className = 'proof-preview-pdf'; area.append(frame); }
    area.append(link); $('#verified-amount').value = p.claimedAmount || ''; $('#verification-note').value = ''; $('#rejection-reason').value = '';
    dialog.showModal();
  }
  async function decide(decision) {
    if (!activeProof) return;
    const body = { decision, internalNote: $('#verification-note').value.trim() };
    if (decision === 'approved') { body.verifiedAmount = Number($('#verified-amount').value); if (!(body.verifiedAmount > 0)) throw new Error('Enter the amount verified against the bank or UPI account.'); }
    else { body.rejectionReason = $('#rejection-reason').value.trim(); if (!body.rejectionReason) throw new Error('Add a rejection reason for the parent.'); }
    const result = await request(`/admin/payments/${encodeURIComponent(activeProof.id || activeProof.paymentId)}/verify`, { method: 'POST', body: JSON.stringify(body) });
    dialog.close(); toast(decision === 'approved' ? `Payment verified. Receipt ${result.receipt?.receiptNumber || 'created'} is available to the parent.` : 'Proof rejected. The invoice remains unpaid and the parent can resubmit.'); await refreshAll();
  }
  document.addEventListener('click', async event => {
    const action = event.target.closest('[data-payment-action]'); if (!action || action.disabled) return;
    try {
      switch (action.dataset.paymentAction) {
        case 'generate-invoices': { const month = $('#invoice-month').value; if (!month) throw new Error('Choose an academic month first.'); await request('/admin/invoices/generate', { method: 'POST', body: JSON.stringify({ academicMonth: month }) }); toast('Monthly invoices generated.'); await loadInvoices(); break; }
        case 'new-fee-rate': {
          const options = await request('/admin/fee-rate-options');
          const f = $('#fee-rate-form');
          f.elements.subjectId.innerHTML = (options.subjects || []).map(x => `<option value="${esc(x.id)}">${esc(x.name)}</option>`).join('');
          f.elements.classLevelId.innerHTML = (options.classLevels || []).map(x => `<option value="${esc(x.id)}">${esc(x.name)}</option>`).join('');
          $('#fee-rate-dialog')?.showModal(); break;
        }
        case 'manage-fees': document.querySelector('[data-view="invoices"]')?.click(); break;
        case 'load-report': await loadReport(); break;
        case 'review-proof': await openProof(action.dataset.id); break;
        case 'approve-proof': await decide('approved'); break;
        case 'reject-proof': await decide('rejected'); break;
      }
    } catch (error) { toast(error.message || 'Payment request failed.'); }
  });
  $$('[data-proof-close]').forEach(button => button.addEventListener('click', () => dialog.close()));
  $$('[data-fee-close]').forEach(button => button.addEventListener('click', () => $('#fee-rate-dialog').close()));
  $('#proof-status-filter')?.addEventListener('change', () => loadProofs().catch(e => toast(e.message)));
  $('#proof-search')?.addEventListener('input', () => { clearTimeout(window.riseProofSearchTimer); window.riseProofSearchTimer = setTimeout(() => loadProofs().catch(e => toast(e.message)), 300); });
  ['invoice-month','invoice-status-filter'].forEach(id => $(`#${id}`)?.addEventListener('change', () => loadInvoices().catch(e => toast(e.message))));
  form?.addEventListener('submit', async event => {
    event.preventDefault(); if (!adminReady) return;
    try { await request('/admin/payment-settings', { method: 'PUT', body: new FormData(form) }); toast('Payment settings saved securely.'); await loadSettings(); }
    catch (error) { message(error.message, true); }
  });
  form?.addEventListener('input', renderSettingsPreview);
  form?.addEventListener('change', event => {
    if (event.target.name === 'upiQr' && event.target.files[0]) {
      const file = event.target.files[0];
      if (!['image/png','image/jpeg','image/webp'].includes(file.type) || file.size > 10 * 1024 * 1024) { event.target.value = ''; toast('Choose a PNG, JPEG, or WebP QR image up to 10 MB.'); return; }
      const host = $('#admin-qr-preview'); host.replaceChildren(); const img = new Image(); img.src = URL.createObjectURL(file); img.alt = 'Selected UPI QR code preview'; img.onload = () => URL.revokeObjectURL(img.src); host.append(img);
    }
    renderSettingsPreview();
  });
  $('#fee-rate-form')?.addEventListener('submit', async event => {
    event.preventDefault(); const f = event.currentTarget; const body = Object.fromEntries(new FormData(f)); body.monthlyAmount = Number(body.monthlyAmount);
    try { await request('/admin/fee-rates', { method: 'POST', body: JSON.stringify(body) }); $('#fee-rate-dialog').close(); f.reset(); await loadFeeRates(); toast('Fee rate saved.'); }
    catch (error) { $('#fee-rate-error').textContent = error.message; }
  });
  async function init() {
    if (!base) { message('Payment API is not configured. Settings, invoices, reports, and proof review remain unavailable.'); return; }
    message('Checking authenticated administrator access…');
    try {
      const identity = await request('/admin/session'); if (identity.role !== 'admin') throw new Error('An authorised administrator session is required.');
      csrfToken = identity.csrfToken || '';
      adminReady = true; setEnabled(true); message(`Authenticated as ${identity.displayName || 'RISE administrator'}.`);
      await Promise.allSettled([loadSettings(), loadInvoices(), loadFeeRates(), loadProofs()]);
      const month = new Date().toISOString().slice(0, 7); if ($('#report-month')) $('#report-month').value = month;
      await loadReport().catch(() => {});
    } catch (error) { message(error.message, true); setEnabled(false); }
  }
  init();
})();
