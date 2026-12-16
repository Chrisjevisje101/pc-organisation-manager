'use strict';

const byId = id => document.getElementById(id);
const escapeText = value => String(value ?? '').replace(/[&<>"']/g, char => ({
  '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;'
})[char]);
const number = new Intl.NumberFormat('nl-NL', { maximumFractionDigits: 1 });
const badge = (text, tone = '') => `<span class="pill ${tone}"><i></i>${escapeText(text)}</span>`;
const action = (label, key, glyph, kind = '', disabled = false, tip = '') =>
  `<button class="button ${kind}" type="button" data-action="${key}" ${disabled ? 'disabled' : ''} ${tip ? `title="${escapeText(tip)}"` : ''}>${glyph ? icon(glyph, 15) : ''}${escapeText(label)}</button>`;
const link = (label, target) => `<a class="text-link" href="#${target}">${label}${icon('arrow', 15)}</a>`;
const callout = (text, tone = 'info') => `<div class="callout ${tone}">${icon(tone === 'warn' ? 'alert' : 'info', 16)}<span>${text}</span></div>`;
const panel = (title, hint, content, actions = '') => `<section class="card"><div class="card-head"><div><h2>${title}</h2>${hint ? `<p class="subtle">${hint}</p>` : ''}</div>${actions}</div>${content}</section>`;
const heading = (title, hint, actions = '') => `<div class="page-head"><div><h1>${title}</h1><p>${hint}</p></div>${actions ? `<div class="actions">${actions}</div>` : ''}</div>`;
const metric = (label, value, note, glyph, tone = '') => `<section class="metric"><div class="metric-head"><span class="metric-glyph ${tone}">${icon(glyph, 15)}</span>${label}</div><strong class="metric-value">${value}</strong><p>${note}</p></section>`;
const detailList = rows => `<dl class="detail-list">${rows.map(([key, value]) => `<div><dt>${key}</dt><dd>${value}</dd></div>`).join('')}</dl>`;
const tabular = value => `<span class="tabular">${escapeText(value)}</span>`;
const tableViews = new Map();
const tones = {
  Match: 'good', Goedgekeurd: 'good', 'Inhoud geverifieerd': 'good', 'Hash gecontroleerd': 'good',
  Concept: 'info', Cachematch: 'info', Regelconcept: 'info', Gepland: 'info', Gereed: 'good',
  'Wacht op stabiliteit': 'warn', 'Alleen cloudvermelding': 'warn', Aandacht: 'warn',
  Doelconflict: 'bad', Ongeldig: 'bad', Geblokkeerd: 'warn', 'Wacht op quota': 'warn', 'In wachtrij': 'info'
};
const statusCell = value => badge(value, tones[value]);

function dataTable(id, label, rows, columns, filterKey = '') {
  tableViews.set(id, { rows, columns, filterKey });
  const search = filterKey ? `<div class="toolbar"><label class="search">${icon('search', 16)}<input type="search" aria-label="Zoeken in ${label}" placeholder="Zoeken…"></label><select aria-label="${filterKey === 'kind' ? 'Type' : 'Status'} filteren"><option value="">${filterKey === 'kind' ? 'Alle typen' : 'Alle statussen'}</option>${[...new Set(rows.map(row => row[filterKey]))].map(value => `<option>${escapeText(value)}</option>`).join('')}</select></div>` : '';
  return `<div id="${id}">${search}<div class="table-wrap" role="region" aria-label="${label}" tabindex="0"><table aria-label="${label}"><thead><tr>${columns.map(([key, title]) => `<th scope="col">${key ? `<button class="sort" type="button" data-sort="${key}">${title}</button>` : title}</th>`).join('')}</tr></thead><tbody></tbody></table></div>${filterKey ? '<p class="table-count" aria-live="polite"></p>' : ''}</div>`;
}

