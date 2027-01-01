const PLATFORMS = ['android', 'ios', 'windows'];

async function renderLinks() {
  const state = document.getElementById('links-state');
  try {
    const response = await fetch('/api/links', { cache: 'no-store' });
    if (!response.ok) throw new Error('Could not fetch download links');
    const links = await response.json();
    let configured = 0;
    for (const key of PLATFORMS) {
      const anchor = document.getElementById(`dl-${key}`);
      const note = document.getElementById(`note-${key}`);
      const url = String(links[key] || '').trim();
      if (url) {
        configured += 1;
        anchor.href = url;
        anchor.removeAttribute('aria-disabled');
        anchor.classList.remove('disabled');
        note.textContent = 'Ready to download';
      }
    }
    state.textContent = configured
      ? `${configured} of 3 links live`
      : 'Downloads coming soon';
  } catch (_) {
    state.textContent = 'Links unavailable right now';
  }
}

renderLinks();
