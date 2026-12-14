import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const html=fs.readFileSync(new URL('../index.html',import.meta.url),'utf8');
const handlers=new Map();
const scroller={scrollTop:420,scrollLeft:0,getBoundingClientRect:()=>({left:0,right:800,top:100,bottom:700})};
const context=vm.createContext({$:()=>scroller,position:4,px:70,seek(){},snapTime:x=>x,
  document:{body:{classList:{add(){},remove(){}}}},
  window:{addEventListener:(name,fn)=>handlers.set(name,fn),removeEventListener:name=>handlers.delete(name)}});
vm.runInContext(html.slice(html.indexOf('      function scrollWhileDragging('),html.indexOf('      function zoomLimits()'))+html.slice(html.indexOf('      function dragPlayhead('),html.indexOf('      function resizeEvent(')),context);
const event={button:0,clientX:300,clientY:100,preventDefault(){},stopPropagation(){}};
vm.runInContext('dragPlayhead',context)(event);
handlers.get('pointermove')({...event,clientX:790});
assert.equal(scroller.scrollTop,420,'Dragging the top handle must preserve vertical scroll');
assert.equal(scroller.scrollLeft,18,'Horizontal edge scrolling remains available');
handlers.get('pointercancel')();
assert.equal(handlers.size,0);
console.log('Playhead drag preserves vertical scroll and cleans up on cancellation');
