import {configureItemQuickbar,updateItemQuickbarCount} from './item_quickbar.js';
import {spellStringEntry} from './spell_metadata.js';
import {itemIconDescriptor} from './item_icon.js';
import {itemBindingProviders} from './network_item_binding.js';
export {bindNetworkItem} from './network_item_binding.js';

export function networkItemQuickbarProviders(world,tables,presentation,{notify=()=>{},feedback=()=>{},report=()=>{}}={}){
 const p={...itemBindingProviders(world,tables,feedback),
  equippedOwner:i=>{const o=i.canonical,id=o.equipmentOwnerId??(o.inventoryLocation?.channel==='I'?o.inventoryLocation.ownerId:null);return world.registry.get(id)??null;},
  itemIcon:i=>itemIconDescriptor(i,world.registry.get(world.localObjectId)?.appearance?.gender??0),
  clear:()=>Object.assign(presentation,{icon:null,secondaryIcon:null,uses:'',enabled:true,animation:null}),destroyIcon:()=>Object.assign(presentation,{icon:null,secondaryIcon:null}),icons:(_b,icon,secondaryIcon)=>Object.assign(presentation,{icon,secondaryIcon}),
  createSpellIcon:s=>spellStringEntry(tables.spells,s.id,'IconResRef'),releaseSpellIcon:()=>{},text:(_b,uses)=>presentation.uses=uses,enable:(_b,v)=>presentation.enabled=v!==0,animation:(_b,v)=>presentation.animation=v,notify};
 p.refreshCount=b=>updateItemQuickbarCount(b,p);return p;
}
export function configureNetworkItemShortcut(world,tables,previous,binding,options){const presentation={},draft=structuredClone(previous),p=networkItemQuickbarProviders(world,tables,presentation,options);if(!configureItemQuickbar(draft,binding.itemId,binding.intParam??0xff00ff,0,p))return null;return{button:draft,presentation};}
