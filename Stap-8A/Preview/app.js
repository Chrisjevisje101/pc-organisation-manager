'use strict';

const state = {
  page: 'overzicht', theme: 'dark', series: 'CPU', range: '2 uur', fileTab: 'regels',
  paused: false, queue: [], profile: 'offline', windows: 'Windows niet toegepast',
  hasProfileSnapshot: false, rolledBack: false, scanBusy: false, diagBusy: false,
  settings: { ...initialSettings }
};
const renderers = {
  overzicht: dashboard, automatisering: automation, bestanden: files, duplicaten: duplicatePage, onedrive: oneDrive,
  backup: backups, rapporten: reports, diagnostiek: diagnostics, instellingen: settings
};
const dialog = byId('dialog');
const dialogForm = byId('dialog-form');
const shell = document.querySelector('.shell');
let confirmAction;
let toastTimer;
let scanTimer;
const chartResize = new ResizeObserver(entries => {
  const element = entries[0].target;
  if (!element.isConnected || element.dataset.drawnWidth === String(element.clientWidth)) return;
  element.dataset.drawnWidth = String(element.clientWidth);
  drawChart();
});

function notify(message) {
  clearTimeout(toastTimer);
  byId('notice').textContent = message;
  toastTimer = setTimeout(() => { byId('notice').textContent = ''; }, 4500);
}

function setTheme(theme) {
  state.theme = theme === 'light' ? 'light' : 'dark';
  document.documentElement.dataset.theme = state.theme;
  const themeSwitch = byId('theme');
  const label = state.theme === 'dark' ? 'Licht thema inschakelen' : 'Donker thema inschakelen';
  themeSwitch.innerHTML = icon(state.theme === 'dark' ? 'sun' : 'moon', 17);
  themeSwitch.title = label;
  themeSwitch.setAttribute('aria-label', label);
  if (byId('theme-select')) byId('theme-select').value = state.theme;
  try { localStorage.setItem('pcom-preview-theme', state.theme); } catch { /* file preferences may be denied */ }
}

function menu(open, focus = true) {
  shell.classList.toggle('menu-open', open);
  byId('menu').setAttribute('aria-expanded', String(open));
  byId('menu').setAttribute('aria-label', open ? 'Navigatie sluiten' : 'Navigatie openen');
  byId('scrim').hidden = !open;
  byId('content').inert = open;
  document.querySelector('.top-actions').inert = open;
  if (focus) {
    if (open) byId('navigation').querySelector('[aria-current]').focus();
    else byId('menu').focus();
  }
}

function render(focus = false) {
  const active = document.activeElement;
  const actionKey = active?.dataset.action;
  const [, label, glyph, group] = pages.find(([key]) => key === state.page);
  byId('crumb').innerHTML = `${icon(glyph, 15)}<span>${group}</span>${icon('chevron', 12)}<strong>${label}</strong>`;
  for (const item of byId('navigation').querySelectorAll('a')) {
    if (item.hash === '#' + state.page) item.setAttribute('aria-current','page');
    else item.removeAttribute('aria-current');
  }
  tableViews.clear();
  chartResize.disconnect();
  byId('content').innerHTML = renderers[state.page]();
  const chart = byId('chart');
  if (chart) {
    chart.dataset.drawnWidth = String(chart.clientWidth);
    drawChart();
    chartResize.observe(chart);
  }
  mountTables();
  if (focus) byId('content').focus();
  else if (actionKey) {
    const replacement = [...byId('content').querySelectorAll('[data-action]')].find(item => item.dataset.action === actionKey && !item.disabled);
    if (replacement) replacement.focus({ preventScroll: true });
    else byId('content').focus({ preventScroll: true });
  }
}

function route() {
  const key = location.hash.slice(1);
  if (key === 'content') return;
  state.page = Object.hasOwn(renderers, key) ? key : 'overzicht';
  if (dialog.open) dialog.close('cancel');
  menu(false, false);
  render(true);
  window.scrollTo(0, 0);
}

function showDialog(title, body, confirm = null, handler = null) {
  byId('dialog-title').textContent = title;
  byId('dialog-body').innerHTML = body;
  byId('confirm').hidden = !confirm;
  byId('confirm').textContent = confirm || '';
  confirmAction = handler;
  dialog.showModal();
}

