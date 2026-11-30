const creatorPaletteNames = Object.freeze([
  'creaturepalcus',
  'itempalcus',
  'encounterpalcus',
  'waypointpalcus',
  'triggerpalcus',
  'portalpalcus',
  'placeablepalcus'
]);

// The stock 31/6 receiver consumes an unused byte before the seven ITP spans.
// Zero size omits the corresponding temporary session resource completely.
export function readDungeonMasterCreatorLists(reader) {
  reader.readByte();
  const palettes = [];
  for (const name of creatorPaletteNames) {
    const length = reader.readDword();
    if (length > reader.byteSize40 - reader.byteCursor44) {
      throw new Error('Truncated native DM Creator palette');
    }
    if (length === 0) continue;
    const bytes = reader.readOpaqueBytes(length);
    if (!bytes) throw new Error('Invalid native DM Creator palette');
    palettes.push({ name, bytes });
  }
  return { kind: 'dm-creator-lists', palettes };
}
