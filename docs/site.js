'use strict';
const $ = id => document.getElementById(id);
const labels = {cliquefox:'CliqueFox', numvc:'NuMVC', fast:'FastWClq', amc:'AMC'};
const solvers = Object.keys(labels);
const statuses = {'proven-optimum':'Proven optimum', 'author-reported-optimum':'Author-reported optimum', 'lower-bound':'Lower bound'};
const median = values => [...values].sort((a,b)=>a-b)[2];
const reference = g => (g.status==='lower-bound'?'≥':'') + g.target + (g.status==='author-reported-optimum'?'*':'');
const rows = graphs.map(g => {
  const scores = Object.fromEntries(solvers.map(s=>[s,median(g[s])]));
  return {...g, scores, gap:g.target-scores.cliquefox, other:Math.max(scores.numvc,scores.fast,scores.amc)};
});
const filters = {
  gap:r=>r.gap>0, met:r=>r.gap<=0, lost:r=>r.other>r.scores.cliquefox,
  lead:r=>r.other<r.scores.cliquefox, native:r=>r.native
};
for (const family of new Set(rows.map(g=>g.family))) $('family').add(new Option(family,family));
const columns = {name:'Graph', n:'Vertices', m:'Edges', ...labels, target:'Target', gap:'Gap'};
const size = 15;
let key='gap', direction=-1, page=0;

function details(g) {
  $('graphName').textContent=g.name;
  const list=solvers.map(s=>[labels[s],g[s]]);
  if(g.native) list.push(['Full AMC',g.native]);
  list.push(['AMC stages',g.stages]);
  $('info').innerHTML=`
    <p>${g.n.toLocaleString('en-US')} vertices · ${g.m.toLocaleString('en-US')} edges · ${(200*g.m/g.n/(g.n-1)).toFixed(1)}% density</p>
    <p>${statuses[g.status]} <strong>${reference(g)}</strong> · <a href="${g.url}">NPBench record ↗</a></p>
    <div class="scroll"><table><thead><tr><th>Seed</th>${[101,102,103,104,105].map(i=>'<th>'+i+'</th>').join('')}<th>Median</th><th>Hits</th></tr></thead>
    <tbody>${list.map(([name,values])=>'<tr><th>'+name+'</th>'+values.map(v=>'<td>'+v+'</td>').join('')+'<td><b>'+median(values)+'</b></td><td>'+
      (name==='AMC stages'?'—':values.filter(v=>v>=g.target).length+'/5')+'</td></tr>').join('')}</tbody></table></div>
    <p class="hint">Hits count seeds that reached the target. AMC stages count completed stages within one second.
    Zero means only the initial greedy result was available.
    ${g.native?'Full AMC ran all 25 stages without the one-second limit.':''}</p>
    <a href="trials.csv" download>Download all trial witnesses ↓</a>`;
  $('detail').showModal();
}
$('close').onclick=()=>$('detail').close();
function graphButton(g){
  const b=document.createElement('button');
  b.textContent=g.name;
  b.onclick=()=>details(g);
  return b;
}
const native=rows.filter(g=>g.native);
const stages=rows.flatMap(g=>g.stages);
$('stageNote').textContent=`AMC finished all 25 stages in ${stages.filter(x=>x===25).length} of ${stages.length} runs. In ${stages.filter(x=>x===0).length} runs only the initial greedy clique was available. We repeated six graphs without the one-second limit.`;
for (const g of native){
  const tr=$('native').insertRow();
  tr.insertCell().append(graphButton(g));
  for (const v of [g.scores.cliquefox,g.scores.amc,median(g.native)]) tr.insertCell().textContent=v;
}

