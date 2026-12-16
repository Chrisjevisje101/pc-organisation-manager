'use strict';

const pages = [
  ['overzicht', 'Systeemoverzicht', 'grid', 'Werkruimte', 'overview.read'],
  ['automatisering', 'Automation Centre', 'bolt', 'Werkruimte', 'automation.status'],
  ['bestanden', 'Bestanden & regels', 'folder', 'Werkruimte', 'files.rules.manage'],
  ['duplicaten', 'Duplicaten', 'copy', 'Werkruimte', 'duplicates.read'],
  ['onedrive', 'OneDrive & profielen', 'cloud', 'Beheer', 'cloud.evidence'],
  ['backup', 'Back-ups & herstel', 'shield', 'Beheer', 'backup.restore.options'],
  ['rapporten', 'Rapporten & historie', 'report', 'Beheer', 'reports.read'],
  ['diagnostiek', 'Systeemdiagnostiek', 'pulse', 'Systeem', 'diagnostics.read'],
  ['instellingen', 'Instellingen', 'settings', 'Systeem', 'settings.read']
];
const $ = id => document.getElementById(id);
const main = $('content');
const shell = document.querySelector('.shell');
const bridge = window.chrome?.webview;
const number = new Intl.NumberFormat('nl-NL', { maximumFractionDigits: 1 });
const date = new Intl.DateTimeFormat('nl-NL', { dateStyle: 'medium', timeStyle: 'short' });
const clock = new Intl.DateTimeFormat('nl-NL', { hour: '2-digit', minute: '2-digit', second: '2-digit' });
const collator = new Intl.Collator('nl-NL', { numeric: true, sensitivity: 'base' });
const unknown = 'Onbekend';
const evidence = {
  current: 'Actueel gemeten', recorded: 'Geregistreerd', unconfirmed: 'Onbevestigd',
  missing: 'Geen bron beschikbaar', stale: 'Verouderd', partial: 'Gedeeltelijk', error: 'Bron onleesbaar'
};
const cache = new Map();
const tables = new Map();
const positions = new Map();
const samples = [];
const state = { page: pages[0], tab: 'regels', theme: 'dark', series: 0, range: 30, connected: false, pending: null };
let savedPage;
try {
  const saved = JSON.parse(localStorage.getItem('pcom-live-view') ?? '{}');
  savedPage = pages.some(page => page[0] === saved.page) ? saved.page : null;
  if (saved.tab === 'voorstellen') state.tab = saved.tab;
  for (const [id, item] of (saved.tables ?? []).slice(0, 40)) {
    if (typeof id !== 'string' || typeof item?.query !== 'string' || typeof item.filter !== 'string') continue;
    tables.set(id, { query: item.query.slice(0, 256), filter: item.filter.slice(0, 320),
      order: Number.isInteger(item.order) && item.order >= 0 && item.order < 12 ? item.order : -1,
      direction: item.direction === -1 ? -1 : 1,
      x: Math.max(0, Number(item.x) || 0), y: Math.max(0, Number(item.y) || 0) });
  }
  for (const [key, position] of (saved.positions ?? []).slice(0, 20)) {
    if (typeof key === 'string' && Array.isArray(position) && position.length === 4 && position.every(Number.isFinite)) {
      positions.set(key, position);
    }
  }
} catch { /* profile unavailable */ }
let persistTimer;
function persistView() {
  clearTimeout(persistTimer);
  try {
    localStorage.setItem('pcom-live-view', JSON.stringify({
      page: state.page[0], tab: state.tab, tables: [...tables], positions: [...positions]
    }));
  } catch { /* profile unavailable */ }
}
function schedulePersist() {
  clearTimeout(persistTimer);
  persistTimer = setTimeout(persistView, 150);
}
const tabName = () => state.page[0] === 'bestanden' ? 'files.' + (state.tab === 'regels' ? 'rules.manage' : 'candidates.move') : state.page[4];
const pageData = () => cache.get(tabName());
const section = index => pageData()?.sections[index] ?? {};
const row = index => section(index).rows?.[0] ?? [];
const value = item => item == null || item === '' ? unknown
  : typeof item === 'boolean' ? (item ? 'Ja' : 'Nee')
  : typeof item === 'number' ? number.format(item) : String(item);
