import fs from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const html=fs.readFileSync(new URL('../index.html',import.meta.url),'utf8');
const context=vm.createContext({$:()=>({getBoundingClientRect:()=>({width:176.390625})})});
vm.runInContext(html.slice(html.indexOf('      function timelineLabelWidth('),html.indexOf('      function syncOverview('))+html.slice(html.indexOf('      function timelineGridImage('),html.indexOf('      function applyGridStyles(')),context);
assert.equal(vm.runInContext('timelineLabelWidth()',context),176.390625,'Use the measured responsive label width');
for(const bpm of [70,127,128,143])for(const px of [2,37,70,320]) {
  const beat=60/bpm*px;
  const image=vm.runInContext(`timelineGridImage(57600,${beat*4},${beat},${beat/2},.5)`,context);
  const svg=decodeURIComponent(image.slice(image.indexOf(',')+1,-2));
  const positions=[...svg.matchAll(/d="M([\d.]+) 0V1"/g)].map(match=>Number(match[1]));
  assert.equal(new Set(positions).size,positions.length,'Coincident beat and snap lines must be drawn only once');
  assert.ok(positions.includes(.5),'Each pattern starts at the same time origin');
  assert.ok(positions.length<=8,'Zooming out must avoid dense subpixel stripes');
  assert.ok(!svg.includes('NaN'));
}
assert.match(html,/grid-template-columns: var\(--label\) minmax\(0,1fr\)/);
assert.match(html,/height: calc\(104px \+ var\(--stack-height, 0px\)\)/);
console.log('Timeline grid uses one subdivision pattern and measured label widths across fractional tempos and zoom levels');