function ask(title, text, label, handler) {
  showDialog(title, `<p>${text}</p>`, label, handler);
}

function change(message, update) {
  update();
  render();
  notify(message);
}

function enqueue(id) {
  if (state.queue.includes(id)) {
    notify('Voor deze taak staat al een aanvraag klaar.');
    return;
  }
  const task = tasks.find(item => item.id === id);
  change(`${task.name} toegevoegd aan de voorbeeldwachtrij.`, () => state.queue.push(id));
}

function taskDetails(id) {
  const task = taskRows().find(item => item.id === id);
  const blocked = ['cloud','integrity'].includes(id) && state.profile !== 'online';
  showDialog(task.name, `<p>${task.detail}</p>${detailList([
    ['Status', statusCell(task.state)], ['Laatste succes', task.last], ['Volgende poging', task.next]
  ])}${blocked ? callout('Er is een online Manager-profiel nodig.', 'warn') : ''}`, blocked ? null : 'Nu aanvragen', () => {
    if (id === 'cloud') requestBackup();
    else enqueue(id);
  });
}

function ruleEditor(rule, file) {
  const value = (key, fallback = '') => escapeText(rule?.[key] ?? fallback);
  const selectedSource = rule?.source || file?.source || 'Downloads';
  showDialog(rule ? 'Regelconcept bewerken' : 'Nieuw regelconcept', `<p>Een opgeslagen concept wacht op afzonderlijke goedkeuring.</p><div class="form-grid">
    <label class="field">Regelnaam<input name="name" required maxlength="80" value="${value('name', file?.name)}"></label>
    <label class="field">Bron<select name="source"><option ${selectedSource === 'Downloads' ? 'selected' : ''}>Downloads</option><option ${selectedSource === 'Inbox' ? 'selected' : ''}>Inbox</option></select></label>
    <label class="field">Naam of patroon<input name="namePattern" value="${value('namePattern', file?.name)}" placeholder="voorbeeld-*.jpg"></label>
    <label class="field">Extensies<input name="pattern" value="${value('pattern')}" placeholder="*.jpg, *.png"></label>
    <label class="field">Naamuitzonderingen<input name="exclude" value="${value('exclude')}"></label>
    <label class="field">Doelmap<input name="target" required value="${value('target', file?.target)}" placeholder="Inbox / Media"></label>
    <label class="field">Gewijzigd vanaf<input type="date" name="from" value="${value('from')}"></label>
    <label class="field">Gewijzigd t/m<input type="date" name="to" value="${value('to')}"></label>
    <label class="field">Minimale omvang (KiB)<input type="number" min="0" name="min" value="${value('min')}"></label>
    <label class="field">Maximale omvang (KiB)<input type="number" min="0" name="max" value="${value('max')}"></label>
    <label class="field">Prioriteit<input type="number" name="priority" min="1" max="999" required value="${value('priority', 50)}"></label>
    </div>`, 'Concept bewaren', values => {
    const draft = { ...Object.fromEntries(values), id: rule?.id || 'R-' + (101 + rules.length), priority: Number(values.get('priority')), state: 'Concept' };
    change('Regelconcept bewaard in deze sessie.', () => {
      if (rule) Object.assign(rule, draft);
      else rules.push(draft);
      state.fileTab = 'regels';
    });
  });
}

function ruleDetails(id) {
  const rule = rules.find(item => item.id === id);
  const canChange = rule.state !== 'Ongeldig';
  const active = rule.state === 'Goedgekeurd';
  showDialog(rule.name, detailList([
    ['Bron', escapeText(rule.source)], ['Doel', escapeText(rule.target)], ['Status', statusCell(rule.state)]
  ]) + (canChange ? '' : callout('De doelmap is afwezig in dit voorbeeld.', 'warn')) +
    `<div>${action('Bewerken', 'edit:' + id, 'settings')}</div>`, canChange ? (active ? 'Uitschakelen' : 'Goedkeuren en inschakelen') : null, () =>
    change(active ? 'Voorbeeldregel uitgeschakeld.' : 'Voorbeeldregel goedgekeurd.', () => { rule.state = active ? 'Uitgeschakeld' : 'Goedgekeurd'; }));
}