function mountTables() {
  for (const [id, { rows, columns, filterKey }] of tableViews) {
    const root = byId(id);
    const input = root.querySelector('input');
    const select = root.querySelector('select');
    let order;
    let direction = 1;
    const collator = new Intl.Collator('nl-NL', { numeric: true, sensitivity: 'base' });
    const compareCells = (left, right) => typeof left === 'number' && typeof right === 'number'
      ? left - right : collator.compare(left, right);
    const visible = () => {
      const query = input?.value.trim().toLocaleLowerCase('nl-NL') ?? '';
      const filter = select?.value;
      const result = rows.filter(row => (!filter || row[filterKey] === filter)
        && Object.values(row).some(value => String(value).toLocaleLowerCase('nl-NL').includes(query)));
      const column = columns.find(([key]) => key === order);
      if (column) result.sort((a, b) => direction * compareCells(column[3]?.(a) ?? a[order], column[3]?.(b) ?? b[order]));
      return result;
    };
    const update = () => {
      const list = visible();
      root.querySelector('tbody').innerHTML = list.length
        ? list.map(row => `<tr>${columns.map(([key, , format]) => `<td>${format ? format(row[key], row) : escapeText(row[key])}</td>`).join('')}</tr>`).join('')
        : `<tr><td class="empty" colspan="${columns.length}">Geen resultaten voor deze selectie.</td></tr>`;
      if (filterKey) root.querySelector('.table-count').textContent = `${list.length} van ${rows.length} resultaten`;
    };
    input?.addEventListener('input', update);
    select?.addEventListener('change', update);
    for (const button of root.querySelectorAll('[data-sort]')) {
      const title = button.textContent;
      button.addEventListener('click', () => {
        direction = order === button.dataset.sort ? -direction : 1;
        order = button.dataset.sort;
        root.querySelectorAll('th').forEach(header => header.removeAttribute('aria-sort'));
        root.querySelectorAll('[data-sort]').forEach(item => item.querySelector('svg')?.remove());
        button.innerHTML = title + icon('down', 12);
        button.querySelector('svg').classList.toggle('ascending', direction === 1);
        button.parentElement.setAttribute('aria-sort', direction === 1 ? 'ascending' : 'descending');
        update();
      });
    }
    update();
  }
}

function chartPanel() {
  const segment = (label, name, values, active) => `<div class="seg" role="group" aria-label="${label}">${values.map(value =>
    `<button type="button" data-${name}="${value}" aria-pressed="${value === active}">${value}</button>`).join('')}</div>`;
  const controls = `<div class="chart-tools">${segment('Meetreeks', 'series', Object.keys(telemetry), state.series)}${segment('Tijdsvenster', 'range', ['30 min', '2 uur'], state.range)}</div>`;
  return panel('Systeembelasting', 'Voorbeeldmetingen · 2 dec. 2026', '<div id="chart"></div><p id="chart-caption" class="chart-caption" aria-live="polite"></p>', controls);
}

