import {
  credentialsValid,
  json,
  makeSessionToken,
  sessionCookie,
} from './_lib/auth.js';

export default async function handler(req, res) {
  if (req.method !== 'POST') {
    return json(res, 405, { error: 'Method not allowed' });
  }
  let body = req.body;
  if (typeof body === 'string') {
    try {
      body = JSON.parse(body);
    } catch (_) {
      body = {};
    }
  }
  const { username, password } = body ?? {};
  if (!credentialsValid(username, password)) {
    return json(res, 401, { error: 'Invalid username or password' });
  }
  return json(res, 200, { ok: true }, {
    'Set-Cookie': sessionCookie(makeSessionToken()),
  });
}
