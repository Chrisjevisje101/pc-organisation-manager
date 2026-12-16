'use strict';

const pages = [
  ['overzicht', 'Systeemoverzicht', 'grid', 'Werkruimte'],
  ['automatisering', 'Automation Centre', 'bolt', 'Werkruimte'],
  ['bestanden', 'Bestanden & regels', 'folder', 'Werkruimte'],
  ['duplicaten', 'Duplicaten', 'copy', 'Werkruimte'],
  ['onedrive', 'OneDrive & profielen', 'cloud', 'Beheer'],
  ['backup', 'Back-ups & herstel', 'shield', 'Beheer'],
  ['rapporten', 'Rapporten & historie', 'report', 'Beheer'],
  ['diagnostiek', 'Systeemdiagnostiek', 'pulse', 'Systeem'],
  ['instellingen', 'Instellingen', 'settings', 'Systeem']
];

const tasks = [
  { id: 'media', name: 'Media indelen', state: 'Gereed', tone: 'good', last: 'Vandaag 10:12', next: 'Morgen 10:12', detail: '3 bestanden verwerkt via de goedgekeurde mediaregel.' },
  { id: 'rules', name: 'Classificatieregels', state: 'Gereed', tone: 'good', last: 'Vandaag 10:30', next: 'Vandaag 10:45', detail: '1 voorstel wacht op een regelgoedkeuring.' },
  { id: 'duplicate', name: 'Duplicatenscan', state: 'Gepland', tone: 'info', last: '26 nov. 12:00', next: '26 dec. 12:00', detail: 'Geplande scan gebruikt bestaande cachehashes.' },
  { id: 'report', name: 'Maandrapport', state: 'Gepland', tone: 'info', last: '2 nov. 12:04', next: 'Vandaag 12:00', detail: 'Voert een lokaal rapport samen met de beschikbare resultaten uit.' },
  { id: 'cloud', name: 'OneDrive-back-up', state: 'Geblokkeerd', tone: 'warn', last: 'Geen succes', next: 'Na profiel en quota', detail: 'Cloudtaken wachten op het online Manager-profiel en actuele quota.' },
  { id: 'integrity', name: 'Back-upintegriteit', state: 'Geblokkeerd', tone: 'warn', last: 'Geen succes', next: 'Na profiel', detail: 'Vergelijkt lokale versiehashes en verwijzingen met het journaal.' },
  { id: 'health', name: 'Zelfcontrole', state: 'Gereed', tone: 'good', last: 'Vandaag 10:34', next: 'Vandaag 11:34', detail: 'Controle voltooid met bevindingen. Zie Systeemdiagnostiek.' }
];

const rules = [
  { id: 'R-101', name: 'Afbeeldingen uit Downloads', source: 'Downloads', pattern: '*.jpg, *.png', target: 'Inbox / Media', priority: 10, state: 'Goedgekeurd' },
  { id: 'R-102', name: 'Werkbladen naar Projecten', source: 'Inbox', pattern: '*.xlsx', target: 'Projecten / Werkbladen', priority: 20, state: 'Concept' },
  { id: 'R-103', name: 'Oud archiefprofiel', source: 'Downloads', pattern: '*.zip', target: 'Archief / Import', priority: 40, state: 'Ongeldig' }
];

const candidates = [
  { name: 'voorbeeld-panorama.jpg', source: 'Downloads', size: '8,4 MiB', target: 'Inbox / Media', state: 'Match' },
  { name: 'demo-werkblad.xlsx', source: 'Inbox', size: '1,2 MiB', target: 'Projecten / Werkbladen', state: 'Regelconcept' },
  { name: 'voorbeeld-beeld.png', source: 'Downloads', size: '2,1 MiB', target: 'Inbox / Media', state: 'Doelconflict' },
  { name: 'demo-opname.jpg', source: 'Downloads', size: '5,6 MiB', target: 'Inbox / Media', state: 'Wacht op stabiliteit' }
];

