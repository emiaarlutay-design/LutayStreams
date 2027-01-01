# LutayStreams website

Vercel-ready showcase for LutayStreams with three OS download buttons and a password-protected admin panel for editing those links.

## Layout

- `index.html`, `styles.css`, `app.js` — Obsidian-dark showcase, GitHub screenshots, and three download cards (Android APK, iOS IPA, Windows ZIP).
- `admin.html`, `admin.js` — admin panel at `/admin`.
- `api/login.js`, `api/logout.js`, `api/links.js`, `api/_lib/*` — Vercel serverless functions for signed-cookie auth and link storage.
- `links.json` — committed fallback (empty links).
- `images/` — screenshots pulled from the GitHub README (`github.com/user-attachments/assets/...`) and the app icon.

## Deploy to Vercel

1. Push this folder to the repository (or a separate `lutaystreams-website` repo).
2. In Vercel, **Add New → Project** and import that repo. Root directory: `website` (if the repo is LutayStreams itself), build command: none (leave empty), output directory: default.
3. Create a **Vercel Blob** store for the project (Storage → Blob → Create Store). Vercel adds `BLOB_READ_WRITE_TOKEN` to the project environment automatically.
4. Optionally set `ADMIN_SESSION_SECRET` to a long random string (a deterministic fallback is used if omitted).
5. Deploy.

Admin credentials: username `lutay`, password `streams`. Sign in at `https://<your-domain>/admin`, paste the three URLs, and click **Save links**. Updates are written to Vercel Blob and appear on the homepage immediately (no redeploy needed).

## Local development

```bash
cd website
npm install
npx vercel dev
```

`vercel dev` picks up `BLOB_READ_WRITE_TOKEN` from `.vercel/.env.dev.local` if you link the project with `vercel link`. Without the token, GET still works from `links.json` and POST returns HTTP 503 with the setup message.
