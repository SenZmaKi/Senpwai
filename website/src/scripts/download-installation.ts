const tabs = [...document.querySelectorAll<HTMLButtonElement>('[data-installation]')];

function selectInstallation(value: 'apps' | 'docker', updateUrl = true) {
  for (const tab of tabs) {
    const selected = tab.dataset.installation === value;
    tab.setAttribute('aria-selected', String(selected));
    tab.tabIndex = selected ? 0 : -1;
    const panel = document.getElementById(tab.getAttribute('aria-controls')!);
    if (panel) panel.hidden = !selected;
  }
  if (updateUrl) {
    const url = new URL(location.href);
    url.searchParams.set('install', value);
    history.replaceState(null, '', url);
  }
}

tabs.forEach((tab, index) => {
  tab.addEventListener('click', () => selectInstallation(tab.dataset.installation as 'apps' | 'docker'));
  tab.addEventListener('keydown', (event) => {
    const next = event.key === 'Home' ? 0 : event.key === 'End' ? tabs.length - 1
      : event.key === 'ArrowRight' ? (index + 1) % tabs.length
      : event.key === 'ArrowLeft' ? (index + tabs.length - 1) % tabs.length : undefined;
    if (next === undefined) return;
    event.preventDefault();
    tabs[next].focus();
    tabs[next].click();
  });
});

selectInstallation(new URLSearchParams(location.search).get('install') === 'docker' ? 'docker' : 'apps', false);
