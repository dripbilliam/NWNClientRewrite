import assert from 'node:assert/strict';
import { parse2da } from '../src/area.js';
import { parseConversation } from '../src/conversation.js';
import { gffField as field, gffRecord, writeGff } from '../src/gff_writer.js';
import { decodeResourceText } from '../src/resource_archive.js';

const B = v => field(0,v), W = v => field(2,v), D = v => field(4,v), I = v => field(5,v);
const F = v => field(8,v), S = v => field(10,v), R = v => field(11,v), T = v => field(12,v), L = v => field(15,v);
const call = (name,...args) => ({call:name,args});
const object = tag => call('GetObjectByTag',tag,0);
const user = call('GetLastUsedBy');

// Short area keys leave room for the native 16-character script resrefs.
export const enhancementRooms = [
  {key:'sh_wing', name:'Client Enhancement Gallery', entry:'sh_wing_in',
    intro:'Choose an enhancement room. Each sign explains the matching Client Options > Enhancements controls. Enable the options you want to compare; the gallery never changes your preferences.'},
  {key:'sh_pack', name:'Inventory and Loot',
    intro:'Enhancements > Inventory: enable backpack search, scrolling pages and Take All. Use Add sample loot, then open the three supply chests. Take items, spread them across backpack pages, and search by name. Repeating Add sample loot adds another batch.'},
  {key:'sh_use', name:'Nearby Interaction and Drawers',
    intro:'Enhancements > Interaction: bind Interact and Cycle nearby targets, enable feedback and try the closely grouped switches and loot chest. Change the preferred target group and range. Under Context menus, enable drawer menus and customization; right-click a fixture or inventory item to pin, move and group actions.'},
  {key:'sh_aim', name:'Target Selection Arena',
    intro:'Enhancements > Target selection: bind cycle all, cycle hostile, clear and lock. Compare the three red-faction targets with the neutral observers. Enable the target frame and camera tracking, then walk around while locking a target. Held Tab still highlights the world. Reset clears your attacks and heals the targets.'},
  {key:'sh_cam', name:'Camera and Screenshot Course',
    intro:'Enhancements > Camera controls: compare profiles in Chase, Top-down and Driving around the staggered props. Enable detached screenshot camera and press Ctrl+Alt+F12 to frame the loaded scene without moving your character. WASD moves, Space/C changes height, Q/E rolls, and the wheel changes speed. Tab opens the framing controls. H hides the HUD by default, and Esc returns to your character.'},
  {key:'sh_chat', name:'Chat Tools and Channels',
    intro:'Enhancements > Chat: enable chat tabs and tools. Use Sample system lines, then search the history for amber, cobalt or violet. Try channel drafts and snippets. Speech samples are ordinary NPC talk. Pinned tells, player-name completion and tell notifications need a second player; NPCs cannot substitute for that player.'},
  {key:'sh_text', name:'Overhead Caption Crowd',
    intro:'Enhancements > Overhead text: enable customization, then use Speak together and Floating captions. Compare portraits, fading, Standard/Allow overlap/Declutter, speech stack limits and floating text styles. Repeat speech samples to exercise expiry. Click-to-tell requires a second verified player; the gallery NPCs only demonstrate captions.'},
  {key:'sh_spell', name:'Spellbook, Quickcast and Buffs',
    intro:'Bring a spellcasting character with ready spells. Enhancements > Spellbook enables search, memorization loadouts, Quickcast and target hints. Try self spells, the hostile target, friendly observer and empty ground. Loadouts still obey your class and server rules. The switches apply separate 30-second haste and strength buffs for the status display; rest here to recover normal spell uses.'},
  {key:'sh_hud', name:'HUD Layout and Window Studio',
    intro:'Open inventory, character sheet, spellbook and chat to compare window appearance. Under Enhancements > Quickbars and compass, try three quickbar banks, scale, spacing, locks and hover-to-bind. Edit dialogue and window presets under Window appearance; use Open sample dialogue to compare an actual conversation.'},
  {key:'sh_audio', name:'Outdoor Audio Garden',
    intro:'Enhancements > Audio: compare ambience volume, normalization and Headphones/Speakers panning while walking past the two sound markers. Use Voice cue to compare background ducking. Walk through the Stone Audio Room portal and back to compare crossfade Off/On and duration with different music and ambience. Sound options must be audible.'},
  {key:'sh_room', name:'Stone Audio Room', start:[24.5,23.5,0], sign:[26.5,21.5,0], reset:[29,22,0],
    intro:'Enhancements > Audio: compare indoor room reverb and wall muffling in Headphones or Speakers mode. Move around the stone corner and positional sound markers. Voice cue exercises background ducking. The Outdoor Audio Garden portal changes music and ambience for crossfade comparisons; the south gate returns to the gallery.'},
  {key:'sh_flash', name:'Highlights and Visual Accessibility',
    intro:'Enhancements > Visual accessibility: compare Glow and Outline while hovering the usable chest, switches, neutral observer and hostile target, or holding Tab. Set colors under Accessibility. Compare Reduce intense flashes using the single healing pulse and the small flame. The pulse only plays when requested.'},
].map((room,index) => ({...room, entry:room.entry ?? room.key+'_in', ...(index ? {hub:'sh_wing_in'} : {})}));

