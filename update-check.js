// ============================================================
// UPDATE CHECK
// ============================================================
// Phones keep an open page in memory, so after a deploy people keep using
// the old version until they reload by hand. This checks quietly whether the
// page or one of its own scripts/styles changed on the server and then shows
// a small "New version available" banner. It never reloads by itself.
//
// The banner sits at the bottom of the screen, so it doesn't cover the
// timer or score; it stays above an element marked data-update-banner-above
// (the tracker's mobile tab bar) when that is visible.
//
// A page can define window.beforeAppUpdate (async, return false to cancel) to
// save its state before the reload. While reloading, window.appUpdating is
// true, so "leave this page?" warnings can stay quiet.
// ============================================================

(function () {
  const CHECK_EVERY_MS = 5 * 60 * 1000; // while the page is open and visible
  const FIRST_CHECK_MS = 3000;          // let the page finish loading first

  let baseline = null;  // fingerprint of the version this page is running
  let dismissed = null; // fingerprint the user closed the banner for
  let checking = false;
  let banner = null;

  // The page itself plus the scripts and stylesheets it loads from this site
  function trackedFiles() {
    const paths = new Set([location.pathname]);
    document.querySelectorAll('script[src], link[rel="stylesheet"][href]').forEach(el => {
      const url = new URL(el.src || el.href, location.href);
      if (url.origin === location.origin) paths.add(url.pathname);
    });
    return [...paths].sort();
  }

  function hash(text) {
    let h = 0;
    for (let i = 0; i < text.length; i++) h = (Math.imul(31, h) + text.charCodeAt(i)) | 0;
    return text.length + ':' + h;
  }

  async function versionOf(path) {
    const head = await fetch(path, { method: 'HEAD', cache: 'no-store' });
    if (!head.ok) throw new Error(`${path}: ${head.status}`);
    const tag = head.headers.get('etag') || head.headers.get('last-modified');
    if (tag) return tag;

    // No version header: compare the content instead
    const res = await fetch(path, { cache: 'no-store' });
    if (!res.ok) throw new Error(`${path}: ${res.status}`);
    return hash(await res.text());
  }

  async function fingerprint() {
    const files = trackedFiles();
    const versions = await Promise.all(files.map(versionOf));
    return files.map((f, i) => f + '=' + versions[i]).join('|');
  }

  async function check() {
    if (checking || document.visibilityState !== 'visible') return;
    checking = true;
    try {
      const current = await fingerprint();
      if (baseline === null) baseline = current;
      else if (current !== baseline && current !== dismissed) showBanner(current);
    } catch (e) {
      // Offline or a hiccup on the server: try again at the next check
    } finally {
      checking = false;
    }
  }

  function bottomOffset() {
    const bar = document.querySelector('[data-update-banner-above]');
    // (offsetParent can't tell: it is null for every fixed element)
    const visible = bar && getComputedStyle(bar).display !== 'none' && getComputedStyle(bar).visibility !== 'hidden';
    const barHeight = visible ? bar.getBoundingClientRect().height : 0;
    return Math.round(barHeight) + 12;
  }

  function showBanner(version) {
    if (banner) { banner.dataset.version = version; return; }

    banner = document.createElement('div');
    banner.id = 'appUpdateBanner';
    banner.dataset.version = version;
    banner.setAttribute('role', 'status');
    banner.style.cssText = `
      position: fixed; left: 12px; right: 12px; margin: 0 auto; width: fit-content;
      bottom: calc(env(safe-area-inset-bottom, 0px) + ${bottomOffset()}px); z-index: 100000;
      display: flex; align-items: center; gap: 8px; box-sizing: border-box;
      background: #1a1f2a; color: #f0f2f5; border: 1px solid #00d4ff; border-radius: 12px;
      padding: 8px 8px 8px 14px; box-shadow: 0 8px 30px rgba(0,0,0,0.5);
      font: 600 14px/1.2 -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif;`;
    banner.innerHTML = `
      <span>🔄 New version available</span>
      <button type="button" data-action="update" style="background: #00d4ff; color: #000; border: none;
        border-radius: 8px; padding: 8px 14px; font: inherit; font-weight: 700; cursor: pointer; white-space: nowrap;">Update</button>
      <button type="button" data-action="close" aria-label="Close" style="background: none; border: none;
        color: #8892a4; font-size: 18px; line-height: 1; padding: 6px 8px; cursor: pointer;">✕</button>`;

    banner.querySelector('[data-action="update"]').addEventListener('click', applyUpdate);
    banner.querySelector('[data-action="close"]').addEventListener('click', () => {
      dismissed = banner.dataset.version;
      banner.remove();
      banner = null;
    });
    document.body.appendChild(banner);
  }

  async function applyUpdate() {
    const button = banner && banner.querySelector('[data-action="update"]');
    if (button) { button.disabled = true; button.textContent = 'Updating…'; }

    try {
      if (typeof window.beforeAppUpdate === 'function') {
        const ok = await window.beforeAppUpdate();
        if (ok === false) {
          if (button) { button.disabled = false; button.textContent = 'Update'; }
          return;
        }
      }
    } catch (e) {
      console.error('Saving before the update failed:', e);
      if (!confirm('Saving before the update failed. Update anyway?')) {
        if (button) { button.disabled = false; button.textContent = 'Update'; }
        return;
      }
    }

    window.appUpdating = true;
    location.reload();
  }

  setTimeout(check, FIRST_CHECK_MS);
  setInterval(check, CHECK_EVERY_MS);
  document.addEventListener('visibilitychange', check);

  window.checkForAppUpdate = check;
})();
