'use strict';
const pages = [
 ['overzicht','Systeemoverzicht','overview','Werkruimte'],['automatisering','Automation Centre','auto','Werkruimte'],
 ['bestanden','Bestanden & regels','files','Werkruimte'],['duplicaten','Duplicaten','dup','Werkruimte'],
 ['onedrive','OneDrive & profielen','cloud','Beheer'],['backup','Back-ups & herstel','backup','Beheer'],
 ['rapporten','Rapporten & historie','reports','Beheer'],['diagnostiek','Systeemdiagnostiek','diag','Systeem'],
 ['instellingen','Instellingen','settings','Systeem']
];
const groups=['Werkruimte','Beheer','Systeem'];
const taskColumns=['Taak','Status','Laatste poging','Laatste succes','Volgende poging (raming)'];
const scheduleColumns=['Windows-taak','Status','Laatste start','Volgende start','Resultaatcode'];
const historyColumns=['Tijdstip','Taak','Status','Melding'];
const settingsConfig=[
 ['Rapportinterval (dagen)',30,1,365],['Duplicaatinterval (dagen)',7,1,365],['Geplande duplicaatcontrole','Aan'],
 ['Automatische media-indeling','Aan'],['Gepland rapport','Aan'],['Windows-meldingen','Aan'],['Melding bij vrije ruimte onder (MiB)',2048,100,1048576]
];
const demo={
 paused:false, stopped:false, online:false, recoverable:false, scanTime:'14:32:08', agreed:true, queued:new Set(['Opslagscan']),
 jobs:[['Opslagscan','In wachtrij','Vandaag 14:30','Gisteren 14:30','Vandaag 14:35'],
 ['Duplicaatcontrole','Voltooid','Vandaag 11:15','Vandaag 11:16','9 dec 11:15'],
 ['Maandrapport','Gepland','1 dec 09:00','1 dec 09:01','31 dec 09:00'],
 ['Regelcontrole','Voltooid','Vandaag 14:25','Vandaag 14:25','Vandaag 14:40']],
 sched:[['Automation Watcher','Actief','Vandaag 08:02','Bij aanmelden','0'],['Manager Onderhoud','Gereed','Vandaag 09:00','Morgen 09:00','0']],
 rules:[['Werkdocumenten','Downloads','*.pdf','C:\\Data\\Documenten',50,'Actief'],['Beeldarchief','Inbox','*.tif','C:\\Data\\Beelden',100,'Concept'],['Gelijknamige doelen','Inbox','scan*.pdf','C:\\Data\\Archief',120,'Controle vereist']],
 files:[['Studioplan.pdf','Downloads','2,4 MiB','Werkdocumenten','Voorstel'],['Opname-07.tif','Inbox','14,8 MiB','Beeldarchief','Voorstel'],['Veldwerk.jpg','Downloads','3,2 MiB','Media','Voorstel']],
 dup:[['Atlas-proef.tif',3,'84 MiB','168 MiB','Hashcache'],['Werkboek.pdf',2,'16 MiB','16 MiB','Hashcache'],['Sessie-04.wav',2,'64 MiB','64 MiB','Hashcache']],
 versions:[['v-91ad72','Vandaag 09:12','Studioplan.pdf','Geverifieerd'],['v-b30ea1','Gisteren 16:45','Register.xlsx','Geverifieerd']],
 batches:[['Vandaag 10:20','Documenten ingedeeld','Back-up geverifieerd','B-028'],['Gisteren 15:10','Media ingedeeld','Back-up geverifieerd','B-027']],
 history:[['Vandaag 14:30','Opslagscan','Aangevraagd','Aanvraag ontvangen in de lokale wachtrij.'],['Vandaag 14:25','Regelcontrole','Voltooid','Twee bronmappen gecontroleerd.'],['Vandaag 11:16','Duplicaatcontrole','Voltooid','Drie inhoudsgroepen gevonden.'],['Vandaag 09:00','Onderhoud','Aandacht','Eén uitgesloten map overgeslagen.']],
 reports:[['Maandrapport november','1 dec 09:01','42 KiB'],['Opslag en archief','30 nov 14:31','18 KiB']],
 incidents:[['Vandaag 09:00','Onderhoud','Aandacht','Eén uitgesloten map overgeslagen.']],
 devices:[['Volumestatus','Studio SSD · C:','Gezond'],['Opslagcontroller','NVMe · Windows Storage','Gereed'],['Geheugencontrole','WMI · 16 GiB','Beschikbaar']],
 settings:settingsConfig.map(x=>x[1]), integrity:'Vandaag 09:14', changed:'1 dec 08:10', profileResult:'Voltooid',
 targets:['C:\\Data\\Documenten','C:\\Data\\Beelden','C:\\Data\\Archief'],restored:new Set()
};
const syncInfo=[['Gemeld gesynchroniseerd','38 / 40'],['Onbevestigde items',2],['Clientfouten',0],['Verwacht volgens journaal',40],['Ontbrekend volgens journaal',0],['Onafhankelijk herstel van productieback-up','Onbevestigd']];
const disks=[['Documenten',168],['Media',96],['Overig',54],['Vrij',194]];
const seriesNames=['CPU','RAM','Schijf'];
const readings=[12,46,8];
function samples(series,range){
 const count=range===30?61:121;
 const y=Array.from({length:count},(_,i)=>{
 const n=i+(range===30?60:0);
 const pulse=Math.abs(Math.sin(n*1.47)*Math.cos(n*.295));
 const burst=Math.max(0,Math.cos(n*.168+.6));
 return Math.round(series===1?45+3*Math.sin(n*.18)+pulse*3:series===0?8+8*pulse+burst*(9+29*pulse):4+6*pulse+burst*burst*27*pulse);
 });
 y[y.length-1]=readings[series];return y;
}
