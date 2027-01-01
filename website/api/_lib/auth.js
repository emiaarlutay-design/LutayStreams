import { createHmac, timingSafeEqual } from 'node:crypto';

export const ADMIN_USER = 'lutay';
export const ADMIN_PASS = 'streams';
export const COOKIE_NAME = 'lutay_admin';
const WEEK_SECONDS = 60 * 60 * 24 * 7;

function secret() {
  return (
    process.env.ADMIN_SESSION_SECRET ||
    `lutaystreams-session-${ADMIN_USER}-${ADMIN_PASS}`
  );
}

function sign(payload) {
  return createHmac('sha256', secret()).update(payload).digest('hex');
}

function equal(a, b) {
  const left = Buffer.from(String(a));
  const right = Buffer.from(String(b));
  return left.length === right.length && timingSafeEqual(left, right);
}

export function credentialsValid(user, pass) {
  return equal(user, ADMIN_USER) && equal(pass, ADMIN_PASS);
}

export function makeSessionToken() {
  const exp = String(Math.floor(Date.now() / 1000) + WEEK_SECONDS);
  return `${exp}.${sign(exp)}`;
}

export function sessionValid(token) {
  if (typeof token !== 'string') return false;
  const dot = token.indexOf('.');
  if (dot < 1) return false;
  const exp = token.slice(0, dot);
  const sig = token.slice(dot + 1);
  if (!/^\d+$/.test(exp) || Number(exp) < Math.floor(Date.now() / 1000)) {
    return false;
  }
  return equal(sig, sign(exp));
}

export function readCookie(header, name) {
  for (const part of String(header || '').split(';')) {
    const idx = part.indexOf('=');
    if (idx < 0) continue;
    if (part.slice(0, idx).trim() === name) {
      return decodeURIComponent(part.slice(idx + 1).trim());
    }
  }
  return null;
}

export function isAdmin(req) {
  return sessionValid(readCookie(req.headers.cookie, COOKIE_NAME));
}

export function sessionCookie(token) {
  return `${COOKIE_NAME}=${encodeURIComponent(token)}; HttpOnly; SameSite=Lax; Path=/; Max-Age=${WEEK_SECONDS}`;
}

export function clearCookie() {
  return `${COOKIE_NAME}=; HttpOnly; SameSite=Lax; Path=/; Max-Age=0`;
}

export function json(res, status, body, headers = {}) {
  res.status(status);
  res.setHeader('Content-Type', 'application/json; charset=utf-8');
  for (const [key, value] of Object.entries(headers)) {
    res.setHeader(key, value);
  }
  res.end(JSON.stringify(body));
}