function summary(items){
  const met=items.filter(filters.met);
  $('total').innerHTML=`<strong>${met.length}</strong> / ${items.length} graphs`;
  $('breakdown').textContent=`${met.filter(g=>g.status==='proven-optimum').length} proven · ${met.filter(g=>g.status==='author-reported-optimum').length} reported · ${met.filter(g=>g.status==='lower-bound').length} lower bounds`;
  $('bars').innerHTML=solvers.slice(1).map(s=>{
    const counts=[0,0,0];
    for(const g of items) counts[1+Math.sign(g.scores[s]-g.scores.cliquefox)]++;
    return `<div class="chart"><span>${labels[s]}</span><div class="bar" aria-hidden="true">${counts.map(n=>'<i style="flex:'+n+'"></i>').join('')}</div>${counts.map(n=>'<b>'+n+'</b>').join('')}</div>`;
  }).join('');
}
const header=$('board').tHead.rows[0];
for(const [k,label] of Object.entries(columns)){
  const th=document.createElement('th');
  th.scope='col';
  const btn=document.createElement('button');
  const short = {cliquefox:'Fox',numvc:'Nu',fast:'Fast',target:'Ref'};
  btn.textContent=label;
  if (short[k]) {
    btn.dataset.short=short[k];
    btn.title=label;
    btn.setAttribute('aria-label',label);
  }
  btn.onclick=()=>{
    direction=k===key?-direction:k==='name'?1:-1;
    key=k;
    refresh();
  };
  th.append(btn);
  header.append(th);
}
function render(){
  const query=$('query').value.toLowerCase().trim(), family=$('family').value, filter=filters[$('filter').value];
  const items=rows.filter(g=>g.name.toLowerCase().includes(query) && (!family||family===g.family) && (!filter||filter(g)));
  const value=g=>g.scores[key]??g[key];
  const byName=(a,b)=>a.name.localeCompare(b.name,'en',{numeric:true});
  items.sort((a,b)=>direction*(key==='name'?byName(a,b):value(a)-value(b))||byName(a,b));
  summary(items);
  const pages=Math.max(1,Math.ceil(items.length/size)), start=page*size;
  $('count').textContent=items.length?`${start+1}–${Math.min(start+size,items.length)} of ${items.length} graphs`:'No matching graphs';
  $('page').textContent=`${page+1} / ${pages}`;
  $('prev').disabled=page===0;
  $('next').disabled=page+1>=pages;
  Object.keys(columns).forEach((k,i)=>{
    const th=header.cells[i];
    if(k===key) th.setAttribute('aria-sort',direction===1?'ascending':'descending');
    else th.removeAttribute('aria-sort');
  });
  const body=$('board').tBodies[0];
  body.replaceChildren();
  for(const g of items.slice(start,start+size)){
    const tr=body.insertRow();
    tr.insertCell().append(graphButton(g));
    for(const n of [g.n,g.m]) tr.insertCell().textContent=n.toLocaleString('en-US');
    for(const s of solvers){
      const cell=tr.insertCell();
      cell.textContent=g.scores[s];
      if(g.scores[s]===Math.max(g.other,g.scores.cliquefox)) cell.className='best';
    }
    const ref=tr.insertCell();
    ref.innerHTML=`<a title="${statuses[g.status]} on NPBench" href="${g.url}">${reference(g)}</a>`;
    const gap=tr.insertCell();
    gap.textContent=g.gap;
    gap.className=g.gap>0?'behind':'reached';
  }
}
function refresh(){page=0; render();}
for(const id of ['query','family','filter']) $(id).oninput=refresh;
$('reset').onclick=()=>{
  for(const id of ['query','family','filter']) $(id).value='';
  key='gap'; direction=-1; refresh();
};
for(const id of ['prev','next']) $(id).onclick=()=>{
  page+=id==='prev'?-1:1;
  render();
  document.querySelector('.controls').scrollIntoView({block:'start'});
};
function highlight(){
  for(const a of document.querySelectorAll('nav a[href^="#"]')){
    if(a.hash===(location.hash||'#results')) a.setAttribute('aria-current','page');
    else a.removeAttribute('aria-current');
  }
}
window.addEventListener('hashchange',highlight);
highlight();
render();
