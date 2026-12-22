/* Wheat: stalks lie scattered, gather into a sheaf, and are tied. The app shows the same thing while it reads.
   Wheat(canvas, place) draws it; place(W,H) says where the sheaf stands and how large. */
function Wheat(c,place){
  var x=c.getContext('2d'),N=54;
  function rnd(i,s){var v=Math.sin(i*127.1+s*311.7)*43758.5453;return v-Math.floor(v)}
  function ease(u){return u<=0?0:u>=1?1:u*u*u*(u*(6*u-15)+10)}
  var C=[['#7FAE95','#A9CDB9'],['#A6C8B5','#CFE3D7'],['#4F8C75','#7FB29C'],['#D8C48A','#EEDFB4'],['#D3E5DA','#F0F7F2'],['#5E9880','#8CBBA5'],['#C2A864','#E2CD93']];
  var S=[];for(var i=0;i<N;i++){var k=((i*23)%N)/(N-1)-.5,a=k*1.36+(rnd(i,1)-.5)*.07,q=Math.abs(k);
    S.push({a:a,L:262+rnd(i,2)*74-q*70,T:150+rnd(i,3)*26-q*22,c:C[Math.floor(rnd(i,4)*C.length)],x:rnd(i,5),y:rnd(i,6),r:(rnd(i,7)-.5)*6,d:k*44,b:(rnd(i,9)-.5)*16+k*26,w:rnd(i,8)*6.28,t:rnd(i,10)})}
  var order=S.map(function(_,i){return i}).sort(function(p,q){return Math.abs(S[q].a)+S[q].t*.3-Math.abs(S[p].a)-S[p].t*.3});
  function stalk(s){
    var L=s.L,b=s.b;x.lineCap='round';x.strokeStyle=s.c[0];x.lineWidth=2.3;
    x.beginPath();x.moveTo(-b*.35,s.T);x.quadraticCurveTo(0,-L*.25,b,-L+92);x.stroke();
    x.strokeStyle=s.c[1];x.lineWidth=.7;x.beginPath();x.moveTo(-b*.35-.7,s.T);x.quadraticCurveTo(-.7,-L*.25,b-.7,-L+92);x.stroke();
    x.save();x.translate(b,-L+92);x.rotate(b*.007);
    x.strokeStyle=s.c[1];x.lineWidth=.8;for(var j=-4;j<=4;j++){x.beginPath();x.moveTo(j*1.4,-70);x.quadraticCurveTo(j*4,-104,j*7.5,-146+Math.abs(j)*7);x.stroke()}
    for(j=0;j<9;j++){var y=-j*9.6,w=5.1-j*.24;for(var d=-1;d<2;d+=2){x.save();x.translate(d*2.4,y);x.rotate(d*.5);
      x.fillStyle=s.c[0];x.beginPath();x.moveTo(0,0);x.quadraticCurveTo(-w,-8,0,-19);x.quadraticCurveTo(w,-8,0,0);x.fill();
      x.fillStyle=s.c[1];x.beginPath();x.moveTo(0,-1);x.quadraticCurveTo(d*w,-8,0,-19);x.closePath();x.fill();x.restore()}}
    x.fillStyle=s.c[1];x.beginPath();x.moveTo(0,-84);x.quadraticCurveTo(-4,-94,0,-106);x.quadraticCurveTo(4,-94,0,-84);x.fill();x.restore()}
  var W,H,dpr,k,cx,cy,lx,ly;   /* lx, ly: where the loose stalks may start, so they stay off the words */
  function size(){dpr=Math.min(2,window.devicePixelRatio||1);W=c.clientWidth;H=c.clientHeight;c.width=W*dpr;c.height=H*dpr;var p=place(W,H);k=p.k;cx=p.x;cy=p.y;lx=p.lx||0;ly=p.ly||0}
  /* p: 0 loose, 1 tied. t: seconds, for the drift and the breeze. fall: how far loose stalks have sunk, 0 to 1. */
  function draw(p,t,fall){fall=fall||0;
    x.setTransform(dpr,0,0,dpr,0,0);x.clearRect(0,0,W,H);
    var o=order;for(var n=0;n<N;n++){var s=S[o[n]],v=ease((p*1.55-s.t*.55)),q=1-v,
      X=(lx+s.x*(1-lx))*W*(1-v)+(cx+s.d*k)*v+q*7*Math.sin(t*.7+s.w),Y=(ly+s.y*(1-ly))*H*(1-v)+cy*v+q*7*Math.cos(t*.6+s.w)-Math.sin(v*3.14)*46*(1-fall)+fall*q*H*(.25+s.t*.5);
      x.save();x.globalAlpha=.2+.8*v;x.translate(X,Y);x.rotate(s.r*q+s.a*v+v*(Math.sin(t*.9+s.a*2.2)*.014+Math.sin(t*1.7+s.w)*.006));var z=k*(.5+.5*v);x.scale(z,z);stalk(s);x.restore()}
    var e=ease((p-.86)/.14);if(e>0){x.save();x.translate(cx,cy);x.scale(k,k);x.lineCap='round';
      var m=Math.round(e*9);for(n=0;n<m;n++){var y=-22+n*6.4,w=33+Math.abs(n-4)*1.1;[['#8C7F5E',7.6],['#DCCDA2',6],['#F1E6C6',1.6]].forEach(function(g,h){x.strokeStyle=g[0];x.lineWidth=g[1];x.beginPath();x.moveTo(-w,y-(h==2?1.4:0));x.quadraticCurveTo(0,y+7-(h==2?1.4:0),w,y-(h==2?1.4:0));x.stroke()})}
      if(m>8){var f=ease((p-.95)/.05);x.globalAlpha=f;[[-1,-58,96],[1,52,112]].forEach(function(g){[['#8C7F5E',6.4],['#DCCDA2',4.8]].forEach(function(h){x.strokeStyle=h[0];x.lineWidth=h[1];x.beginPath();x.moveTo(g[0]*4,16);x.bezierCurveTo(g[1]*.6,12,g[1]*.95,48,g[1],g[2]);x.stroke()})})}
      x.restore()}}
  size();return{draw:draw,size:size};
}
/* The hero: the wheat gathers, is tied, stands in a breeze, comes loose and gathers again. Scrolling down loosens it
   and lets it sink towards the app window; scrolling back up gathers it. */