function drawChart() {
  const { unit, ceiling, values } = telemetry[state.series];
  const short = state.range === '30 min';
  const points = short ? values.slice(-7) : values;
  const width = Math.max(220, byId('chart').clientWidth);
  const end = width - 9;
  const x = index => 39 + index * (end - 39) / (points.length - 1);
  const y = value => 143 - value * 123 / ceiling;
  const positions = points.map((value, index) => `${x(index)},${y(value)}`);
  const ticks = Array.from({ length: 5 }, (_, i) => ceiling / 4 * i);
  const time = i => {
    const minutes = 630 - (points.length - 1 - i) * 5;
    return `${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, '0')}`;
  };
  byId('chart').innerHTML = `<svg class="chart-svg" viewBox="0 0 ${width} 172" role="group" aria-label="${state.series}, demoreeks per vijf minuten. Blader met de pijltoetsen.">
    ${ticks.map(value => `<text x="0" y="${y(value) + 4}">${value}${unit}</text><line x1="39" x2="${end}" y1="${y(value)}" y2="${y(value)}" class="chart-grid"/>`).join('')}
    <polygon class="chart-area" points="39,143 ${positions.join(' ')} ${end},143"/>
    <polyline class="chart-line" points="${positions.join(' ')}"/>
    ${[0, (points.length - 1) / 2, points.length - 1].map((i, j) => `<text x="${x(i)}" y="164" text-anchor="${['start', 'middle', 'end'][j]}">${time(i)}</text>`).join('')}
    ${points.map((value, i) => `<g class="chart-point ${i === points.length - 1 ? 'active' : ''}" tabindex="${i === points.length - 1 ? '0' : '-1'}" role="button" aria-label="${time(i)}, ${value}${unit}"><circle cx="${x(i)}" cy="${y(value)}" r="13" fill="transparent"/><circle cx="${x(i)}" cy="${y(value)}" r="3.7"/></g>`).join('')}
  </svg>`;
  const markers = [...byId('chart').querySelectorAll('.chart-point')];
  const show = i => {
    markers.forEach((point, index) => point.classList.toggle('active', index === i));
    byId('chart-caption').textContent = `${time(i)} · ${state.series} ${points[i]}${unit} · ${state.series === 'Schijf' ? 'voorbeeld schijfactiviteit' : 'voorbeeldmeting'}`;
  };
  markers.forEach((point, i) => {
    point.addEventListener('pointerenter', () => show(i));
    point.addEventListener('focus', () => show(i));
    point.addEventListener('click', () => { markers.forEach(marker => marker.setAttribute('tabindex', '-1')); point.setAttribute('tabindex', '0'); point.focus(); });
    point.addEventListener('keydown', event => {
      const index = event.key === 'ArrowLeft' ? Math.max(0, i - 1)
        : event.key === 'ArrowRight' ? Math.min(markers.length - 1, i + 1) : i;
      if (index !== i) {
        event.preventDefault();
        point.setAttribute('tabindex', '-1');
        markers[index].setAttribute('tabindex', '0');
        markers[index].focus();
      }
      if (event.key === 'Enter' || event.key === ' ') { event.preventDefault(); show(i); }
    });
  });
  show(points.length - 1);
}

function storagePanel() {
  const storage = [['Documenten', 146], ['Media', 120], ['Systeem & apps', 188], ['Overig', 116], ['Vrij', 360]];
  let offset = 0;
  const segments = storage.map(([label, amount], index) => {
    const segment = `<rect class="swatch-${index}" fill="currentColor" x="${offset}" y="0" width="${amount - 3}" height="12"><title>${label} · ${amount} GiB</title></rect>`;
    offset += amount;
    return segment;
  });
  return panel('Opslagverdeling', 'Lokale schijf C: · voorbeeldmeting', `<div class="storage-summary"><strong>570 GiB</strong><span class="subtle">gebruikt van 930 GiB</span></div>
    <svg class="storage-bar" viewBox="0 0 927 12" preserveAspectRatio="none" aria-hidden="true">${segments.join('')}</svg>
    <div class="legend">${storage.map(([label, amount], i) => `<div class="legend-row"><i class="swatch-${i}"></i><span>${label}</span><b>${amount} GiB</b></div>`).join('')}</div>`);
}

function attentionPanel() {
  const items = state.windows === 'Windows niet toegepast' ? attention : attention.slice(1);
  return panel('Vraagt aandacht', '', `<div class="alerts">${items.map(([target, title, note, tone]) =>
    `<a class="alert-row" href="#${target}"><span class="alert-symbol ${tone}">${icon(tone === 'warn' ? 'alert' : 'info', 16)}</span><span><strong>${title}</strong><small>${note}</small></span>${icon('chevron', 14)}</a>`).join('')}</div>`);
}