const time = item => item && Number.isFinite(Date.parse(item)) ? date.format(new Date(item)) : unknown;
const units = (item, divisor, unit) => Number.isFinite(item) ? number.format(item / divisor) + ' ' + unit : unknown;
const mib = item => units(item, 1048576, 'MiB');
const gib = item => units(item, 1073741824, 'GiB');
const percent = item => units(item, 1, '%');
const pair = (a, b) => a != null && b != null ? value(a) + ' / ' + value(b) : unknown;
const provenance = (index, source) => {
  const { status, sampledAt } = section(index);
  return [source, evidence[status], sampledAt ? time(sampledAt) : null].filter(Boolean).join(' · ');
};
function element(tag, classes, text) {
  const node = document.createElement(tag);
  if (classes) node.className = classes;
  if (text != null) node.textContent = text;
  return node;
}
function glyph(name, size = 16) {
  const span = element('span');
  span.innerHTML = icon(name, size);
  return span;
}
function button(text, iconName, handler, kind = '') {
  const node = element('button', ('button ' + kind).trim());
  node.type = 'button';
  if (iconName) node.append(glyph(iconName));
  node.append(text);
  if (handler) node.addEventListener('click', handler);
  else {
    node.disabled = true;
    node.title = 'Geblokkeerd totdat de vereiste vrijgaveproeven zijn uitgevoerd.';
  }
  return node;
}
function actionGroup(...buttons) {
  const node = element('div', 'actions');
  node.append(...buttons);
  return node;
}
function disabled(text, iconName, kind) { return button(text, iconName, null, kind); }
function mutateButton(text, icon, action, kind = '') {
  const node = button(text, icon, () => mutate(action), kind);
  node.disabled = !state.connected;
  return node;
}
function pauseControls(paused) {
  const toggle = mutateButton(paused ? 'Hervatten' : 'Pauzeren', 'pause', paused ? 'automation.resume' : 'automation.pause');
  toggle.disabled ||= typeof paused !== 'boolean';
  return actionGroup(toggle, mutateButton('Veilige noodstop', 'stop', 'automation.stop', 'danger'));
}
let writePending;
let writeNotice = '';
function showWriteNotice(message) {
  writeNotice = message;
  $('notice').textContent = message;
  $('notice').classList.add('visible');
}
async function mutate(action, args = {}) {
  if (!state.connected || writePending) return false;
  showWriteNotice('Aanvraag wordt verwerkt…');
  const response = await new Promise(resolve => {
    const id = crypto.randomUUID();
    const timer = setTimeout(() => resolve({ error: {
      message: 'Uitkomst onbekend. Controleer de taakstatus voordat je een nieuwe aanvraag doet.'
    } }), 180000);
    writePending = { id, finish: message => { clearTimeout(timer); resolve(message); } };
    try { bridge.postMessage({ v: 1, id, action, args }); }
    catch { writePending.finish({ error: { message: 'De aanvraag kon niet worden verzonden.' } }); }
  });
  writePending = null;
  showWriteNotice(response.data?.message ?? response.error?.message ?? 'Uitkomst onbekend. Controleer de taakstatus.');
  schedule(0);
  return response.ok === true;
}
function field(label, input) {
  const node = element('label', 'field', label);
  node.append(input);
  return node;
}
function editDialog(title, fields, action, getArgs) {
  const dialog = $('dialog');
  $('dialog-title').textContent = title;
  const body = $('dialog-body');
  const save = element('button', 'button primary', 'Opslaan');
  save.type = 'button';
  const result = element('p', 'subtle');
  result.setAttribute('role', 'status');
  body.replaceChildren(layout('stack', ...fields, save, result));
  save.addEventListener('click', async () => {
    if (!$('dialog-form').reportValidity() || writePending) return;
    save.disabled = true;
    const saved = await mutate(action, getArgs());
    if (saved && body.contains(save)) dialog.close();
    else if (body.contains(save)) { result.textContent = writeNotice; save.disabled = false; }
  });
  dialog.showModal();
}
function draftDialog() {
  const title = element('input');
  const target = element('input');
  const pattern = element('input');
  for (const [node, max] of [[title, 120], [target, 240], [pattern, 128]]) {
    node.required = true;
    node.maxLength = max;
  }
  pattern.placeholder = '*.pdf';
  const source = element('select');
  source.append(new Option('Downloads', '0'), new Option('Inbox', '1'));
  const priority = element('input');
  Object.assign(priority, { type: 'number', min: 1, max: 1000, value: '100', required: true });
  editDialog('Nieuw regelconcept', [
    field('Titel', title), field('Bronmap', source), field('Bestaande doelmap onder C:\\Data', target),
    field('Bestandsnaampatroon', pattern), field('Prioriteit', priority)
  ], 'rule.draft', () => ({ title: title.value.trim(), target: target.value.trim(), pattern: pattern.value.trim(),
    source: Number(source.value), priority: priority.valueAsNumber }));
}
function singleMoveDialog(entry) {
  const [name, folder, , , , revision] = entry;
  const target = element('input');
  target.required = true;
  target.maxLength = 240;
  editDialog('Eenmalig indelen', [element('p', '', name), field('Bestaande doelmap onder C:\\Data', target)],
    'file.move', () => ({ source: folder === 'Downloads' ? 0 : 1, name, revision, target: target.value.trim() }));
}
const editableSettings = {
  RapportIntervalDagen: ['Rapportinterval (dagen)', 1, 365],
  DuplicaatIntervalDagen: ['Duplicaatinterval (dagen)', 1, 365],
  AutomatischeDuplicaatScan: ['Geplande duplicaatcontrole'],
  AutomatischMedia: ['Automatische media-indeling'],
  Rapport: ['Gepland rapport'],
  Meldingen: ['Windows-meldingen'],
  MinimumVrijMiB: ['Melding bij vrije ruimte onder (MiB)', 100, 1048576]
};
function settingDialog(key, before) {
  const [label, min, max] = editableSettings[key];
  const input = element(min ? 'input' : 'select');
  if (min) Object.assign(input, { type: 'number', min, max, value: String(before), required: true });
  else {
    if (key !== 'AutomatischMedia') input.append(new Option('Aan', 'true'));
    input.append(new Option('Uit', 'false'));
    if (key !== 'AutomatischMedia') input.value = String(before);
  }
  editDialog(label, [field('Nieuwe waarde', input)], 'settings.save',
    () => ({ key, before, value: min ? input.valueAsNumber : input.value === 'true' }));
}
function info(text, tone = 'info') {
  const node = element('div', 'callout ' + tone);
  node.append(glyph(tone === 'warn' ? 'alert' : 'info'), element('span', '', text));
  return node;
}
function jump(text, target) {
  const node = element('a', 'text-link', text);
  node.href = '#' + target;
  node.append(glyph('arrow', 15));
  return node;
}
function heading(title, hint, actions) {
  const node = element('div', 'page-head');
  const copy = element('div');
  copy.append(element('h1', '', title), element('p', '', hint));
  node.append(copy);
  if (actions) node.append(actions);
  return node;
}
function panel(title, hint, body, actions) {
  const node = element('section', 'card');
  const head = element('div', 'card-head');
  const copy = element('div');
  copy.append(element('h2', '', title));
  if (hint) copy.append(element('p', 'subtle', hint));
  head.append(copy);
  if (actions) head.append(actions);
  node.append(head, body);
  return node;
}
function metric(title, text, note, iconName, tone = '') {
  const node = element('section', 'metric');
  const head = element('div', 'metric-head');
  const symbol = glyph(iconName, 15);
  symbol.className = 'metric-glyph ' + tone;
  head.append(symbol, title);
  node.append(head, element('strong', 'metric-value', text), element('p', '', note));
  return node;
}
function layout(classes, ...children) {
  const node = element('div', classes);
  node.append(...children);
  return node;
}
function details(rows) {
  const node = element('dl', 'detail-list');
  for (const [label, text] of rows) {
    const item = element('div');
    item.append(element('dt', '', label), element('dd', '', value(text)));
    node.append(item);
  }
  return node;
}
function showDetails(title, cells) {
  $('dialog-title').textContent = title;
  $('dialog-body').replaceChildren(details(cells));
  $('dialog').showModal();
}

