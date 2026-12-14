import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const html = fs.readFileSync(new URL('../index.html', import.meta.url), 'utf8');
const code = html.slice(html.indexOf('      function syncHeadViewport()'), html.indexOf('      function syncOverview()')) + html.slice(html.indexOf('      let audioContext = null'), html.indexOf('      function drawWave()'));
const elements = new Map();
const context = vm.createContext({
  state: {duration: 30}, position: 4, playing: false, playbackSpeed: 1,
  audioBuffer: {duration: 30}, audioEl: null, raf: 0, started: 0, looping: false, px: 70,
  $: key => {if (!elements.has(key)) elements.set(key, {style: {setProperty(key,value){this[key]=value;}},scrollTop: 0,scrollLeft: 0,clientWidth: 1000}); return elements.get(key);},
  clamp: (v,a,b) => Math.min(b,Math.max(a,v)), format: String,
  performance: {now: () => 10000}, cancelAnimationFrame() {}, requestAnimationFrame: () => 1,
  toast: message => {throw Error(message);},
});
vm.runInContext(code, context);
for (const [input,expected] of [['1:23',83],['1:23.500',83.5],['83',83],['1:02:03',3723],['0',0],['1:60',null],['-3',null],['no',null],['',null]]) {
  assert.equal(vm.runInContext(`parseTransportTime(${JSON.stringify(input)})`,context),expected);
}
await vm.runInContext(`(async () => {
  audioContext = {currentTime: 10, resume: async()=>{}, getOutputTimestamp:()=>({contextTime:10,performanceTime:10000}), createBufferSource:()=>({playbackRate:{},connect(){},start(){},stop(){},disconnect(){}})};
  await togglePlay();
})()`, context);
assert.equal(context.playing, true);
vm.runInContext('audioContext.currentTime=12.03; audioContext.getOutputTimestamp=()=>({contextTime:12.03,performanceTime:10000})', context);
assert.ok(Math.abs(vm.runInContext('transportTime()', context)-6)<1e-8);
await vm.runInContext('seek(15); Promise.resolve()', context);
assert.equal(context.position, 15);
vm.runInContext('stop()', context);
assert.equal(context.playing, false);
elements.get('#scroller').scrollTop = 420;
vm.runInContext('drawHead()', context);
assert.equal(elements.get('#head').style['--playhead-top'], '420px');
context.position = 1;
elements.get('#scroller').scrollLeft = 300;
vm.runInContext('syncHeadViewport()', context);
assert.equal(elements.get('#head').style.clipPath, 'inset(0 -10px 0 230px)');
console.log('Audio clock, seek and stop checks passed');