function dashboard() {
  return heading('Systeemoverzicht', 'Lokale opslag, automatisering en systeemstatus.',
    action(state.paused ? 'Hervatten' : 'Pauzeren', 'pause', state.paused ? 'play' : 'pause') + action('Veilige noodstop', 'stop', 'stop', 'danger', state.paused)) +
    `<div class="stack"><div class="metrics">
      ${metric('Automatisering', state.paused ? 'Gepauzeerd' : 'Actief', state.paused ? 'Wachtrij blijft behouden' : 'Laatste controle 10:34', 'bolt', 'good')}
      ${metric('OneDrive-profiel', state.profile === 'online' ? 'Manager online' : 'Manager offline', state.windows, 'cloudOff', 'warn')}
      ${metric('Vrije schijfruimte', '360 GiB', '39% vrij op schijf C:', 'disk')}
      ${metric('Wachtrij', `${state.queue.length} ${state.queue.length === 1 ? 'taak' : 'taken'}`, 'Unieke aanvragen per taak', 'list')}
    </div><div class="overview-grid">${chartPanel()}${storagePanel()}</div><div class="overview-grid">
      ${panel('Automation Centre', 'Recente taken en berekende planning', dataTable('recent', 'Recente taken', taskRows().filter(row => ['media', 'duplicate', 'cloud'].includes(row.id)), [
        ['name', 'Taak'], ['state', 'Status', statusCell], ['last', 'Laatste succes', tabular, row => exampleTime(row.last)], ['next', 'Volgende poging', tabular, row => exampleTime(row.next)]
      ]), link('Alle taken', 'automatisering'))}${attentionPanel()}</div></div>`;
}

function taskRows() {
  return tasks.map(task => {
    const pending = state.queue.includes(task.id);
    if (['cloud', 'integrity'].includes(task.id)) {
      if (state.profile !== 'online') return { ...task, detail: pending ? 'De aanvraag blijft bewaard totdat het online Manager-profiel actief is.' : task.detail };
      if (!pending) return task.id === 'cloud'
        ? { ...task, state: 'Wacht op quota', next: 'Na quotumbevestiging', detail: 'Bevestig de actuele vrije OneDrive-ruimte voor een aanvraag.' }
        : { ...task, state: 'Gepland', next: 'Vandaag 11:00' };
    }
    return { ...task, state: pending ? 'In wachtrij' : task.state, next: pending ? 'Na vrijgave planner' : task.next };
  });
}

function exampleTime(value) {
  if (/^Vandaag|^Morgen/.test(value)) {
    const [day, time] = value.split(' ');
    return Number((day === 'Vandaag' ? '20261202' : '20261203') + time.replace(':', ''));
  }
  const parts = value.match(/^(\d+) (nov\.|dec\.) (?:(\d{4}) )?(\d\d):(\d\d)$/);
  if (!parts) return Number.MAX_SAFE_INTEGER;
  return Number((parts[3] || '2026') + (parts[2] === 'nov.' ? '11' : '12') + parts[1].padStart(2, '0') + parts[4] + parts[5]);
}

function automation() {
  const rows = taskRows();
  return heading('Automation Centre', 'Taakstatus, berekende planning en de lokale wachtrij.',
    action(state.paused ? 'Hervatten' : 'Pauzeren', 'pause', state.paused ? 'play' : 'pause') + action('Veilige noodstop', 'stop', 'stop', 'danger', state.paused)) +
    `<div class="stack"><div class="metrics three">
      ${metric('Planner', state.paused ? 'Gepauzeerd' : 'Actief', 'Coöperatieve stop beschikbaar', 'bolt', 'good')}
      ${metric('Wachtrij', `${state.queue.length} ${state.queue.length === 1 ? 'taak' : 'taken'}`, state.queue.length ? state.queue.map(id => tasks.find(task => task.id === id).name).join(' · ') : 'Geen aanvragen', 'list')}
      ${metric('Cloudwerk', state.profile === 'online' ? 'Manager online' : 'Geblokkeerd', 'Volg profiel en quota bij OneDrive', 'cloudOff', 'warn')}
    </div>${callout('Bij pauze of noodstop kan een begonnen bestandsactie afronden. De wachtrij blijft behouden.', state.paused ? 'warn' : 'info')}
    ${panel('Geplande taken', 'Een volgende poging is een schatting. Uitstel en locks kunnen de start verschuiven.', dataTable('jobs', 'Geplande taken', rows, [
      ['name','Taak'], ['state','Status', statusCell], ['last','Laatste succes', tabular, row => exampleTime(row.last)], ['next','Volgende poging', tabular, row => exampleTime(row.next)],
      ['', 'Actie', (_, row) => action('Details', 'task:' + row.id, 'chevron')]
    ], 'state'), link('Taakinstellingen', 'instellingen'))}
    ${panel('Taakhistorie', 'Incidenten, resultaten en handmatige aanvragen.', link('Open rapporten en historie', 'rapporten'))}</div>`;
}