const duplicates = [
  { id: 'D-021', name: 'voorbeeld-beeld.png', copies: 3, size: 2.1, reclaim: 4.2, state: 'Inhoud geverifieerd' },
  { id: 'D-022', name: 'demo-handleiding.pdf', copies: 2, size: 14.5, reclaim: 14.5, state: 'Cachematch' },
  { id: 'D-023', name: 'voorbeeld-video.mp4', copies: 2, size: 181.2, reclaim: 181.2, state: 'Inhoud geverifieerd' },
  { id: 'D-024', name: 'demo-sjabloon.docx', copies: 2, size: 3.8, reclaim: 3.8, state: 'Cachematch' }
];

const versions = [
  { id: 'V-031', name: 'demo-handleiding.pdf', date: '28 nov. 2026 14:32', size: '14,5 MiB', state: 'Hash gecontroleerd' },
  { id: 'V-030', name: 'demo-werkblad.xlsx', date: '27 nov. 2026 09:18', size: '1,2 MiB', state: 'Alleen cloudvermelding' },
  { id: 'V-029', name: 'demo-sjabloon.docx', date: '25 nov. 2026 12:04', size: '3,8 MiB', state: 'Hash gecontroleerd' }
];

const history = [
  { name: 'Zelfcontrole', time: '02 dec. 2026 10:34', kind: 'Incident', state: 'Aandacht', detail: 'Windows-handhaving is onbevestigd.' },
  { name: 'Classificatieregels', time: '02 dec. 2026 10:30', kind: 'Uitvoering', state: 'Gereed', detail: 'Proefweergave gereed · 4 kandidaten.' },
  { name: 'Duplicatenscan', time: '02 dec. 2026 10:24', kind: 'Incident', state: 'Aandacht', detail: 'Eén testmap overgeslagen wegens een leesfout.' },
  { name: 'Media indelen', time: '02 dec. 2026 10:12', kind: 'Uitvoering', state: 'Gereed', detail: '3 voorbeelden verwerkt · batch B-014.' },
  { name: 'Opslagadvies', time: '01 dec. 2026 16:10', kind: 'Rapport', state: 'Gereed', detail: 'Opslagadvies voor demo-archief.' },
  { name: 'Maandrapport', time: '02 nov. 2026 12:04', kind: 'Rapport', state: 'Gereed', detail: 'Lokaal overzicht november.' }
];

const telemetry = {
  CPU: { unit: '%', ceiling: 60, values: [9, 13, 11, 23, 16, 29, 15, 17, 25, 34, 24, 45, 28, 20, 23, 14, 18, 30, 21, 28, 19, 22, 18, 16, 18] },
  RAM: { unit: '%', ceiling: 100, values: [43, 45, 44, 49, 48, 48, 51, 52, 48, 50, 50, 54, 53, 56, 55, 55, 59, 57, 57, 56, 59, 57, 56, 55, 56] },
  Schijf: { unit: '%', ceiling: 40, values: [2, 1, 0, 3, 5, 4, 17, 3, 1, 5, 5, 6, 8, 24, 18, 9, 7, 16, 19, 8, 6, 11, 4, 6, 7] }
};

const attention = [
  ['onedrive', 'Windows-offline onbevestigd', 'Manager blokkeert cloudtaken', 'warn'],
  ['backup', 'Cloudherstel onbevestigd', 'Herstelproef staat open', 'warn'],
  ['diagnostiek', 'Scan met leeswaarschuwing', 'Eén testmap overgeslagen', 'info']
];

const initialSettings = {
  watcher: true, battery: true, quiet: false, notices: true, media: true, duplicates: true, reports: true,
  backup: true, fallback: '15', stable: '45', retries: '3', cpu: '80', self: '60',
  disk: '2048', mediaDays: '1', scanDays: '30', reportDays: '30', backupDays: '7', integrityDays: '30',
  external: '', exclusions: ''
};
