(() => {
  'use strict';
  const config = window.RISE_CONFIG || {};
  const url = String(config.supabaseUrl || '').replace(/\/$/, '');
  const key = String(config.supabaseAnonKey || '');
  const slot = 'rise-pilot-auth-v1';
  const read = () => { try { return JSON.parse(sessionStorage.getItem(slot) || 'null'); } catch { return null; } };
  const save = value => value ? sessionStorage.setItem(slot, JSON.stringify(value)) : sessionStorage.removeItem(slot);
  async function request(path, options = {}, token = '') {
    if (!url || !key) throw new Error('Supabase public configuration is missing from this build.');
    const response = await fetch(`${url}${path}`, {
      ...options,
      headers: { apikey: key, ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(options.body ? { 'Content-Type': 'application/json' } : {}), ...(options.headers || {}) }
    });
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(body.msg || body.message || body.error_description || body.error || `Supabase returned ${response.status}.`);
    return body;
  }
  async function session() {
    let value = read();
    if (!value?.access_token) return null;
    if (Number(value.expires_at || 0) < Math.floor(Date.now() / 1000) + 30) {
      if (!value.refresh_token) { save(null); return null; }
      try {
        const refreshed = await request('/auth/v1/token?grant_type=refresh_token', { method: 'POST', body: JSON.stringify({ refresh_token: value.refresh_token }) });
        value = { ...refreshed, expires_at: Math.floor(Date.now() / 1000) + Number(refreshed.expires_in || 3600) };
        save(value);
      } catch { save(null); return null; }
    }
    try {
      const user = await request('/auth/v1/user', {}, value.access_token);
      return { ...value, user };
    } catch { save(null); return null; }
  }
  async function signIn(email, password) {
    const value = await request('/auth/v1/token?grant_type=password', { method: 'POST', body: JSON.stringify({ email, password }) });
    save({ ...value, expires_at: Math.floor(Date.now() / 1000) + Number(value.expires_in || 3600) });
    return value;
  }
  async function signOut() {
    const value = read();
    try { if (value?.access_token) await request('/auth/v1/logout', { method: 'POST' }, value.access_token); } catch {} finally { save(null); }
  }
  async function rpc(name, args = {}, current = null) {
    const active = current || await session();
    if (!active?.access_token) throw new Error('Your session has expired. Sign in again.');
    return request(`/rest/v1/rpc/${encodeURIComponent(name)}`, { method: 'POST', body: JSON.stringify(args) }, active.access_token);
  }
  window.RISE_PILOT = { session, signIn, signOut, rpc };
})();