function files() {
  const titles = state.fileTab === 'regels' ? 'Classificatieregels' : 'Bestandsvoorstellen';
  const tab = (key, label) => `<button type="button" data-file-tab="${key}" aria-pressed="${state.fileTab === key}">${label}</button>`;
  const ruleTable = dataTable('rules-table', 'Classificatieregels', rules, [
    ['name','Regel'], ['source','Bron'], ['pattern','Patroon'], ['target','Doel'], ['priority','Prioriteit'], ['state','Status',statusCell],
    ['', 'Actie', (_, row) => action('Details', 'rule:' + row.id, 'chevron')]
  ], 'state');
  const candidateTable = dataTable('candidate-table', 'Bestandsvoorstellen', candidates, [
    ['name','Bestand'], ['source','Bron'], ['size','Omvang', tabular, row => parseFloat(row.size.replace(',', '.'))], ['target','Voorgesteld doel'], ['state','Status',statusCell],
    ['', 'Actie', (_, row) => action('Beoordelen', 'file:' + candidates.indexOf(row), 'chevron')]
  ], 'state');
  tableViews.delete(state.fileTab === 'regels' ? 'candidate-table' : 'rules-table');
  return heading('Bestanden & regels', 'Beoordeel voorstellen uit Downloads en Inbox en beheer classificatieregels.',
    action('Groot en archief', 'archive', 'disk') + action('Nieuw concept', 'rule-new', 'plus', 'primary')) +
    `<div class="stack"><div><div role="group" aria-label="Bestandsweergave" class="seg">${tab('regels','Regels')}${tab('voorstellen','Bestandsvoorstellen')}</div></div>
      ${state.fileTab === 'regels' ? callout('De doelmap van één voorbeeldregel ontbreekt. Dit kan in de bestaande planner de hele regelrun blokkeren.', 'warn')
        : callout('Een voorstel bevat metadata en zichtbare doelconflicten. Stabiliteit, toegang en integriteit worden vóór uitvoering opnieuw gecontroleerd.')}
      ${panel(titles, state.fileTab === 'regels' ? 'Bij meerdere matches gaat de laagste prioriteitswaarde voor.' : 'Voorbeeldproef op naam, extensie en bron.',
        state.fileTab === 'regels' ? ruleTable : candidateTable, state.fileTab === 'regels' ? action('Proefweergave', 'rule-preview', 'play') : action('Media indelen', 'media-start', 'folder'))}
    </div>`;
}

