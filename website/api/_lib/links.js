import { readFile } from 'node:fs/promises';

const BLOB_KEY = 'lutaystreams-links.json';
const OS_KEYS = ['android', 'ios', 'windows'];
const MAX_URL = 2048;

function defaults() {
  return { android: '', ios: '', windows: '' };
}

export function hasBlobStorage() {
  return Boolean(
    process.env.BLOB_READ_WRITE_TOKEN ||
      (process.env.BLOB_STORE_ID && process.env.VERCEL_OIDC_TOKEN),
  );
}

async function blobAccess(method, pathname, body, options = {}) {
  const blob = await import('@vercel/blob');
  const errors = [];
  // The store's access mode is fixed at creation. Private is tried first and
  // public is used automatically if the store reports a visibility mismatch.
  for (const access of ['private', 'public']) {
    try {
      return body === undefined
        ? await blob[method](pathname, { ...options, access })
        : await blob[method](pathname, body, { ...options, access });
    } catch (error) {
      errors.push(error);
      if (!/access/i.test(String(error.message || ''))) throw error;
    }
  }
  throw errors[0];
}

export async function loadLinks() {
  if (hasBlobStorage()) {
    try {
      const result = await blobAccess('get', BLOB_KEY);
      if (result && result.stream) {
        const text = await new Response(result.stream).text();
        return { ...defaults(), ...JSON.parse(text) };
      }
    } catch (_) {
      // Fall through to committed defaults when no blob exists yet.
    }
  }
  const raw = await readFile(new URL('../../links.json', import.meta.url), 'utf8');
  return { ...defaults(), ...JSON.parse(raw) };
}

export async function saveLinks(input) {
  if (!hasBlobStorage()) {
    const error = new Error(
      'BLOB_READ_WRITE_TOKEN is missing on this deployment. In Vercel: Storage → your Blob store → Projects → connect this project with a read-write token, then Redeploy.',
    );
    error.status = 503;
    throw error;
  }
  const cleaned = {};
  for (const key of OS_KEYS) {
    const raw = String(input?.[key] ?? '').trim();
    if (!raw) {
      cleaned[key] = '';
      continue;
    }
    if (raw.length > MAX_URL) {
      const error = new Error(`${key} link exceeds ${MAX_URL} characters.`);
      error.status = 400;
      throw error;
    }
    let parsed;
    try {
      parsed = new URL(raw);
    } catch (_) {
      const error = new Error(`${key} link is not a valid URL.`);
      error.status = 400;
      throw error;
    }
    if (parsed.protocol !== 'https:' && parsed.protocol !== 'http:') {
      const error = new Error(`${key} link must start with https:// or http://.`);
      error.status = 400;
      throw error;
    }
    cleaned[key] = parsed.toString();
  }
  await blobAccess('put', BLOB_KEY, JSON.stringify(cleaned, null, 2), {
    addRandomSuffix: false,
    allowOverwrite: true,
    cacheControlMaxAge: 60,
    contentType: 'application/json; charset=utf-8',
  });
  return cleaned;
}