function table(id, title, rows, columns, filterAt = -1, withDetails = false) {
  const saved = tables.get(id) ?? { query: '', filter: '', order: -1, direction: 1 };
  tables.set(id, saved);
  const node = element('div');
  node.id = id;
  const input = element('input');
  input.type = 'search';
  input.maxLength = 256;
  input.placeholder = 'Zoeken…';
  input.setAttribute('aria-label', 'Zoeken in ' + title);
  input.value = saved.query;
  const search = element('label', 'search');
  search.append(glyph('search'), input);
  const toolbar = layout('toolbar', search);
  const filter = element('select');
  filter.setAttribute('aria-label', 'Status filteren in ' + title);
  if (filterAt >= 0) {
    for (const option of ['', ...new Set(rows.map(item => value(item[filterAt])).concat(saved.filter).filter(Boolean))]) {
      filter.append(new Option(option || 'Alle statussen', option));
    }
    filter.value = saved.filter;
    toolbar.append(filter);
  }
  const scroll = element('div', 'table-wrap');
  scroll.tabIndex = 0;
  scroll.setAttribute('role', 'region');
  scroll.setAttribute('aria-label', title);
  const grid = element('table');
  grid.setAttribute('aria-label', title);
  const header = grid.createTHead().insertRow();
  const body = grid.createTBody();
  const count = element('p', 'table-count');
  const formatCell = (item, index) => (columns[index][1] ?? value)(item[index]);
  function redraw() {
    const query = saved.query.trim().toLocaleLowerCase('nl-NL');
    const list = rows.filter(item => (!saved.filter || formatCell(item, filterAt) === saved.filter)
      && columns.some((_, i) => formatCell(item, i).toLocaleLowerCase('nl-NL').includes(query)));
    if (saved.order >= 0) {
      const by = saved.order;
      list.sort((a, b) => saved.direction * (typeof a[by] === 'number' && typeof b[by] === 'number'
        ? a[by] - b[by] : collator.compare(a[by] ?? '', b[by] ?? '')));
    }
    body.replaceChildren();
    for (const entry of list) {
      const tr = body.insertRow();
      columns.forEach((_, i) => {
        const cell = tr.insertCell();
        const formatted = formatCell(entry, i);
        if (i === filterAt) {
          const pill = element('span', 'pill');
          pill.append(element('i'), formatted);
          cell.append(pill);
        } else cell.textContent = formatted;
      });
      if (withDetails) {
        const detailButton = button('Details', 'chevron', () => showDetails(title, columns.map(([label], i) => [label, formatCell(entry, i)])));
        detailButton.dataset.key = JSON.stringify(entry);
        const cell = tr.insertCell();
        cell.append(detailButton);
        if (typeof withDetails === 'function') {
          const action = withDetails(entry);
          if (action) cell.append(action);
        }
      }
    }
    if (!list.length) {
      const cell = body.insertRow().insertCell();
      cell.className = 'empty';
      cell.colSpan = columns.length + Number(withDetails);
      cell.textContent = rows.length ? 'Geen resultaten voor deze selectie.' : 'Geen rijen beschikbaar.';
    }
    count.textContent = `${list.length} van ${rows.length} geladen resultaten`;
    [...header.cells].forEach((cell, i) => {
      if (saved.order === i) cell.setAttribute('aria-sort', saved.direction === 1 ? 'ascending' : 'descending');
      else cell.removeAttribute('aria-sort');
    });
  }
  columns.forEach(([label], i) => {
    const cell = element('th');
    cell.scope = 'col';
    const sort = element('button', 'sort', label);
    sort.type = 'button';
    sort.dataset.sort = String(i);
    sort.addEventListener('click', () => {
      saved.direction = saved.order === i ? -saved.direction : 1;
      saved.order = i;
      redraw();
      schedulePersist();
    });
    cell.append(sort);
    header.append(cell);
  });
  if (withDetails) {
    const cell = element('th', '', 'Actie');
    cell.scope = 'col';
    header.append(cell);
  }
  input.addEventListener('input', () => { saved.query = input.value; redraw(); schedulePersist(); });
  filter.addEventListener('change', () => { saved.filter = filter.value; redraw(); schedulePersist(); });
  if (rows.length) {
    scroll.addEventListener('scroll', () => { saved.x = scroll.scrollLeft; saved.y = scroll.scrollTop; schedulePersist(); });
    requestAnimationFrame(() => { if (scroll.isConnected) scroll.scrollTo(saved.x ?? 0, saved.y ?? 0); });
  }
  scroll.append(grid);
  node.append(toolbar, scroll, count);
  redraw();
  return node;
}
function listing(index, id, label, source, columns, filterAt, withDetails, actions) {
  return panel(label, provenance(index, source), table(id, label, section(index).rows ?? [], columns, filterAt, withDetails), actions);
}

const tasks = [['Taak'], ['Status'], ['Laatste poging', time], ['Laatste succes', time], ['Volgende poging (raming)', time]];
const scheduler = [['Windows-taak'], ['Status'], ['Laatste start', time], ['Volgende start', time], ['Resultaatcode']];
const history = [['Tijdstip', time], ['Taak'], ['Status'], ['Melding']];
const settings = [['Instelling'], ['Waarde'], ['Bron']];
const selections = (label, items, selected, change) => {
  const node = element('div', 'seg');
  node.setAttribute('role', 'group');
  node.setAttribute('aria-label', label);
  for (const [key, title] of items) {
    const item = element('button', '', title);
    item.type = 'button';
    item.dataset.selection = label + '-' + key;
    item.setAttribute('aria-pressed', String(key === selected));
    item.addEventListener('click', () => change(key));
    node.append(item);
  }
  return node;
};