function duplicatePage() {
  const reclaim = duplicates.reduce((sum, item) => sum + item.reclaim, 0);
  return heading('Duplicaten', 'Vergelijk inhoudsgroepen en beoordeel de geraamde opslagwinst.',
    action('Hashes opnieuw', 'rehash', 'refresh', '', state.scanBusy, 'Controleert de voorbeeldgroepen op inhoud.') +
    (state.scanBusy ? action('Scan annuleren', 'scan-cancel', 'stop', 'danger') : action('Scan starten', 'scan', 'play', 'primary'))) +
    `<div class="stack"><div class="metrics three">
      ${metric('Groepen', duplicates.length, 'Voorbeeldresultaat', 'copy')}
      ${metric('Geraamde ruimte', `${number.format(reclaim)} MiB`, 'Gebaseerd op extra exemplaren', 'disk', 'good')}
      ${metric('Scanwaarschuwingen', '1', 'Eén testmap overgeslagen', 'alert', 'warn')}
    </div>${state.scanBusy ? '<p class="callout busy" role="status">Voorbeeldscan wordt uitgevoerd…</p>' : ''}
    ${panel('Resultaten per groep', 'Een cachematch kan opnieuw op inhoud worden gecontroleerd.', dataTable('groups', 'Duplicaatgroepen', duplicates, [
      ['name','Voorbeeldbestand'], ['copies','Exemplaren'], ['size','Per bestand', value => number.format(value) + ' MiB'],
      ['reclaim','Raming', value => number.format(value) + ' MiB'], ['state','Bewijs',statusCell],
      ['', 'Actie', (_, row) => action('Groep', 'group:' + row.id, 'chevron')]
    ], 'state'), action('Scanresultaten openen', 'scan-history', 'history'))}
    ${callout('Quarantaine vereist afzonderlijke toestemming. Ruimtewinst kan afwijken door hardlinks en compressie.')}</div>`;
}

function oneDrive() {
  const online = state.profile === 'online';
  return heading('OneDrive & profielen', 'Manager-profiel, Windows-handhaving en clientstatus.') +
    `<div class="stack"><div class="metrics three">
      ${metric('Manager-profiel', online ? 'Online' : 'Offline', online ? 'Cloudtaken kunnen voorwaarden beoordelen' : 'Cloudtaken geblokkeerd', 'cloud', online ? 'good' : 'warn')}
      ${metric('Windows-handhaving', state.windows, 'Voorbeeldcontrole van proces, opstart en firewall', 'shield', 'warn')}
      ${metric('Clientstatus', 'Gedeeltelijk', '38 van 42 voorbeelditems gemeld', 'refresh')}
    </div><div class="equal-grid">
      ${panel('Profielbediening', 'Een echte profielwissel vraagt bevestiging en Windows UAC.', detailList([
        ['Cloudtaken van Manager', badge(online ? 'Voorwaarden controleren' : 'Geblokkeerd', online ? 'info' : 'warn')],
        ['Windows-handhaving', badge(state.windows, 'warn')], ['Proces en opstartroutes', 'Controle vereist']
      ]) + `<div class="inline">${action('Windows offline toepassen', 'profile:offline', 'cloudOff')}${action('Online toepassen', 'profile:online', 'cloud', 'primary')}${action('Windows herstellen', 'profile:restore', 'history', '', !state.hasProfileSnapshot)}</div>`)}
      ${panel('Clientcontrole', 'OneDrive rapporteert deze signalen via Windows.', detailList([
        ['Client meldt gesynchroniseerd', '38 / 42'], ['Onbevestigde items', '4'], ['Onafhankelijk cloudherstel', badge('Onbevestigd','warn')]
      ]) + `<div class="inline">${action('Synchronisatie controleren', 'sync', 'refresh', '', !online)}${link('Bekijk back-upbewijs', 'backup')}</div>`)}
    </div>${callout('Manager-offline blokkeert alleen cloudtaken van de Manager. Controleer Windows-handhaving afzonderlijk.', 'warn')}</div>`;
}