function fileDetails(index) {
  const file = candidates[index];
  showDialog(file.name, detailList([
    ['Bron', file.source], ['Omvang', file.size], ['Doel', file.target], ['Status', statusCell(file.state)]
  ]) + `<div>${action('Concept vanuit bestand', 'draft-file:' + index, 'plus')}</div>`,
  file.state === 'Match' ? 'Eenmalig indelen' : null,
  () => change('Eenmalige indeling gesimuleerd.', () => { file.state = 'In demo ingedeeld'; }));
}

function profile(mode) {
  const title = { offline: 'Windows offline toepassen', online: 'Online toepassen', restore: 'Windows herstellen' }[mode];
  ask(title, 'De demo past alleen de voorbeeldstatus aan. In de desktopapp controleert de host het lokale profiel, de accountcontext en beschikbare locks. Windows vraagt waar nodig om UAC.', 'Simuleren', () =>
    change('Profiel gewijzigd in de voorbeeldsessie.', () => {
      state.profile = mode === 'online' ? 'online' : 'offline';
      state.windows = { offline: 'Offline gesimuleerd', online: 'Online gesimuleerd', restore: 'Windows niet toegepast' }[mode];
      state.hasProfileSnapshot = mode !== 'restore';
    }));
}

function requestBackup() {
  showDialog('Back-up aanvragen', '<p>Bevestig de actuele vrije OneDrive-ruimte in MiB. In de desktopapp geldt dit 30 minuten voor één poging.</p><label class="field">Vrije cloudruimte (MiB)<input name="quota" type="number" min="1" step="1" required placeholder="Bijvoorbeeld 1500"></label><p class="subtle">De ingestelde back-uplimiet is 1 GiB.</p>', 'Aanvragen', () => enqueue('cloud'));
}

function startScan(rehash) {
  if (state.scanBusy) return;
  change(rehash ? 'Voorbeeldcontrole van inhoud gestart.' : 'Voorbeeldscan gestart.', () => { state.scanBusy = true; });
  scanTimer = setTimeout(() => {
    state.scanBusy = false;
    if (rehash) duplicates.forEach(item => { item.state = 'Inhoud geverifieerd'; });
    if (state.page === 'duplicaten') render();
    notify('Voorbeeldscan gereed · één leeswaarschuwing.');
  }, 1100);
}

