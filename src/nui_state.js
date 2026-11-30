// One instance per connection. Server layouts/bindings remain data; executable
// scripts and application paths never enter this owner.
export class NuiState{
 constructor(){this.windows=new Map();this.version=0;this.serial=0;}
 clear(){this.windows.clear();this.version++;}
 admitNativeInlineCreate(message){
  if(message.kind!=='nui-create'||message.major!==55||message.minor!==1||message.format!==1)throw Error('Invalid native NUI inline create');
  // The bridge owns the window identity. A malformed body belongs to the
  // native factory, while this mirror must remain safe for ordinary JS reads.
  const layout=message.layout;
  const valid=layout!==null&&typeof layout==='object'&&!Array.isArray(layout);
  return this.apply(valid?message:{...message,layout:{}});
 }
 apply(message){
  if(message.kind==='nui-create'){if(!Number.isInteger(message.token)||!message.token)throw Error('Invalid NUI window token');if(!message.layout||typeof message.layout!=='object'||Array.isArray(message.layout))throw Error('Invalid NUI window layout');this.windows.set(message.token,{token:message.token,id:message.id,layout:structuredClone(message.layout),bindings:new Map(),layouts:new Map(),version:++this.version,serial:++this.serial});return true;}
  if(message.kind==='nui-destroy'){if(this.windows.delete(message.token))this.version++;return true;}
  if(message.kind==='nui-binds'){const replacements=new Map();for(const update of message.updates){const previous=replacements.get(update.token)??this.windows.get(update.token);if(!previous)continue;if(typeof update.bind!=='string')throw Error('Invalid NUI binding name');const window={...previous,bindings:new Map(previous.bindings),version:this.version+1};window.bindings.set(update.bind,structuredClone(update.value));replacements.set(update.token,window);}if(replacements.size){this.version++;for(const[token,window]of replacements)this.windows.set(token,window);}return true;}
  if(message.kind==='nui-layout'){const previous=this.windows.get(message.token);if(previous){const window={...previous,layouts:new Map(previous.layouts),version:++this.version};window.layouts.set(message.element,structuredClone(message.layout));this.windows.set(message.token,window);}return true;}
  return false;
 }
 localBind(token,bind,value,index=-1){const previous=this.windows.get(token);if(!previous)throw Error('NUI window is no longer open');const window={...previous,bindings:new Map(previous.bindings),version:++this.version};if(index<0)window.bindings.set(bind,structuredClone(value));else{const list=window.bindings.get(bind);if(!Array.isArray(list)||index>=list.length)throw Error('NUI binding index is stale');const next=[...list];next[index]=structuredClone(value);window.bindings.set(bind,next);}this.windows.set(token,window);return window;}
}
export const nuiIsBind=v=>v!==null&&typeof v==='object'&&!Array.isArray(v)&&typeof v.bind==='string';
export function nuiValue(window,value,index=-1){if(nuiIsBind(value)){const found=window.bindings.get(value.bind);return index>=0&&Array.isArray(found)?found[index]:found;}return value;}
export function nuiText(value,format={}){if(value===null||value===undefined)return'';let text;if(typeof value==='number'||typeof value==='bigint'){text=Number(format.number_flags??0)&1?(typeof value==='bigint'?value:BigInt(Math.trunc(value))).toString(16):typeof value==='number'&&!Number.isInteger(value)?value.toFixed(Math.max(0,Math.min(64,Number(format.number_precision??0)))):String(value);}else text=typeof value==='string'?value:String(value);if(Number(format.text_flags??0)&1)text=text.toLowerCase();if(Number(format.text_flags??0)&2)text=text.toUpperCase();return text;}
export function nuiElementTree(window){const root=window.layout.root,records=[];const visit=(element,index=-1,parent=null,path='root')=>{if(!element||typeof element!=='object'||Array.isArray(element))return;records.push({element,index,parent,path});if(element.type==='list'){const count=Math.max(0,Math.trunc(Number(nuiValue(window,element.row_count))||0));if(count>1000000)throw Error('NUI list row count exceeds display capacity');for(let row=0;row<count;row++)for(const[cellIndex,cell]of(element.row_template??[]).entries())visit(Array.isArray(cell)?cell[0]:cell,row,element,`${path}/${row}/${cellIndex}`);return;}const override=typeof element.id==='string'?window.layouts.get(element.id):undefined,children=override===undefined?element.children??[]:[override];for(const[i,child]of children.entries())visit(child,index,element,`${path}/${i}`);};visit(root);return records;}