function backups() {
  const blocked = state.profile !== 'online';
  return heading('Back-ups & herstel', 'Bekijk versiebeheer, integriteit en herstelopties.',
    action('OneDrive voorstel', 'backup-plan', 'list', '', blocked) + action('Back-up aanvragen', 'backup-ask', 'plus', 'primary', blocked)) +
    `<div class="stack"><div class="metrics three">
      ${metric('Lokale versiecontrole', '41 / 42', 'Voorbeelditems lokaal gecontroleerd', 'check', 'warn')}
      ${metric('OneDrive-client', '38 / 42', 'Door de client gemelde synchronisatie', 'cloud')}
      ${metric('Onafhankelijk cloudherstel', 'Onbevestigd', 'Herstelproef naar een nieuw pad staat open', 'shield', 'warn')}
    </div>${blocked ? callout('Schakel eerst het online Manager-profiel in voor cloudvoorstel, quota, integriteit of herstel van OneDrive-versies.') : callout('Voor een back-up is een actuele quotumbevestiging nodig. De bevestiging geldt 30 minuten voor één poging.')}
    ${panel('Herstelbare versies', 'Herstel naar een nieuw, goedgekeurd pad met controle van de versiehash.', dataTable('versions', 'Back-upversies', versions, [
      ['name','Bestand'], ['date','Versie', tabular, row => exampleTime(row.date)], ['size','Omvang', tabular, row => parseFloat(row.size.replace(',', '.'))], ['state','Lokale status',statusCell],
      ['', 'Actie', (_, row) => action('Versie herstellen', 'version:' + row.id, 'history', '', blocked || row.state !== 'Hash gecontroleerd')]
    ], 'state'), action('Integriteit controleren','integrity','check','',blocked))}
    <div class="equal-grid">
      ${panel('Batchherstel', 'Eerder ingedeelde voorbeeldbestanden', detailList([['Laatste batch', 'B-014 · 3 bestanden'], ['Herstelstatus', state.rolledBack ? badge('Hersteld in demo', 'good') : badge('Beschikbaar', 'info')]]) + action('Batch terugzetten', 'rollback', 'history', '', state.rolledBack))}
      ${panel('Onafhankelijke fysieke kopie', 'De proef wacht op een beschikbare schijf.', detailList([['Externe schijf', badge('Niet beschikbaar','warn')], ['Ruimtebudget', 'Nog vast te stellen']]))}
    </div></div>`;
}

function reports() {
  return heading('Rapporten & historie', 'Doorzoek uitvoeringen, scanresultaten en incidenten.',
    action('Rapporten openen','report-open','folder') + action('Maandrapport samenstellen','report-create','report','primary')) +
    `<div class="stack">${panel('Activiteitenlogboek', 'Voorbeeldhistorie van Manager en Automation Centre.', dataTable('history', 'Activiteitenlogboek', history, [
      ['time','Tijdstip', tabular, row => exampleTime(row.time)], ['name','Activiteit'], ['kind','Type'], ['state','Status',statusCell], ['detail','Resultaat']
    ], 'kind'))}${panel('Beschikbare rapporten', 'Bekijk het volledige overzicht of een opgeslagen voorbeeldscan.',
      `<div class="inline">${action('Volledig overzicht','report-summary','list')}${action('Scanresultaten openen','scan-history','search')}${action('Herstelstatus','recovery-status','shield')}</div>`)}</div>`;
}

function diagnostics() {
  return heading('Systeemdiagnostiek', 'Controleer watcher, planner en taakbevindingen.',
    action('Uitleg','help','info') + action(state.diagBusy ? 'Controleren…' : 'Diagnostiek vernieuwen','diag','refresh','primary',state.diagBusy)) +
    `<div class="stack"><div class="metrics three">
      ${metric('Watcher-heartbeat', state.diagBusy ? 'Bezig…' : '10:34', 'Voorbeeldtijd · 2 dec. 2026', 'pulse', 'good')}
      ${metric('Taakplanner', 'Actief', 'Interactieve sessie · beperkte rechten', 'clock')}
      ${metric('Prestatiehistorie', 'Onbekend', 'Geen gemeten productiebenchmark', 'alert', 'warn')}
    </div>${state.diagBusy ? '<p class="callout busy" role="status">Voorbeeldstatus wordt gelezen…</p>' : ''}
    <div class="equal-grid">
      ${panel('Watcher & planner', '', detailList([
        ['Bewaakte bronnen','2 demobronnen'], ['Vangnet', escapeText(state.settings.fallback) + ' min'], ['Ruwe laatste startstatus',badge('Oorzaak onbevestigd','warn')],
        ['Dubbele starts', 'Geen bevestigd onderscheid'], ['Traject na slaapstand', 'Praktijkproef open']
      ]))}
      ${panel('Bevindingen', '', detailList([
        ['Scan met leeswaarschuwing',badge('1 voorbeeldmap','warn')], ['Taken zonder laatste succes',badge('2','warn')],
        ['Sync zonder bevestiging',badge('4 items','warn')], ['Meldingen in Windows','Ontvangst onbekend']
      ]), link('Bekijk incidenten','rapporten'))}
    </div>${chartPanel()}</div>`;
}