(function(){
  var c=document.getElementById('gather');if(!c||!c.getContext)return;
  var calm=matchMedia('(prefers-reduced-motion:reduce)').matches,btn=document.getElementById('still');
  var w=Wheat(c,function(W,H){var s=W<700;var k=s?Math.min(.62,W/620):Math.min(1.12,H/620,W/1080);return{k:k,x:s?W/2:W*(W>1000?.755:.8),y:s?H-150*k:H*.63,lx:s?0:W>1000?.56:.6,ly:s?.56:0}});
  var IN=3.6,HOLD=6.5,OUT=2.6,REST=.9,ALL=IN+HOLD+OUT+REST,clock=0,was=0,pull=0,on=true,run=false,off=calm;
  function beat(t){t%=ALL;return t<IN?t/IN:t<IN+HOLD?1:t<IN+HOLD+OUT?1-(t-IN-HOLD)/OUT:0}
  function want(){return Math.min(1,Math.max(0,(window.scrollY-20)/(c.clientHeight*.62)))}
  function paint(){w.draw(beat(clock)*(1-pull),clock,pull)}
  function f(t){
    if(!on||off){run=false;return}
    var d=was?Math.min(.05,(t-was)/1000):0;was=t;
    pull+=(want()-pull)*Math.min(1,d*9);if(Math.abs(want()-pull)<.002)pull=want();
    /* While someone scrolls, the loop waits at the tied sheaf, so the scroll is what moves it. */
    if(pull>.02&&clock%ALL>=IN&&clock%ALL<IN+HOLD)clock=Math.min(clock+d,Math.floor(clock/ALL)*ALL+IN+HOLD-.01);else clock+=d;
    paint();requestAnimationFrame(f)}
  function go(){if(!run&&on&&!off){run=true;was=0;requestAnimationFrame(f)}}
  if(calm){clock=IN+1;paint();if(btn)btn.remove()}else{paint();setTimeout(go,300)}
  if('IntersectionObserver'in window)new IntersectionObserver(function(a){on=a[a.length-1].isIntersecting;go()}).observe(c);
  if(btn&&!calm)btn.addEventListener('click',function(){off=!off;btn.setAttribute('aria-pressed',String(off));btn.setAttribute('aria-label',off?'Play the animation':'Pause the animation');
    if(off){clock=Math.floor(clock/ALL)*ALL+IN+1;pull=0;paint()}else go()});
  var z;addEventListener('resize',function(){clearTimeout(z);z=setTimeout(function(){w.size();paint()},80)});
  window.__gather=function(p,fall){off=true;w.size();w.draw(p,1,fall||0)};
  window.__cost=function(){var a=performance.now();for(var i=0;i<30;i++)w.draw(i/30,i,0);c.getContext('2d').getImageData(0,0,1,1);return(performance.now()-a)/30};
})();
