import assert from "node:assert/strict";
import fs from "node:fs/promises";
import {createHash} from "node:crypto";
import path from "node:path";
import {openServerResourceContext} from "../electron/server_resource_context.mjs";
import {parseErf} from "../src/resource_archive.js";
import {parseGff} from "../src/gff.js";
import {typedGff,writeGff,gffField as F,gffRecord} from "../src/gff_writer.js";
import {parse2da} from "../src/area.js";
import {writeMod} from "./native-oracle-data.mjs";
const options = Object.fromEntries(process.argv.slice(2).map(argument => /^--([a-z-]+)=(.+)$/.exec(argument)?.slice(1) ?? ["invalid", argument]));
const {input,output,placeables,install} = options;
if (!input || !output || !placeables || !install || Object.keys(options).some(key => !["input","output","placeables","install"].includes(key))) {
  throw new Error("Usage: create-material-witness-fixture.mjs --input=<DensePerfHub.mod> --output=<new DensePerfHub.mod> --placeables=<inherited placeables.2da> --install=<NWN directory>");
}
const destination = path.resolve(output);
assert.notEqual(destination.toLowerCase(),path.resolve(input).toLowerCase());
assert.equal(path.basename(destination).toLowerCase(),"denseperfhub.mod");
const sha=(b,algorithm="sha256")=>createHash(algorithm).update(b).digest("hex");
const current=await fs.readFile(input);
const base=parseErf(current).entries;
const catalog=await openServerResourceContext({install:path.resolve(install)});
assert(base.has("sh_air:2012")&&base.has("sh_light:2023"));
const resources = new Map(base);
const sources={};
function addResource(key,data) {
 assert(!resources.has(key),key);
 const bytes=Buffer.from(data);
 sources[key]={sha1:sha(bytes,"sha1"),sha256:sha(bytes),bytes:bytes.length};
 resources.set(key,bytes);
}
const existingTable=await fs.readFile(placeables);
const prefix=existingTable.toString("latin1");
const initial=parse2da(prefix), opaque=initial.orderedRows.length, translucent=opaque+1;
assert(opaque > 146 && translucent <= 65535 && /^[0-9]+ /.test(prefix.trimEnd().split(/\r?\n/).at(-1)));
const additional=prefix+(prefix.endsWith("\n")?"":"\r\n")+
 opaque+" DP482Opaque **** dp482_pan **** **** **** **** 23 0 0 **** **** 1\r\n"+
 translucent+" DP482Glass **** dp482_glass **** **** **** **** 23 0 0 **** **** 1\r\n";
