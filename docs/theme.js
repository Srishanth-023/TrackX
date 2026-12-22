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
    const themeBtn = document.getElementById('theme-toggle');
    if (themeBtn) {
      themeBtn.addEventListener('click', () => {
        const next = nextTheme();
        root.setAttribute('data-theme', next);
        localStorage.setItem('trackx_web_theme', next);
      });
    }

    // Reading progress bar (Privacy Policy)
    const fill = document.getElementById('read-progress-fill');
    if (fill) {
      let ticking = false;
      const updateProgress = () => {
        ticking = false;
        const doc = document.documentElement;
        const total = doc.scrollHeight - doc.clientHeight;
        const pct = total > 0 ? Math.min(100, Math.max(0, (window.scrollY / total) * 100)) : 0;
        fill.style.width = `${pct.toFixed(1)}%`;
      };
      window.addEventListener(
        'scroll',
        () => {
          if (!ticking) {
            ticking = true;
            requestAnimationFrame(updateProgress);
          }
        },
        { passive: true },
      );
      updateProgress();
    }

    // Copy buttons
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

    // Account Deletion 2-Tab Switcher
    const tabButtons = document.querySelectorAll('[role="tab"]');
    const tabPanels = document.querySelectorAll('[role="tabpanel"]');
    if (tabButtons.length && tabPanels.length) {
      const activateTab = (targetId) => {
        tabButtons.forEach((btn) => {
          const active = btn.getAttribute('aria-controls') === targetId;
          btn.setAttribute('aria-selected', active ? 'true' : 'false');
        });
        tabPanels.forEach((panel) => {
          panel.hidden = panel.id !== targetId;
        });
      };
      tabButtons.forEach((btn) => {
        btn.addEventListener('click', () => activateTab(btn.getAttribute('aria-controls')));
      });
      if (window.location.hash === '#uninstalled') {
        activateTab('panel-web');
      }
    }

    // Dynamic Email Builder for Account Deletion
    const emailInput = document.getElementById('registered-email');
    const mailtoLink = document.getElementById('deletion-mailto');
    const copyBtn = document.getElementById('deletion-copy-btn');
    if (emailInput && mailtoLink && copyBtn) {
      const syncTemplate = () => {
        const addr = (emailInput.value || '').trim() || '<your-registered-email>';
        const body =
          `Please permanently delete my TrackX account and all associated cloud data.\n\n` +
          `Registered Account Email: ${addr}\n` +
          `Confirmation: I understand this action is permanent and cannot be undone.`;
        mailtoLink.href =
          `mailto:srishanth232007@gmail.com?subject=${encodeURIComponent('TrackX Account Deletion Request')}` +
          `&body=${encodeURIComponent(body)}`;
        copyBtn.setAttribute(
          'data-copy-text',
          `To: srishanth232007@gmail.com\nSubject: TrackX Account Deletion Request\n\n${body}`,
        );
      };
      emailInput.addEventListener('input', syncTemplate);
      syncTemplate();
    }
  });
})();
