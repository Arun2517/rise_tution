// Add only verified RISE contact details before enabling contact actions.
window.RISE_CONFIG = {
  whatsappPhone: '', // International format, digits only (example: 919876543210)
  email: '',
  enquiryApiUrl: '', // Optional same-origin POST endpoint, e.g. '/api/v1/enquiries'
  platformApiBaseUrl: '', // Optional same-origin API for authenticated teacher, parent, and admin operations, e.g. '/api/v1'
  paymentApiBaseUrl: '' // Backward-compatible payment API base; prefer platformApiBaseUrl
};
