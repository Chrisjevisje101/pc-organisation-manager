'use strict';
const glyphs = {
 overview:'M3 3h7v7H3z M14 3h7v7h-7z M3 14h7v7H3z M14 14h7v7h-7z',
 auto:'m13 2-9 12h7l-1 8 10-13h-7z',
 files:'M3 7V5h7l2 2h9v13H3z', dup:'M8 8h12v13H8z M16 8V3H3v14h5',
 cloud:'M7 18a5 5 0 0 1-1-10 6 6 0 0 1 11-1 5.5 5.5 0 0 1 0 11z',
 backup:'M12 2 3.5 6v5c0 5 3 8 8.5 11 5.5-3 8.5-6 8.5-11V6z M8 12l3 3 5-6',
 reports:'M5 3h10l4 4v14H5z M14 3v5h5 M8 12h8 M8 16h6',
 diag:'M2 12h4l3-8 5 16 3-8h5', settings:'M3 6h8m5 0h5M3 12h2m5 0h11M3 18h10m5 0h3 M11 3v6m-6 0v6m8 0v6',
 drive:'M5 5h14l3 10v4H2v-4z M2 15h20 M16 17h2', sun:'M12 2v2m0 16v2M2 12h2m16 0h2M5 5l1.5 1.5m11 11L19 19M5 19l1.5-1.5m11-11L19 5 M16 12a4 4 0 1 1-8 0 4 4 0 0 1 8 0',
 moon:'M19 15a8 8 0 0 1-10-11 9 9 0 1 0 10 11z', menu:'M3 5h18M3 12h18M3 19h18',
 arr:'m9 5 7 7-7 7', down:'m6 9 6 6 6-6', search:'M16 10a6 6 0 1 1-12 0 6 6 0 0 1 12 0m-2 5 6 6',
 pause:'M8 5v14M16 5v14', play:'m7 4 13 8-13 8z', stop:'M7 3h10l4 4v10l-4 4H7l-4-4V7z M9 9h6v6H9z',
 clock:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0 M12 6v6l4 2', monitor:'M3 4h18v13H3z M8 21h8m-4-4v4',
 info:'M21 12a9 9 0 1 1-18 0 9 9 0 0 1 18 0 M12 11v6 M12 7v1',
 alert:'m12 3 10 17H2z M12 8v5m0 2v2', plus:'M12 4v16M4 12h16', check:'m4 12 5 5L20 6', refresh:'M20 4v6h-6 M20 10a8 8 0 1 0 0 6',
 chip:'M6 6h12v12H6z M9 2v4m6-4v4m-6 12v4m6-4v4M2 9h4m-4 6h4m12-6h4m-4 6h4', list:'M8 6h13M8 12h13M8 18h13M3 6h1m-1 6h1m-1 6h1',
 close:'m5 5 14 14M19 5 5 19', pane:'M3 4h18v16H3z M9 4v16', arrow:'M4 12h15m-6-6 6 6-6 6',
 filter:'M3 5h18l-7 8v6l-4 2v-8z', keyboard:'M2 6h20v13H2z M5 10h2m2 0h2m2 0h2m2 0h2M7 15h10',
};
function icon(name,size=18){return '<svg class="glyph" width="'+size+'" height="'+size+'" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.65" stroke-linejoin="round" stroke-linecap="round" aria-hidden="true"><path d="'+(glyphs[name]||glyphs.info)+'"/></svg>'}
// An exploded volume, drawn with the same isometric perspective as the Folio mark.
function volumeDrawing(){
 if(document.documentElement.dataset.skin==='peil'){
   const ticks=Array.from({length:40},(_,i)=>'<path transform="rotate('+i*9+' 60 60)" stroke="'+(i<25?'var(--graph)':'var(--line)')+'" d="M60 6v9"/>').join('');
   return '<svg class="sectors" viewBox="0 0 120 120" role="img" aria-label="62 procent gebruikt"><g stroke-width="4">'+ticks+'</g><circle cx="60" cy="60" r="38" fill="none" stroke="var(--line)"/><text x="60" y="60" text-anchor="middle" class="sector-label">62%</text><text x="60" y="75" text-anchor="middle" class="sector-caption">gebruikt</text></svg>';
 }
 const layer=(dy,fill,detail)=>'<g transform="translate(0 '+dy+')" stroke-linejoin="round" stroke-width="1.4"><path d="m15 53 91-43 70 34-91 44z" fill="'+fill+'"/><path d="m15 53 70 35v8L15 61z M85 88l91-44v8L85 96z" fill="var(--plate-side)"/>'+detail+'</g>';
 let traces='';for(let n=0;n<7;n++)traces+='<path d="m'+(72+n*6)+' '+(40-n*2.8)+' 19 9 13-6.2 13 6.1" fill="none"/>';
 return '<svg class="volume-art" viewBox="0 0 190 155" aria-hidden="true"><g stroke="var(--plate-line)">'+layer(44,'var(--plate-base)','')+layer(27,'var(--plate-mid)',traces)+layer(3,'var(--plate-top)','<path d="m31 53 75-35 53 26-74 35z" fill="none"/><path d="m48 53 28-13 11 5-28 14z" fill="var(--plate-line)"/><path d="m94 57 23-11m-18 13 23-11m-18 13 23-11" fill="none"/>')+'</g></svg>';
}
