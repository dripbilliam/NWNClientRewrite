export const densePerfTravelArrivals = {
  dense_a: 'entry_a',
  dense_b: 'entry_b',
  dense_move_lab: 'dense_lab_in',
  live_load: 'live_load_in',
  sync_load: 'sync_load_in',
  cx_showcase: 'cx_showcase_in',
  sh_particle: 'sh_particle_in',
  sh_fxedge: 'sh_fxedge_in',
  sh_fxcourse: 'sh_fxcourse_in',
  sh_air: 'sh_air_in',
  sh_dust: 'sh_dust_in',
  sh_aa: 'sh_aa_in',
  sh_light: 'sh_light_in',
  sh_volum: 'sh_volum_in',
  sh_tex: 'sh_tex_in',
  sh_lava: 'sh_lava_in',
  sh_water: 'sh_water_in',
  sh_anim: 'sh_anim_in',
  sh_combat: 'sh_combat_in',
  sh_foot: 'sh_foot_in',
  sh_gore: 'sh_gore_in',
  sh_feedback: 'sh_feedback_in',
  sh_aim: 'sh_aim_in',
  sh_hub: 'sh_hub_in',
  sh_wing: 'sh_wing_in',
  sh_pack: 'sh_pack_in',
  sh_use: 'sh_use_in',
  sh_cam: 'sh_cam_in',
  sh_chat: 'sh_chat_in',
  sh_text: 'sh_text_in',
  sh_spell: 'sh_spell_in',
  sh_hud: 'sh_hud_in',
  sh_flash: 'sh_flash_in',
  sh_audio: 'sh_audio_in',
  sh_room: 'sh_room_in',
};

const destination = (label, area) => ({label, destination: densePerfTravelArrivals[area]});

export const densePerfTravelMenu = [
  destination('Dense Performance', 'dense_a'),
  {
    label: 'Performance & Loading',
    children: [
      destination('Dense Performance B', 'dense_b'),
      destination('Movement & Particle Lab', 'dense_move_lab'),
      destination('Live Load Test', 'live_load'),
      destination('NWSync Load Lab', 'sync_load'),
    ],
  },
  {
    label: 'Graphics',
    children: [
      {
        label: 'Particles & Atmosphere',
        children: [
          destination('Particle Obstacle Course', 'sh_fxcourse'),
          destination('Particle Edge Lab', 'sh_fxedge'),
          destination('Particles', 'sh_particle'),
          destination('Weather & Particle Showcase', 'cx_showcase'),
          destination('Woodland', 'sh_air'),
          destination('Torch Corridor', 'sh_dust'),
        ],
      },
      {
        label: 'Lighting & Terrain',
        children: [
          destination('Anti-aliasing', 'sh_aa'),
          destination('Light & Shadow', 'sh_light'),
          destination('Waterfall', 'sh_tex'),
          destination('Lava Bank', 'sh_lava'),
          destination('Shiny Water', 'sh_water'),
          destination('Shadowed Lighting Gallery', 'sh_volum'),
        ],
      },
    ],
  },
  {
    label: 'Animation & Combat',
    children: [
      {
        label: 'Animation',
        children: [
          destination('Animation Test Room', 'sh_anim'),
          destination('Foot Placement Course', 'sh_foot'),
        ],
      },
      destination('Target Selection Arena', 'sh_aim'),
      destination('Blood & Gore', 'sh_gore'),
      destination('Combat Feedback', 'sh_feedback'),
      destination('Combat Stress Room', 'sh_combat'),
    ],
  },
  {
    label: 'Interface & Controls',
    children: [
      destination('Settings Test Hub', 'sh_hub'),
      destination('Client Enhancement Gallery', 'sh_wing'),
      {
        label: 'Inventory & Actions',
        children: [
          destination('Inventory & Loot', 'sh_pack'),
          destination('Nearby Interaction & Drawers', 'sh_use'),
          destination('Spellbook, Quickcast & Buffs', 'sh_spell'),
        ],
      },
      {
        label: 'HUD & Communication',
        children: [
          destination('HUD Layout & Windows', 'sh_hud'),
          destination('Chat Tools & Channels', 'sh_chat'),
          destination('Overhead Captions', 'sh_text'),
        ],
      },
      {
        label: 'Camera & Accessibility',
        children: [
          destination('Camera & Screenshots', 'sh_cam'),
          destination('Highlights & Visual Accessibility', 'sh_flash'),
        ],
      },
    ],
  },
  {
    label: 'Audio',
    children: [
      destination('Outdoor Audio Garden', 'sh_audio'),
      destination('Stone Audio Room', 'sh_room'),
    ],
  },
];