const toggleOptions = {
  watcher: 'Gebeurtenisbewaking inschakelen', battery: 'Zware taken uitstellen op accu', quiet: 'Stille modus', notices: 'Windows-meldingen tonen',
  media: 'Media automatisch indelen', duplicates: 'Duplicaten automatisch scannen', reports: 'Rapporten plannen',
  backup: 'OneDrive-back-up en integriteit plannen'
};
const numericOptions = {
  fallback: ['Vangnetinterval (minuten)',1,1440], stable: ['Bestandsstabiliteit (seconden)',15,3600], retries: ['Maximale pogingen',1,10],
  cpu: ['CPU-drempel voor uitstel (%)',10,100], self: ['Zelfcontrole (minuten)',5,1440], disk: ['Ruimtewaarschuwing (MiB)',100,1048576],
  mediaDays: ['Media-indeling (dagen)',1,365], scanDays: ['Duplicatenscan (dagen)',1,365], reportDays: ['Rapporten (dagen)',1,365],
  backupDays: ['OneDrive-back-up (dagen)',1,365], integrityDays: ['Integriteitscontrole (dagen)',1,365]
};
function settings() {
  const toggle = key => `<label class="toggle"><input type="checkbox" name="${key}" ${state.settings[key] ? 'checked' : ''}>${toggleOptions[key]}</label>`;
  const field = key => {
    const [label, min, max] = numericOptions[key];
    return `<label class="field">${label}<input type="number" name="${key}" value="${escapeText(state.settings[key])}" min="${min}" max="${max}" required></label>`;
  };
  return heading('Instellingen', 'Stel weergave, planning en operationele grenzen in.') +
    `<form id="settings-form" class="stack"><div class="equal-grid">
      ${panel('Weergave & meldingen', '', `<div class="toggle-list"><label class="field">Thema<select id="theme-select"><option value="dark" ${state.theme === 'dark' ? 'selected' : ''}>Donker</option><option value="light" ${state.theme === 'light' ? 'selected' : ''}>Licht</option></select></label>${['quiet','notices'].map(toggle).join('')}</div>`)}
      ${panel('Watcher & belastingsgrenzen', '', `<div class="toggle-list">${['watcher','battery'].map(toggle).join('')}<div class="form-grid">${['fallback','stable','retries','cpu','self','disk'].map(field).join('')}</div></div>`)}
      ${panel('Onderhoudsplanning', 'De bestaande Windows-triggers worden apart beheerd.', `<div class="toggle-list">${['media','duplicates','reports','backup'].map(toggle).join('')}<div class="form-grid">${['mediaDays','scanDays','reportDays','backupDays','integrityDays'].map(field).join('')}</div></div>`)}
      ${panel('Privacy & externe opslag', '', `<div class="toggle-list"><label class="field">Extra uitsluitingen<textarea name="exclusions" rows="3" placeholder="Eén absoluut voorbeeldpad per regel">${escapeText(state.settings.exclusions)}</textarea><small>De bestaande beschermde paden blijven uitgesloten.</small></label><label class="field">Volumelabel externe schijf<input name="external" maxlength="32" value="${escapeText(state.settings.external)}" placeholder="DEMO-SCHIJF"><small>Detectie registreert alleen zichtbaarheid van het label.</small></label></div>`)}
    </div><div class="inline"><button type="submit" class="button primary">${icon('check',15)}Voorbeeldinstellingen toepassen</button>${action('Standaardwaarden','settings-reset','refresh')}</div></form>`;
}