export async function populateEnhancementRooms({roomState, place, creature, gate, onUse, add, catalog, nwscript}) {
  const expected = new Map();
  const proof = {rooms:enhancementRooms.map(r=>r.key), scripts:[], referencedItems:[], audio:[], targets:[]};
  const constant = name => {
    const match = new RegExp('^int\\s+'+name+'\\s*=\\s*(\\d+)\\s*;', 'm').exec(decodeResourceText(nwscript));
    assert(match, name+' missing from installed API');
    return Number(match[1]);
  };
  const station = (room, name, label, x, y, body, receipt) => {
    onUse(name,body);
    place(roomState(room),'push',name,label,x,y,{use:name});
    expected.set(name,receipt);
  };
  const npc = (room,tag,label,x,y,hostile=false) => {
    creature(roomState(room),tag,label,x,y);
    const actor = roomState(room).git.fields['Creature List'].value.at(-1);
    actor.fields.FactionID = W(hostile ? 1 : 2);
    actor.fields.Plot = B(0);
    actor.fields.Description = T('Stationary gallery actor. Uses ordinary server targeting and presentation.');
    proof.targets.push({room,tag,hostile});
  };
  const container = (room,tag,label,x,y) => {
    place(roomState(room),'chest',tag,label,x,y);
    const prop = roomState(room).git.fields['Placeable List'].value.at(-1);
    Object.assign(prop.fields,{Static:B(0),Useable:B(1),HasInventory:B(1),Locked:B(0)});
  };
  const say = (tag,text) => code => code.assigned(object(tag),call('SpeakString',text,0));
  const supply = async (room,script,targets,x,y) => {
    const items = ['nw_wswls001','nw_wswss001','nw_it_mpotion001','nw_it_mring001','nw_it_mboots001','nw_cloth001'];
    for (const name of items) assert(catalog.hasResource(name,2025),name+' missing');
    proof.referencedItems = items;
    station(room,script,'Add sample loot',x,y,code => {
      for (const target of targets) for (const name of items)
        code.statement(call('SetIdentified',call('CreateItemOnObject',name,object(target),1,''),1));
    },targets.flatMap(target=>items.flatMap(name=>[['create',name,target,1,''],['identified',1]])));
  };

  for (const [index,room] of enhancementRooms.slice(1).entries())
    gate(roomState('sh_wing'),room.key+'_link',room.name,room.entry,7+(index%4)*12,19+Math.floor(index/4)*11);

  for (const [index,x] of [15,25,35].entries()) container('sh_pack','sh_loot_'+index,['Weapons','Accessories','Mixed supplies'][index],x,24);
  await supply('sh_pack','sh_pack_stock',['sh_loot_0','sh_loot_1','sh_loot_2'],17,15);

  container('sh_use','sh_use_loot','Nearby loot chest',28,22);
  await supply('sh_use','sh_use_stock',['sh_use_loot'],32,15);
  for (const [index,x] of [22,25,28].entries()) {
    const text = 'Interaction switch '+(index+1)+' reached the server.';
    station('sh_use','sh_use_'+index,'Nearby switch '+(index+1),x,19,code=>code.statement(call('SendMessageToPC',user,text)),[['chat','player',text]]);
  }

  for (const [index,x] of [16,25,34].entries()) npc('sh_aim','sh_foe_'+index,'Hostile target '+(index+1),x,28,true);
  for (const [index,x] of [19,31].entries()) npc('sh_aim','sh_friend_'+index,'Neutral observer '+(index+1),x,21);
  for (const [index,kind,x,y] of [[0,'wood',17,22],[1,'bench',33,26],[2,'fence',23,32],[3,'rack',30,34]])
    place(roomState('sh_cam'),kind,'sh_cam_prop_'+index,'Camera course prop '+(index+1),x,y,{bearing:index*0.4});
  for (const [index,x] of [15,25,35].entries()) {
    const text = 'Crosshair switch '+(index+1)+' reached the server.';
    station('sh_cam','sh_cam_'+index,'Crosshair switch '+(index+1),x,20,code=>code.statement(call('SendMessageToPC',user,text)),[['chat','player',text]]);
  }

  npc('sh_chat','sh_chat_host','Gallery storyteller',25,23);
  const lines = ['Amber: inventory and interaction samples.','Cobalt: camera and target samples.','Violet: chat and HUD samples.'];
  station('sh_chat','sh_chat_lines','Sample system lines',18,15,code=>{
    for (const text of lines) code.statement(call('SendMessageToPC',user,text));
  },lines.map(text=>['chat','player',text]));
  const speech = 'Welcome to the gallery. This is ordinary NPC speech for your chat tabs and bubbles.';
  station('sh_chat','sh_chat_say','Speech sample',25,15,say('sh_chat_host',speech),[['speech','sh_chat_host',speech,0]]);
  for (let index=0;index<5;index++) npc('sh_text','sh_voice_'+index,'Gallery speaker '+(index+1),23+index,24+(index%2));
  station('sh_text','sh_text_say','Speak together',18,15,code=>{
    for(let index=0;index<5;index++) say('sh_voice_'+index,'Speaker '+(index+1)+': compare overlapping captions.')(code);
  },Array.from({length:5},(_,i)=>['speech','sh_voice_'+i,'Speaker '+(i+1)+': compare overlapping captions.',0]));
  station('sh_text','sh_text_float','Floating captions',27,15,code=>{
    for(let index=0;index<5;index++) code.statement(call('FloatingTextStringOnCreature','Caption '+(index+1),object('sh_voice_'+index),0,1));
  },Array.from({length:5},(_,i)=>['floating','Caption '+(i+1),'sh_voice_'+i,0,1]));

  npc('sh_spell','sh_spell_foe','Hostile spell target',32,27,true);
  npc('sh_spell','sh_spell_ally','Friendly spell target',19,25);
  roomState('sh_spell').area.fields.NoRest = B(0);
  for (const [name,label,x,effect,args] of [
    ['sh_buff_haste','30-second haste',17,'EffectHaste',[]],
    ['sh_buff_str','30-second strength',27,'EffectAbilityIncrease',[constant('ABILITY_STRENGTH'),2]],
  ]) station('sh_spell',name,label,x,15,code=>code.statement(call('ApplyEffectToObject',1,call(effect,...args),user,{float:30})),
    [['apply',1,{kind:effect,args},'player',30]]);

  const link = index => gffRecord({Index:D(index),Active:R(''),IsChild:B(0),LinkComment:S('')});
  const node = (text,links,reply=false) => gffRecord({...(reply?{}:{Speaker:S('')}),Animation:D(0xffffffff),AnimLoop:B(0),
    Text:T(text),Script:R(''),Delay:D(0xffffffff),Comment:S('Authored enhancement gallery conversation'),Sound:R(''),Quest:S(''),
    [reply?'EntriesList':'RepliesList']:L(links)},reply?1:0);
  const dialogue = writeGff('DLG ',gffRecord({DelayEntry:D(0),DelayReply:D(0),NumWords:D(0),EndConversation:R(''),EndConverAbort:R(''),
    EntryList:L([node('Welcome, <FirstName>. Keep this conversation open while comparing dialogue font size, width, background and reply spacing in your window preset.',[link(0),link(1)]),
      node('This longer sample wraps across several lines. A readable preset should keep the speaker, body text and replies clear at your chosen scale.',[link(1)])]),
    ReplyList:L([node('Show the longer sample.',[link(1)],true),node('Close the sample.',[],true)]),StartingList:L([link(0)])}));
  assert.equal(parseConversation(dialogue).EntryList.length,2);
  add('sh_hud_dialog',2029,dialogue);
  npc('sh_hud','sh_hud_host','Window studio guide',25,25);
  station('sh_hud','sh_hud_talk','Open sample dialogue',22,15,code=>
    code.assigned(user,call('ActionStartConversation',object('sh_hud_host'),'sh_hud_dialog',1,0)),
    [['conversation','player','sh_hud_host','sh_hud_dialog',1,0]]);

  const music = parse2da(decodeResourceText(await catalog.getResource('ambientmusic',2017))).orderedRows;
  const ambience = parse2da(decodeResourceText(await catalog.getResource('ambientsound',2017))).orderedRows;
  const sound = 'sim_heal01';
  assert(catalog.hasResource(sound,4),sound+' missing');
  for (const [room,musicId,ambientId] of [['sh_audio',1,9],['sh_room',7,7]]) {
    for (const table of [music,ambience]) assert(table[table===music?musicId:ambientId]?.Resource !== '****');
    const areaProps = roomState(room).git.fields.AreaProperties.value.fields;
    Object.assign(areaProps,{MusicDay:I(musicId),MusicNight:I(musicId),MusicBattle:I(0),MusicDelay:I(0),
      AmbientSndDay:I(ambientId),AmbientSndNight:I(ambientId),AmbientSndDayVol:I(65),AmbientSndNitVol:I(65)});
    for (const [index,x] of [20,29].entries()) {
      const tag = room+'_ear_'+index;
      place(roomState(room),'sign',tag,'Positional sound '+(index+1),x,27);
      roomState(room).git.fields.SoundList.value.push(gffRecord({Tag:S(tag+'_snd'),LocName:T('Gallery positional healing sound'),
        TemplateResRef:R(''),XPosition:F(x),YPosition:F(27),ZPosition:F(1),Active:B(1),Positional:B(1),Looping:B(0),
        Continuous:B(1),Random:B(0),Volume:B(65),VolumeVrtn:B(0),Times:B(3),Hours:D(0xffffff),
        Interval:D(4000+index*2000),IntervalVrtn:D(0),PitchVariation:F(0),MinDistance:F(2),MaxDistance:F(20),
        RandomPosition:B(0),RandomRangeX:F(0),RandomRangeY:F(0),Sounds:L([gffRecord({Sound:R(sound)})])},6));
    }
    npc(room,room+'_voice','Audio guide',25,25);
    station(room,room+'_cue','Voice cue',18,15,code=>code.assigned(object(room+'_voice'),call('PlayVoiceChat',constant('VOICE_CHAT_HELLO'),object(room+'_voice'))),
      [['voice',room+'_voice',constant('VOICE_CHAT_HELLO'),room+'_voice']]);
    proof.audio.push({room,musicId,music:music[musicId].Resource,ambientId,ambience:ambience[ambientId].Resource,positionalSound:sound});
  }
  roomState('sh_room').area.fields.Flags = D(1); // Native ARE interior bit.
  gate(roomState('sh_audio'),'sh_audio_stone','Stone Audio Room','sh_room_in',38,34);
  gate(roomState('sh_room'),'sh_room_garden','Outdoor Audio Garden','sh_audio_in',38,34);

  container('sh_flash','sh_flash_loot','Highlightable loot chest',20,24);
  npc('sh_flash','sh_flash_ally','Neutral highlight target',28,25);
  npc('sh_flash','sh_flash_foe','Hostile highlight target',34,29,true);
  place(roomState('sh_flash'),'flame','sh_flash_flame','Small flame reference',14,27);
  const visual = constant('VFX_IMP_HEALING_S');
  const origin = call('Vector',{float:0},{float:0},{float:0});
  station('sh_flash','sh_flash_pulse','Single healing pulse',20,15,code=>code.statement(call('ApplyEffectToObject',0,
    call('EffectVisualEffect',visual,0,{float:1},origin,origin),user,{float:0})),
    [['apply',0,{kind:'visual',args:[visual,0,1,[0,0,0],[0,0,0]]},'player',0]]);
  proof.scripts = [...expected.keys()];
  return {expected,proof};
}