function chartPanel(index) {
  const series = ['CPU', 'RAM', 'Schijf'];
  const controls = layout('chart-tools',
    selections('Meetreeks', series.map((label, i) => [i, label]), state.series, i => { state.series = i; render(true); }),
    selections('Tijdsvenster', [[30, '30 min'], [120, '2 uur']], state.range, i => { state.range = i; render(true); }));
  const chart = element('div');
  chart.id = 'chart';
  const caption = element('p', 'chart-caption');
  caption.id = 'chart-caption';
  const node = panel('Systeembelasting', provenance(index, 'Windows · CPU 250 ms, RAM en schijfmomentopname'), layout('', chart, caption), controls);
  return node;
}
function drawChart() {
  const chart = $('chart');
  if (!chart) return;
  const caption = $('chart-caption');
  const series = ['CPU', 'RAM', 'Schijf'][state.series];
  const points = samples.filter(sample => sample.at >= Date.now() - state.range * 60000 && Number.isFinite(sample.values[state.series]));
  if (!points.length) {
    chart.replaceChildren(element('p', 'subtle', 'Nog geen metingen voor deze reeks.'));
    caption.textContent = 'De app bewaart metingen tijdens deze sessie.';
    return;
  }
  const width = Math.max(220, chart.clientWidth);
  const first = points[0].at;
  const last = points.at(-1).at;
  const x = t => first === last ? 42 : 42 + (width - 51) * (t - first) / (last - first);
  const y = n => 143 - Math.max(0, Math.min(100, n)) * 1.23;
  const svg = (tag, properties) => {
    const node = document.createElementNS('http://www.w3.org/2000/svg', tag);
    Object.entries(properties).forEach(([key, val]) => node.setAttribute(key, val));
    return node;
  };
  const graph = svg('svg', { class: 'chart-svg', viewBox: `0 0 ${width} 172`, role: 'group', 'aria-label': series + ' in procenten. Gebruik de pijltoetsen.' });
  for (const level of [0, 25, 50, 75, 100]) {
    const text = svg('text', { x: 0, y: y(level) + 4 });
    text.textContent = level + '%';
    graph.append(text, svg('line', { x1: 42, x2: width - 9, y1: y(level), y2: y(level), class: 'chart-grid' }));
  }
  const coordinates = points.map(point => x(point.at) + ',' + y(point.values[state.series])).join(' ');
  if (points.length > 1) {
    graph.append(svg('polygon', { class: 'chart-area', points: '42,143 ' + coordinates + ' ' + (width - 9) + ',143' }));
    graph.append(svg('polyline', { class: 'chart-line', points: coordinates }));
  }
  for (const [at, anchor] of first === last ? [[first, 'start']] : [[first, 'start'], [last, 'end']]) {
    const label = svg('text', { x: x(at), y: 164, 'text-anchor': anchor });
    label.textContent = clock.format(at);
    graph.append(label);
  }
  const description = point => clock.format(point.at) + ' · ' + series + ' ' + percent(point.values[state.series]);
  const active = points.some(point => point.at === state.point) ? state.point : last;
  const markers = points.map((point, i) => {
    const mark = svg('g', { class: 'chart-point' + (point.at === active ? ' active' : ''), role: 'button',
      tabindex: point.at === active ? 0 : -1, 'data-point': point.at, 'aria-label': description(point) });
    const cx = x(point.at), cy = y(point.values[state.series]);
    mark.append(svg('circle', { cx, cy, r: 12, fill: 'transparent' }), svg('circle', { cx, cy, r: 3.7 }));
    function select() {
      state.point = point.at;
      markers.forEach(other => {
        other.classList.toggle('active', other === mark);
        other.setAttribute('tabindex', other === mark ? '0' : '-1');
      });
      caption.textContent = description(point);
    }
    mark.addEventListener('focus', select);
    mark.addEventListener('pointerenter', () => { caption.textContent = description(point); });
    mark.addEventListener('click', () => mark.focus());
    mark.addEventListener('keydown', event => {
      if (!['ArrowLeft', 'ArrowRight'].includes(event.key)) return;
      event.preventDefault();
      markers[Math.max(0, Math.min(i + (event.key === 'ArrowLeft' ? -1 : 1), points.length - 1))].focus();
    });
    graph.append(mark);
    return mark;
  });
  const focused = document.activeElement?.dataset.point;
  chart.replaceChildren(graph);
  caption.textContent = description(points.find(point => point.at === active));
  if (focused) markers.find(mark => mark.dataset.point === focused)?.focus({ preventScroll: true });
}

