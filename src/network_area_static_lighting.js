// Area/5, client dispatcher 14076d910. Changes are ordered, refer to the
// current area, and carry only the pairs selected by the CHAR discriminator.
import {GAME_OBJECT_TYPE} from './game_object_array.js';

export function readAreaStaticLighting(r){
 const tiles=[],placeables=[],count=r.readWord();
 if(count*5+2>r.byteSize40-r.byteCursor44)throw Error('Invalid native static lighting tile count');
 for(let i=0;i<count;i++){
  const type=String.fromCharCode(r.readChar()),tile={x:r.readByte(),y:r.readByte()};
  if(type!=='B'&&type!=='M'&&type!=='S')throw Error('Invalid native static lighting tile type');
  if(type!=='S'){tile.main1=r.readByte();tile.main2=r.readByte();}
  if(type!=='M'){tile.source1=r.readByte();tile.source2=r.readByte();}
  tiles.push(tile);
 }
 const lights=r.readWord();
 // Each BOOL follows its object ID in read order but occupies one residual
 // bit. Do not accept padding bits as light switches in a short fragment.
 const bits=(r.fragmentSize50-1)*8+(r.lastByteBits5d||8)-3;
 if(lights*4!==r.byteSize40-r.byteCursor44||lights!==bits)throw Error('Invalid native static lighting placeable count');
 for(let i=0;i<lights;i++)placeables.push({objectId:r.readObjectIdClient(),lightIsOn:Boolean(r.readBool())});
 return {kind:'area-static-lighting',tiles,placeables};
}

const byte=value=>Number.isInteger(value)&&value>=0&&value<=255;
function validTile(tile){
 if(!byte(tile?.x)||!byte(tile.y))return false;
 const main='main1' in tile||'main2' in tile,source='source1' in tile||'source2' in tile;
 return (main||source)&&(!main||byte(tile.main1)&&byte(tile.main2))&&(!source||byte(tile.source1)&&byte(tile.source2));
}

export function applyAreaStaticLighting(world,{tiles,placeables},changed){
 const area=world.registry.get(world.areaId);
 if(!area?.state||area.objectType!==GAME_OBJECT_TYPE.area||area.replicationRemoved)return null;
 if(!Array.isArray(tiles)||!tiles.every(validTile)||!Array.isArray(placeables)||
    !placeables.every(p=>Number.isInteger(p?.objectId)&&p.objectId>=0&&p.objectId<=0xffffffff&&typeof p.lightIsOn==='boolean'))
  throw Error('Invalid native static lighting changes');
 const state=area.state,accepted=[];
 for(const tile of tiles){
  if(tile.x>=state.width||tile.y>=state.height)continue;
  const fields=state.tiles[tile.y*state.width+tile.x]?.fields;
  if(!fields)continue;
  if('main1' in tile){fields['28']=tile.main1;fields['29']=tile.main2;}
  if('source1' in tile){fields['2a']=tile.source1;fields['2b']=tile.source2;}
  accepted.push(tile);
 }
 if(accepted.length)changed(area.id);
 for(const {objectId,lightIsOn} of placeables){
  const object=world.registry.get(objectId);
  if(object?.objectType!==GAME_OBJECT_TYPE.placeable||object.replicationRemoved||object.areaId!==area.id)continue;
  // Keep the 4/1 appearance and position. This is the same switch as the
  // 5/1 placeable create BOOL, including for a lamp with only a 4/1 proxy.
  object.replicated??={};
  object.replicated.lightOn=lightIsOn;
  changed(object.id);
 }
 return accepted;
}
