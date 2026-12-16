'use strict';
const dialog=$('#dialoog');
let submitDialog=null, focusBack=null, noticeTimer;
function toast(msg){$('#melding').textContent=msg;$('#melding').classList.add('show'); clearTimeout(noticeTimer);noticeTimer=setTimeout(()=>$('#melding').classList.remove('show'),4200)}
function modal(title,body,actions='',submit=null,confirm=false){
 if(!dialog.open)focusBack=document.activeElement;
 submitDialog=submit;
 dialog.innerHTML=`<form><div class="dialog-head">${icon(confirm?'backup':'pane',19)}<h2 id="dialoogtitel">${esc(title)}</h2>${iconBtn('Sluiten','close','close')}</div><div class="dialog-body">${body}</div><div class="dialog-foot">${btn(submit?'Annuleren':'Sluiten','close')}${actions}</div></form>`;
 if(!dialog.open)dialog.showModal();
 (confirm?dialog.querySelector('.dialog-foot [data-act="close"]'):dialog.querySelector('.dialog-body input,.dialog-body select,.dialog-body [data-autofocus],.dialog-foot button')).focus();
}
dialog.addEventListener('submit',e=>{e.preventDefault();if(!submitDialog)return;submitDialog(new FormData(e.target))});
dialog.addEventListener('close',()=>{if(dialog.open)return;submitDialog=null;if(focusBack?.isConnected)focusBack.focus();else if(focusBack?.dataset.act){const b=document.querySelector(`[data-act="${CSS.escape(focusBack.dataset.act)}"]`);(b||$('#inhoud')).focus()}else $('#inhoud').focus()});
const primarySubmit=s=>`<button type="submit" class="btn primary">${esc(s)}</button>`;
const field=(name,label,html)=>`<label class="field"><span>${esc(label)}</span>${html.replace('FIELD',`name="${name}"`)}</label>`;
const select=(choices,selected)=>`<select FIELD>${choices.map(v=>`<option ${v===selected?'selected':''}>${esc(v)}</option>`).join('')}</select>`;
const input=(opts='')=>`<input FIELD required ${opts}>`;
function confirmAction(title,warning,details,apply){
 modal(title,note(warning,true)+kv(details)+`<p class="sim-note">Deze bevestiging geldt alleen voor de fictieve ontwerpsessie.</p>`,primarySubmit('Bevestigen'),()=>{
 apply();dialog.close();render();toast('Simulatie bijgewerkt · '+title);
 },true);
}
function tick(){let t=demo.scanTime.split(':').map(Number);const d=new Date(Date.UTC(2026,11,2,...t)+1000);demo.scanTime=d.toISOString().slice(11,19);return 'Vandaag '+demo.scanTime}
function log(name,msg,state='Voltooid'){demo.history.unshift([tick(),name,state,msg])}
function enqueue(name){demo.queued.add(name);let r=demo.jobs.find(r=>r[0]===name);if(!r){r=[name,'','','—','Na vrijgave'];demo.jobs.push(r)}r[1]='In wachtrij';r[2]='Vandaag '+demo.scanTime.slice(0,5);log(name,'Lokale aanvraag geregistreerd.','Aangevraagd')}
function searchDialog(){
 const results=()=>{const q=dialog.querySelector('input').value.trim().toLowerCase();const rows=pages.map((p,i)=>[p,i]).filter(([p])=>p[1].toLowerCase().includes(q));$('#hits').innerHTML=rows.map(([p,i])=>navItem(p,i)).join('')||'<p>Geen scherm gevonden.</p>'};
 modal('Ga naar een scherm',`<label class="query">${icon('search',15)}<input type="search" aria-label="Zoek een scherm" placeholder="Zoek een scherm…" autocomplete="off"></label><div id="hits" class="hits"></div><small>Alt + 1 tot en met 9 opent een scherm direct.</small>`,'',()=>{const a=$('#hits a');if(a)a.click()});results();dialog.querySelector('input').oninput=results;
}
function openRow(id,i){
 const {cols,rows}=grids.get(id),r=rows[i];let action='',hint='';
 if(id==='rules'){action=btn('Proefweergave','preview','play')+btn(r[5]==='Actief'?'Uitschakelen':'Goedkeuren','rule:'+i,'check','primary',r[5]==='Controle vereist');hint=r[5]==='Controle vereist'?'Een doelconflict blokkeert de goedkeuring.':'Controleer bron, patroon, prioriteit en doel vóór goedkeuring.'}
 if(id==='files')action=btn('Eenmalig indelen','move:'+i,'files','primary');
 if(id==='versions'){action=btn('Versie herstellen','restore:'+i,'refresh','primary',!demo.online);if(!demo.online)hint='Versieherstel is beschikbaar in het onlineprofiel.'}
 if(id==='batches'&&r[3]!=='—'){action=btn('Batch terugzetten','batch:'+i,'refresh','primary',demo.restored.has(r[3]))}
 if(id==='duplicates')hint='De raming is gebaseerd op de opgeslagen hashcache. Hercontrole is vereist.';
 if(id==='recent'||id==='jobs')hint='Volgende poging is een raming van de lokale planner.';
 modal(String(r[0]),kv(cols.map((c,j)=>[c,r[j]]))+(hint?note(hint):''),action);
}
function editAction(action,index){
 if(action==='draft'){
 modal('Nieuw regelconcept',field('title','Titel',input('maxlength="120"'))+field('source','Bronmap',select(['Downloads','Inbox']))+field('target','Bestaande doelmap',select(demo.targets))+field('pattern','Bestandsnaampatroon',input('maxlength="128" placeholder="*.pdf"'))+field('priority','Prioriteit',input('type="number" min="1" max="1000" value="100"')),primarySubmit('Controleren'),f=>{
 const r=[String(f.get('title')).trim(),f.get('source'),f.get('pattern').trim(),f.get('target'),Number(f.get('priority')),'Concept'];
 if(!r[0]||!r[2]){toast('Vul een titel en patroon in.');return}
 confirmAction('Regelconcept opslaan','Het concept blijft uitgeschakeld tot goedkeuring.',grids.get('rules')?.cols.map((c,i)=>[c,r[i]])||['Regel','Bron','Patroon','Doel','Prioriteit','Status'].map((c,i)=>[c,r[i]]),()=>{demo.rules.push(r);demo.rules.sort((a,b)=>a[4]-b[4]);view.sub.bestanden=0;log('Regelconcept',r[0])});
 });return;
 }
 if(action==='move'){
 const r=demo.files[index];
 modal('Eenmalig indelen',kv([['Bestand',r[0]],['Bron',r[1]]])+field('target','Bestaande doelmap',select(demo.targets)),primarySubmit('Controleren'),f=>confirmAction('Bestand indelen','De simulatie controleert de bron opnieuw en registreert eerst een geverifieerde back-up.',[['Bestand',r[0]],['Van',r[1]],['Naar',f.get('target')]],()=>{addBatch([r],f.get('target'))}));return;
 }
 if(action==='restore'){
 if(!demo.online)return;
 const r=demo.versions[index];
 modal('Versie herstellen',kv([['Versie',r[0]],['Bronbestand',r[2]]])+field('target','Goedgekeurde doelmap',select(demo.targets))+field('filename','Nieuwe bestandsnaam',input('maxlength="150" value="'+esc('Hersteld-'+r[2])+'"')),primarySubmit('Controleren'),f=>{
 const n=f.get('filename').trim(), dest=f.get('target')+'\\'+n;
 if(!n||/[\\/:*?"<>|\x00-\x1f]/.test(n)||/[. ]$/.test(n)||/^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)/i.test(n)||demo.versions.some(v=>v[2].toLowerCase()===n.toLowerCase())||demo.restored.has(dest.toLowerCase())){const el=dialog.querySelector('[name=filename]');el.setCustomValidity('Kies een geldige, vrije bestandsnaam.');el.reportValidity();el.oninput=()=>el.setCustomValidity('');return}
 confirmAction('Versie herstellen','Herstel schrijft naar een nieuw fictief bestand. Bestaande bestanden blijven behouden.',[['Versie',r[0]],['Nieuw bestand',dest]],()=>{demo.restored.add(dest.toLowerCase());demo.batches.unshift([tick(),'Versie hersteld','Geverifieerd','—']);log('Versieherstel',dest)});
 });return;
 }
 if(action==='quota'){
 if(!demo.online||!demo.agreed)return;
 modal('OneDrive-quota',note('Controleer de vrije ruimte. De quotabevestiging is 30 minuten geldig voor één poging.',true)+field('free','Vrije ruimte (MiB)',input('type="number" min="1" max="100000000"')),primarySubmit('Controleren'),f=>confirmAction('Back-up aanvragen','OneDrive kan documenten uit eerder goedgekeurde mappen synchroniseren.',[['Bevestigde vrije ruimte',f.get('free')+' MiB'],['Geldigheid','30 minuten · één poging']],()=>enqueue('Documentback-up')));return;
 }
 if(action==='setting'){
 const [label,,,max]=settingsConfig[index],min=settingsConfig[index][2],before=demo.settings[index];
 const control=min?input(`type="number" min="${min}" max="${max}" value="${before}"`):select(index===3?['Uit']:['Aan','Uit'],before);
 modal(label,field('value','Nieuwe waarde',control),primarySubmit('Controleren'),f=>confirmAction('Instelling toepassen','In de applicatie geldt deze instelling ook voor de WinForms Manager.',[['Instelling',label],['Huidig',before],['Nieuw',f.get('value')]],()=>{demo.settings[index]=min?Number(f.get('value')):f.get('value');log('Instellingen',label)}));return;
 }
}
const batchContents=new Map([['B-028',[['Notulen.pdf','Inbox','0,8 MiB','Werkdocumenten','Voorstel']]],['B-027',[['Uitsnede.png','Downloads','1,2 MiB','Media','Voorstel']]]]);
function addBatch(files,target){
 const id='B-'+String(29+batchContents.size-2).padStart(3,'0');batchContents.set(id,files);
 demo.files=demo.files.filter(r=>!files.includes(r));demo.batches.unshift([tick(),'Bestanden ingedeeld','Back-up geverifieerd',id]);log('Indeling',files.length+' bestand(en) naar '+target);
}
function reviewAction(a,i){
 if(a==='pause'||a==='stop'){
 const resume=a==='pause'&&demo.paused;
 if(resume&&demo.online)return;
 const title=a==='stop'?'Veilige noodstop':resume?'Automatisering hervatten':'Automatisering pauzeren';
 confirmAction(title,a==='stop'?'Lopend werk stopt op een veilige grens. De planner blijft gepauzeerd.':resume?'Goedgekeurde regels en automatische media-indeling kunnen bestanden verplaatsen.':'Een lopende bewerking stopt op een veilige grens.',[['Planner',demo.paused?'Gepauzeerd':'Vrijgegeven'],['Na bevestiging',resume?'Vrijgegeven':'Gepauzeerd']],()=>{demo.paused=!resume;demo.stopped=a==='stop';log(title,'Plannerstatus bijgewerkt.')});return;
 }
 const task={report:['Maandrapport','Een lokaal maandrapport aanvragen?'],dupscan:['Duplicaatcontrole','Alleen de controle wordt aangevraagd. Deze kan enige tijd duren.'],storage:['Opslagscan','Een lokale opslag- en archiefscan aanvragen?'],hash:['Hashes opnieuw','Alle kandidaten opnieuw lokaal hashen kan enige tijd duren.']};
 if(task[a]){const [t,w]=task[a];confirmAction(t,w,[['Bestemming','Lokale wachtrij'],['Taak',t]],()=>enqueue(t));return}
 if(a==='rule'){
 const r=demo.rules[i],enabled=r[5]==='Actief';if(r[5]==='Controle vereist')return;
 confirmAction(enabled?'Regel uitschakelen':'Regel goedkeuren',enabled?'De planner zal deze regel overslaan.':'De planner mag deze regel automatisch uitvoeren en bestanden verplaatsen.',[['Regel',r[0]],['Bron',r[1]],['Patroon',r[2]],['Doel',r[3]],['Prioriteit',r[4]]],()=>{r[5]=enabled?'Uitgeschakeld':'Actief';log('Regelwijziging',r[0])});return;
 }
 if(a==='media'){
 const rows=demo.files.filter(r=>r[3]==='Media');if(!rows.length)return;
 confirmAction('Media indelen','Per bestand wordt eerst een geverifieerde back-up geregistreerd.',[['Aantal',rows.length],['Bestanden',rows.map(r=>r[0]).join(', ')],['Doel','Inbox\\Downloads\\Media']],()=>addBatch(rows,'Inbox\\Downloads\\Media'));return;
 }
 if(['online','offline','undoProfile'].includes(a)){
 const restore=a==='undoProfile',online=restore?demo.previousOnline:a==='online'; if(restore&&!demo.recoverable)return;
 confirmAction(restore?'Windows-profiel herstellen':online?'Onlineprofiel toepassen':'Offlineprofiel toepassen',restore?'De vorige geregistreerde Windows-profielstand wordt teruggezet.':online?'De beschermde profielhelper geeft de OneDrive-client en het netwerkverkeer vrij.':'De beschermde profielhelper blokkeert de OneDrive-client en past de opstart- en firewallstatus aan.',[['Huidig',demo.online?'Online':'Offline'],['Na bevestiging',online?'Online':'Offline'],['Bereik','Fictieve Studio-PC']],()=>{demo.previousOnline=demo.online;demo.online=online;demo.recoverable=!restore;demo.changed=tick();demo.profileResult=restore?'Hersteld':'Voltooid';log('Profielbediening',demo.profileResult)});return;
 }
 if(a==='integrity'&&demo.online){confirmAction('Integriteit controleren','Controleer de geregistreerde versies en lokale herstelverwijzingen.',[['Bereik','40 fictieve documenten']],()=>{demo.integrity=tick();log('Integriteit','Controle voltooid.')});return}
 if(a==='batch'){const r=demo.batches[i],id=r[3];if(!batchContents.has(id)||demo.restored.has(id))return;
 confirmAction('Batch terugzetten','De bestanden keren terug naar hun bronmap. De back-ups blijven behouden.',[['Batch',id],['Activiteit',r[1]],['Bestanden',batchContents.get(id).map(x=>x[0]).join(', ')]],()=>{demo.restored.add(id);demo.files.push(...batchContents.get(id));r[2]='Teruggezet';log('Batchherstel',id)});}
}
function graphPoint(index){view.point=index;const host=$('.chart');host.outerHTML=chart();$('#grafiek').focus({preventScroll:true})}
function handle(action){
 const [a,b,c]=action.split(':');const i=Number(b);
 if(a==='close'){dialog.close();return}
 if(a==='search'){searchDialog();return}
 if(a==='menu'){if(matchMedia('(max-width: 820px)').matches){modal('Navigatie',navigation());return}view.compact=!view.compact;render();$('[data-act="menu"]').focus();return}
 if(a==='group'){view.openGroup=view.openGroup===b?'':b;render();document.querySelector(`[data-act="group:${b}"]`).focus();return}
 if(a==='sort'){const s=view.table[b],col=Number(c);s.dir=s.sort===col?-s.dir:1;s.sort=col;fillTable(b);document.querySelector(`[data-act="${action}"]`).focus();return}
 if(a==='row'){openRow(b,Number(c));return}
 if(a==='theme'||a==='themeChoice'){root.dataset.theme=a==='themeChoice'?(i?'donker':'licht'):root.dataset.theme==='licht'?'donker':'licht';render();document.querySelector(`[data-act="${action}"]`)?.focus();return}
 if(a==='series'){view.series=i;view.point=null;render();document.querySelector(`[data-act="${action}"]`).focus();return}
 if(a==='tab'||a==='preview'){if(dialog.open)dialog.close();view.sub[view.p]=a==='tab'?i:1;render();document.querySelector(`[data-act="tab:${view.sub[view.p]}"]`)?.focus();return}
 if(a==='refresh'){tick();render();$('[data-act="refresh"]').focus();toast('Fictieve systeemmeting vernieuwd.');return}
 if(['draft','move','restore','quota','setting'].includes(a)){editAction(a,i);return}
 reviewAction(a,i);
}
document.addEventListener('click',e=>{
 const a=e.target.closest('a[href^="#"]');
 if(a&&a.getAttribute('href')!=='#inhoud'){if(dialog.open)dialog.close();view.openGroup='';if(a.hash===location.hash){render(true)}return}
 const b=e.target.closest('[data-act]');if(b&&!b.disabled){handle(b.dataset.act);return}
 if(e.target.closest('#grafiek')){const rect=$('#grafiek').getBoundingClientRect(),n=samples(view.series,view.range).length;graphPoint(Math.max(0,Math.min(n-1,Math.round((e.clientX-rect.left)/rect.width*(n-1)))));return}
 if(view.openGroup&&!e.target.closest('.band')){view.openGroup='';render()}
});
document.addEventListener('input',e=>{if(e.target.dataset.query){const id=e.target.dataset.query;view.table[id].q=e.target.value;fillTable(id)}});
document.addEventListener('change',e=>{
 if(e.target.id==='range'){view.range=Number(e.target.value);view.point=null;render();$('#range').focus()}
 if(e.target.dataset.filter){const id=e.target.dataset.filter;view.table[id].filter=e.target.value;fillTable(id)}
});
document.addEventListener('keydown',e=>{
 if((e.ctrlKey||e.metaKey)&&e.key.toLowerCase()==='k'){e.preventDefault();if(!dialog.open)searchDialog();return}
 if(dialog.open)return;
 if(e.altKey&&/^[1-9]$/.test(e.key)){e.preventDefault();location.hash=pages[Number(e.key)-1][0];return}
 if(view.openGroup&&e.key==='Escape'){const g=view.openGroup;view.openGroup='';render();document.querySelector(`[data-act="group:${g}"]`).focus()}
 if(e.target.id==='grafiek'&&['ArrowLeft','ArrowRight','End','Home'].includes(e.key)){e.preventDefault();const end=samples(view.series,view.range).length-1,now=view.point??end;graphPoint(e.key==='Home'?0:e.key==='End'?end:Math.min(end,Math.max(0,now+(e.key==='ArrowLeft'?-1:1))))}
});
function route(focus){if(location.hash==='#inhoud')return;view.p=pages.find(p=>p[0]===location.hash.slice(1))?.[0]||'overzicht';view.openGroup='';document.title=brand+' · '+item()[1];render(focus);window.scrollTo(0,0)}
window.addEventListener('hashchange',()=>route(true));route(false);