const commands = {
  pause: () => change(state.paused ? 'Voorbeeldplanner hervat.' : 'Voorbeeldplanner gepauzeerd · wachtrij behouden.', () => { state.paused = !state.paused; }),
  stop: () => ask('Veilige noodstop', 'De planner verwerkt na detectie geen volgende bestandsactie. Een begonnen actie kan afronden en aanvragen blijven in de wachtrij.', 'Pauze aanvragen',
    () => change('Coöperatieve stop aangevraagd in de voorbeeldsessie.', () => { state.paused = true; })),
  task: taskDetails,
  'rule-new': () => ruleEditor(),
  rule: ruleDetails,
  edit: id => ruleEditor(rules.find(item => item.id === id)),
  file: fileDetails,
  'draft-file': index => ruleEditor(null, candidates[index]),
  'rule-preview': () => { state.fileTab = 'voorstellen'; render(); notify('Voorbeeldvoorstellen zijn beschikbaar.'); },
  'media-start': () => ask('Media indelen', 'De bestaande werker kopieert eerst en controleert de inhoud. Bij een doelconflict stopt de batch.', 'Indeling simuleren', () => enqueue('media')),
  archive: () => showDialog('Groot en archief', detailList([
    ['voorbeeld-video.mp4','181,2 MiB · media'], ['demo-archief.zip','92,4 MiB · archief']
  ]) + callout('Opslagadvies voor beoordeling.')),
  scan: () => startScan(false),
  rehash: () => startScan(true),
  'scan-cancel': () => {
    clearTimeout(scanTimer);
    change('Voorbeeldscan geannuleerd. Eerdere resultaten blijven beschikbaar.', () => { state.scanBusy = false; });
  },
  group: id => {
    const group = duplicates.find(item => item.id === id);
    showDialog('Duplicaatgroep ' + group.id, `<p>${group.name}</p>${detailList([
      ['Exemplaren', group.copies], ['Bewijs', statusCell(group.state)], ['Raming bij extra exemplaren', number.format(group.reclaim) + ' MiB']
    ])}${callout('Quarantaine vraagt afzonderlijke toestemming.')}`);
  },
  'scan-history': () => showDialog('Opgeslagen scanresultaten', detailList([['2 dec. 2026 · Duplicaten','4 groepen · 1 leeswaarschuwing'],['1 dec. 2026 · Groot en archief','2 voorbeelden']])),
  profile,
  sync: () => showDialog('Synchronisatiecontrole', detailList([['Door client gemeld','38 van 42'],['Onbevestigd','4 items'],['Onafhankelijke herstelproef',badge('Open','warn')]])),
  'backup-plan': () => showDialog('OneDrive-voorstel', detailList([['Scope','Goedgekeurde documentmappen'],['Nieuwe of gewijzigde versies','3 voorbeelden'],['Geschatte omvang','48 MiB'],['Limiet inclusief versies','1 GiB']])),
  'backup-ask': requestBackup,
  integrity: () => enqueue('integrity'),
  version: id => {
    const version = versions.find(item => item.id === id);
    showDialog('Versie herstellen', `<p>${version.name} · ${version.date}</p><label class="field">Voorbeeldbestemming<select name="destination"><option>Projecten / Herstelproef</option><option>Persoonlijk / Herstelproef</option></select></label>${callout('Het echte herstel valideert de hash en weigert een bestaand doelpad.')}`,
      'Herstel simuleren', () => notify('Versieherstel naar de gekozen voorbeeldmap gesimuleerd.'));
  },
  rollback: () => ask('Batch B-014 terugzetten', 'De werker controleert hashes, het journaal en de oorspronkelijke paden. Een bezet bronpad blokkeert herstel.', 'Herstel simuleren',
    () => change('Batchherstel gesimuleerd.', () => { state.rolledBack = true; })),
  'report-open': () => showDialog('Rapporten openen', detailList([['Maandrapport november','02 nov. 2026'], ['Opslagadvies','01 dec. 2026'], ['Duplicatenscan','02 dec. 2026']])),
  'report-create': () => change('Voorbeeldrapport toegevoegd aan de historie.', () => {
    history.unshift({ name: 'Maandrapport (demo)', time: '02 dec. 2026 10:35', kind: 'Rapport', state: 'Gereed', detail: 'Handmatig samengesteld in de voorbeeldsessie.' });
  }),
  'report-summary': () => showDialog('Volledig overzicht', detailList([['Vrije opslag','360 GiB'], ['Planner',state.paused ? 'Gepauzeerd' : 'Actief'], ['Voorbeeldwachtrij',state.queue.length], ['Cloudherstel','Onbevestigd']])),
  'recovery-status': () => showDialog('Herstelstatus', detailList([['Batch B-014',state.rolledBack ? 'Hersteld in demo' : 'Beschikbaar'], ['Windows-herstel',state.hasProfileSnapshot ? 'Voorbeeldsnapshot beschikbaar' : 'Geen voorbeeldsnapshot'], ['Cloudproef','Onbevestigd']])),
  help: () => showDialog('Systeemdiagnostiek lezen', '<p>Een heartbeat is het laatst gemelde signaal van de watcher. Controleer daarnaast de uitvoeringsstatus en de ouderdom van de taakresultaten.</p>' + callout('De grafiek bevat uitsluitend voorbeeldmetingen.')),
  diag: () => {
    state.diagBusy = true;
    render();
    setTimeout(() => {
      state.diagBusy = false;
      if (state.page === 'diagnostiek') render();
      notify('Voorbeeldstatus gelezen.');
    }, 750);
  },
  'settings-reset': () => ask('Standaardwaarden terugzetten', 'De instellingen voor deze voorbeeldsessie worden teruggezet.', 'Terugzetten',
    () => change('Voorbeeldinstellingen teruggezet.', () => { state.settings = { ...initialSettings }; }))
};

