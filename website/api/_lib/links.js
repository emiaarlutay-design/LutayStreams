import { readFile } from 'node:fs/promises';

const BLOB_KEY = 'lutaystreams-links.json';
const OS_KEYS = ['android', 'ios', 'windows'];
const MAX_URL = 2048;

function defaults() {
  return { android: '', ios: '', windows: '' };
}

export function hasBlobStorage() {
  return Boolean(process.env.BLOB_READ_WRITE_TOKEN);
}

export async function loadLinks() {
  if (hasBlobStorage()) {
    const { get } = await import('@vercel/blob');
    try {
      const blob = await get(BLOB_KEY);
      if (blob) {
        const response = await fetch(blob.url);
        if (response.ok) {
          return { ...defaults(), ...(await response.json()) };
        }
      }
    } catch (_) {
      // Fall through to committed defaults when the blob is not provisioned.
    }
  }
  const raw = await readFile(new URL('../../links.json', import.meta.url), 'utf8');
  return { ...defaults(), ...JSON.parse(raw) };
}

export async function saveLinks(input) {
  if (!hasBlobStorage()) {
    const error = new Error(
      'BLOB_READ_WRITE_TOKEN is not configured. Create a Vercel Blob store and add the token to this project, then redeploy.',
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
  const { put } = await import('@vercel/blob');
  await put(BLOB_KEY, JSON.stringify(cleaned, null, 2), {
    access: 'public',
    addRandomSuffix: false,
    allowOverwrite: true,
    contentType: 'application/json; charset=utf-8',
  });
  return cleaned;
}
