import { getGffFieldTypes, parseGff } from './gff.js';
import { DM_PERMISSION_SOURCE } from './network_dm_permission.js';

const creatorRoots = [
  { strRef: 6585, type: 5, standard: 'creaturepalstd', custom: 'creaturepalcus' },
  { strRef: 6586, type: 6, standard: 'itempalstd', custom: 'itempalcus' },
  { strRef: 6587, type: 13, standard: 'encounterpalstd', custom: 'encounterpalcus' },
  { strRef: 6588, type: 12 },
  { strRef: 6589, type: 7, standard: 'stdtrigger', custom: 'triggerpalcus' },
  { strRef: 6590, type: 15 },
  { strRef: 6591, type: 9, standard: 'placeablepalstd', custom: 'placeablepalcus' }
];
const itpType = 2030;
const customLabel = 6593;
const standardLabel = 6594;
const creatureFormat = 53233;
const invalidStrRef = 0xffffffff;

const field = (record, name, type) => getGffFieldTypes(record)?.[name] === type ? record[name] : undefined;
const folder = (label, children) => ({ kind: 'folder', label, children });

async function openedPalette(resolver, name, temporary = null) {
  let bytes = temporary;
  if (bytes === null) {
    try { bytes = await resolver.getResource(name, itpType); }
    catch (error) {
      if (error.code === 'RESOURCE_NOT_FOUND') return null;
      throw error;
    }
  }
  // Only the winning resource is opened. A damaged temporary palette leaves
  // its branch empty, as a rejected CResGFF does, without replacing Standard.
  try { return parseGff(bytes, 'ITP ').root; }
  catch { return null; }
}

function formattedChallengeRating(value) {
  if (Object.is(value, -0)) return '-0';
  return value.toFixed(0);
}

// Stock 0x1409a8ec0 and 0x1409aa0b0 distinguish MAIN, LIST and leaves by
// field type. An unnamed folder contributes its children directly to its parent.
async function projectPalette(record, type, label) {
  if (!record) return [];
  const main = field(record, 'MAIN', 15);
  if (main !== undefined) return (await Promise.all(main.map(child => projectPalette(child, type, label)))).flat();

  const list = field(record, 'LIST', 15);
  const strRef = field(record, 'STRREF', 4) ?? invalidStrRef;
  const name = field(record, 'NAME', 10);
  if (list !== undefined) {
    const inline = name ?? field(record, 'DELETE_ME', 10) ?? '';
    const children = (await Promise.all(list.map(child => projectPalette(child, type, label)))).flat();
    if (strRef === invalidStrRef && inline.length === 0) return children;
    return [folder(strRef === invalidStrRef ? inline : await label(strRef), children)];
  }

  const resref = field(record, 'RESREF', 11);
  if (resref === undefined) return [];
  const nameLabel = name || await label(strRef);
  if (type !== 5) return [{ kind: 'entry', label: nameLabel, type, resref }];

  const faction = field(record, 'FACTION', 10) ?? '';
  const challengeRating = field(record, 'CR', 8) ?? -1;
  const values = [nameLabel, faction, formattedChallengeRating(challengeRating)];
  const format = await label(creatureFormat);
  return [{ kind: 'entry', label: format.replace(/<CUSTOM([012])>/g, (_, index) => values[index]), type, resref, faction, challengeRating }];
}

// The panel supplies its active UI scope. Rendering and placement should keep
// the same scope after this private snapshot has been built.
export async function loadDmCreatorTree({ session, isCurrent }) {
  const world = session.world;
  const resolver = session.resolver;
  const permission = world.gameMasterPermission;
  const owns = () => !session.closed && session.phase !== 'transferring' &&
    session.resolver === resolver && session.world === world &&
    world.gameMasterPermission === permission && isCurrent();
  if (!resolver || permission?.source !== DM_PERMISSION_SOURCE || permission.permission !== 1 || !owns()) return null;

  const labels = new Map();
  const label = ref => {
    if (ref === invalidStrRef) return '';
    if (!labels.has(ref)) labels.set(ref, session.talkString(ref, 0).then(value => value.text));
    return labels.get(ref);
  };
  try {
    const palettes = await Promise.all(creatorRoots.map(async ({ standard, custom }) => {
      if (!standard) return null;
      return Promise.all([
        openedPalette(resolver, custom, session.getDmCreatorPalette(custom)),
        openedPalette(resolver, standard)
      ]);
    }));
    if (!owns()) return null;

    const tree = await Promise.all(creatorRoots.map(async ({ strRef, type }, index) => {
      const category = await label(strRef);
      if (!palettes[index]) return { kind: 'entry', label: category, type, resref: '' };
      const [custom, standard] = palettes[index];
      const children = await Promise.all([
        projectPalette(custom, type, label), projectPalette(standard, type, label)
      ]);
      return folder(category, [folder(await label(customLabel), children[0]), folder(await label(standardLabel), children[1])]);
    }));
    return owns() ? tree : null;
  } catch (error) {
    if (!owns()) return null;
    throw error;
  }
}