function storagePanel(index) {
  const disks = section(index).rows ?? [];
  const list = element('div', 'stack');
  for (const [name, free, total] of disks) {
    const disk = element('div');
    const summary = element('div', 'storage-summary');
    const used = Math.max(0, total - free);
    summary.append(element('strong', '', gib(used).replace(' ', '\u00a0')), element('span', 'subtle', 'gebruikt van ' + gib(total) + ' op ' + name));
    const meter = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    meter.setAttribute('class', 'storage-bar');
    meter.setAttribute('viewBox', '0 0 1000 12');
    meter.setAttribute('preserveAspectRatio', 'none');
    meter.setAttribute('aria-hidden', 'true');
    const legend = element('div', 'legend');
    const parts = [['Gebruikt', used, 'swatch-0'], ['Vrij', free, 'swatch-4']];
    let offset = 0;
    for (const [label, bytes, css] of parts) {
      const width = 1000 * bytes / total;
      const segment = document.createElementNS('http://www.w3.org/2000/svg', 'rect');
      segment.setAttribute('class', css);
      segment.setAttribute('fill', 'currentColor');
      segment.setAttribute('x', String(offset));
      segment.setAttribute('y', '0');
      segment.setAttribute('width', String(width));
      segment.setAttribute('height', '12');
      meter.append(segment);
      const entry = element('div', 'legend-row');
      entry.append(element('i', css), element('span', '', label), element('b', '', gib(bytes)));
      legend.append(entry);
      offset += width;
    }
    disk.append(summary, meter, legend);
    list.append(disk);
  }
  if (!disks.length) list.append(element('p', 'subtle', 'Geen vaste volumes uitgelezen.'));
  return panel('Opslagverdeling', provenance(index, 'Windows · vaste volumes'), list);
}
function overview() {
  const [paused, queued] = row(2);
  const [mode, windows] = row(4);
  const primary = section(1).rows?.find(disk => /^C:/i.test(disk[0])) ?? row(1);
  const [cpu, memory, available] = row(0);
  const alerts = [
    ['automatisering', 'Watcher-heartbeat', provenance(2, 'Automation Watcher')],
    ['onedrive', 'Windows-handhaving', windows ? windows + ' · laatst geregistreerd' : 'Onbevestigd'],
    ['diagnostiek', 'Systeemmeting', 'CPU ' + percent(cpu) + ' · RAM vrij ' + gib(available) + ' van ' + gib(memory)]
  ];
  const attention = element('div', 'alerts');
  for (const [target, title, note] of alerts) {
    const link = element('a', 'alert-row');
    link.href = '#' + target;
    const symbol = glyph('info');
    symbol.className = 'alert-symbol info';
    const copy = element('span');
    copy.append(element('strong', '', title), element('small', '', note));
    link.append(symbol, copy, glyph('chevron', 14));
    attention.append(link);
  }
  return [
    heading('Systeemoverzicht', 'Lokale opslag, automatisering en systeemstatus.',
      pauseControls(paused)),
    layout('stack',
      layout('metrics',
        metric('Automatisering', paused == null ? unknown : paused ? 'Gepauzeerd' : 'Vrijgegeven', provenance(2, 'Watcher'), 'bolt'),
        metric('OneDrive-profiel', value(mode), provenance(4, 'Manager-profiel'), 'cloudOff', 'warn'),
        metric('Vrije schijfruimte', gib(primary[1]), primary[0] ?? 'Vast volume', 'disk'),
        metric('Wachtrij', value(queued), 'Aanvraagmarkeringen per taak', 'list')),
      layout('overview-grid', chartPanel(0), storagePanel(1)),
      layout('overview-grid',
        listing(3, 'recent', 'Automation Centre', 'Recente taken en berekende planning', tasks, 1, false, jump('Alle taken', 'automatisering')),
        panel('Vraagt aandacht', '', attention)))
  ];
}
function automation() {
  const [paused, queued, sources] = row(0);
  return [
    heading('Automation Centre', 'Taakstatus, berekende planning en de lokale wachtrij.',
      pauseControls(paused)),
    layout('stack',
      layout('metrics three',
        metric('Planner', paused == null ? unknown : paused ? 'Gepauzeerd' : 'Vrijgegeven', 'Pauzevlag uit instellingen', 'bolt'),
        metric('Wachtrij', value(queued), 'Aanvraagmarkeringen per taak', 'list'),
        metric('Watcher-bronnen', value(sources), provenance(0, 'Watcher-heartbeat'), 'pulse')),
      listing(1, 'jobs', 'Geplande taken', 'Plannerstatus · berekende planning', tasks, 1, true, jump('Taakinstellingen', 'instellingen')),
      panel('Lokale taken aanvragen', '', actionGroup(mutateButton('Maandrapport', 'report', 'task.report'),
        mutateButton('Duplicaatcontrole', 'copy', 'task.duplicates'), mutateButton('Opslagscan', 'disk', 'task.storage'))),
      listing(2, 'scheduler', 'Windows Taakplanner', 'Windows Taakplanner · beperkte gebruikersrechten', scheduler, 1, true),
      panel('Taakhistorie', 'Incidenten, resultaten en handmatige aanvragen.', jump('Open rapporten en historie', 'rapporten')))
  ];
}
function files() {
  const rules = state.tab === 'regels';
  const [mediaCount, mediaConflicts, mediaRevision] = row(1);
  const mediaMessage = mediaConflicts ? 'Er zijn doelconflicten' : mediaCount === 0 ? 'Geen geschikte bestanden'
    : mediaCount > 0 && !mediaRevision ? 'Het voorstel overschrijdt de batchlimiet'
    : section(1).status === 'error' ? 'Het voorstel kon niet worden gecontroleerd'
    : 'Doelmap Inbox\\Downloads\\Media';
  const tabs = selections('Bestandsweergave', [['regels', 'Regels'], ['voorstellen', 'Bestandsvoorstellen']], state.tab,
    tab => { state.tab = tab; render(true); schedule(0); schedulePersist(); });
  const findings = rules
    ? listing(0, 'rules', 'Classificatieregels', 'Opgeslagen Manager-regels · laagste prioriteitswaarde eerst',
        [['Regel'], ['Bron'], ['Patroon'], ['Doel'], ['Prioriteit'], ['Status']], 5, entry => {
          const [, , , , , status, ruleid, revision, summary, enabled] = entry;
          if (!ruleid || (!enabled && status === 'Controle vereist')) return null;
          return button(enabled ? 'Uitschakelen' : 'Goedkeuren', enabled ? 'stop' : 'check',
            () => mutate('rule.toggle', { ruleid, revision, summary, enabled: !enabled }));
        },
        button('Proefweergave uitvoeren', 'play', () => { state.tab = 'voorstellen'; render(true); schedule(0); schedulePersist(); }))
    : listing(0, 'candidates', 'Bestandsvoorstellen', 'Downloads en Inbox · afgegrensde metadatacontrole',
        [['Bestand'], ['Bron'], ['Omvang', mib], ['Regel of categorie'], ['Status']], 4, entry =>
          entry[0] && entry[5] && entry[0].length <= 160
            ? button('Eenmalig indelen', 'folder', () => singleMoveDialog(entry)) : null);
  const mediaReview = rules ? [] : [listing(2, 'media-review', 'Mediavoorstel', mediaMessage,
    [['Bestand'], ['Bron'], ['Omvang', mib]], -1, false,
    mediaRevision ? button('Media indelen', 'folder', () => mutate('media.organize', { count: mediaCount, revision: mediaRevision }))
      : disabled('Media indelen', 'folder'))];
  return [
    heading('Bestanden & regels', 'Bekijk classificatieregels en voorstellen uit Downloads en Inbox.',
      actionGroup(button('Nieuw concept', 'plus', draftDialog, 'primary'))),
    layout('stack', layout('', tabs),
      info('Bekijk de proefweergave vóór je een regel goedkeurt.'),
      rules ? findings : info('Eenmalig indelen controleert het gekozen bestand opnieuw en maakt een back-up.'),
      rules ? panel('Groot en archief', provenance(1, 'Laatste opgeslagen opslagscan'),
        details([['Scanbestand', row(1)[0]], ['Gewijzigd', time(row(1)[1])]]),
        mutateButton('Opslagscan aanvragen', 'play', 'task.storage')) : findings, ...mediaReview)
  ];
}
function duplicates() {
  const [scanned, groups, errors, skipped] = row(0);
  const warnings = errors == null || skipped == null ? null : errors + skipped;
  const projected = section(1).rows?.length
    ? section(1).rows.reduce((sum, group) => sum + (group[3] ?? 0), 0) : null;
  return [
    heading('Duplicaten', 'Vergelijk gecachte inhoudsgroepen en de geraamde opslagwinst.',
      actionGroup(mutateButton('Hashes opnieuw', 'refresh', 'task.hashes'), mutateButton('Scan aanvragen', 'play', 'task.duplicates', 'primary'))),
    layout('stack',
      layout('metrics three',
        metric('Groepen', value(groups), provenance(0, 'Opgeslagen scanrapport'), 'copy'),
        metric('Geraamde ruimte', mib(projected), 'Berekend voor de geladen cachegroepen', 'disk'),
        metric('Scanwaarschuwingen', value(warnings), warnings == null ? 'Scanuitkomst onbekend' : `Hashfouten ${errors} · overgeslagen mappen ${skipped}`, 'alert', warnings ? 'warn' : '')),
      listing(1, 'groups', 'Resultaten per groep', 'Laatste hashcache · cachematches vereisen hercontrole',
        [['Bestand'], ['Exemplaren'], ['Per bestand', mib], ['Raming', mib], ['Bewijs']], 4, true),
      info(scanned == null ? 'Het aantal onderzochte bestanden is onbekend.' : value(scanned) + ' bestanden onderzocht volgens het opgeslagen scanrapport.'))
  ];
}
function syncDetails(index) {
  const [synced, total, pending, failures, expected, missing] = row(index);
  return details([['Gemeld gesynchroniseerd', pair(synced, total)], ['Onbevestigde items', pending], ['Clientfouten', failures],
    ['Verwacht volgens journaal', expected], ['Ontbrekend volgens journaal', missing], ['Onafhankelijk herstel van productieback-up', 'Onbevestigd']]);
}
function cloud() {
  const [mode, windows, processes, run, changed, result, trial] = row(0);
  const [synced, total] = row(1);
  const [firewall, startup, checked, coverage] = row(2);
  const [released, canRestore, canChange] = row(3);
  return [
    heading('OneDrive & profielen', 'Manager-profiel, Windows-handhaving en clientstatus.'),
    layout('stack',
      ...(!released ? [info('Profielbediening wacht op vrijgave van de beschermde Windows-helper.')] :
        !canChange ? [info('De vorige profieluitkomst vraagt om controle of expliciet herstel.')] : []),
      layout('metrics three',
        metric('Manager-profiel', value(mode), provenance(0, mode && section(0).status === 'missing' ? 'Backendstandaard' : 'Opgeslagen profiel'), 'cloud'),
        metric('Effectief Windows-beleid', value(firewall), provenance(2, 'Actieve firewall'), 'shield', 'warn'),
        metric('Clientstatus', pair(synced, total), provenance(1, 'OneDrive-clientmetadata'), 'refresh')),
      layout('equal-grid',
        panel('Profielbediening', 'Manager-offline geldt voor de cloudtaken van Manager.',
          layout('stack', details([['Zichtbare processen in deze sessie', processes], ['OneDrive-opstartvermelding', run],
            ['Windows-aanmeldtaak', startup], ['Actieve firewall gecontroleerd', time(checked)], ['Bereik van de blokkade', coverage],
            ['Laatst geregistreerde toepassing', windows], ['Laatste profielwijziging', time(changed)],
            ['Uitkomst laatst aangevraagd profiel', result], ['Proefprofiel', trial]]),
          actionGroup(canChange ? mutateButton('Windows offline toepassen', 'cloudOff', 'profile.offline') : disabled('Windows offline toepassen', 'cloudOff'),
            canChange ? mutateButton('Online toepassen', 'cloud', 'profile.online', 'primary') : disabled('Online toepassen', 'cloud', 'primary'),
            canRestore ? mutateButton('Windows herstellen', 'history', 'profile.restore') : disabled('Windows herstellen', 'history')))),
        panel('Clientcontrole', provenance(1, 'Opgeslagen controle van OneDrive-metadata'),
          layout('stack', syncDetails(1), actionGroup(jump('Bekijk back-upbewijs', 'backup'))))))
  ];
}
function cloudQuotaDialog() {
  const free = element('input');
  Object.assign(free, { type: 'number', min: 1, max: 100000000, required: true });
  editDialog('OneDrive-quota bevestigen', [
    element('p', '', 'Controleer de actuele vrije opslagruimte in OneDrive. De bevestiging geldt 30 minuten voor één poging.'),
    field('Vrije ruimte in MiB', free)
  ], 'cloud.backup', () => ({ free: free.valueAsNumber }));
}
function versionRestoreDialog(entry) {
  const target = element('input');
  target.required = true;
  target.maxLength = 240;
  editDialog('Versie herstellen', [
    element('p', '', 'Versie ' + entry[0] + ' · ' + time(entry[1])),
    field('Nieuw bestand in een goedgekeurde map', target)
  ], 'version.restore', () => ({ reference: entry[4], target: target.value.trim() }));
}
function backups() {
  const [docs, excluded, bytes] = row(0);
  const [synced, total] = row(1);
  const [problems, integrity] = row(2);
  const [labelConfigured, volumeVisible] = row(5);
  const [online, approved] = row(6);
  const [cloudTest] = row(7);
  return [
    heading('Back-ups & herstel', 'Bekijk versiebeheer, geregistreerde integriteit en herstelbewijs.',
      actionGroup(disabled('OneDrive voorstel', 'list'), online && approved
        ? button('Back-up aanvragen', 'plus', cloudQuotaDialog, 'primary') : disabled('Back-up aanvragen', 'plus', 'primary'))),
    layout('stack',
      info(!online ? 'Cloudtaken en versieherstel wachten op het onlineprofiel.'
        : !approved ? 'De documentback-up is uitgeschakeld.'
        : 'Controleer het actuele quotum vóór een back-upaanvraag.'),
      layout('metrics three',
        metric('Lokaal back-upresultaat', value(docs), provenance(0, 'Geregistreerde documenten'), 'check'),
        metric('OneDrive-client', pair(synced, total), provenance(1, 'OneDrive-clientmetadata'), 'cloud'),
        metric('Onafhankelijke cloudproef', cloudTest ? 'Geslaagd' : 'Onbevestigd',
          cloudTest ? 'Twee synthetische versies teruggehaald via OneDrive op het web' : 'Geen proefbewijs beschikbaar', 'shield')),
      layout('equal-grid',
        panel('Lokale integriteit', provenance(2, 'Gegevens/herstel-status.json'),
          details([['Niet verifieerbaar', problems], ['Laatste controle', integrity], ['Overgeslagen bij back-up', excluded], ['Back-upopslag', mib(bytes)]]),
          online ? mutateButton('Integriteit controleren', 'check', 'cloud.integrity') : disabled('Integriteit controleren', 'check')),
        panel('Onafhankelijke fysieke kopie', provenance(5, 'Detectie op ingesteld volumelabel'),
          details([['Volumelabel ingesteld', labelConfigured], ['Volume zichtbaar', volumeVisible], ['Kopie bevestigd', 'Onbevestigd']]))),
      listing(3, 'versions', 'Versieverwijzingen', 'Back-upjournaal · maximaal 150 recente unieke vermeldingen',
        [['Versiecode'], ['Versie', time], ['Bron'], ['Lokale status']], 3, entry =>
          online && entry[4] ? button('Versie herstellen', 'history', () => versionRestoreDialog(entry)) : null),
      listing(4, 'batches', 'Herstelhistorie en batches', 'Lokale indelingsjournalen en geregistreerd versieherstel',
        [['Tijdstip', time], ['Activiteit'], ['Bewijs'], ['Batch']], 2, entry => {
          const batchid = entry[3], revision = entry[4];
          return batchid && revision ? button('Batch terugzetten', 'history',
            () => mutate('batch.restore', { batchid, revision })) : null;
        }))
  ];
}
function reports() {
  return [
    heading('Rapporten & historie', 'Doorzoek geregistreerde uitvoeringen, rapporten en incidenten.',
      actionGroup(mutateButton('Maandrapport aanvragen', 'report', 'task.report', 'primary'))),
    layout('stack',
      listing(0, 'history', 'Activiteitenlogboek', 'Centrumjournaal · technische details met paden worden afgeschermd', history, 2, true),
      listing(1, 'reports', 'Beschikbare rapporten', 'Manager/Rapporten · opgeslagen rapportmetadata',
        [['Rapport'], ['Gewijzigd', time], ['Omvang', bytes => units(bytes, 1024, 'KiB')]], -1, true),
      actionGroup(jump('Scanresultaten', 'duplicaten'), jump('Herstelstatus', 'backup'), jump('Incidenten', 'diagnostiek')))
  ];
}
function diagnostics() {
  const [cpu, memory, free, disk] = row(0);
  const [, queued, watched] = row(2);
  return [
    heading('Systeemdiagnostiek', 'Controleer watcher, planner en taakbevindingen.',
      actionGroup(button('Diagnostiek vernieuwen', 'refresh', () => schedule(0), 'primary'))),
    layout('stack',
      layout('metrics three',
        metric('Watcher-heartbeat', section(2).sampledAt ? time(section(2).sampledAt) : unknown, evidence[section(2).status] ?? '', 'pulse'),
        metric('Actuele CPU', percent(cpu), 'Windows · momentopname', 'pulse'),
        metric('RAM vrij', gib(free), 'Totaal ' + gib(memory), 'disk')),
      layout('equal-grid', chartPanel(0), panel('Watcher & planner', provenance(2, 'Watcher-status'),
        details([['Bewaakte bronnen', watched], ['Wachtrij', queued], ['Schijfactiviteit', percent(disk)]]))),
      listing(1, 'diag-scheduler', 'Taakplanner', 'Status en laatste resultaatcode uit Windows', scheduler, 1, true),
      listing(4, 'devices', 'Gezondheid van apparatuur', 'Windows Storage en WMI',
        [['Controle'], ['Apparaat / bron'], ['Uitkomst']], -1, false),
      listing(3, 'incidents', 'Incidenten', 'Onderhoudsjournaal · technische details met paden worden afgeschermd', history, 2, true))
  ];
}
function preferences() {
  const choose = element('select');
  choose.id = 'theme-select';
  choose.append(new Option('Donker', 'dark'), new Option('Licht', 'light'));
  choose.value = state.theme;
  choose.addEventListener('change', () => setTheme(choose.value));
  const label = element('label', 'field', 'Thema');
  label.append(choose);
  const edit = Object.entries(editableSettings).flatMap(([key, [title, min, max]]) => {
    const before = [...(section(0).rows ?? []), ...(section(1).rows ?? [])].find(item => item[0] === key)?.[1];
    if (min ? !Number.isInteger(before) || before < min || before > max : typeof before !== 'boolean') return [];
    if (key === 'AutomatischMedia' && !before) return [];
    return [button(key === 'AutomatischMedia' ? 'Automatische media-indeling uitschakelen' : title, 'settings',
      () => settingDialog(key, before))];
  });
  return [
    heading('Instellingen', 'Configureer de gedeelde Manager en kies het lokale app-thema.'),
    layout('stack',
      panel('Instellingen aanpassen', 'Deze wijzigingen gelden ook in WinForms.', actionGroup(...edit)),
      layout('equal-grid', panel('Weergave', 'Het thema wordt lokaal in het app-profiel bewaard.', label),
        panel('Privacy & externe opslag', 'Persoonlijke uitsluitingspaden worden afgeschermd.',
          details([['Extra uitsluitingen', section(0).rows?.find(item => item[0] === 'ExtraUitsluitingen')?.[1]],
            ['Extern volumelabel', section(1).rows?.find(item => item[0] === 'ExternVolume')?.[1]]]))),
      listing(1, 'centre-settings', 'Watcher & belastingsgrenzen', 'Automation Centre-configuratie', settings, -1, false),
      listing(0, 'maintenance-settings', 'Onderhoudsplanning', 'Productie-instellingen', settings, -1, false))
  ];
}

