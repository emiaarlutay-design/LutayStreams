import { json } from './_lib/auth.js';
import { hasBlobStorage } from './_lib/links.js';

export default async function handler(req, res) {
  if (req.method !== 'GET') {
    return json(res, 405, { error: 'Method not allowed' });
  }
  return json(res, 200, {
    blobToken: Boolean(process.env.BLOB_READ_WRITE_TOKEN),
    blobOidc: Boolean(
      process.env.BLOB_STORE_ID && process.env.VERCEL_OIDC_TOKEN,
    ),
    connected: hasBlobStorage(),
  });
}
