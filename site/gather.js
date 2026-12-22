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
  var W,H,dpr,k,cx,cy;
  function size(){dpr=Math.min(2,window.devicePixelRatio||1);W=c.clientWidth;H=c.clientHeight;c.width=W*dpr;c.height=H*dpr;var p=place(W,H);k=p.k;cx=p.x;cy=p.y}
  function draw(p,t){
    x.setTransform(dpr,0,0,dpr,0,0);x.clearRect(0,0,W,H);
    var o=order;for(var n=0;n<N;n++){var s=S[o[n]],v=ease((p*1.55-s.t*.55)),q=1-v,
      X=s.x*W*(1-v)+(cx+s.d*k)*v+q*7*Math.sin(t*.7+s.w),Y=s.y*H*(1-v)+cy*v+q*7*Math.cos(t*.6+s.w)-Math.sin(v*3.14)*46;
      x.save();x.globalAlpha=.2+.8*v;x.translate(X,Y);x.rotate(s.r*q+s.a*v);var z=k*(.5+.5*v);x.scale(z,z);stalk(s);x.restore()}
    var e=ease((p-.86)/.14);if(e>0){x.save();x.translate(cx,cy);x.scale(k,k);x.lineCap='round';
      var m=Math.round(e*9);for(n=0;n<m;n++){var y=-22+n*6.4,w=33+Math.abs(n-4)*1.1;[['#8C7F5E',7.6],['#DCCDA2',6],['#F1E6C6',1.6]].forEach(function(g,h){x.strokeStyle=g[0];x.lineWidth=g[1];x.beginPath();x.moveTo(-w,y-(h==2?1.4:0));x.quadraticCurveTo(0,y+7-(h==2?1.4:0),w,y-(h==2?1.4:0));x.stroke()})}
      if(m>8){var f=ease((p-.95)/.05);x.globalAlpha=f;[[-1,-58,96],[1,52,112]].forEach(function(g){[['#8C7F5E',6.4],['#DCCDA2',4.8]].forEach(function(h){x.strokeStyle=h[0];x.lineWidth=h[1];x.beginPath();x.moveTo(g[0]*4,16);x.bezierCurveTo(g[1]*.6,12,g[1]*.95,48,g[1],g[2]);x.stroke()})})}
      x.restore()}}
  size();return{draw:draw,size:size};
}
(function(){
  var c=document.getElementById('gather');if(!c||!c.getContext)return;
  var calm=matchMedia('(prefers-reduced-motion:reduce)').matches;
  var w=Wheat(c,function(W,H){var s=W<700;var k=s?Math.min(.62,W/620):Math.min(1.12,H/620,W/1080);return{k:k,x:s?W/2:W*(W>1000?.755:.8),y:s?H-150*k:H*.63}});
  var t0=null,D=3400,done=calm;
  if(calm)w.draw(1,0);else{w.draw(0,0);requestAnimationFrame(function f(t){if(done)return;if(t0===null)t0=t+350;var p=Math.min(1,Math.max(0,(t-t0)/D));w.draw(p,t/1000);if(p<1)requestAnimationFrame(f);else done=true})}
  var r;addEventListener('resize',function(){clearTimeout(r);r=setTimeout(function(){w.size();if(done)w.draw(1,0)},80)});
  window.__gather=function(p){w.size();done=true;w.draw(p,1)};
})();
