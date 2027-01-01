const signin = document.getElementById('signin');
const panel = document.getElementById('panel');
const signinForm = document.getElementById('signin-form');
const signinStatus = document.getElementById('signin-status');
const linksForm = document.getElementById('links-form');
const panelStatus = document.getElementById('panel-status');
const signout = document.getElementById('signout');
const fields = ['android', 'ios', 'windows'].map((id) => document.getElementById(id));

function status(el, message, kind = '') {
  el.textContent = message;
  el.className = 'status' + (kind ? ` ${kind}` : '');
}

async function loadLinks() {
  const response = await fetch('/api/links', { cache: 'no-store' });
  if (!response.ok) throw new Error('Could not load current links');
  const links = await response.json();
  for (const input of fields) input.value = links[input.id] || '';
  return links;
}

async function init() {
  try {
    const links = await loadLinks();
    if (links.authenticated) {
      panel.hidden = false;
      status(panelStatus, 'Signed in. Edit any URL and save to update the site immediately.');
    } else {
      signin.hidden = false;
    }
  } catch (_) {
    signin.hidden = false;
  }
}

signinForm.addEventListener('submit', async (event) => {
  event.preventDefault();
  status(signinStatus, 'Signing in…');
  try {
    const response = await fetch('/api/login', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({
        username: document.getElementById('username').value,
        password: document.getElementById('password').value,
      }),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || 'Sign in failed');
    await loadLinks();
    signin.hidden = true;
    panel.hidden = false;
    status(panelStatus, 'Signed in. Edit any URL and save to update the site immediately.', 'ok');
  } catch (error) {
    status(signinStatus, error.message, 'error');
  }
});

linksForm.addEventListener('submit', async (event) => {
  event.preventDefault();
  status(panelStatus, 'Saving…');
  try {
    const payload = Object.fromEntries(fields.map((input) => [input.id, input.value.trim()]));
    const response = await fetch('/api/links', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(payload),
    });
    const data = await response.json();
    if (!response.ok) throw new Error(data.error || 'Save failed');
    status(panelStatus, 'Saved. Download buttons are live now.', 'ok');
  } catch (error) {
    status(panelStatus, error.message, 'error');
  }
});

signout.addEventListener('click', async () => {
  await fetch('/api/logout', { method: 'POST' });
  panel.hidden = true;
  signin.hidden = false;
  status(signinStatus, 'Signed out.', 'ok');
});

init();
