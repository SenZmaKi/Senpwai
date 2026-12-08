type Installation = 'apps' | 'docker';

const select = document.querySelector<HTMLSelectElement>('#installation-select')!;

function selectInstallation(value: Installation, updateUrl = true) {
  select.value = value;
  for (const option of select.options) {
    document.getElementById(`${option.value}-panel`)!.hidden = option.value !== value;
  }
  if (updateUrl) {
    const url = new URL(location.href);
    url.searchParams.set('install', value);
    history.replaceState(null, '', url);
  }
}

select.addEventListener('change', () => selectInstallation(select.value as Installation));
selectInstallation(new URLSearchParams(location.search).get('install') === 'docker' ? 'docker' : 'apps', false);
