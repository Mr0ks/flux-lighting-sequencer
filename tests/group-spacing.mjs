import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const html=fs.readFileSync(new URL('../index.html',import.meta.url),'utf8');
const originals=[{id:'a',time:1.0037,target:'wash:all',duration:.1},{id:'b',time:1.1772,target:'line:all',duration:.2},{id:'c',time:1.5319,target:'wash:all',duration:.1}];
let id=0;
const context=vm.createContext({state:{events:structuredClone(originals),duration:20,bpm:128},selectedEvents:new Set(['a','b','c']),selectedEvent:null,eventClipboard:[],position:19.9,
  structuredClone,uid:()=>String(++id),snapTime:x=>Math.round(x/.25)*.25,clamp:(v,a,b)=>Math.max(a,Math.min(b,v)),
  valid:()=>true,commit(){},toast(){},renderTimeline(){},renderInspector(){},renderAll(){}});
vm.runInContext(html.slice(html.indexOf('      function selectedList()'),html.indexOf('      function capabilities(')),context);
function check(group) {
  for(let i=0;i<group.length;i++) {
    assert.ok(Math.abs((group[i].time-group[0].time)-(originals[i].time-originals[0].time))<1e-12);
    assert.equal(group[i].target,originals[i].target);
    assert.equal(group[i].duration,originals[i].duration);
  }
}
vm.runInContext('duplicateSelection()',context);
check(context.state.events.slice(3));
vm.runInContext('copySelection(); pasteSelection()',context);
check(context.state.events.slice(6));
assert.ok(context.state.events.slice(6).every(event=>event.time+event.duration<=20));
console.log('Copy, duplicate and end-boundary paste preserve exact group spacing and lanes');
