import { isAdmin, json } from './_lib/auth.js';
import { loadLinks, saveLinks } from './_lib/links.js';

export default async function handler(req, res) {
  if (req.method === 'GET') {
    try {
      return json(res, 200, {
        ...(await loadLinks()),
        authenticated: isAdmin(req),
      });
    } catch (error) {
      return json(res, 500, { error: error.message || 'Could not load links' });
    }
  }
  if (req.method !== 'POST') {
    return json(res, 405, { error: 'Method not allowed' });
  }
  if (!isAdmin(req)) {
    return json(res, 401, { error: 'Admin sign-in required' });
  }
  let body = req.body;
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch (_) {
      body = {};
    }
  }
  try {
    const saved = await saveLinks(body ?? {});
    return json(res, 200, { ok: true, links: saved });
  } catch (error) {
    return json(res, error.status || 500, {
      error: error.message || 'Could not save links',
    });
  }
}