const renderers = { overzicht: overview, automatisering: automation, bestanden: files, duplicaten: duplicates,
  onedrive: cloud, backup: backups, rapporten: reports, diagnostiek: diagnostics, instellingen: preferences };

function render(preserve = false) {
  const active = document.activeElement;
  const caret = active?.matches('input[type="search"]') ? [active.selectionStart, active.selectionEnd, active.selectionDirection] : null;
  const activeTable = active?.closest('.table-wrap')?.parentElement ?? active?.closest('.toolbar')?.parentElement;
  const selection = active?.dataset.selection, point = active?.dataset.point;
  const scrolled = [...main.querySelectorAll('.table-wrap')].map(node => [node.parentElement.id, node.scrollLeft, node.scrollTop]);
  const previous = [window.scrollX, window.scrollY, main.scrollTop, main.scrollLeft];
  const body = renderers[state.page[0]]();
  const snapshot = pageData();
  if (!snapshot) body.splice(1, 0, info(state.connected ? 'De lokale gegevens worden geladen…' : 'Verbinding met de native lezer wordt geopend…'));
  if (snapshot?.error) body.splice(1, 0, info(snapshot.error + (snapshot.sections.length ? ' Eerdere gegevens blijven zichtbaar.' : ''), 'warn'));
  if (snapshot?.cursor) {
    body.push(actionGroup(button('Meer resultaten laden', 'down', () => refresh(true))));
  }
  main.replaceChildren(...body);
  chartResize.disconnect();
  if ($('chart')) {
    drawChart();
    chartResize.observe($('chart'));
  }
  if (!preserve) return;
  for (const [id, left, top] of scrolled) {
    const replacement = $(id)?.querySelector('.table-wrap');
    replacement?.scrollTo(left, top);
  }
  let replacement;
  if (activeTable) {
    const tableNode = $(activeTable.id);
    if (active.matches('input, select, .table-wrap')) replacement = tableNode?.querySelector(active.matches('input') ? 'input' : active.matches('select') ? 'select' : '.table-wrap');
    else if (active.dataset.sort) replacement = [...(tableNode?.querySelectorAll('[data-sort]') ?? [])].find(item => item.dataset.sort === active.dataset.sort);
    else if (active.dataset.key) replacement = [...(tableNode?.querySelectorAll('[data-key]') ?? [])].find(item => item.dataset.key === active.dataset.key);
  }
  if (selection || point) {
    replacement = [...main.querySelectorAll(selection ? '[data-selection]' : '[data-point]')]
      .find(item => selection ? item.dataset.selection === selection : item.dataset.point === point);
  }
  if (active?.id === 'theme-select') replacement = $('theme-select');
  replacement?.focus({ preventScroll: true });
  if (caret && replacement?.matches('input[type="search"]')) replacement.setSelectionRange(...caret);
  window.scrollTo(previous[0], previous[1]);
  main.scrollTo(previous[3], previous[2]);
}