const after=parse2da(additional);
for(let row=0;row<opaque;row++)assert.deepEqual(after.orderedRows[row],initial.orderedRows[row]);
assert.equal(after.orderedRows[opaque].ModelName,"dp482_pan");
assert.equal(after.orderedRows[translucent].ModelName,"dp482_glass");
addResource("placeables:2017",Buffer.from(additional,"latin1"));
const material = [
  "renderhint NormalAndSpecMapped",
  "customShaderVS vslit_nm", "customShaderFS fslit_nm",
  "texture0 dp482_base", "texture1 dp482_normal", "texture2 dp482_spec",
  "texture3 dp482_rough", "texture5 dp482_emissive", "texture11 dp482_orm",
  "parameter float CxMetallic 0.8", "parameter float CxRoughness 0.5",
  "parameter int CxOrm 1", "parameter float CxEmissiveStrength 4",
].join("\n") + "\n";
addResource("dp482_recipe:2072",Buffer.from(material,"ascii"));
const model=Buffer.from(await catalog.getResource("tds01_a09_01",2002));
const bitmapAt=700+112+0x78, mtrAt=700+112+0x138;
assert.equal(model.readUInt32LE(700+108),33);
assert.equal(model.toString("ascii", bitmapAt, bitmapAt+13), "TDS01_floor01");
function writeName(bytes,at,name){
 bytes.fill(0,at,at+64);
 bytes.write(name,at,"ascii");
}
function authored(name, glass) {
 const bytes=Buffer.from(model);
 writeName(bytes,20,name);
 writeName(bytes,bitmapAt,"dp482_base");
 writeName(bytes,mtrAt,"dp482_recipe");
 // The stock carrier is a thin square. Sibling witness copies stay apart.
 const w=binaryVertexWindow(bytes);
 for(let i=0;i<w.count;i++){
  for(let axis=0;axis<2;axis++){
   const offset=w.offset+i*12+axis*4;bytes.writeFloatLE(bytes.readFloatLE(offset)*0.55,offset);
  }
 }
 if(glass) {
  bytes.writeUInt32LE(1,700+112+112);
  writeName(bytes,bitmapAt,"dp482_glassbase");writeName(bytes,mtrAt,"dp482_glassmat");
 }
 return bytes;
}
function binaryVertexWindow(bytes){
 const base=700+112;
 return {count:bytes.readUInt16LE(base+448),offset:12+bytes.readUInt32LE(4)+bytes.readUInt32LE(base+444)};
}
addResource("dp482_pan:2002",authored("dp482_pan",false));
addResource("dp482_glass:2002",authored("dp482_glass",true));
const glassMat=material.replace("texture0 dp482_base","texture0 dp482_glassbase")+"\ntransparency 1\n";
addResource("dp482_glassmat:2072",Buffer.from(glassMat,"ascii"));
function texture(name, paint, channels=3) {
  const side=32, bytes=Buffer.alloc(18+side*side*channels);
  bytes[2]=2;
  bytes.writeUInt16LE(side,12);
  bytes.writeUInt16LE(side,14);
  bytes[16]=channels*8;
  bytes[17]=channels===4?40:32;
  for(let y=0;y<side;y++) for(let x=0;x<side;x++){
    const [r,g,b,a]=paint(x,y), at=18+(x+y*side)*channels;
    bytes[at]=b;
    bytes[at+1]=g;
    bytes[at+2]=r;
    if(channels===4) bytes[at+3]=a;
  }
  addResource(name+":3",bytes);
}
texture("dp482_base",()=>[128,102,74]);
texture("dp482_normal",()=>[128,128,255]);
texture("dp482_spec",x=>[x<16?38:166,32,224]);
texture("dp482_rough",(x,y)=>[y<16?51:204,240,12]);
texture("dp482_emissive",(x,y)=>[x>=13&&x<=18&&y>=12&&y<=19?128:0,0,0]);
texture("dp482_orm",(x,y)=>[x<16?64:230,y<16?51:204,x<16?0:255]);
texture("dp482_glassbase",x=>[62,80,120,x<6||x>25?0:140],4);
const originalRoom=parseGff(base.get("sh_light:2023")).root;
const root=typedGff(originalRoom);
const props=root.fields["Placeable List"].value;
const template=props.find(row=>row.fields.Tag.value==="sh_light_bag");
const guide=props.find(row=>row.fields.Tag.value==="sh_light_sign");
assert(template && guide);
const guideText=originalRoom["Placeable List"]
  .find(row=>row.Tag==="sh_light_sign").Description.entries.find(entry=>entry.languageId===0).text;
guide.fields.Description=F(12,guideText+"\n\nMaterial test: the opaque and translucent panels are along the west side of the room. In Client Options > Enhancements > World visuals, compare Enhanced material shading on Off, Materials, and Local reflections. Wait for reflections to fill in. The nearby bloodstain is a stock decal control.");
const witnessProps=[];
function place(appearance,tag,label,x,y,z) {
 const fields={...template.fields,Tag:F(10,tag),LocName:F(12,label),Appearance:F(4,appearance),
     X:F(8,x),Y:F(8,y),Z:F(8,z),Useable:F(0,0),Static:F(0,1),Plot:F(0,1)};
 witnessProps.push({appearance,tag,x,y,z});
 props.push(gffRecord(fields,template.type));
}
place(opaque,"dp482_metal","Authored metal and roughness",14,25,0.12);
place(translucent,"dp482_blended","Authored emissive layer on translucent material",14,32,0.14);
place(146,"dp482_stock_dec","Stock bloodstain decal",12,27,0.16);
resources.set("sh_light:2023",writeGff("GIT ",root));
const written=writeMod([...resources].map(([key,data])=>[key.split(":")[0],Number(key.split(":")[1]),Buffer.from(data)]));
const check=parseErf(written).entries;
const changes=[...base].filter(([key,bytes])=>sha(check.get(key))!==sha(bytes)).map(([key])=>key);
assert.deepEqual(changes,["sh_light:2023"]);
assert.equal(check.size,base.size+Object.keys(sources).length);
await fs.mkdir(path.dirname(destination),{recursive:true});
await fs.writeFile(destination,written,{flag:"wx"});
const receipt={sourceSha256:sha(current),fixtureSha256:sha(written),originalResources:base.size,
 changed:changes,newResources:sources,room:"sh_light",tileset:"tds01",witnessProps,
 inheritedPlaceablesSha1:sha(existingTable,"sha1"),inheritedPlaceablesRows:opaque};
await fs.writeFile(destination+".material.json",JSON.stringify(receipt,null,2)+"\n",{flag:"wx"});
console.log(JSON.stringify({stock:receipt.sourceSha256,fixture:receipt.fixtureSha256,changed:changes,objects:receipt.witnessProps,newResources:Object.keys(sources).length}));