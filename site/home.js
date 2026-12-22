(function(){
'use strict';
var calm=matchMedia('(prefers-reduced-motion:reduce)').matches,$=function(q,r){return(r||document).querySelector(q)},$$=function(q,r){return[].slice.call((r||document).querySelectorAll(q))};
function el(t,c,h){var e=document.createElement(t);if(c)e.className=c;if(h!=null)e.innerHTML=h;return e}
function seen(e,share,f){if(!('IntersectionObserver'in window))return f(true);new IntersectionObserver(function(a){f(a[a.length-1].isIntersecting)},{threshold:share}).observe(e)}

/* A file drawn as what it is: a photo, a scan, a table, code or a page of writing. */
function sheet(n){
  var d=DOCS[n],e=el('figure','sheet '+d.k);
  if(d.p){var i=new Image();i.src=d.p;i.alt='';i.loading='lazy';i.draggable=false;e.appendChild(i)}
  else if(d.k=='tb'){var t=el('table');d.t.slice(0,8).forEach(function(l){var r=el('tr');l.split(',').slice(0,3).forEach(function(v){var c=el('td');c.textContent=v;r.appendChild(c)});t.appendChild(r)});e.appendChild(t)}
  else{var b=el('div');d.t.forEach(function(l){var p=el('p');p.textContent=l;b.appendChild(p)});e.appendChild(b)}
  var c=el('figcaption');c.textContent=n;e.appendChild(c);return e}

/* The window in the hero reads its folder, over and over, while it is on screen. */
(function(){
  var c=$('#mini');if(!c)return;var w=Wheat(c,function(W,H){return{k:W/500,x:W/2,y:H*.66}}),li=$$('.scan li'),cnt=$('#cnt'),eta=$('#eta'),ti=$('.scan .t'),on=false,t0=0,last=.12;
  function ui(p){last=p;var s=p<.05?0:p<.1?1:p<.78?2:p<.88?3:p<.99?4:5;li.forEach(function(l,i){l.className=i<s?'done':i==s?'now':''});
    cnt.textContent=s==5?'6 collections from 64 files':Math.round(Math.min(1,Math.max(0,(p-.1)/.68))*64)+' of 64';eta.textContent=s==5?'':'under a minute left';ti.textContent=s==5?'All gathered':'Reading your files'}
  if(calm){w.draw(.6,0);ui(.6);return}
  w.draw(.12,0);ui(.12);
  function f(t){if(!on)return;if(!t0)t0=t;var q=((t-t0)/1000)%15,p=Math.min(1,.04+q/10.5);w.draw(p,t/1000);ui(p);requestAnimationFrame(f)}
  seen(c,.4,function(v){if(v&&!on){on=true;t0=0;requestAnimationFrame(f)}else if(!v)on=false});
  addEventListener('resize',function(){w.size();w.draw(last,1)});
  window.__mini=function(p){on=false;w.size();w.draw(p,1);ui(p)};
})();

/* The heap of papers, and the shelf it turns into. */
(function(){
  var stage=$('#stage'),heap=$('.heap',stage),go=$('#tidy-go'),bk=$$('.shelf .bk',stage),open=$('.open',stage),docs=$('.docs',stage),tidy=true,at=1;
  function show(i){at=i;bk.forEach(function(b,j){b.setAttribute('aria-pressed',String(i===j))});$('p',open).textContent=SAY[i];docs.innerHTML='';
    INSIDE[i].forEach(function(n,j){var s=sheet(n);s.style.animationDelay=j*45+'ms';docs.appendChild(s)});docs.scrollLeft=0}
  var small=innerWidth<700,use=HEAP.slice(0,small?20:36),R=[.62,.14,.83,.37,.91,.05,.5,.71,.26,.96,.44,.18,.77,.33,.88,.09,.57];
  var it=use.map(function(n,i){var e=sheet(n);heap.appendChild(e);return{e:e,b:DOCS[n].b,i:i}});
  function lay(){
    var W=stage.clientWidth,H=stage.clientHeight,cols=W<700?4:W<1100?7:9,rows=Math.ceil(it.length/cols),w=it[0].e.offsetWidth;
    it.forEach(function(o,i){var r=Math.floor(i/cols),c=i%cols,a=R[i%17],b=R[(i*5+3)%17],d=R[(i*7+1)%17],h=o.e.offsetHeight;
      var x=(c+.5+(r%2?.28:-.12)+(a-.5)*.42)/cols*W-w/2,y=r/(rows-1||1)*(H-h-24)+(b-.5)*34+12;y=Math.max(4,Math.min(H-h-4,y));
      if(tidy&&o.b>=0){var t=bk[o.b],q=t.getBoundingClientRect(),s=stage.getBoundingClientRect();o.e.style.transform='translate('+(q.left-s.left+q.width*.45-w/2)+'px,'+(q.top-s.top+q.height*.45-h/2)+'px) scale(.42) rotate(0deg)';o.e.style.opacity=0}
      else{o.e.style.transform='translate('+x+'px,'+y+'px) rotate('+((d-.5)*22).toFixed(1)+'deg)';o.e.style.opacity=1}
      o.e.style.zIndex=Math.round(d*30)})}
  function set(v,move){tidy=v;stage.classList.toggle('loose',!v);go.textContent=v?'Scatter them again':'Tidy this folder';bk.forEach(function(b){b.tabIndex=v?0:-1});
    it.forEach(function(o,i){o.e.style.transition=move&&!calm?'':'none';o.e.style.transitionDelay=move&&!calm?(v?i*26:(it.length-i)*10)+'ms'+(v?','+(i*26+520)+'ms':''):'0ms'});
    if(!move)void heap.offsetWidth;lay()}
  bk.forEach(function(b,i){b.addEventListener('click',function(){show(i)})});
  go.hidden=false;show(1);set(false,false);
  var touched=false;go.addEventListener('click',function(){touched=true;set(!tidy,true)});
  var ran=false;seen(stage,.6,function(v){if(v&&!ran){ran=true;setTimeout(function(){if(!touched)set(true,true)},1500)}});
  var t;addEventListener('resize',function(){clearTimeout(t);t=setTimeout(function(){set(tidy,false)},100)});
  window.__tidy=function(v){touched=true;set(v,false)};
})();

/* Pull on a name: string runs from the seal to every page that has it. */
(function(){
  var sec=$('#thread'),ring=$('.ring',sec),svg=$('svg',ring),hub=$('.hub',ring),ul=$('ul',ring),cap=$('.cap',sec),chips=$('.chips',sec),cur=-1,live=true,timer=null;
  var SLOT={6:[[0,4],[0,39],[3,74],[70,1],[73.5,36],[69,72]],5:[[0,6],[2,62],[70,1],[73.5,37],[68,73]],3:[[2,30],[70,8],[69,64]]},TILT=[-1.6,1.1,-.8,1.4,-1.2,.9];
  NAMES.forEach(function(o,i){var b=el('button',null,o.s);b.type='button';b.appendChild(document.createTextNode(o.v));b.addEventListener('click',function(){live=false;clearInterval(timer);timer=null;pick(i)});chips.appendChild(b)});
  function lines(anim){
    var s='',W=ring.clientWidth,H=ring.clientHeight,wide=getComputedStyle(ul).position==='absolute',sl=$('.seal',hub).getBoundingClientRect(),rr=ring.getBoundingClientRect(),hx=sl.left-rr.left+sl.width/2,hy=sl.top-rr.top+sl.height/2;
    svg.setAttribute('viewBox','0 0 '+W+' '+H);
    var L=$$('li',ul);
    L.forEach(function(l,i){
      var x=l.offsetLeft+ul.offsetLeft,y=l.offsetTop+ul.offsetTop,w=l.offsetWidth,h=l.offsetHeight,d,ex,ey;
      if(wide){var left=x+w/2<hx;ex=left?x+w-10:x+10;ey=y+h/2;var mx=(hx+ex)/2,my=(hy+ey)/2+26+Math.abs(hy-ey)*.06;d='M'+hx+' '+hy+' Q'+mx+' '+my+' '+ex+' '+ey}
      else{ex=x+2;ey=y+h/2;var py=i?L[i-1].offsetTop+ul.offsetTop+L[i-1].offsetHeight/2:hy;d=i?'M'+(ex-14)+' '+py+' V'+(ey-12)+' Q'+(ex-14)+' '+ey+' '+ex+' '+ey:'M'+(ex-14)+' '+hy+' V'+(ey-12)+' Q'+(ex-14)+' '+ey+' '+ex+' '+ey}
      s+='<g><path class="e" d="'+d+'"/><path class="t" d="'+d+'"/><path class="k" d="'+d+'"/><circle cx="'+ex+'" cy="'+ey+'" r="5"/></g>'});
    svg.innerHTML=s;
    if(anim&&!calm)$$('g',svg).forEach(function(g,i){$$('path',g).forEach(function(p){var n=p.getTotalLength(),k=p.classList.contains('k');
      if(k){p.style.opacity=0;p.style.transition='opacity .3s '+(i*110+620)+'ms'}else{p.style.strokeDasharray=n;p.style.strokeDashoffset=n;p.style.transition='stroke-dashoffset .62s cubic-bezier(.45,.05,.2,1) '+i*110+'ms'}
      p.getBoundingClientRect();if(k)p.style.opacity='';else p.style.strokeDashoffset=0});var c=$('circle',g);c.style.opacity=0;c.style.transition='opacity .2s '+(i*110+520)+'ms';c.getBoundingClientRect();c.style.opacity=1})}
  function pick(i,quiet){cur=i;var o=NAMES[i],S=SLOT[o.c.length];$$('button',chips).forEach(function(b,j){b.setAttribute('aria-pressed',String(i===j))});
    hub.innerHTML=o.s+'<span></span>';$('span',hub).textContent=o.v;ul.innerHTML=o.c.join('');
    $$('li',ul).forEach(function(l,j){l.style.setProperty('--l',S[j][0]+'%');l.style.setProperty('--t',S[j][1]+'%');l.style.setProperty('--r',TILT[j]+'deg');l.style.animationDelay=quiet||calm?'0ms':j*110+330+'ms'});
    cap.textContent=o.t;lines(!quiet)}
  pick(0,true);
  var r;addEventListener('resize',function(){clearTimeout(r);r=setTimeout(function(){lines(false)},100)});
  if(document.fonts)document.fonts.ready.then(function(){lines(false)});
  var first=true;seen(ring,.45,function(v){if(v&&live){if(first&&!calm){first=false;pick(0)}if(!timer&&!calm)timer=setInterval(function(){pick((cur+1)%NAMES.length)},6500)}else{clearInterval(timer);timer=null}});
  window.__pull=function(i){live=false;clearInterval(timer);timer=null;pick(i,true)};
})();

/* Two real searches. */
(function(){
  var q=$('#q'),b=$('#pb'),qs=$('.qs'),t=null;
  QS.forEach(function(o,i){var e=el('button');e.type='button';e.textContent=o.q;e.setAttribute('aria-pressed',String(!i));e.addEventListener('click',function(){
    $$('button',qs).forEach(function(x){x.setAttribute('aria-pressed',String(x===e))});clearInterval(t);
    if(calm){q.textContent=o.q;b.innerHTML=o.h;return}
    var n=0;b.classList.add('wait');q.textContent='';t=setInterval(function(){q.textContent=o.q.slice(0,++n);if(n>=o.q.length){clearInterval(t);b.innerHTML=o.h;b.classList.remove('wait')}},26)});qs.appendChild(e)});
})();

/* The plan. */
(function(){
  var b=$('#mv'),s=$('#mv-say'),p=$('.plan'),c=$$('input',p),moved=false;
  function n(){return c.filter(function(x){return x.checked}).length}
  function up(){b.textContent=moved?'Undo':'Move '+n()+(n()==1?' file':' files');b.disabled=!moved&&!n()}
  c.forEach(function(x){x.addEventListener('change',up)});up();
  b.addEventListener('click',function(){moved=!moved;p.classList.toggle('moved',moved);c.forEach(function(x){x.disabled=moved});s.textContent=moved?'Moved '+n()+(n()==1?' file':' files')+' into folders.':'Everything is back where it was.';up()});
})();
})();
