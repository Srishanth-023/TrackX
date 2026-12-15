(() => {
  const root = document.documentElement;
  const saved = localStorage.getItem('trackx_web_theme');
  if (saved === 'light' || saved === 'dark') {
    root.setAttribute('data-theme', saved);
  }

  function nextTheme() {
    const cur = root.getAttribute('data-theme');
    if (cur === 'dark') return 'light';
    if (cur === 'light') return 'dark';
    return window.matchMedia('(prefers-color-scheme: dark)').matches ? 'light' : 'dark';
  }

  window.addEventListener('DOMContentLoaded', () => {
    const btn = document.getElementById('theme-toggle');
    if (btn) {
      btn.addEventListener('click', () => {
        const next = nextTheme();
        root.setAttribute('data-theme', next);
        localStorage.setItem('trackx_web_theme', next);
      });
    }

    document.querySelectorAll('[data-copy-text]').forEach((el) => {
      el.addEventListener('click', async () => {
        const text = el.getAttribute('data-copy-text') || '';
        const targetId = el.getAttribute('data-copy-status');
        const status = targetId ? document.getElementById(targetId) : null;
        try {
          await navigator.clipboard.writeText(text);
          if (status) status.textContent = el.getAttribute('data-copy-msg') || 'Copied to clipboard.';
        } catch (_) {
          if (status) status.textContent = 'Copy manually: srishanth232007@gmail.com';
        }
      });
    });
  });
})();