const chartResize = new ResizeObserver(entries => {
  const node = entries[0].target;
  if (!node.isConnected || node.dataset.width === String(node.clientWidth)) return;
  node.dataset.width = String(node.clientWidth);
  drawChart();
});
let timer;
function schedule(delay) {
  clearTimeout(timer);
  if (!document.hidden && state.connected) timer = setTimeout(() => refresh(false), delay);
}
function request(action, cursor) {
  return new Promise((resolve, reject) => {
    const id = crypto.randomUUID();
    const watchdog = setTimeout(() => {
      state.pending = null;
      reject(new Error('De native lezer reageert niet op tijd.'));
    }, 18000);
    state.pending = { id, finish: message => {
      clearTimeout(watchdog);
      state.pending = null;
      if (message.ok && Array.isArray(message.data?.sections)) resolve(message.data);
      else reject(new Error(typeof message.error?.message === 'string' ? message.error.message : 'Onbekende leesfout.'));
    } };
    bridge.postMessage({ v: 1, id, action, args: cursor ? { cursor } : {} });
  });
}
let reading = false;
let queuedMore;
const restored = new Set();
function restorePosition() {
  const key = tabName();
  if (restored.has(key) || !pageData()?.sections.length) return;
  restored.add(key);
  const saved = positions.get(key);
  if (saved) {
    window.scrollTo(saved[0], saved[1]);
    main.scrollTo(saved[3], saved[2]);
  }
}
async function refresh(more) {
  if (!state.connected || document.hidden) return;
  const action = tabName();
  if (reading) {
    if (more) queuedMore = action;
    return;
  }
  clearTimeout(timer);
  const previous = cache.get(action);
  if (more && !previous?.cursor) return;
  reading = true;
  try {
    const first = await request(action, more ? previous.cursor : null);
    const combined = { sections: more ? previous.sections.map(item => ({ ...item, rows: [...item.rows] })) : first.sections,
      cursor: first.cursor, pages: more ? previous.pages + 1 : 1 };
    const append = next => next.sections.forEach((item, index) => combined.sections[index].rows.push(...item.rows));
    if (more) append(first);
    while (!more && combined.cursor && combined.pages < Math.min(previous?.pages ?? 1, 5) && action === tabName() && !document.hidden) {
      const next = await request(action, combined.cursor);
      append(next);
      combined.cursor = next.cursor;
      combined.pages++;
    }
    cache.set(action, combined);
    if (['overview.read', 'diagnostics.read'].includes(action)) {
      const at = Date.parse(combined.sections[0].sampledAt);
      const [cpu, total, available, disk] = combined.sections[0].rows[0] ?? [];
      if (Number.isFinite(at)) {
        samples.push({ at, values: [cpu, total > 0 && available != null ? 100 * (total - available) / total : null, disk] });
        while (samples.length > 240 || samples[0].at < Date.now() - 7200000) samples.shift();
      }
    }
  } catch (error) {
    cache.set(action, { ...(previous ?? { sections: [], pages: 0 }), error: error.message, cursor: null });
  } finally {
    reading = false;
    if (action === tabName()) {
      render(true);
      restorePosition();
      if (queuedMore === action && pageData()?.cursor) {
        queuedMore = null;
        void refresh(true);
      } else {
        queuedMore = null;
        schedule(action === 'overview.read' ? 20000 : 45000);
      }
    } else {
      queuedMore = null;
      schedule(0);
    }
  }
}

