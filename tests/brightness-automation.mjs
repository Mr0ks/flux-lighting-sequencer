import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const html=fs.readFileSync(new URL('../index.html',import.meta.url),'utf8');
const state={events:[],automation:{'profile:all':{
  intensity:[{time:0,value:0},{time:2,value:1}],
  'gobo intensity':[{time:0,value:.5}],
  'beam intensity':[{time:0,value:.25}],
  'fader:intensity':[{time:0,value:75}],
  'fader:iris':[{time:0,value:60}]
}}};
const context=vm.createContext({state,IMPORTED:{},laneList:()=>[{key:'profile:all',module:1,channel:null,selection:[1,2]}]});
vm.runInContext(html.slice(html.indexOf('      function nativeMetadata('),html.indexOf('      function valid('))+html.slice(html.indexOf('      function effectSpeedActions('),html.indexOf('      function renderTimeline()')),context);
const cues=vm.runInContext('automationEvents(state)',context);
assert.ok(cues.every(cue=>cue.automation===true));
assert.ok(cues.filter(cue=>cue.action!=='fader:iris').every(cue=>cue.action==='brightness'),'brightness curves must never export an On/intensity command');
assert.equal(cues[1].automationFrom,0);
assert.equal(cues[1].value,1);
assert.equal(cues[1].duration,2);
assert.equal(cues.find(cue=>cue.channel==='gobo').value,.5);
assert.equal(cues.find(cue=>cue.channel==='beam').value,.25);
assert.ok(cues.some(cue=>cue.action==='brightness'&&cue.value===.75));
assert.ok(cues.some(cue=>cue.action==='fader:iris'&&cue.value===60));
assert.ok(html.includes('automation = ${lua(e.automation)}'));
console.log('Brightness graphs export output multipliers, preserve beam/gobo scopes, and retain native effect controls');
