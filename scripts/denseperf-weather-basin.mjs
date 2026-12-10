import assert from 'node:assert/strict';

import { parse2da } from '../src/area.js';
import { parseGff } from '../src/gff.js';
import { gffField, gffRecord, typedGff, writeGff } from '../src/gff_writer.js';
import { decodeResourceText, RESOURCE_TYPE } from '../src/resource_archive.js';
import { OracleScript } from './native-oracle-data.mjs';

const areaKey = 'cx_showcase:2023';
const rainKey = 'cx_set_rain:2010';
export const showcaseRainBasinKeys = [areaKey, rainKey];

const centre = [33, 15.5];
const rimDistance = 1.23;
const rimOffsets = [[-rimDistance, 0], [rimDistance, 0], [0, -rimDistance], [0, rimDistance]];
const appearance = 247;
const model = 'plc_x0_tds';

export async function addShowcaseRainBasin(resources, catalog, api) {
  assert(resources.has(areaKey) && resources.has(rainKey), 'CX Showcase weather station is missing');
  const appearances = parse2da(decodeResourceText(await catalog.getResource('placeables', RESOURCE_TYPE.TWO_DA)));
  assert.equal(appearances.orderedRows[appearance]?.ModelName.toLowerCase(), model);
  assert(catalog.hasResource(model, RESOURCE_TYPE.MDL), 'The stock stone rim model is unavailable');

  const git = typedGff(parseGff(resources.get(areaKey)).root);
  const placements = git.fields['Placeable List'].value;
  assert(!placements.some(({fields}) => fields.Tag.value.startsWith('cx_puddle_rim_')));

  // Closed stone slabs form a shallow rim around exposed, level grass. Keep
  // their bases at ground height and leave the original walkmesh intact.
  const rim = rimOffsets.map(([dx, dy], index) => {
    const position = [centre[0] + dx, centre[1] + dy, 0];
    const tag = 'cx_puddle_rim_' + index;
    placements.push(gffRecord({
      Tag: gffField(10, tag),
      LocName: gffField(12, {strref: 0xffffffff, strings: [{id: 0, text: 'Rain basin stone rim'}]}),
      TemplateResRef: gffField(11, ''),
      Appearance: gffField(4, appearance),
      X: gffField(8, position[0]),
      Y: gffField(8, position[1]),
      Z: gffField(8, position[2]),
      Bearing: gffField(8, 0),
      Static: gffField(0, 1),
      Useable: gffField(0, 0),
      HasInventory: gffField(0, 0),
      Plot: gffField(0, 1),
      HP: gffField(3, 20),
      CurrentHP: gffField(3, 20),
      Hardness: gffField(3, 5),
      Faction: gffField(4, 2),
      AnimationState: gffField(0, 0),
      InventoryList: gffField(15, []),
    }, 9));
    return {tag, position};
  });
  const area = writeGff('GIT ', git);

  const rain = new OracleScript(api);
  const user = {call: 'GetLastUsedBy', args: []};
  rain.statement({call: 'SetWeather', args: [{call: 'GetArea', args: [user]}, 1]});
  rain.statement({call: 'SendMessageToPC', args: [user,
    'Rain. The stone rim just northeast of the Clear chest catches a puddle as the ground gets wet. Compare the open smoke plume with the one under the awning.']});

  resources.set(areaKey, area);
  resources.set(rainKey, rain.finish());
  return {area: 'cx_showcase', centre, appearance, model, rim};
}