function setTheme(theme) {
  state.theme = theme === 'light' ? 'light' : 'dark';
  document.documentElement.dataset.theme = state.theme;
  const label = state.theme === 'dark' ? 'Licht thema inschakelen' : 'Donker thema inschakelen';
  $('theme').replaceChildren(glyph(state.theme === 'dark' ? 'sun' : 'moon', 17));
  $('theme').title = label;
  $('theme').setAttribute('aria-label', label);
  if ($('theme-select')) $('theme-select').value = state.theme;
  try { localStorage.setItem('pcom-live-theme', state.theme); } catch { /* profile unavailable */ }
}
function menu(open, focus = true) {
  shell.classList.toggle('menu-open', open);
  $('menu').setAttribute('aria-expanded', String(open));
  $('menu').setAttribute('aria-label', open ? 'Navigatie sluiten' : 'Navigatie openen');
  $('scrim').hidden = !open;
  main.inert = open;
  document.querySelector('.top-actions').inert = open;
  if (focus) {
    if (open) $('navigation').querySelector('[aria-current]')?.focus();
    else $('menu').focus();
  }
}
function route(focus) {
  const key = location.hash.slice(1);
  if (key === 'content' && focus) return;
  state.page = pages.find(page => page[0] === (key || (!focus && savedPage))) ?? pages[0];
  const [id, label, iconName, group] = state.page;
  $('crumb').replaceChildren(glyph(iconName, 15), element('span', '', group), glyph('chevron', 12), element('strong', '', label));
  for (const item of $('navigation').querySelectorAll('a')) {
    if (item.hash === '#' + id) item.setAttribute('aria-current', 'page');
    else item.removeAttribute('aria-current');
  }
  if ($('dialog').open) $('dialog').close();
  menu(false, false);
  render();
  if (focus) {
    main.focus({ preventScroll: true });
    if (!positions.has(tabName())) {
      window.scrollTo(0, 0);
      main.scrollTo(0, 0);
    }
  }
  restored.delete(tabName());
  restorePosition();
  schedulePersist();
  schedule(0);
}

for (const node of document.querySelectorAll('[data-icon]')) node.innerHTML = icon(node.dataset.icon);
let group, navSection;
for (const [id, label, iconName, area] of pages) {
  if (group !== area) {
    group = area;
    navSection = element('section', 'nav-group');
    navSection.append(element('h2', 'nav-label', group));
    $('navigation').append(navSection);
  }
  const link = element('a', 'nav-item');
  link.href = '#' + id;
  link.title = label;
  link.setAttribute('aria-label', label);
  link.append(glyph(iconName), element('span', 'nav-label', label));
  navSection.append(link);
}
document.querySelector('.skip').addEventListener('click', event => { event.preventDefault(); main.focus(); });
$('theme').addEventListener('click', () => setTheme(state.theme === 'light' ? 'dark' : 'light'));
$('collapse').addEventListener('click', () => {
  const collapsed = shell.classList.toggle('collapsed');
  $('collapse').setAttribute('aria-expanded', String(!collapsed));
  $('collapse').setAttribute('aria-label', collapsed ? 'Navigatie uitklappen' : 'Navigatie inklappen');
  $('collapse').title = $('collapse').getAttribute('aria-label');
});
$('menu').addEventListener('click', () => menu(!shell.classList.contains('menu-open')));
$('scrim').addEventListener('click', () => menu(false));
document.addEventListener('keydown', event => { if (event.key === 'Escape' && shell.classList.contains('menu-open')) menu(false); });
window.addEventListener('hashchange', () => route(true));
function rememberPosition(event) {
  if (!pageData()?.sections.length || (event.target !== document && event.target !== main)) return;
  positions.set(tabName(), [window.scrollX, window.scrollY, main.scrollTop, main.scrollLeft]);
  schedulePersist();
}
window.addEventListener('scroll', rememberPosition);
main.addEventListener('scroll', rememberPosition);
window.addEventListener('pagehide', persistView);
document.addEventListener('visibilitychange', () => schedule(0));
let savedTheme;
try { savedTheme = localStorage.getItem('pcom-live-theme'); } catch { /* profile unavailable */ }
setTheme(savedTheme);
bridge?.addEventListener('message', ({ data }) => {
  if (data?.v === 1 && data.ready === true) {
    if (!state.connected) {
      state.connected = true;
      bridge.postMessage({ v: 1, id: crypto.randomUUID(), action: 'bridge.ready', args: {} });
      schedule(0);
    }
  } else if (data?.v === 1 && data.id && data.id === state.pending?.id) state.pending.finish(data);
  else if (data?.v === 1 && data.id && data.id === writePending?.id) writePending.finish(data);
});
route(false);