function dispatch(event) {
  const button = event.target.closest('button');
  if (!button || button.disabled) return;
  if (button.dataset.action) {
    const [key, detail] = button.dataset.action.split(':');
    if (dialog.open) dialog.close('cancel');
    commands[key]?.(detail);
  } else if (button.dataset.fileTab) {
    state.fileTab = button.dataset.fileTab;
    render();
    byId('content').querySelector('[data-file-tab][aria-pressed="true"]').focus();
  } else if (button.dataset.series || button.dataset.range) {
    const name = button.dataset.series ? 'series' : 'range';
    state[name] = button.dataset[name];
    for (const choice of byId('content').querySelectorAll('[data-' + name + ']')) {
      choice.setAttribute('aria-pressed', String(choice === button));
    }
    drawChart();
  }
}

byId('content').addEventListener('click', dispatch);
byId('dialog-body').addEventListener('click', dispatch);
dialogForm.addEventListener('submit', event => {
  if (event.submitter?.value !== 'confirm') return;
  event.preventDefault();
  const handler = confirmAction;
  const values = new FormData(dialogForm);
  const invalidDate = values.get('from') && values.get('to') && values.get('from') > values.get('to');
  const invalidSize = values.get('min') && values.get('max') && Number(values.get('min')) > Number(values.get('max'));
  if (invalidDate || invalidSize) {
    const field = dialogForm.elements[invalidDate ? 'to' : 'max'];
    field.setCustomValidity('De bovengrens moet gelijk aan of groter zijn dan de ondergrens.');
    field.reportValidity();
    field.addEventListener('input', () => field.setCustomValidity(''), { once: true });
    return;
  }
  dialog.close('confirm');
  handler?.(values);
});
byId('content').addEventListener('submit', event => {
  if (event.target.id !== 'settings-form') return;
  event.preventDefault();
  const form = event.target;
  const values = new FormData(form);
  for (const key of Object.keys(state.settings)) {
    state.settings[key] = typeof initialSettings[key] === 'boolean' ? values.has(key) : String(values.get(key) ?? '');
  }
  notify('Voorbeeldinstellingen toegepast voor deze sessie.');
});
byId('content').addEventListener('change', event => {
  if (event.target.id === 'theme-select') setTheme(event.target.value);
});

byId('navigation').innerHTML = [...new Set(pages.map(page => page[3]))].map(group =>
  `<section class="nav-group"><h2 class="nav-label">${group}</h2>${pages.filter(page => page[3] === group).map(([id, label, glyph]) =>
    `<a class="nav-item" href="#${id}" title="${label}" aria-label="${label}">${icon(glyph,17)}<span class="nav-label">${label}</span></a>`).join('')}</section>`).join('');
document.querySelectorAll('[data-icon]').forEach(node => { node.innerHTML = icon(node.dataset.icon); });
document.querySelector('.skip').addEventListener('click', event => {
  event.preventDefault();
  byId('content').focus();
});
byId('theme').addEventListener('click', () => setTheme(state.theme === 'dark' ? 'light' : 'dark'));
byId('collapse').addEventListener('click', () => {
  const collapsed = shell.classList.toggle('collapsed');
  const button = byId('collapse');
  button.setAttribute('aria-expanded', String(!collapsed));
  button.setAttribute('aria-label', collapsed ? 'Navigatie uitklappen' : 'Navigatie inklappen');
  button.title = button.getAttribute('aria-label');
});
byId('menu').addEventListener('click', () => menu(!shell.classList.contains('menu-open')));
byId('scrim').addEventListener('click', () => menu(false));
byId('navigation').addEventListener('click', event => {
  if (event.target.closest('a')?.hash === location.hash && shell.classList.contains('menu-open')) menu(false);
});
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && shell.classList.contains('menu-open')) menu(false);
});
matchMedia('(max-width: 740px)').addEventListener('change', event => {
  if (!event.matches && shell.classList.contains('menu-open')) menu(false, false);
});
window.addEventListener('hashchange', route);
let savedTheme;
try { savedTheme = localStorage.getItem('pcom-preview-theme'); } catch { /* optional browser preference */ }
setTheme(savedTheme);
route();
