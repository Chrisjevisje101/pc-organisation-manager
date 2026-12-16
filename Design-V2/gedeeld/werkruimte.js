'use strict';
const $=s=>document.querySelector(s);
const root=document.documentElement;
const folio=root.dataset.skin==='folio';
const brand=folio?'Folio':'Peil';
const view={p:'overzicht', sub:{},series:0,range:30,point:null,openGroup:'',compact:false,table:{},inspect:null};
const esc=v=>String(v??'Onbekend').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const btn=(label,action,glyph='',cls='',disabled=false)=>`<button type="button" class="btn ${cls}" data-act="${esc(action)}" ${disabled?'disabled':''}>${glyph?icon(glyph,15):''}${esc(label)}</button>`;
const link=(label,id)=>`<a class="jump" href="#${id}">${esc(label)} ${icon('arrow',14)}</a>`;
const iconBtn=(label,action,glyph)=>`<button type="button" class="square" title="${esc(label)}" aria-label="${esc(label)}" data-act="${action}">${icon(glyph)}</button>`;
const item=()=>pages.find(p=>p[0]===view.p);
const status=(s)=>`<span class="state ${['Actief','Voltooid','Vrijgegeven','Geverifieerd','Gezond'].includes(s)?'ok':['In wachtrij','Aandacht','Gepauzeerd','Controle vereist'].includes(s)?'warn':''}"><i></i>${esc(s)}</span>`;
const kv=rows=>`<dl class="kv">${rows.map(([k,v])=>`<div><dt>${esc(k)}</dt><dd>${esc(v)}</dd></div>`).join('')}</dl>`;
const note=(s,w=false)=>`<div class="note ${w?'warning':''}">${icon(w?'alert':'info',17)}<span>${esc(s)}</span></div>`;
const section=(title,body,extra='',cls='')=>`<section class="section ${cls}"><div class="section-head"><h2>${esc(title)}</h2>${extra}</div>${body}</section>`;
const groupButtons=(labels,selected,prefix)=>`<div class="segments">${labels.map((s,i)=>`<button data-act="${prefix}:${i}" aria-pressed="${selected===i}">${esc(s)}</button>`).join('')}</div>`;
const brandMark=()=>`<a class="brand" href="#overzicht" aria-label="${brand} — systeemoverzicht"><img width="34" height="34" src="./icoon.svg" alt=""><strong>${brand}</strong></a>`;
const navItem=(p,i)=>`<a href="#${p[0]}" title="${esc(p[1])}" ${p[0]===view.p?'aria-current="page"':''}>${icon(p[2],18)}<span>${p[1]}</span><small>${i+1}</small></a>`;
const navLinks=g=>pages.map((p,i)=>p[3]===g?navItem(p,i):'').join('');
const navigation=()=>`<nav aria-label="Schermen">${groups.map(g=>`<div class="nav-group"><div class="group-label">${g}</div>${navLinks(g)}</div>`).join('')}</nav>`;
const themeBtn=()=>iconBtn('Schakel naar '+(root.dataset.theme==='licht'?'donker':'licht')+' thema','theme',root.dataset.theme==='licht'?'moon':'sun');
function shell(){
 const [id,title,,group]=item();
 const device=`<div class="device">${icon('monitor',20)}<span><b>Studio-PC</b><small>Lokale ontwerpproef</small></span></div>`;
 const globalSearch=`<button class="finder" data-act="search">${icon('search',16)}<span>Ga naar…</span><kbd>Ctrl K</kbd></button>`;
 const footer=`<footer><span><i class="dot"></i> Ontwerpproef <b>·</b> Fictieve gegevens</span><span>${icon('clock',12)} Momentopname ${demo.scanTime}</span></footer>`;
 if(folio) $('#app').innerHTML=`<div class="layout ${view.compact?'compact':''}"><aside>${brandMark()}${navigation()}<div class="side-foot">${device}</div></aside><div class="desk"><header class="bar"><button class="square" data-act="menu" aria-label="Navigatie tonen of verbergen" title="Navigatie tonen of verbergen">${icon('pane')}</button><span class="crumb">${group} ${icon('arr',12)} <b>${title}</b></span><div class="bar-end">${globalSearch}${themeBtn()}</div></header><main id="inhoud" tabindex="-1"></main>${footer}</div></div>`;
 else $('#app').innerHTML=`<div class="peil-shell"><header class="peil-top">${brandMark()}<span class="workstation">${icon('monitor',16)} Studio-PC</span><div class="bar-end">${globalSearch}${themeBtn()}</div></header><nav class="band" aria-label="Schermgroepen">${groups.map(g=>`<div><button class="groupbtn ${g===group?'current':''}" data-act="group:${g}" aria-expanded="${view.openGroup===g}">${g}${icon('down',13)}</button>${view.openGroup===g?`<div class="dropdown">${navLinks(g)}</div>`:''}</div>`).join('')}<span class="local">${icon('backup',14)} Lokale ontwerpproef</span></nav><main id="inhoud" tabindex="-1"></main>${footer}</div>`;
 content();
}
function content(){
 const p=item();
 const subtitles={overzicht:'Lokale opslag, systeembelasting en geplande taken.',automatisering:'Planner, wachtrij en lokale aanvragen.',bestanden:'Classificatieregels en voorstellen voor Downloads en Inbox.',duplicaten:'Inhoudsgroepen uit de laatste lokale hashcontrole.',onedrive:'Manager-profiel, effectief Windows-beleid en clientbewijs.',backup:'Versies, integriteitscontroles en hersteljournalen.',rapporten:'Uitvoeringen, bewaarde rapporten en incidenten.',diagnostiek:'Momentopnamen van Windows, de watcher en de taakplanner.',instellingen:'Weergave, onderhoudsplanning en belastingsgrenzen.'};
 const actions={
 overzicht:pauseButtons(),automatisering:pauseButtons(),bestanden:btn('Nieuw concept','draft','plus','primary'),duplicaten:btn('Hashes opnieuw','hash','refresh')+btn('Scan aanvragen','dupscan','play','primary'),
 rapporten:btn('Maandrapport aanvragen','report','plus','primary'),diagnostiek:btn('Vernieuwen','refresh','refresh','primary'),
 backup:btn('OneDrive-voorstel','disabled','list','',true)+btn('Back-up aanvragen','quota','plus','primary',!demo.online||!demo.agreed)
 };
 const fn={overzicht:overview,automatisering:automation,bestanden:filesPage,duplicaten:dups,onedrive:cloud,backup:backupPage,rapporten:reportsPage,diagnostiek:diagnostics,instellingen:preferences};
 $('#inhoud').innerHTML=`<div class="page"><div class="page-head"><div>${folio?'':`<div class="path">${p[3]} ${icon('arr',11)} Studio-PC</div>`}<h1>${p[1]}</h1><p>${subtitles[view.p]}</p></div><div class="actions">${actions[view.p]||''}</div></div>${demo.paused&&demo.online&&['overzicht','automatisering'].includes(view.p)?note('Hervatten wacht op vrijgave in het onlineprofiel.',true):''}${fn[view.p]()}</div>`;
}
function pauseButtons(){return btn(demo.paused?'Hervatten':'Pauzeren','pause',demo.paused?'play':'pause','',demo.paused&&demo.online)+btn('Veilige noodstop','stop','stop','danger')}
function metrics(list){return `<div class="metric-strip">${list.map(([name,value,hint])=>`<div><small>${esc(name)}</small><strong>${esc(value)}</strong><span>${esc(hint)}</span></div>`).join('')}</div>`}
function storage(){
 return `<section class="volume"><div class="module-title">${icon('drive',16)}<h2>Opslagruimte</h2></div><div class="drive-body"><div><span class="disk-name">Studio SSD <i>/</i> C:</span><p class="disk-value">194 <span>GiB vrij</span></p><small>van 512 GiB op dit volume</small></div>${volumeDrawing()}</div><div class="capacity" role="img" aria-label="318 GiB gebruikt en 194 GiB vrij">${disks.map(([n,v],i)=>`<i class="c${i}" style="flex:${v}"></i>`).join('')}</div><div class="legend">${disks.map(([n,v],i)=>`<div><i class="c${i}"></i><span>${n}</span><b>${v} GiB</b></div>`).join('')}</div></section>`;
}
function chart(){
 const a=samples(view.series,view.range), width=520, height=86;
 const index=view.point==null?a.length-1:Math.min(view.point,a.length-1);
 const pts=a.map((n,i)=>`${(i*width/(a.length-1)).toFixed(2)},${height-n*.81}`);
 const minute=14*60+32-view.range, stamp=v=>`${String(Math.floor(v/60)).padStart(2,'0')}:${String(v%60).padStart(2,'0')}`;
 const x=index*width/(a.length-1),y=height-a[index]*.81;
 const graph=`<div class="plot"><div class="scale"><span>100%</span><span>50%</span><span>0%</span></div><svg id="grafiek" role="slider" tabindex="0" aria-label="Meetpunt ${seriesNames[view.series]}" aria-valuemin="1" aria-valuemax="${a.length}" aria-valuenow="${index+1}" aria-valuetext="${stamp(minute+Math.round(index*view.range/(a.length-1)))} · ${a[index]} procent" viewBox="-2 -3 524 92" preserveAspectRatio="none"><path class="gridline" d="M0 5h520M0 46h520M0 86h520"/><polygon points="0,86 ${pts.join(' ')} 520,86"/><polyline points="${pts.join(' ')}"/><line class="cursor" x1="${x}" y1="2" x2="${x}" y2="86"/><circle cx="${x}" cy="${y}" r="3.4"/></svg></div>`;
 return `<section class="chart"><div class="module-title">${icon('diag',16)}<h2>Systeembelasting</h2><label class="range"><select aria-label="Tijdsvenster" id="range"><option value="30">30 min</option><option value="120" ${view.range===120?'selected':''}>2 uur</option></select></label></div><div class="measure">${groupButtons(seriesNames,view.series,'series')}<strong>${a[index]}<small>%</small></strong></div>${graph}<div class="axis"><span>${stamp(minute)}</span><span>${stamp(minute+view.range/2)}</span><span>14:32</span></div><div class="graph-caption"><span><i class="dot"></i> ${seriesNames[view.series]} · ${view.point===null?'laatste meting':stamp(minute+Math.round(index*view.range/(a.length-1)))}</span><span>Windows · momentopname</span></div></section>`;
}
function signals(){
 const rows=[['diag','Systeemmeting','CPU 12% · 8,6 GiB RAM vrij','diagnostiek'],['cloud','OneDrive-profiel',demo.online?'Online · clientbewijs beschikbaar':'Offline · cloudtaken wachten','onedrive'],['backup','Herstelbewijs','Onafhankelijke kopie onbevestigd','backup']];
 return section(folio?'Signalen':'Statusdetails',`<div class="signals">${rows.map(([g,t,v,p])=>`<a href="#${p}">${icon(g,19)}<span><b>${t}</b><small>${v}</small></span>${icon('arr',13)}</a>`).join('')}</div>`);
}
function overview(){
 const s=demo.paused?'Gepauzeerd':'Vrijgegeven';
 const planner=`<div class="planner-line"><span>${icon('auto',16)} Planner ${status(s)}</span><span>${icon('list',15)} Wachtrij <b>${demo.queued.size}</b></span><a href="#automatisering">${icon('diag',15)} Watcher <b>14:32</b></a></div>`;
 const tasks=section('Recente taken',table('recent',taskColumns,demo.jobs,{shown:[0,1,4],simple:true}),link('Alle taken','automatisering'));
 return `${folio?'':planner}<div class="overview-pair">${folio?storage()+chart():chart()+storage()}</div>${folio?planner:''}<div class="lower-grid">${tasks}${signals()}</div>`;
}
const grids=new Map();
function table(id,cols,rows,opt={}){
 const s=view.table[id]??={q:'',filter:'',sort:-1,dir:1};
 grids.set(id,{cols,rows,opt});
 const options=opt.filter!=null?[...new Set(rows.map(r=>r[opt.filter]))]:[];
 return `<div class="tableblock" id="table-${id}">${opt.simple?'':`<div class="table-tools"><label class="query">${icon('search',15)}<input type="search" data-query="${id}" aria-label="Zoeken in ${esc(cols[0])} en overige kolommen" placeholder="Zoeken in lijst…" value="${esc(s.q)}"></label>${options.length?`<select data-filter="${id}" aria-label="Filter op ${esc(cols[opt.filter])}"><option value="">Geen filter</option>${options.map(v=>`<option ${s.filter===v?'selected':''}>${esc(v)}</option>`).join('')}</select>`:''}</div>`}<div class="table-scroll" tabindex="0" aria-label="Resultatenlijst"><table></table></div><div class="table-count"></div></div>`;
}
const collator=new Intl.Collator('nl',{numeric:true,sensitivity:'base'});
function fillTable(id){
 const node=document.getElementById('table-'+id);if(!node)return;
 const {cols,rows,opt}=grids.get(id),s=view.table[id];
 const shown=opt.shown||cols.map((_,i)=>i);
 const filtered=rows.map((r,i)=>[r,i]).filter(([r])=>(!s.filter||String(r[opt.filter])===s.filter)&&r.some((v,j)=>j<cols.length&&String(v).toLocaleLowerCase('nl').includes(s.q.toLocaleLowerCase('nl'))));
 if(s.sort>=0)filtered.sort(([a],[b])=>collator.compare(a[s.sort],b[s.sort])*s.dir);
 node.querySelector('table').innerHTML=`<thead><tr>${shown.map(i=>`<th scope="col" aria-sort="${i===s.sort?s.dir===1?'ascending':'descending':'none'}"><button data-act="sort:${id}:${i}">${esc(opt.simple&&i===4?'Volgende poging':cols[i])}${i===s.sort?(s.dir===1?' ↑':' ↓'):''}</button></th>`).join('')}<th scope="col"><span class="sr">Details</span></th></tr></thead><tbody>${filtered.map(([r,i])=>`<tr>${shown.map((c,j)=>`<td>${c===1&&id==='recent'||cols[c]==='Status'?status(r[c]):j===0?`<button class="row-name" data-act="row:${id}:${i}">${esc(r[c])}</button>`:esc(r[c])}</td>`).join('')}<td>${iconBtn('Details van '+r[0],`row:${id}:${i}`,'arr')}</td></tr>`).join('')||`<tr><td colspan="${shown.length+1}">Geen overeenkomsten.</td></tr>`}</tbody>`;
 node.querySelector('.table-count').textContent=`${filtered.length} van ${rows.length} vermeldingen`;
}
function tabs(labels){const i=view.sub[view.p]||0;return groupButtons(labels,i,'tab')}
function automation(){return metrics([['Planner',demo.paused?'Gepauzeerd':'Vrijgegeven','Automation Watcher'],['Wachtrij',demo.queued.size,'Unieke taakaanvragen'],['Watcher-bronnen',2,'Downloads en Inbox']])+section('Lokale taken aanvragen',`<div class="action-row">${btn('Maandrapport','report','reports')+btn('Duplicaatcontrole','dupscan','dup')+btn('Opslagscan','storage','drive')}</div>`)+section('Geplande taken',table('jobs',taskColumns,demo.jobs,{filter:1}),link('Taakinstellingen','instellingen'))+section('Windows Taakplanner',table('sched',scheduleColumns,demo.sched,{filter:1}),link('Taakhistorie','rapporten'))}
function proposal(row){
 const rule=demo.rules.find(([,source,pattern,,,state])=>{
   if(source!==row[1]||state==='Controle vereist'||state==='Uitgeschakeld')return false;
   const regex=pattern.split('').map(c=>c==='*'?'.*':c==='?'?'.':c.replace(/[.*+?^${}()|[\]\\]/g,'\\$&')).join('');
   return new RegExp('^'+regex+'$','i').test(row[0]);
 });
 return [row[0],row[1],row[2],rule?rule[0]:row[3]==='Media'?'Media':'Handmatige indeling',rule?.[5]==='Concept'?'Conceptvoorstel':'Voorstel'];
}
function filesPage(){
 const proposals=view.sub.bestanden===1;
 const media=demo.files.filter(r=>r[3]==='Media');
 return tabs(['Regels','Bestandsvoorstellen'])+(proposals?
 note('Eenmalig indelen controleert het bestand opnieuw en maakt eerst een geverifieerde back-up.')+section('Bestandsvoorstellen',table('files',['Bestand','Bron','Omvang','Regel of categorie','Status'],demo.files.map(proposal),{filter:4}))+section('Mediavoorstel',table('media',['Bestand','Bron','Omvang'],media.map(r=>r.slice(0,3))),btn('Media indelen','media','files','',!media.length))+note('Doelmap voor media: Inbox\\Downloads\\Media.'):
 note('Bekijk de proefweergave voordat je een regel goedkeurt.')+section('Classificatieregels',table('rules',['Regel','Bron','Patroon','Doel','Prioriteit','Status'],demo.rules,{filter:5}),btn('Proefweergave','preview','play'))+section('Groot en archief',kv([['Scanbestand','opslag-studio.json'],['Gewijzigd','Gisteren 14:30']]),btn('Opslagscan aanvragen','storage','drive')));
}
function dups(){return metrics([['Inhoudsgroepen',3,'1.284 bestanden onderzocht'],['Geraamde ruimte','248 MiB','Som van de geladen groepen'],['Scanwaarschuwingen',1,'0 hashfouten · 1 map overgeslagen']])+note('Deze groepen komen uit de hashcache. Elke overeenkomst vereist hercontrole.',true)+section('Resultaten per groep',table('duplicates',['Bestand','Exemplaren','Per bestand','Raming','Bewijs'],demo.dup,{filter:4}))}
function cloud(){
 const online=demo.online;
 return metrics([['Manager-profiel',online?'Online':'Offline','Opgeslagen profiel'],['Windows-handhaving',online?'Vrijgegeven':'Geblokkeerd','Actieve firewall · fictieve meting'],['Clientstatus','38 / 40','Laatst opgeslagen metadata']])+section('Profielbediening',`<div class="action-row">${btn('Windows offline toepassen','offline','cloud','',!online)+btn('Online toepassen','online','cloud','primary',online)+btn('Windows herstellen','undoProfile','refresh','',!demo.recoverable)}</div>`)+`<div class="twocol">${section('Windows-handhaving',kv([['Zichtbare processen',online?1:0],['OneDrive-opstartvermelding',online?'Aan':'Uit'],['Windows-aanmeldtaak',online?'Gereed':'Uitgeschakeld'],['Firewall gecontroleerd',demo.scanTime],['Bereik','OneDrive-client · Studio-PC'],['Laatst toegepast beleid',online?'Online':'Offline'],['Laatste profielwijziging',demo.changed],['Uitkomst',demo.profileResult],['Proefprofiel','Studio · vrijgegeven']]))}${section('Clientcontrole',kv(syncInfo),link('Back-upbewijs','backup'))}</div>`;
}
function backupPage(){return note(demo.online?'Controleer de actuele vrije OneDrive-ruimte vóór een back-upaanvraag.':'Cloudtaken en versieherstel wachten op het onlineprofiel.',true)+metrics([['Lokale documenten',40,'Laatst geregistreerde back-up'],['OneDrive-client','38 / 40','Clientmetadata'],['Onafhankelijke cloudproef','Onbevestigd','Geen onafhankelijk proefbewijs']])+`<div class="twocol">${section('Lokale integriteit',kv([['Niet verifieerbaar',0],['Laatste controle',demo.integrity],['Overgeslagen',2],['Back-upopslag','162 MiB']]),btn('Controleren','integrity','check','',!demo.online))}${section('Fysieke kopie',kv([['Volumelabel ingesteld','STUDIO-KOPIE'],['Volume zichtbaar','Nee'],['Kopie bevestigd','Onbevestigd']]),link('Profiel openen','onedrive'))}</div>`+section('Versieverwijzingen',table('versions',['Versiecode','Versie','Bron','Lokale status'],demo.versions,{filter:3}))+section('Herstelhistorie en batches',table('batches',['Tijdstip','Activiteit','Bewijs','Batch'],demo.batches,{filter:2}))}
function reportsPage(){return section('Activiteitenlogboek',table('history',historyColumns,demo.history,{filter:2}))+section('Beschikbare rapporten',table('reports',['Rapport','Gewijzigd','Omvang'],demo.reports))+`<div class="action-row">${link('Scanresultaten','duplicaten')+link('Herstelstatus','backup')+link('Incidenten','diagnostiek')}</div>`}
function diagnostics(){return metrics([['Watcher-heartbeat',demo.scanTime,'Automation Watcher'],['Actuele CPU','12%','Windows · momentopname'],['RAM vrij','8,6 GiB','16 GiB geïnstalleerd']])+`<div class="twocol">${chart()}${section('Watcher & planner',kv([['Bewaakte bronnen',2],['Wachtrij',demo.queued.size],['Schijfactiviteit','8%'],['Windows CPU-meetinterval','250 ms']]))}</div>`+section('Taakplanner',table('dsched',scheduleColumns,demo.sched,{filter:1}))+section('Gezondheid van apparatuur',table('devices',['Controle','Apparaat / bron','Uitkomst'],demo.devices))+section('Incidenten',table('incidents',historyColumns,demo.incidents,{filter:2}))}
function preferences(){
 return section('Weergave',`<div class="setting"><div><b>Kleurthema</b><small>Voor deze ontwerpsessie</small></div>${groupButtons(['Licht','Donker'],root.dataset.theme==='licht'?0:1,'themeChoice')}</div>`)+section('Onderhoud en meldingen',settingsConfig.map(([name],i)=>`<div class="setting"><b>${esc(name)}</b>${btn(String(demo.settings[i]),'setting:'+i,'settings','',i===3&&demo.settings[i]==='Uit')}</div>`).join(''))+`<div class="twocol">${section('Privacy & externe opslag',kv([['Extra uitsluitingen','3 · paden afgeschermd'],['Extern volumelabel','STUDIO-KOPIE']]))}${section('Watcher & belastingsgrenzen',kv([['CPU-grens','65%'],['Minimaal vrij RAM','2 GiB'],['Bron','Automation Centre-configuratie']]))}</div>`+section('Onderhoudsplanning',table('settings',['Instelling','Waarde','Bron'],settingsConfig.map(([name],i)=>[name,demo.settings[i],'Manager-instellingen'])));
}
function render(focus=false){shell();for(const id of grids.keys())fillTable(id);if(focus)$('#inhoud').focus()}
