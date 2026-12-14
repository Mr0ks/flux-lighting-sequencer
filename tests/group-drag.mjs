import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const html=fs.readFileSync(new URL('../index.html',import.meta.url),'utf8');
const events=[{id:'a',target:'wash:all',time:2,module:1},{id:'b',target:'line:all',time:3,module:2}];
const context=vm.createContext({state:{events},selectedEvents:new Set(['a','b']),selectedEvent:events[0],
  renderTimeline(){},renderInspector(){},commit(){},autosave(){},clearPackingPreview(){},clearCueDragPreviews(){},
  scheduleInteractPaint(){},spansMultipleTracks:()=>true,toast(){},interactFrame:0,
  $:()=>({getBoundingClientRect:()=>({left:1000,right:1100,top:1000,bottom:1100}),classList:{toggle(){},remove(){}}}),
  document:{body:{classList:{remove(){}}}},
});
const start=html.indexOf('.on("tap", (event) => {')+'.on("tap", '.length;
const end=html.indexOf('\n          });',start);
const tap=vm.runInContext('('+html.slice(start,end)+'\n})',context);
tap({currentTarget:{dataset:{id:'a'}}});
assert.deepEqual([...context.selectedEvents],['a','b'],'Clicking a selected duplicate keeps the group selected');
vm.runInContext(html.slice(html.indexOf('      function moveEventInteraction('),html.indexOf('      function beginResizeInteraction(')),context);
context.interactSession={starts:events.map(e=>({e,time:e.time})),multipleTracks:true,keepTracks:true,dx:0,dy:0,clientX:20,clientY:20,shift:4};
vm.runInContext('moveEventInteraction({dx:20,dy:2,clientX:40,clientY:22}); endEventInteraction()',context);
assert.deepEqual(events.map(e=>[e.target,e.module,e.time]),[['wash:all',1,6],['line:all',2,7]]);
assert.deepEqual([...context.selectedEvents],['a','b']);
console.log('Selected duplicates retain selection, lanes, modules and relative timing when moved');
