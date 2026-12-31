// Direct calls from the client scene thread to the in-process Alloy host.
// Pinned Windows x64 Godot 4.7.2 and .NET 10. No CLR work at extension load.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <hostfxr.h>
#include <coreclr_delegates.h>
#include <gdextension_interface.h>
#include <array>
#include <cfloat>
#include <cmath>
#include <climits>
#include <cstdint>
#include <cstring>
#include <filesystem>
#include <list>
#include <memory>
#include <optional>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

extern "C" IMAGE_DOS_HEADER __ImageBase;

namespace {
namespace fs = std::filesystem;

using ReadFn = int (*)(const char*, int, const uint8_t**);
using SpellTarget = int (*)(int64_t, uint32_t, int*, int*, float*, char*, int);
using SpellWindowKey = int (*)(int64_t, const char*);
using SpellWindowName = int (*)(int64_t, int, char*, int);
#ifdef NWNANALOG_STANDALONE
using WindowKeyDown = int (*)(int64_t, int);
#endif
using InteractKeymap = int (*)(int64_t, int32_t*, int);
using InteractCell = int (*)(int64_t, const char*, const char*, int32_t*);
using InteractThing = int (*)(void*, uint32_t, int, const float*, const float*, int, const int64_t*, const uint32_t*, int);
using InteractQueue = int (*)(void*, int, int, uint32_t);
using InteractArea = int (*)(int64_t, float*, uint32_t*, void*, InteractThing, InteractQueue);
using InteractCancel = int (*)(int64_t, int, int);
using InteractAct = int (*)(int64_t, uint32_t);
using InteractWalk = int (*)(int64_t, uint32_t, float*);
using InteractSound = int (*)(int64_t, const char*);
struct MouseObject { uint32_t id; int kind, visible, highlightable; float pos[3]; };
static_assert(sizeof(MouseObject) == 28);
using MouseArea = int (*)(int64_t, MouseObject* (*)(int));
using MouseActor = int (*)(int64_t, uint8_t*, uint32_t*);
struct TabObject {
 uint32_t id;
 int32_t kind, visible, highlightable;
 float pos[3];
 int32_t ai_flags, attitude, combat;
 float color[3];
 int64_t native_lifetime, known_lifetime;
};
static_assert(sizeof(TabObject) == 72);
#ifdef NWNANALOG_STANDALONE
using TabBorrow = TabObject* (*)(int, int, uint32_t**);
using TabAttack = int (*)(int64_t, uint32_t, int64_t, int64_t);
struct TabButton { uint32_t target; uint16_t type, group; int64_t serial; };
static_assert(sizeof(TabButton) == 16 && offsetof(TabButton, serial) == 8);
using TabLabel = void (*)(void*, int, const uint8_t*, size_t);
using TabQueue = int (*)(int64_t, TabButton*, int, void*, TabLabel);
using TabCancel = int (*)(int64_t, int, int, uint32_t, int64_t);
#else
using TabBorrow = TabObject* (*)(int);
#endif
using TabArea = int (*)(int64_t, uint32_t, TabBorrow, float*);
using ChatCreature = int (*)(void*, uint32_t, int, const char*, const float*);
using ChatArea = int (*)(int64_t, uint32_t*, float*, void*, ChatCreature);
using ChatLabel = int (*)(int64_t, uint32_t, char*, int);
using NuiLookRow = int (*)(int64_t, int, char*, int, int*, int*, int*, char*, uint32_t*);
using NuiHand = int (*)(int64_t, const uint32_t*, int, uint32_t, int, char*, int, float*, int*);
struct NuiWorldItemInput {
 int64_t owner_native, owner_known, item_native, item_known;
 uint32_t owner, slot;
 int32_t base_item, gender, model_count, color_count;
 uint16_t models[19];
 uint8_t colors[6];
};
static_assert(sizeof(NuiWorldItemInput) == 104);
using NuiWorldItem = int (*)(int64_t, uint32_t, NuiWorldItemInput*, char*, int, int*, int*);
using NuiLookIcon = int (*)(int64_t, int, int, int, const uint16_t*, const uint8_t*, const uint8_t*,
                            int*, int*, int*, char*, int, int32_t*, int, int*, uint32_t, int*);
using NuiLookWorld = int (*)(int64_t, int, const uint16_t*, const uint8_t*, int, char*, int, int32_t*, int, int*);
using NuiAppearance = int (*)(int64_t, int, const char*, char*, int);
using NuiAppearanceResource = int (*)(int64_t, int, int, char*, int);
using NuiCreatureCount = int (*)(int64_t, uint32_t);
using NuiMaterialParams = int (*)(int64_t, uint32_t, int, uint8_t*, int);
using NuiEffectRows = int (*)(int64_t);
// The model names and declared lerps are borrowed only during emit().
struct NuiEffectSourceInput {
 int32_t id;
 uint16_t row;
 uint8_t shown, lasting;
 uint32_t source;
 int32_t count, first_scope, declared_size;
 const char* node;
 const uint8_t* declared;
 const char* model;
 const char* clip;
 const char* anchor;
 const char* head;
 float speed, forward, up;
 int32_t attached;
};
static_assert(sizeof(NuiEffectSourceInput) == 88);
using NuiEffectEmit = int (*)(void*, const NuiEffectSourceInput*);
using NuiEffectSources = int (*)(int64_t, uint32_t, void*, NuiEffectEmit);
using NuiEffectCurves = void* (*)(int64_t, int);
using NuiCurveSample = int (*)(void*, int, float*);
using NuiCurveRelease = int (*)(void*);
using NuiEffectAudio = int (*)(int64_t, uint16_t, float, float, float, void**);
using NuiAudioMove = int (*)(void*, float, float, float);
using NuiAudioRelease = int (*)(void*);
using NuiPulseAdvance = int (*)(void*, float, float*, int);
using NuiPulsePublished = int (*)(void*);
using NuiModelPhase = int (*)(int64_t, int, float, void**);
using NuiModelStep = int (*)(void*, float);
struct NuiProgramInput {
 char *model, *clip, *anchor, *head;
 const int32_t* prior;
 uint8_t* attached;
 int count, scope;
 float speed, forward, up;
 uint8_t highlight, freeze;
};
static_assert(sizeof(NuiProgramInput) == 72);
using NuiEffect = int (*)(int64_t, int, uint16_t, uint8_t, int, char*, char*, char*, char*, int, int*, float*, int*, float*, int*, void**, NuiProgramInput*);
using NuiArmor = int (*)(int64_t, const uint32_t*, int, const uint16_t*, const uint8_t*, const uint8_t*, int, const uint16_t*, void**);
using NuiCreaturePiece = int (*)(int64_t, const uint32_t*, const void*, int, char*, char*, float*, int*, char*, int*, char*,
                                 int*, int*, char*, int, int32_t*, int*, int*, int*, int*, int*);
using InventorySink = void (*)(void*, const char*, uint32_t, uint32_t, int, int, uint32_t, const char*, const char*, int, uint32_t, int, double, double, double, uint32_t, int, int64_t, int);
using SelfAction = int (*)(int64_t, uint32_t, const char*, int64_t, int, int, int, int, int, int);
using ItemSlot = int (*)(void*, int, const char*, const char*, const char*, int, const char*, int64_t, int, int, int, int, int, int);
using ItemSlots = int (*)(int64_t, int, void*, ItemSlot);
#ifdef NWNANALOG_STANDALONE
using MenuStore = int (*)(int64_t, int32_t*, int);
#endif
using KindFn = int (*)(const char*, int);
struct TextureFile {
 int kind;
 uint32_t table;
 int64_t offset;
 int stored, plain, compressed, res_type;
 int manifest_bytes, directory_bytes;
};
static_assert(sizeof(TextureFile) == 40);
using NameSink = int (*)(void*, const char*, int);
using NamesFn = int (*)(int, void*, NameSink);
using TextureFileFn = int (*)(const char*, int, TextureFile*, char*, int);
using CompleteRead = void (*)(void*, const uint8_t*, int, const char*);
using LocateFn = int64_t (*)(const char*, int, void*, CompleteRead);
// A null name delivers a pose contact to the dedicated footfall callback.
using ActorEventFn = int (*)(int64_t, int64_t, int64_t, int, const char*);
using StepSoundFn = int (*)(void*, int64_t, int, int, const char*, int);
#ifdef NWNANALOG_STANDALONE
using StepSurfaceFn = int (*)(void*, int64_t, float, float, int*);
using StepRowFn = int (*)(void*, int64_t, int, char*, int);
#endif
using RunFn = int (*)(void*, const char*, int, float, float, float, float);
struct Client {
 int (*start_window)(int64_t, int);
 int (*device_open)(int64_t, const uint8_t*, int, const char*);
 int (*device_receive)(int64_t, const uint8_t*, int);
 int (*device_event)(int64_t, void*, void (*)(void*, const char*, int, const char*));
 int (*device_close)(int64_t);
 int (*nui_receive)(int64_t, const uint8_t*, int);
 int (*nui_event)(int64_t, void*, void (*)(void*, const char*));
 int (*nui_pointer)(int64_t, int, int, int, int, int, int*);
 int (*nui_update)(int64_t, int);
 int (*nui_debug)(int64_t, int, int*);
 int (*nui_window_pointer)(int64_t, int, int, int);
 int (*nui_cursor)(int64_t, int, int, int, int, int*);
 int (*nui_escape)(int64_t, int, int, int, int, int*);
 int (*nui_editing)(int64_t, int*);
 int (*nui_menu_key)(int64_t, int, int, int*);
 int (*nui_key)(int64_t, int, int, int, int, int*);
 int (*config_open)(int, int, int64_t, const char*);
 int (*debug_sync)(int, const char*);
 int (*director_input)(int, const char*);
 int (*director_trial)(int, int64_t, double, double, double, double);
 int (*debug_event)(int, void*, void (*)(void*, const char*));
 int (*debug_close)(int);
 int (*debug_pointer)(int, int, int, int, int, int, int*);
 int (*debug_key)(int, int, int, int, const char*, int*);
 int (*config_sync)(int, const char*);
 int (*config_event)(int, void*, void (*)(void*, const char*));
 int (*config_close)(int);
 int (*config_pointer)(int, int, int, int, int, int, int*);
 int (*config_key)(int, int, int, int, int, int*);
 int (*config_flags)(int, int*);
 int (*config_bounds)(int, const char*, float*);
 int (*check_server_nui)(const char*, const char*, const char*, const char*, int64_t,
                         int (*)(int64_t, const char*), int (*)(int64_t, int, char*, int));
 int (*start_offscreen_check)(int);
 int (*primary_model)(const char*, const uint8_t*, int, char*, int);
 int (*cursor_pixels)(const uint8_t*, int, uint8_t*, int, int*, int*);
#ifdef NWNANALOG_STANDALONE
 int (*cursor_window)(int64_t, int (*)(int64_t, int));
 int (*cursor_software)(int64_t, int);
#endif
 int (*check_tile_pixels)();
 int (*check_party_panel)(int, int, int, int, int, int, int, int, const char*, const char*, double,
                           const int*, int, const char* const*, int);
 int (*check_tile_motion)();
 int (*check_prop_animation)(const char*, double);
 int (*check_door_owner)(int, int64_t, const char*);
 int (*area_loaded)(int);
 int (*check_bake_inputs)(int);
 int (*check_caster_world)(int, int);
 int (*check_admission)(int64_t, int);
 int (*check_creature)(int64_t, int, int);
 int (*check_equipment)(int64_t, int);
 int (*check_outfit)(int64_t, const char*, const char*, double, double);
 int (*check_playback)(int64_t, const char*, double, double, double, double);
 int (*check_pose)(int64_t, const char*, double, double, double, double, double, double, double);
 int (*loading_update)(int, int, const char*, const char*, const char*, const char*, double, int, int, int);
 int (*loading_draw)(int, int, int, int, double, double);
 int (*loading_art_ready)(int, int, int*);
 int (*loading_cover_owner)(int, int, int, int*);
 int (*loading_cover_key)(int, int, int, int, int, int, int, int*);
 int (*loading_cover_button)(int, int, int, int, int, int, int*);
 int (*loading_pick)(int, int, int, int, int*);
 int (*loading_close)(int, int);
 int (*startup_draw)(int, int, double, double, const char*, int, int);
 int (*startup_close)();
 int (*movie_draw)(int, int, double, double, int, int, int, int, const uint8_t*, int);
 int (*movie_close)();
 int (*pre_main_open)(int, ReadFn, KindFn, LocateFn, TextureFileFn, NamesFn, int);
 int (*pre_main_select)(int, int, int);
 int (*pre_keys_open)(int, int);
 int (*pre_video_open)(int, int);
 int (*pre_main_close)(int);
 int (*panel_surface)(int,int);
 int (*pre_main_keys)(int, int64_t, const int32_t*, int, SpellWindowKey, SpellWindowName,
#ifdef NWNANALOG_STANDALONE
                      WindowKeyDown,
#endif
                      int (*)(int64_t, const char*), int (*)(int64_t, char*, int));
 int (*pre_main_key)(int, int, int, int, int, int, const char*, int*);
 int (*pre_main_draw)(int, int, int, double, double, int, int, int, int, int, int, int, double, const char*);
 int (*pre_main_ref)(int, int, int*);
 int (*pre_main_label)(int, int, const char*);
 int (*pre_main_place)(int, int, int, int, int, int);
 int (*pre_main_bounds)(int, int, float*);
 int (*pre_main_pick)(int, int, int, int*);
 int (*pre_browser_open)(int, int, int);
 decltype(pre_main_ref) pre_browser_ref;
 decltype(pre_main_label) pre_browser_label;
 int (*pre_resource_progress)(int, int, int);
 int (*pre_browser_place)(int, int, int, int, int, int, int, int);
 decltype(pre_main_bounds) pre_browser_bounds;
 decltype(pre_main_pick) pre_browser_pick;
 int (*pre_browser_input)(int, const char*, const char*, int, int, void*, void (*)(void*, const char*));
 int (*pre_browser_pointer)(int, int, int, const char*);
 int (*pre_browser_text)(int, int, char*, int, int*);
 decltype(pre_main_close) pre_browser_close;
 int (*open_area)(int, int, int, double, int, ReadFn, KindFn, LocateFn, TextureFileFn, NamesFn);
 int (*reload_models)(int, const char* const*, int, const char* const*, int, const char* const*, int);
#ifdef NWNANALOG_TEXTURE_CHECK
 int (*check_catalog)(ReadFn, KindFn, LocateFn, TextureFileFn, NamesFn, int64_t, ItemSlots, MenuStore, SelfAction, void*, InventorySink);
#else
 int (*check_catalog)(ReadFn, KindFn, LocateFn, TextureFileFn, NamesFn);
#ifdef NWNANALOG_STANDALONE
 int (*compile_catalog)(ReadFn, KindFn, LocateFn, TextureFileFn, NamesFn, int*);
#endif
#endif
 int (*grass_options)(int, int, double, double, double, double, int);
 int (*grass_material)(int, int, const char*, double, double, double, double, double,
                       double, double, double, double, double, double, double);
 int (*area_light_turn)(const float*, const float*, double, float*);
#ifdef NWNANALOG_STANDALONE
 int (*weather_models)(int, const char**, int);
 int (*storm_audio)(int, uint64_t, int (*)(uint64_t, int, int));
 int (*ui_audio)(int, uint64_t, int (*)(uint64_t, int, const char*, int, const int16_t*, int, int));
 int (*area_day_night)(int, const int*, int, const float*, const float*, const float*, double, double, double, float*);
 int (*area_fog_range)(int, double, double, double, double);
#else
 int (*area_palette)(const int*, int, double, double, float*);
 int (*area_lights)(int, int, int, int, double, double, double, double, double, double,
                    double, double, double, double, double, double);
 int (*area_fog)(int, double, double, double, double, double, double, double, double);
#endif
 int (*tileset_environment)(int, const char*);
 int (*weather_tileset)(int, const char*);
 int (*weather_placed)(int);
 int (*area_weather)(int, int, double, int*);
 int (*check_environment_frame)(int);
 int (*check_cover_open)(int, double, double, double);
 int (*check_keyhole_frame)(int, int);
 int (*area_sky)(int, int, int, const char*, const char*, const char*, const char*);
 int (*shiny_water)(int, int);
 int (*particle_options)(int, int, int);
 int (*sky_alpha)(int, double, int);
 int (*check_scene_sky)(int, int, int, const char*, const char*, const char*, const char*);
 int (*tile_time)(int, int, int, int, double, double);
 int (*place_border)(int, const char*, int, int, int, int, int);
 int (*check_borders)(int, int, int);
 int (*set_fogged_by_war)(int, int, int);
 int (*check_exploration)(int, int, int, int);
 int (*check_tile_fade)(int, int, int, int, int, int);
 int (*set_tile_flames)(int, int, int, int);
 int (*check_tile_flames)(int, int, int, int);
 int (*place_tile)(int, int, const char*, int, int, double, double, double, double, double, double, const char*, int, int, int);
 int (*set_tile_lights)(int, int, double, double, double, double, double, double);
 int (*light)(int, int64_t, int, double, double, double, double, double, double);
 int (*unlight)(int, int64_t);
 int (*view_light)(int, int64_t, int, int, const char*, const char*, double, const char*, const char*, double, double, int,
                   void*, int(*)(void*, int, uint8_t*, void**), NuiCurveSample, NuiCurveRelease);
 int (*remove_view_light)(int, int);
 int (*focus_lighting)(int, int64_t, int, float*);
 int (*blind_lights)(int, int);
 int (*check_blind_lights)(int, int, int);
 int (*place)(int, int64_t, const char*, int);
 int (*action_marker)(int, int64_t, const char*, int64_t, double, double, double);
 int (*place_static)(int, int64_t, const char*, double, double, double, double, double, double, double);
 int (*check_static_scenery)(int, int64_t, const char*, double, double, double, double, double, double, double);
 int (*check_static_count)(int, int, int);
 int (*check_static_cell)(int);
 int (*placeable_point)(int, int64_t, double, float*);
 int (*placement_visual)(int, int64_t, int, const uint8_t*, void*, int(*)(void*,int,float*), int(*)(void*));
 int (*pose)(int, int64_t, double, double, double, double, double, double, double, double);
 int (*remove)(int, int64_t);
 int (*trigger_create)(int, int64_t, const float*, int, const int32_t*, int);
 int (*trigger_remove)(int, int64_t);
 int (*trigger_highlight)(int, int64_t, int, double, int);
 int (*trigger_bounds)(int, int64_t, float*);
 int (*trigger_walk_point)(int, uint32_t, uint32_t, const float*, const float*, const float*, int, int, int, float*);
 int (*nameplate_hook)(int, int64_t, int, float*);
 int (*trigger_params)(int, int64_t, double, double, double, double);
 int (*actor)(int, int64_t);
 int (*item)(int, int64_t);
 int (*piece)(int, int64_t, const char*, const char*, double, int, const char*, int, const char*, int, int);
 int (*item_palette)(int, int64_t, const char*);
 int (*dye_rows)(int, int64_t, const int*, int);
 int (*actor_pose)(int, int64_t, double, double, double, double, double, double);
 int (*replace_actor_texture)(int, int64_t, int, const char*);
 int (*restore_actor_texture)(int, int64_t, int, const char*, int);
 int (*check_program_texture)(int, int64_t, const char*);
 int (*programmed_actor_part)(int, int64_t, const char*, double, double, double);
 int (*actor_motion)(int, int64_t, int, int, double, double, int, int, int, double, double, int, double, double, int);
 int (*begin_look_at)(int, int64_t, int64_t, const char*, const char*, double, double, double);
 int (*end_look_at)(int, int64_t);
 int (*remove_actor)(int, int64_t);
 int (*seed_actor_run)(int, int64_t, int, int, const char*, double, int, double, double, double);
 int (*seal_actor)(int, int64_t);
 int (*cx_free_window)(int, uint32_t, const int*, int, const float*, double, int*, float*);
 int (*cx_drive_begin)(int, uint32_t, const int*, int, int*, float*);
 int (*cx_drive_end)(int, uint32_t, uint32_t, int, int*);
#ifdef NWNANALOG_STANDALONE
 int (*cx_drive_permitted)(int, int, int, int*);
 int (*cx_drive_wire)(const float*, int*, float*);
 int (*release_world_follow)(int, uint32_t, int64_t, int64_t);
 int (*advance_world_follow)(int, double, int64_t, int, const float*, uint32_t, const float*, const int*, int, const float*, int, double, int64_t, int64_t, int*, float*);
#else
 int (*advance_world_follow)(int, double, int64_t, int, const float*, uint32_t, const float*, const int*, int, const float*, int, double, int*, float*);
#endif
 int (*advance_world_scene)(int, double, int64_t, int, double, double, double);
#ifdef NWNANALOG_STANDALONE
 int (*actor_footstep)(int, int64_t, int, int, int, int, int, int, StepSurfaceFn, StepRowFn, StepSoundFn, void*);
#else
 int (*actor_footstep)(int, int64_t, int, int, int, int, int, int, StepSoundFn, void*);
#endif
 int (*bind_actor_events)(int, int64_t, int64_t, ActorEventFn);
 int (*unbind_actor_events)(int, int64_t, int64_t);
 int (*actor_runs)(int, int64_t, int, RunFn, void*);
 int (*actor_part_pose)(int, int64_t, int, const char*, float*);
 int (*effect_model)(int, int, const char*);
 int (*effect_prefetch)(int, const char*);
 int (*check_effect_pixels)(int, int);
 int (*effect_curves)(int, int, const uint8_t*, void*, int(*)(void*,int,float*), int(*)(void*));
 int (*effect_pose)(int, int, double, double, double, double, double, double, double, double,
                    int, int64_t, int, int, const char*, int);
 int (*effect_reference)(int, int, int64_t, int, int, const char*);
 int (*effect_play)(int, int, const char*, double, int, double);
 int (*effect_info)(int, int, const char*, float*);
 int (*effect_part)(int, int, const char*, int, float*);
 int (*effect_set_part)(int, int, const char*, double, double, double, double, double, double, double, int);
 int (*effect_colour)(int, int, int, double, double, double);
 int (*equipment_colour)(int, int64_t, int, double, double, double);
 int (*effect_advance)(int, int, double);
 int (*effect_fades)(int, int*);
 int (*effect_reset_textures)(int, const char*);
 int (*get_animation)(int, int64_t, int, const char*, float*);
 int (*load_add_in_animations)(int, int64_t, int, const char*);
 int (*remove_add_in_animations)(int, int64_t, int);
 int (*check_add_in)(int, int64_t, int, const char*, const char*, int);
 int (*check_chunk_retirement)(int, int64_t, int);
 int (*play_animation)(int, int64_t, int, const char*, double, int, double, int);
 int (*actor_wind)(int, int64_t, int);
 int (*area_wind)(int, double, double, double, double, double);
 int (*check_highlight_style)(int, int);
 int (*highlight)(int, int64_t, int, const float*, const int32_t*, const int32_t*, int*);
 int (*target)(int, int, int, int, int, int, double, double, double, double, double, double, double, double, double, double);
 int (*camera)(int, double, double, double, double, double, double, double, double, int);
 int (*keyhole_inputs)(int, int, int, int, int, double, double, double);
 int (*check_camera_cut)(int, int);
 int (*map_to_screen)(int, float*, int, int, int, float*);
 int (*pick_segment)(int, int, int, int, int, float*);
 int (*cast_ground)(int, int64_t, float*, float*, float*);
 int (*cast_sight)(int, float*, float*, uint32_t*, int, float*, int64_t*);
 int (*pick_world)(int, int64_t, float*, float*, uint32_t*, int, float*, int64_t*);
 int (*party_panel)(int, int64_t, int, int, int, int, const char*, const char*, double);
 int (*desktop_notices)(int, int64_t, int, int, const char*, const char*, const char*);
 int (*hud_compass)(int, int64_t, int, int, const char*);
 int (*hud_text_inputs)(const int32_t*, int, const int32_t*, int, int, int, int64_t,
                        int (*)(int64_t, const char*), int (*)(int64_t, int, char*, int));
 int (*note_panel)(int, int, int, const char*);
 int (*note_control)(int, int, int, const char*, const char*, double, double, double, double, double, const char*, const char*, double, double, double, double, double, double);
 int (*note_view)(int, int, int, int, int, int, int, const char*);
 int (*note_clip)(int, int, int, const char*, const char*);
 int (*note_bounds)(int, int, int, const char*, float*);
 int (*note_hit)(int, int, int, int, int, char*, int);
 int (*note_input)(int, int, int, const char*, const char*, int, int, void*, void (*)(void*, const char*));
 int (*note_pointer)(int, int, int, int, int, const char*);
 int (*note_text)(int, int, int, int, char*, int, int*);
 int (*note_metrics)(int, int, int, float*);
 int (*note_scroll_span)(int, int, int, double, float*);
 int (*note_scroll)(int, int, int, double, double, const char*, const char*);
 int (*note_close)(int, int, int);
 int (*cx_spell_begin)(int, int64_t, uint32_t, const char*, const int32_t*, int, SpellTarget,
#ifdef NWNANALOG_STANDALONE
                       WindowKeyDown,
#endif
                       SpellWindowKey, SpellWindowName);
 int (*cx_spell_table)(int, int64_t, const char**, int, const int32_t*, int, const int32_t*, int, const int32_t*, int
#ifdef NWNANALOG_STANDALONE
                       , int
#endif
                       );
 int (*cx_spell_player)(int, int64_t, const int32_t*, int, const int32_t*, int, int);
 int (*cx_spell_class)(int, int64_t, int, const char*, const int32_t*, int, const int32_t*, int, const int32_t*, int, const int32_t*, int, const int32_t*, int);
 int (*cx_spell_state)(int, int64_t, uint32_t, const float*, const int32_t*, int);
 int (*cx_spell_key)(int, int64_t, int, const char*, const char*, int*);
 int (*cx_spell_window)(int, int64_t, int, int, int, int*);
 int (*cx_spell_event)(int, int64_t, void*, void (*)(void*, const char*, uint32_t, uint32_t, int, int, int, int, int, float*, const char*));
#ifdef NWNANALOG_STANDALONE
 int (*cx_spell_key_held)(int, int64_t, int);
#endif
 int (*cx_spell_end)(int, int64_t);
 int (*cx_interact_begin)(int, int64_t, uint32_t, const int32_t*, int, SpellWindowKey, SpellWindowName,
                          SpellWindowName, InteractKeymap, InteractCell, InteractArea, InteractCancel, InteractAct,
                          InteractWalk, InteractSound, MouseArea, MouseActor,
#ifdef NWNANALOG_STANDALONE
                          TabArea, InteractAct, TabAttack, TabQueue, TabCancel);
#else
                          TabArea, InteractAct);
#endif
#ifdef NWNANALOG_STANDALONE
 int (*cx_tab_key)(int, int64_t, const int*, int, int, uint32_t, int, int, const int*, int, int*, int64_t*);
 int (*cx_tab_click)(int, int64_t, uint32_t, int64_t, int64_t, int, int, int*);
#else
 int (*cx_tab_key)(int, int64_t, const int*, int, int*, int64_t*);
 int (*cx_tab_click)(int, int64_t, uint32_t, int*);
#endif
 int (*cx_tab_state)(int, int64_t, int64_t*, int, float*);
 int (*cx_interact_key)(int, int64_t, int, int, int, int, int, int, int, int*);
 int (*cx_mouse_request)(int, int64_t, const uint8_t*, int);
#ifdef NWNANALOG_STANDALONE
 int (*cx_mouse_dialog_camera)(int, int64_t, int, int*);
 int (*cx_mouse_activate)(int, int64_t, int, uint32_t, int, int, const int*, int, int64_t*);
#else
 int (*cx_mouse_activate)(int, int64_t, int, uint32_t, const int*, int, int64_t*);
#endif
 int (*cx_mouse_window)(int, int64_t, const int*, int, int*, float*);
 int (*cx_mouse_walk)(int, int64_t, int*);
 int (*cx_mouse_hide)(int, int64_t, uint32_t, int*);
 int (*cx_interact_up)(int);
 int (*cx_dialog_entry)(int, int64_t, int, uint32_t, uint32_t, const char*, const char*, const char*);
 int (*cx_dialog_replies)(int, int64_t, int, uint32_t, int, int, const uint32_t*, const char**, int);
 int (*cx_dialog_reject)(int, int64_t, int, uint32_t);
 int (*cx_dialog_hit)(int, int64_t, int, int, int, int*);
 int (*cx_dialog_event)(int, int64_t, int64_t*);
 int (*cx_dialog_close)(int, int64_t);
 int (*cx_interact_end)(int, int64_t);
 int (*cx_interact_close)(int64_t);
 int (*cx_plates_frame)(int, uint32_t, int64_t, int, int, int, void*, void (*)(void*, uint32_t), float*);
#ifdef NWNANALOG_STANDALONE
 int (*cx_plate_bands)(int, const char* const*, int, int);
 int (*cx_plate_language)(int, int, const uint8_t*, int);
 int (*cx_plate_override)(int, uint32_t, const uint8_t*, int);
#else
 int (*cx_plate_word)(int, int, const char*);
#endif
 int (*cx_plate_object)(int, uint32_t, int64_t, int64_t, int, const float*, int, int, const float*, int, int, int, int,
                        const char*, const char*, const char*, const char*, const char*, const char*, int);
#ifdef NWNANALOG_STANDALONE
 int (*cx_plate_hilite)(int, int);
#endif
 int (*cx_plate_line)(int, uint32_t, int64_t, int64_t, int, const uint8_t*, int, double, double, int64_t);
 int (*cx_combat_text)(int, uint32_t, int64_t, int64_t, const uint8_t*, int, const char*, const float*);
 int (*cx_plate_note)(int, uint32_t, int64_t, int64_t);
 int (*cx_plate_withdraw)(int, uint32_t, int64_t, int64_t);
 int (*cx_plate_speakers)(int, void*, void (*)(void*, uint32_t));
 int (*cx_chat_begin)(int, int64_t, const int32_t*, int, ChatLabel, ChatArea, ChatLabel, NuiLookRow, NuiLookIcon, NuiLookWorld, NuiAppearance, NuiAppearanceResource, NuiCreatureCount, ChatLabel, NuiCreaturePiece, NuiHand, NuiWorldItem, NuiArmor, void (*)(void*), NuiMaterialParams, NuiEffectRows, NuiEffect, NuiEffectSources, NuiEffectCurves, NuiCurveSample, NuiCurveRelease, NuiEffectAudio, NuiAudioMove, NuiAudioRelease, NuiPulseAdvance, NuiPulsePublished, NuiModelPhase, NuiModelStep);
 int (*cx_chat_state)(int, int64_t, int, int, int, int, int);
 int (*cx_voice_page)(int, int64_t, int64_t, int, const int32_t*, const char**);
 int (*cx_chat_roster)(int, int64_t, uint32_t, const int32_t*, const char**, const char**, const int32_t*, const int32_t*, int);
 int (*cx_chat_speaker_line)(int, int64_t, uint32_t, int, uint32_t, const char*, const uint8_t*, int, const char*);
 int (*cx_chat_key)(int, int64_t, int, int, int, int, int, int, int, int, const char*, const char*, int*);
#ifdef NWNANALOG_STANDALONE
 int (*cx_chat_pointer)(int, int64_t, int, int, int, int, int, int, int, int64_t, int*);
#else
 int (*cx_chat_pointer)(int, int64_t, int, int, int, int, int, int, int, int*);
#endif
 int (*cx_options_press_lost)(int);
 int (*cx_options_pointer)(int, int, int, int, int, int, int, int, int*);
 int (*pre_main_pointer)(int, int, int, int, int, int, int, int, int, const char*, int*);
 decltype(cx_options_press_lost) pre_main_press_lost;
 int (*cx_chat_bounds)(int, int64_t, float*);
 int (*cx_chat_hit)(int, int64_t, int, int, int*);
 int (*cx_chat_tell)(int, int64_t, const char*, int);
 int (*cx_chat_event)(int, int64_t, void*, void (*)(void*, const char*, int, int64_t, const char*, const char*));
 int (*cx_chat_close)(int64_t);
 int (*cx_inv_begin)(int, uint32_t, int64_t, const int32_t*, int, const char**, int, uint32_t, int, int);
 int (*cx_inv_end)(int, uint32_t, int64_t);
 int (*cx_menu_open)(int, uint32_t, int64_t, uint32_t, int64_t, int, int, const char*, const char*, int, int, int, ItemSlots,
#ifdef NWNANALOG_STANDALONE
                     MenuStore,
#endif
                     SelfAction);
 int (*cx_menu_event)(int, uint32_t, int64_t, int64_t, int*);
 int (*cx_menu_close)(int, uint32_t, int64_t, int64_t);
 int (*cx_menu_hit)(int, uint32_t, int64_t, int64_t, int, int, int*);
 int (*cx_inv_possess)(int, uint32_t, int64_t);
 int (*cx_inv_show)(int, uint32_t, int64_t, int, int);
 int (*cx_inv_stats)(int, uint32_t, int64_t, int, int, const char*, const char*);
 int (*cx_inv_icon)(int, uint32_t, int64_t, uint32_t, int, int, int, int, const char**, int, const int32_t*, int);
 int (*cx_inv_item)(int, uint32_t, int64_t, uint32_t, uint32_t, int, int, int, int, int, int, int, int, uint32_t, int, int, const int32_t*, int, const char*,
                    int, const int32_t*, int, const int32_t*, int);
 int (*cx_inv_remove)(int, uint32_t, int64_t, uint32_t);
 int (*cx_inv_equipment)(int, uint32_t, int64_t, const int32_t*, int, const int32_t*, int);
 int (*cx_inv_add)(int, uint32_t, int64_t, uint32_t, int);
 int (*cx_inv_barter)(int, uint32_t, int64_t, uint32_t);
 int (*cx_inv_loot)(int, uint32_t, int64_t, uint32_t, int, int, const char*, int, const int32_t*, int, int, int);
 int (*cx_inv_key)(int, uint32_t, int64_t, int, int, int, int, const char*, int*);
 int (*cx_inv_hit)(int, uint32_t, int64_t, int, int, int*);
 int (*cx_inv_flags)(int, uint32_t, int64_t, int*);
 int (*cx_inv_state)(int, uint32_t, int64_t, int, int, int, int, int, int, int, int, int, int, int, int, int, int, uint32_t, int, int);
 int (*cx_inv_pointer)(int, uint32_t, int64_t, int, int, int, int, int, int*);
 int (*cx_inv_toggle)(int, uint32_t, int64_t, int, int*);
 int (*cx_inv_target)(int, uint32_t, int64_t, int, int, int, uint32_t, int, double, double, double, int, uint32_t, int);
 int (*cx_inv_event)(int, uint32_t, int64_t, void*, InventorySink);
 int (*cx_bar_flags)(int, int64_t, int*);
 int (*cx_tooltip_delay)(int*);
 int (*cx_bar_open)(int, int64_t, int64_t, double, double);
 int (*cx_bar_check_layout)(int, int64_t, int, int, double, int, int, int);
 int (*cx_bar_slot)(int, int64_t, int64_t, int, int, int64_t, int64_t, int, int, int, const char*, const char*, const char*);
 int (*cx_bar_shortcut)(int, int64_t, int64_t, int, int, int, int, int*);
 int (*cx_bar_state)(int, int64_t, int64_t, int, int, int, int, int, int, int, int, int, int, int, int, int, int, int);
 int (*cx_bar_close)(int, int64_t, int64_t);
 int (*cx_bar_bounds)(int, int64_t, int64_t, int, float*);
 int (*cx_bar_pick)(int, int64_t, int64_t, int, int, int, int, int*);
 int (*cx_bar_key)(int, int64_t, int64_t, int, const char*, int, int, int, int, int*);
 int (*cx_bar_bind)(int, int64_t, int64_t, int);
 int (*cx_bar_event)(int, int64_t, int64_t, char*, int*, int*, float*);
 int (*cx_bar_item)(int, int64_t, int64_t, int64_t, int, int, int, int, const char**, int, const int32_t*, int,
                    int, const int32_t*, const int32_t*, int);
 int (*cx_bar_spell_tables)(int, int64_t, int64_t, const int32_t*, int, const char**, int, const int32_t*, int,
                            const int32_t*, int);
 int (*check_cx_bar_spell)(int, int64_t, int64_t, int, int, int, int, const char*);
 int (*quickbar_open)(int, int64_t, int64_t, int, int, int, const char*);
 int (*quickbar_origin)(int, int64_t, int64_t, int, int);
 int (*quickbar_button)(int, int64_t, int64_t, int, const char*, const char*, const char*, int);
 int (*quickbar_bounds)(int, int64_t, int64_t, int, float*);
 int (*quickbar_pick)(int, int64_t, int64_t, int, int, int*);
 int (*quickbar_close)(int, int64_t, int64_t);
 int (*quickbar_icon)(int, int64_t, int64_t, int, int, const char*, const char**, int, const int32_t*, int);
 int (*quickbar_item)(int, int64_t, int64_t, int, uint32_t, uint32_t, int, int, const int32_t*, const int32_t*, int,
                      const char*, const char**, int, const int32_t*, int);
 int (*action_queue_art)(int, int64_t, const char**, int);
 int (*action_queue_open)(int, int64_t, int64_t, int, int, int);
 int (*action_queue_button)(int, int64_t, int64_t, int, int64_t, const char*, const char*, int);
 int (*action_queue_bounds)(int, int64_t, int64_t, int, float*);
 int (*action_queue_pick)(int, int64_t, int64_t, int, int, int*);
 int (*action_queue_close)(int, int64_t, int64_t);
 int (*effect_open)(int, int64_t, int64_t, int, int, int);
 int (*effect_button)(int, int64_t, int64_t, int, int, int64_t, const char*, int);
 int (*effect_bounds)(int, int64_t, int64_t, int, float*);
 int (*effect_pick)(int, int64_t, int64_t, int, int, int*);
 int (*effect_close)(int, int64_t, int64_t);
 int (*pvp_open)(int, int, int64_t);
 int (*pvp_bounds)(int, int, int, float*);
 int (*pvp_row_boxes)(int, int, int, float*);
 int (*pvp_ref)(int, int, int, int*);
 int (*pvp_label)(int, int, int, const char*);
 int (*pvp_action)(int, int, int, const char*, int);
 int (*pvp_window)(int, int, int, int, int, int);
 int (*pvp_pick)(int, int, int, int, int*);
 int (*pvp_close)(int, int);
 int (*pvp_row)(int, int, int, int64_t, int, int, int, int, const char*, const char*, const char*);
 int (*pvp_rows)(int, int, int, int, int, int, int, int, float*);
 int (*pvp_span)(int, int, double, float*);
 int (*pvp_scroll)(int, int, double, double, const char*, const char*);
 int (*dm_tree_open)(int, int, int64_t, int);
 decltype(pvp_bounds) dm_tree_bounds;
 decltype(pvp_ref) dm_tree_ref;
 decltype(pvp_label) dm_tree_label, dm_tree_line;
 int (*dm_tree_window)(int, int, int, int, int, int, int, int, int);
 decltype(pvp_pick) dm_tree_pick;
 decltype(pvp_close) dm_tree_close;
 int (*dm_tree_select)(int, int, int, int, int);
 decltype(pvp_span) dm_tree_span;
 decltype(pvp_scroll) dm_tree_scroll;
 decltype(note_metrics) dm_tree_metrics;
 int (*invite_open)(int, int, int64_t, int64_t, int);
 int (*invite_bounds)(int, int, int, float*);
 int (*invite_ref)(int, int, int, int*);
 int (*invite_label)(int, int, int, const char*);
 int (*invite_window)(int, int, int, int, int, int, int, int);
 int (*invite_pick)(int, int, int, int, int*);
 int (*invite_close)(int, int);
 int (*edit_popup_open)(int, int, int64_t, int, int);
 decltype(edit_popup_open) dm_popup_open;
 int (*stack_popup_open)(int, int, int64_t, int64_t, int);
 decltype(cx_inv_add) inventory_split;
 decltype(invite_bounds) edit_popup_bounds;
 decltype(invite_ref) edit_popup_ref;
 decltype(invite_label) edit_popup_label;
 int (*edit_popup_window)(int, int, int, int, int, int, int);
 decltype(invite_pick) edit_popup_pick;
 decltype(invite_close) edit_popup_close;
 int (*options_open)(int, int, int64_t, int);
 decltype(invite_ref) options_ref;
 decltype(invite_label) options_label;
 decltype(edit_popup_window) options_window;
 decltype(invite_bounds) options_bounds;
 decltype(invite_pick) options_pick;
 decltype(invite_close) options_close;
 decltype(pvp_open) keys_open;
 decltype(options_ref) keys_ref;
 decltype(options_label) keys_label;
 decltype(options_bounds) keys_bounds;
 decltype(options_pick) keys_pick;
 decltype(options_close) keys_close;
 int (*keys_page)(int, int, int, int);
 int (*keys_row)(int, int, int, int, const char*, const char*);
 int (*keys_window)(int, int, int, int, int, int, int, int, float, float*);
 int (*keys_rail)(int, int, float, float, const char*, const char*);
 decltype(keys_open) video_open;
 decltype(keys_ref) video_ref;
 decltype(keys_label) video_label;
 decltype(keys_bounds) video_bounds;
 decltype(keys_pick) video_pick;
 decltype(keys_close) video_close;
 decltype(keys_label) video_modes;
 int (*video_window)(int, int, int, int, int, int, int, int, int, float, float*);
 decltype(keys_rail) video_rail;
 int (*level_open)(int, int, int64_t, int, int64_t);
 int (*level_presented)(int, int*);
 int (*pre_login_open)(int, int, int);
 int (*pre_login_place)(int, int, int, int, int, int, int, int);
 int (*pre_login_drop)(int, int, int, int, int, int*);
 int (*pre_creation_place)(int, int, int, int, int, int, int);
 decltype(pre_creation_place) pre_radio_place;
 decltype(pre_browser_place) pre_skills_place;
 int (*pre_domains_place)(int, int, int, int, int, int, int, int, int, int);
 int (*pre_information_voice)(int, int);
 int (*pre_appearance_begin)(int, int);
 int (*pre_appearance_piece)(int, int, const char*, const char*, double, int, const char*, int, const char*, int, int, const int32_t*, int);
 int (*pre_appearance_pose)(int, int, double, double, double, const char*);
 int (*pre_appearance_color)(int, int, int, float*);
 int (*pre_appearance_place)(int, int, int, int, int, int, int, int, int, int, int);
 int (*pre_feats_place)(int, int, int, int, int, int, int, int, int);
 int (*pre_spells_place)(int, int, int, int, int, int, int, int, int, int, int, int);
 decltype(pre_creation_place) pre_portrait_begin;
 int (*pre_list_place)(int, int, int, int, int, int, int, int, int);
 int (*pre_record_begin)(int, int, int, const char*, const char*);
 int (*pre_record_field)(int, const char*, const char*);
 int (*pre_record_details)(int, const char*, const uint8_t*, int);
 decltype(pre_record_details) pre_lobby_info;
 int (*pre_record_row)(int, int, int, int, const char*, const char*, const char*, int);
 int (*pre_record_description)(int, int, int, int, const uint8_t*, int);
 int (*pre_list_begin)(int, int, int, int);
 int (*pre_list_row)(int, int, int, int, const char*, const char*, const char*, const char*, const char*, const char*);
 int (*pre_list_window)(int, int, int, float, float*);
 decltype(keys_rail) pre_list_rail;
 decltype(keys_window) pre_details_place;
 int (*pre_details_rail)(int, float, float, const char*, const char*);
 decltype(note_input) edit_popup_input;
 decltype(note_pointer) edit_popup_pointer;
 decltype(note_text) edit_popup_text;
 int (*barter_open)(int, int, int64_t, int, uint32_t, int);
 int (*barter_label)(int, int, int, const char*);
 int (*barter_portrait)(int, int, int, const char*);
 int (*barter_item)(int, int, int, int64_t, int, int, int, int, int, const char*, const char**, int, const int32_t*, int, int, int, int);
 int (*barter_window)(int, int, int, int, int, int, int);
 int (*barter_drag)(int, int, int, int, int, int, int);
 int (*barter_bounds)(int, int, int, float*);
 int (*barter_pick)(int, int, int, int, int*);
 int (*barter_ref)(int, int, int, int*);
 int (*barter_cell)(int, int, int, int, int, int, int*);
 int (*barter_gold)(int, int, int*);
 int (*barter_return)(int, int, uint32_t, int, int, int*);
 int (*barter_close)(int, int);
 int (*store_open)(int, int, int64_t, int, int, int, int);
 int (*store_label)(int, int, int, const char*);
 int (*store_item)(int, int, int, int64_t, int, int, int, int, int, const char*, const char**, int, const int32_t*, int, int, int);
 int (*store_window)(int, int, int, int, int, int, int, int, int);
 int (*store_drag)(int, int, int, int, int, int, int);
 int (*store_bounds)(int, int, int, float*);
 int (*store_pick)(int, int, int, int, int*);
 int (*store_close)(int, int);
 int (*store_metrics)(int, int, int, float*);
 int (*store_span)(int, int, double, float*);
 int (*store_scroll)(int, int, double, double, const char*, const char*);
 int (*examine_open)(int, int, int64_t, int64_t, int, int);
 int (*examine_bounds)(int, int, int, float*);
 int (*examine_ref)(int, int, int, int*);
 int (*examine_label)(int, int, int, const uint8_t*, int);
 int (*examine_image)(int, int, const char*, const char**, int, const int32_t*, int);
 int (*examine_window)(int, int, int, int, int, int, int);
 int (*examine_pick)(int, int, int, int, int*);
 int (*examine_close)(int, int);
 int (*examine_metrics)(int, int, int, float*);
 int (*examine_span)(int, int, double, float*);
 int (*examine_scroll)(int, int, double, double, const char*, const char*);
 int (*journal_open)(int, int, int64_t, int, int*);
 int (*journal_bounds)(int, int, int, float*);
 int (*journal_window)(int, int, int, int, int, int, int, const char*);
 int (*journal_note_open)(int, int, const char*);
 int (*journal_note_focus)(int, int, int, const char*);
 decltype(note_input) journal_note_input;
 decltype(note_pointer) journal_note_pointer;
 decltype(note_text) journal_note_text;
 decltype(note_metrics) journal_note_metrics;
 int (*journal_label_ref)(int, int, int, int*);
 int (*journal_label)(int, int, int, const char*);
 int (*journal_row)(int, int, int, int, int, int, const uint8_t*, int, const uint8_t*, int);
 int (*journal_rows)(int, int, int, int, int, int, int, float*);
 int (*journal_span)(int, int, int, double, float*);
 int (*journal_scroll)(int, int, int, double, double, const char*, const char*);
 int (*journal_pick)(int, int, int, int, int*);
 int (*journal_close)(int, int);
 int (*sheet_open)(int, int, int64_t, int64_t, const char*);
 int (*sheet_character)(int, int, const char*, const char*);
 int (*sheet_field)(int, int, const char*, const char*, float, float, float);
 int (*sheet_details)(int, int, const char*, const uint8_t*, int);
 int (*sheet_entries)(int, int, int);
 int (*sheet_row)(int, int, int, int, int, const char*, const char*, const char*);
 int (*sheet_rows)(int, int, int, int, int, int, int, float*);
 int (*sheet_row_span)(int, int, int, double, float*);
 int (*sheet_row_scroll)(int, int, int, double, double, const char*, const char*);
 int (*sheet_drag)(int, int, int, int, int, int, int, int);
 int (*sheet_description)(int, int, int, int, int, const uint8_t*, int);
 int (*sheet_detail_metrics)(int, int, int, int, float*);
 int (*sheet_detail_span)(int, int, int, double, float*);
 int (*sheet_detail_scroll)(int, int, int, double, double, const char*, const char*);
 int (*sheet_bounds)(int, int, int, float*);
 int (*sheet_window)(int, int, int, int, int, int, int);
 int (*sheet_pick)(int, int, int, int, int*);
 int (*sheet_close)(int, int);
 int (*map_panel)(int, int, int64_t, const char*, int, int, int);
 int (*map_bounds)(int, int, const char*, float*);
 int (*software_pointer)(int, const char*, int, int, int, int, int);
 int (*map_drag)(int, int, int, int, int, int);
 int (*map_viewport)(int, int, int, int, int, int);
 int (*map_tile)(int, int, int, const char*, int);
 int (*map_button)(int, int, const char*, const char*);
 int (*map_pin)(int, int, int, int64_t, double, double, const char*);
 int (*map_player)(int, int, double, double, double);
 int (*map_bar)(int, int, int, double, double, int);
 int (*pick_map)(int, int, int, int, char*, int);
 int (*close_map)(int, int);
 int (*party_member)(int, int64_t, int, int64_t, const char*, const char*, const char*, const char*, double, const char*, int, float*);
 int (*party_locator)(int, int64_t, int, int64_t, const char*, double);
 int (*party_roster)(int, int64_t, int, int, int);
 int (*party_scroll_span)(int, int64_t, double, float*);
 int (*party_scroll)(int, int64_t, double, double, const char*, const char*);
 int (*party_button)(int, int64_t, const char*, const char*, const char*);
 int (*measure_tooltip)(int, int64_t, int, const char*, const uint8_t*, int, const char*, int, float*);
 int (*place_tooltip)(int, int64_t, int, const char*, int, int, int, int, int, int);
 int (*party_anchor)(int, int64_t, const char*, float*);
 int (*party_bounds)(int, int64_t, const char*, float*);
 int (*pick_party)(int, int64_t, int, int, char*, int);
 int (*draw)(int, int, int, double, int64_t, int, double, double, double, double, int, int, const int*, int, int);
 int (*hide_world)(int);
 int (*retire)();
 int (*shutdown)();
 using Output = int (*)(char*, int);
 int (*frame_drop_stage)(int, int);
 int64_t (*work_marker)(int, const char*, int64_t, int64_t, int64_t, int64_t, const char*, const char*,
                        const char*, int64_t, int64_t);
 Output stats, player_sample, last_error;
};
Client client{};
bool started = false;
bool tracing_work = false;
struct TraceWork {
 int64_t token = 0;
 void begin(const char* name, int64_t entity, const char* resource = nullptr) {
  if (tracing_work && started)
   token = client.work_marker(6, name, entity, -1, -1, -1, resource, "alloy.cpp", nullptr, 0, 0);
 }
 void finish(const char* result) {
  if (token) client.work_marker(2, nullptr, -1, -1, -1, -1, nullptr, nullptr, result, 0, token);
  token = 0;
 }
 ~TraceWork() { if (token) finish("exception"); }
};
DWORD owner_thread;

template<class T> T symbol(HMODULE module, const char* name) {
 FARPROC proc = GetProcAddress(module, name);
 if (!proc) throw std::runtime_error(std::string("Missing hostfxr export ") + name);
 T result;
 static_assert(sizeof(result) == sizeof(proc));
 std::memcpy(&result, &proc, sizeof(result));
 return result;
}

void bind_client() {
 if (client.cursor_pixels) return;
 wchar_t path[32768];
 const DWORD count = GetModuleFileNameW(reinterpret_cast<HMODULE>(&__ImageBase), path, 32768);
 if (!count || count >= 32768) throw std::runtime_error("Cannot locate Alloy extension");
 // <repo>/godot-client/.cache/alloy/alloy.dll
 const auto repo = fs::path(path).parent_path().parent_path().parent_path().parent_path();
 const auto root = repo / L".cache/alloy-toolchain/dotnet";
 const auto fxr = root / L"host/fxr/10.0.16/hostfxr.dll";
 const auto bin = repo / L".cache/alloy-host/bin/NWNAnalog.AlloyHost/release_win-x64";
 const auto config = bin / L"NWNAnalog.AlloyHost.runtimeconfig.json";
 const auto assembly = bin / L"NWNAnalog.AlloyHost.dll";
 if (!fs::is_regular_file(config) || !fs::is_regular_file(assembly))
  throw std::runtime_error("Missing Alloy host. Run alloy-host/build.ps1.");
 // The CLR and hostfxr stay resident across area and session changes.
 static const HMODULE lib = LoadLibraryExW(fxr.c_str(), nullptr,
    LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
 if (!lib) throw std::runtime_error("Cannot load the project-local .NET 10 hostfxr.dll");
 auto init = symbol<hostfxr_initialize_for_runtime_config_fn>(lib, "hostfxr_initialize_for_runtime_config");
 auto get = symbol<hostfxr_get_runtime_delegate_fn>(lib, "hostfxr_get_runtime_delegate");
 auto close = symbol<hostfxr_close_fn>(lib, "hostfxr_close");
 hostfxr_initialize_parameters parameters{sizeof(hostfxr_initialize_parameters), nullptr, root.c_str()};
 hostfxr_handle context = nullptr;
 int rc = init(config.c_str(), &parameters, &context);
 if (rc < 0 || !context) throw std::runtime_error("Alloy runtime initialization failed " + std::to_string(rc));
 void* entry = nullptr;
 rc = get(context, hdt_load_assembly_and_get_function_pointer, &entry);
 close(context);
 if (rc != 0 || !entry) throw std::runtime_error("Cannot obtain the .NET loader " + std::to_string(rc));
 auto load = reinterpret_cast<load_assembly_and_get_function_pointer_fn>(entry);
 const auto bind = [&](const char* method, auto& destination) {
  const std::string name(method);
  const std::wstring wide(name.begin(), name.end());
  void* function = nullptr;
  int result = load(assembly.c_str(), L"NWNAnalog.AlloyHost.LiveClient, NWNAnalog.AlloyHost",
                    wide.c_str(), UNMANAGEDCALLERSONLY_METHOD, nullptr, &function);
  if (result != 0 || !function)
   throw std::runtime_error("Cannot bind LiveClient." + name + " (" + std::to_string(result) + ")");
  static_assert(sizeof(function) == sizeof(destination));
  std::memcpy(&destination, &function, sizeof(function));
 };
 Client api{};
 bind("AreaLightTurn", api.area_light_turn);
 bind("CursorPixels", api.cursor_pixels);
#ifdef NWNANALOG_STANDALONE
 bind("WeatherModels", api.weather_models);
 bind("StormAudio", api.storm_audio);
 bind("UiAudio", api.ui_audio);
 bind("CursorWindow", api.cursor_window);
 bind("CursorSoftware", api.cursor_software);
 bind("CxDrivePermitted", api.cx_drive_permitted);
 bind("CxDriveWire", api.cx_drive_wire);
#endif
#ifdef NWNANALOG_TEXTURE_CHECK
 bind("CheckLightInput", api.effect_curves);
 bind("CheckTextureSessionWithCatalogNames", api.check_catalog);
 bind("TextureSessionError", api.last_error);
#else
 bind("StartWindow", api.start_window);
 bind("OpenDevice", api.device_open);
 bind("ReceiveDevice", api.device_receive);
 bind("ReadDeviceEvent", api.device_event);
 bind("CloseDevice", api.device_close);
 bind("ReceiveNui", api.nui_receive);
 bind("ReadNuiEvent", api.nui_event);
 bind("NuiPointer", api.nui_pointer);
 bind("NuiUpdate", api.nui_update);
 bind("NuiDebug", api.nui_debug);
 bind("NuiWindowPointer", api.nui_window_pointer);
 bind("NuiCursor", api.nui_cursor);
 bind("NuiEscape", api.nui_escape);
 bind("NuiEditing", api.nui_editing);
 bind("NuiMenuKey", api.nui_menu_key);
 bind("NuiKey", api.nui_key);
 bind("ConfigOpen", api.config_open);
 bind("DebugSync", api.debug_sync);
 bind("DirectorInput", api.director_input);
 bind("DirectorTrial", api.director_trial);
 bind("DebugEvent", api.debug_event);
 bind("DebugClose", api.debug_close);
 bind("DebugPointer", api.debug_pointer);
 bind("DebugKey", api.debug_key);
 bind("ConfigSync", api.config_sync);
 bind("ConfigEvent", api.config_event);
 bind("ConfigClose", api.config_close);
 bind("ConfigPointer", api.config_pointer);
 bind("ConfigKey", api.config_key);
 bind("ConfigFlags", api.config_flags);
 bind("ConfigBounds", api.config_bounds);
 bind("CheckServerNui", api.check_server_nui);
 bind("StartOffscreenCheck", api.start_offscreen_check);
 bind("PrimaryModel", api.primary_model);
 bind("CheckTilePixels", api.check_tile_pixels);
 bind("CheckPartyPanel", api.check_party_panel);
 bind("CheckTileMotion", api.check_tile_motion);
 bind("CheckAdmission", api.check_admission);
 bind("CheckPropAnimation", api.check_prop_animation);
 bind("CheckDoorOwner", api.check_door_owner);
 bind("AreaLoaded", api.area_loaded);
 bind("CheckBakeInputs", api.check_bake_inputs);
 bind("CheckCasterWorld", api.check_caster_world);
 bind("CheckCreature", api.check_creature);
 bind("CheckEquipment", api.check_equipment);
 bind("CheckOutfitStep", api.check_outfit);
 bind("CheckPlaybackAt", api.check_playback);
 bind("CheckPose", api.check_pose);
 bind("LoadingUpdate", api.loading_update);
 bind("LoadingDraw", api.loading_draw);
 bind("LoadingArtReady", api.loading_art_ready);
 bind("LoadingCoverOwner", api.loading_cover_owner);
 bind("LoadingCoverKey", api.loading_cover_key);
 bind("LoadingCoverButton", api.loading_cover_button);
 bind("LoadingPick", api.loading_pick);
 bind("LoadingClose", api.loading_close);
 bind("StartupDraw", api.startup_draw);
 bind("StartupClose", api.startup_close);
 bind("MovieDraw", api.movie_draw);
 bind("MovieClose", api.movie_close);
 bind("PreMainOpenWithCatalogNames", api.pre_main_open);
 bind("PreMainSelect", api.pre_main_select);
 bind("PreKeysOpen", api.pre_keys_open);
 bind("PreVideoOpen", api.pre_video_open);
 bind("PreMainClose", api.pre_main_close);
 bind("PanelSurface", api.panel_surface);
 bind("PreMainKeys", api.pre_main_keys);
 bind("PreMainKey", api.pre_main_key);
 bind("PreMainDraw", api.pre_main_draw);
 bind("PreMainRef", api.pre_main_ref);
 bind("PreMainLabel", api.pre_main_label);
 bind("PreMainPlace", api.pre_main_place);
 bind("PreMainBounds", api.pre_main_bounds);
 bind("PreMainPick", api.pre_main_pick);
 bind("PreMainPointer", api.pre_main_pointer);
 bind("PreMainPressLost", api.pre_main_press_lost);
 bind("PreBrowserOpen", api.pre_browser_open);
 bind("PreBrowserRef", api.pre_browser_ref);
 bind("PreBrowserLabel", api.pre_browser_label);
 bind("PreResourceProgress", api.pre_resource_progress);
 bind("PreBrowserPlace", api.pre_browser_place);
 bind("PreDetailsPlace", api.pre_details_place);
 bind("PreDetailsRail", api.pre_details_rail);
 bind("LevelOpen", api.level_open);
 bind("LevelPresented", api.level_presented);
 bind("PreLoginOpen", api.pre_login_open);
 bind("PreLoginPlace", api.pre_login_place);
 bind("PreLoginDrop", api.pre_login_drop);
 bind("PreCreationPlace", api.pre_creation_place);
 bind("PreRadioPlace", api.pre_radio_place);
 bind("PreSkillsPlace", api.pre_skills_place);
 bind("PreDomainsPlace", api.pre_domains_place);
 bind("PreInformationVoice", api.pre_information_voice);
 bind("PreAppearanceBegin", api.pre_appearance_begin);
 bind("PreAppearancePiece", api.pre_appearance_piece);
 bind("PreAppearancePose", api.pre_appearance_pose);
 bind("PreAppearanceColor", api.pre_appearance_color);
 bind("PreAppearancePlace", api.pre_appearance_place);
 bind("PreFeatsPlace", api.pre_feats_place);
 bind("PreSpellsPlace", api.pre_spells_place);
 bind("PrePortraitBegin", api.pre_portrait_begin);
 bind("PreListPlace", api.pre_list_place);
 bind("PreRecordBegin", api.pre_record_begin);
 bind("PreRecordField", api.pre_record_field);
 bind("PreRecordDetails", api.pre_record_details);
 bind("PreLobbyInfo", api.pre_lobby_info);
 bind("PreRecordRow", api.pre_record_row);
 bind("PreRecordDescription", api.pre_record_description);
 bind("PreListBegin", api.pre_list_begin);
 bind("PreListRow", api.pre_list_row);
 bind("PreListWindow", api.pre_list_window);
 bind("PreListRail", api.pre_list_rail);
 bind("PreBrowserBounds", api.pre_browser_bounds);
 bind("PreBrowserPick", api.pre_browser_pick);
 bind("PreBrowserInput", api.pre_browser_input);
 bind("PreBrowserPointer", api.pre_browser_pointer);
 bind("PreBrowserText", api.pre_browser_text);
 bind("PreBrowserClose", api.pre_browser_close);
 bind("OpenAreaWithCatalogNames", api.open_area);
 bind("ReloadModels", api.reload_models);
 bind("CheckCatalogWithCatalogNames", api.check_catalog);
#ifdef NWNANALOG_STANDALONE
 bind("CompileCatalogWithExitCode", api.compile_catalog);
#endif
 bind("GrassOptions", api.grass_options);
 bind("GrassMaterial", api.grass_material);
#ifdef NWNANALOG_STANDALONE
 bind("AreaDayNightFrame", api.area_day_night);
 bind("AreaFogRange", api.area_fog_range);
#else
 bind("AreaPalette", api.area_palette);
 bind("AreaLights", api.area_lights);
 bind("AreaFogInput", api.area_fog);
#endif
 bind("TilesetEnvironment", api.tileset_environment);
 bind("WeatherTileset", api.weather_tileset);
 bind("WeatherPlaced", api.weather_placed);
 bind("AreaWeather", api.area_weather);
 bind("CheckEnvironmentFrame", api.check_environment_frame);
 bind("CheckCoverOpen", api.check_cover_open);
 bind("CheckKeyholeFrame", api.check_keyhole_frame);
 bind("AreaSky", api.area_sky);
 bind("ShinyWater", api.shiny_water);
 bind("ParticleOptions", api.particle_options);
 bind("SkyAlpha", api.sky_alpha);
 bind("CheckSceneSky", api.check_scene_sky);
 bind("TileTime", api.tile_time);
 bind("PlaceTileWithLoops", api.place_tile);
 bind("PlaceBorder", api.place_border);
 bind("CheckBorders", api.check_borders);
 bind("SetFoggedByWar", api.set_fogged_by_war);
 bind("CheckExploration", api.check_exploration);
 bind("CheckTileFade", api.check_tile_fade);
 bind("SetTileFlames", api.set_tile_flames);
 bind("CheckTileFlames", api.check_tile_flames);
 bind("SetTileLights", api.set_tile_lights);
 bind("Light", api.light);
 bind("Unlight", api.unlight);
 bind("ViewLightFromSource", api.view_light);
 bind("RemoveViewLight", api.remove_view_light);
 bind("FocusLighting", api.focus_lighting);
 bind("BlindLights", api.blind_lights);
 bind("CheckBlindLights", api.check_blind_lights);
 bind("Place", api.place);
 bind("ActionMarker", api.action_marker);
 bind("PlaceStatic", api.place_static);
 bind("CheckStaticScenery", api.check_static_scenery);
 bind("CheckStaticCount", api.check_static_count);
 bind("CheckStaticCell", api.check_static_cell);
 bind("Pose", api.pose);
 bind("PlacementVisual", api.placement_visual);
 bind("PlaceablePoint", api.placeable_point);
 bind("Remove", api.remove);
 bind("TriggerCreate", api.trigger_create);
 bind("TriggerRemove", api.trigger_remove);
 bind("TriggerHighlight", api.trigger_highlight);
 bind("TriggerParams", api.trigger_params);
 bind("TriggerBounds", api.trigger_bounds);
 bind("TriggerWalkPoint", api.trigger_walk_point);
 bind("NameplateHook", api.nameplate_hook);
 bind("Actor", api.actor);
 bind("Item", api.item);
 bind("PieceOnModel", api.piece);
 bind("ItemPalette", api.item_palette);
 bind("DyeRows", api.dye_rows);
 bind("ActorPose", api.actor_pose);
 bind("ReplaceActorTexture", api.replace_actor_texture);
 bind("RestoreActorTexture", api.restore_actor_texture);
 bind("CheckProgramTexture", api.check_program_texture);
 bind("ProgrammedActorPart", api.programmed_actor_part);
 bind("ActorMotion", api.actor_motion);
#ifdef NWNANALOG_STANDALONE
 bind("ActorFootstepWithSurfaces", api.actor_footstep);
#else
 bind("ActorFootstep", api.actor_footstep);
#endif
 bind("BeginLookAt", api.begin_look_at);
 bind("EndLookAt", api.end_look_at);
 bind("RemoveActor", api.remove_actor);
 bind("SeedActorRun", api.seed_actor_run);
 bind("SealActor", api.seal_actor);
 bind("AdvanceWorldFollow", api.advance_world_follow);
#ifdef NWNANALOG_STANDALONE
 bind("ReleaseWorldFollow", api.release_world_follow);
#endif
 bind("CxFreeWindow", api.cx_free_window);
 bind("CxDriveBegin", api.cx_drive_begin);
 bind("CxDriveEnd", api.cx_drive_end);
 bind("AdvanceWorldScene", api.advance_world_scene);
 bind("BindActorEvents", api.bind_actor_events);
 bind("UnbindActorEvents", api.unbind_actor_events);
 bind("ActorRuns", api.actor_runs);
 bind("ActorPartPose", api.actor_part_pose);
 bind("EffectModel", api.effect_model);
 bind("EffectPrefetch", api.effect_prefetch);
 bind("CheckEffectPixels", api.check_effect_pixels);
 bind("EffectCurves", api.effect_curves);
 bind("EffectPose", api.effect_pose);
 bind("EffectReference", api.effect_reference);
 bind("EffectPlay", api.effect_play);
 bind("EffectInfo", api.effect_info);
 bind("EffectPart", api.effect_part);
 bind("EffectSetPart", api.effect_set_part);
 bind("EffectColour", api.effect_colour);
 bind("EquipmentColour", api.equipment_colour);
 bind("EffectAdvance", api.effect_advance);
 bind("EffectFades", api.effect_fades);
 bind("EffectResetTextures", api.effect_reset_textures);
 bind("GetAnimation", api.get_animation);
 bind("LoadAddInAnimations", api.load_add_in_animations);
 bind("RemoveAddInAnimations", api.remove_add_in_animations);
 bind("CheckAddIn", api.check_add_in);
 bind("CheckChunkRetirement", api.check_chunk_retirement);
 bind("PlayAnimationWithAdmission", api.play_animation);
 bind("ActorWind", api.actor_wind);
 bind("AreaWind", api.area_wind);
 bind("CheckHighlightStyle", api.check_highlight_style);
 bind("Highlight", api.highlight);
 bind("Target", api.target);
 bind("CameraWithCut", api.camera);
 bind("KeyholeInputs", api.keyhole_inputs);
 bind("CheckCameraCut", api.check_camera_cut);
 bind("MapToScreen", api.map_to_screen);
 bind("PickSegment", api.pick_segment);
 bind("CastGround", api.cast_ground);
 bind("PickWorld", api.pick_world);
 bind("CastSight", api.cast_sight);
 bind("PartyPanel", api.party_panel);
 bind("DesktopNotices", api.desktop_notices);
 bind("HudCompass", api.hud_compass);
 bind("HudTextInputs", api.hud_text_inputs);
 bind("NotePanel", api.note_panel);
 bind("NoteControl", api.note_control);
 bind("NoteView", api.note_view);
 bind("NoteClip", api.note_clip);
 bind("NoteBounds", api.note_bounds);
 bind("NoteHit", api.note_hit);
 bind("NoteInput", api.note_input);
 bind("NotePointer", api.note_pointer);
 bind("NoteText", api.note_text);
 bind("NoteMetrics", api.note_metrics);
 bind("NoteScrollSpan", api.note_scroll_span);
 bind("NoteScroll", api.note_scroll);
 bind("NoteClose", api.note_close);
 bind("CxSpellBegin", api.cx_spell_begin);
 bind("CxSpellTable", api.cx_spell_table);
 bind("CxSpellPlayer", api.cx_spell_player);
 bind("CxSpellClass", api.cx_spell_class);
 bind("CxSpellState", api.cx_spell_state);
 bind("CxSpellKey", api.cx_spell_key);
 bind("CxSpellWindow", api.cx_spell_window);
 bind("CxSpellEvent", api.cx_spell_event);
#ifdef NWNANALOG_STANDALONE
 bind("CxSpellKeyHeld", api.cx_spell_key_held);
#endif
 bind("CxSpellEnd", api.cx_spell_end);
 bind("CxInteractBegin", api.cx_interact_begin);
 bind("CxTabKey", api.cx_tab_key);
 bind("CxTabClick", api.cx_tab_click);
 bind("CxTabState", api.cx_tab_state);
 bind("CxInteractKey", api.cx_interact_key);
 bind("CxMouseRequest", api.cx_mouse_request);
 bind("CxMouseActivate", api.cx_mouse_activate);
 bind("CxMouseWindow", api.cx_mouse_window);
#ifdef NWNANALOG_STANDALONE
 bind("CxMouseDialogCamera", api.cx_mouse_dialog_camera);
#endif
 bind("CxMouseWalk", api.cx_mouse_walk);
 bind("CxMouseHide", api.cx_mouse_hide);
 bind("CxInteractUp", api.cx_interact_up);
 bind("CxDialogEntry", api.cx_dialog_entry);
 bind("CxDialogReplies", api.cx_dialog_replies);
 bind("CxDialogReject", api.cx_dialog_reject);
 bind("CxDialogHit", api.cx_dialog_hit);
 bind("CxDialogEvent", api.cx_dialog_event);
 bind("CxDialogClose", api.cx_dialog_close);
 bind("CxInteractEnd", api.cx_interact_end);
 bind("CxInteractClose", api.cx_interact_close);
 bind("CxPlatesFrame", api.cx_plates_frame);
#ifdef NWNANALOG_STANDALONE
 bind("CxPlateBands", api.cx_plate_bands);
 bind("CxPlateLanguage", api.cx_plate_language);
 bind("CxPlateOverride", api.cx_plate_override);
#else
 bind("CxPlateWord", api.cx_plate_word);
#endif
 bind("CxPlateObject", api.cx_plate_object);
#ifdef NWNANALOG_STANDALONE
 bind("CxPlateHilite", api.cx_plate_hilite);
#endif
 bind("CxPlateLine", api.cx_plate_line);
 bind("CxCombatText", api.cx_combat_text);
 bind("CxPlateNote", api.cx_plate_note);
 bind("CxPlateWithdraw", api.cx_plate_withdraw);
 bind("CxPlateSpeakers", api.cx_plate_speakers);
 bind("CxChatBegin", api.cx_chat_begin);
 bind("CxChatState", api.cx_chat_state);
 bind("CxVoicePage", api.cx_voice_page);
 bind("CxChatRosterActors", api.cx_chat_roster);
 bind("CxChatSpeakerLine", api.cx_chat_speaker_line);
 bind("CxChatWindowKey", api.cx_chat_key);
 bind("CxChatPointer", api.cx_chat_pointer);
 bind("CxOptionsPressLost", api.cx_options_press_lost);
 bind("CxOptionsPointer", api.cx_options_pointer);
 bind("CxChatHit", api.cx_chat_hit);
 bind("CxChatBounds", api.cx_chat_bounds);
 bind("CxChatTell", api.cx_chat_tell);
 bind("CxChatEvent", api.cx_chat_event);
 bind("CxChatClose", api.cx_chat_close);
 bind("CxInvBegin", api.cx_inv_begin);
 bind("CxInvEnd", api.cx_inv_end);
 bind("CxMenuOpen", api.cx_menu_open);
 bind("CxMenuEvent", api.cx_menu_event);
 bind("CxMenuClose", api.cx_menu_close);
 bind("CxMenuHit", api.cx_menu_hit);
 bind("CxInvPossess", api.cx_inv_possess);
 bind("CxInvShow", api.cx_inv_show);
 bind("CxInvStats", api.cx_inv_stats);
 bind("CxInvIcon", api.cx_inv_icon);
 bind("CxInvItem", api.cx_inv_item);
 bind("CxInvRemove", api.cx_inv_remove);
 bind("CxInvEquipment", api.cx_inv_equipment);
 bind("CxInvAdd", api.cx_inv_add);
 bind("CxInvBarter", api.cx_inv_barter);
 bind("CxInvLoot", api.cx_inv_loot);
 bind("CxInvKey", api.cx_inv_key);
 bind("CxInvHit", api.cx_inv_hit);
 bind("CxInvFlags", api.cx_inv_flags);
 bind("CxInvState", api.cx_inv_state);
 bind("CxInvPointer", api.cx_inv_pointer);
 bind("CxInvToggle", api.cx_inv_toggle);
 bind("CxInvTarget", api.cx_inv_target);
 bind("CxInvEvent", api.cx_inv_event);
 bind("CxBarFlags", api.cx_bar_flags);
 bind("CxTooltipDelay", api.cx_tooltip_delay);
 bind("CxBarOpen", api.cx_bar_open);
 bind("CxBarCheckLayout", api.cx_bar_check_layout);
 bind("CxBarSlot", api.cx_bar_slot);
 bind("CxBarShortcut", api.cx_bar_shortcut);
 bind("CxBarState", api.cx_bar_state);
 bind("CxBarClose", api.cx_bar_close);
 bind("CxBarBounds", api.cx_bar_bounds);
 bind("CxBarPick", api.cx_bar_pick);
 bind("CxBarKey", api.cx_bar_key);
 bind("CxBarBind", api.cx_bar_bind);
 bind("CxBarEvent", api.cx_bar_event);
 bind("CxBarItem", api.cx_bar_item);
 bind("CxBarSpellTables", api.cx_bar_spell_tables);
 bind("CheckCxBarSpell", api.check_cx_bar_spell);
 bind("QuickbarOpen", api.quickbar_open);
 bind("QuickbarOrigin", api.quickbar_origin);
 bind("QuickbarButton", api.quickbar_button);
 bind("QuickbarBounds", api.quickbar_bounds);
 bind("QuickbarPick", api.quickbar_pick);
 bind("QuickbarClose", api.quickbar_close);
 bind("QuickbarIcon", api.quickbar_icon);
 bind("QuickbarItem", api.quickbar_item);
 bind("ActionQueueArt", api.action_queue_art);
 bind("ActionQueueOpen", api.action_queue_open);
 bind("ActionQueueButton", api.action_queue_button);
 bind("ActionQueueBounds", api.action_queue_bounds);
 bind("ActionQueuePick", api.action_queue_pick);
 bind("ActionQueueClose", api.action_queue_close);
 bind("EffectOpen", api.effect_open);
 bind("EffectButton", api.effect_button);
 bind("EffectBounds", api.effect_bounds);
 bind("EffectPick", api.effect_pick);
 bind("EffectClose", api.effect_close);
 bind("PvpOpen", api.pvp_open);
 bind("PvpBounds", api.pvp_bounds);
 bind("PvpRowBoxes", api.pvp_row_boxes);
 bind("PvpRef", api.pvp_ref);
 bind("PvpLabel", api.pvp_label);
 bind("PvpAction", api.pvp_action);
 bind("PvpWindow", api.pvp_window);
 bind("PvpPick", api.pvp_pick);
 bind("PvpClose", api.pvp_close);
 bind("PvpRow", api.pvp_row);
 bind("PvpRows", api.pvp_rows);
 bind("PvpSpan", api.pvp_span);
 bind("PvpScroll", api.pvp_scroll);
 bind("DmTreeOpen", api.dm_tree_open);
 bind("DmTreeBounds", api.dm_tree_bounds);
 bind("DmTreeRef", api.dm_tree_ref);
 bind("DmTreeLabel", api.dm_tree_label);
 bind("DmTreeWindow", api.dm_tree_window);
 bind("DmTreePick", api.dm_tree_pick);
 bind("DmTreeClose", api.dm_tree_close);
 bind("DmTreeLine", api.dm_tree_line);
 bind("DmTreeSelect", api.dm_tree_select);
 bind("DmTreeSpan", api.dm_tree_span);
 bind("DmTreeScroll", api.dm_tree_scroll);
 bind("DmTreeMetrics", api.dm_tree_metrics);
 bind("InviteOpen", api.invite_open);
 bind("InviteBounds", api.invite_bounds);
 bind("InviteRef", api.invite_ref);
 bind("InviteLabel", api.invite_label);
 bind("InviteWindow", api.invite_window);
 bind("InvitePick", api.invite_pick);
 bind("InviteClose", api.invite_close);
 bind("OptionsOpen", api.options_open);
 bind("OptionsRef", api.options_ref);
 bind("OptionsLabel", api.options_label);
 bind("OptionsWindow", api.options_window);
 bind("OptionsBounds", api.options_bounds);
 bind("OptionsPick", api.options_pick);
 bind("OptionsClose", api.options_close);
 bind("KeysOpen", api.keys_open);
 bind("KeysRef", api.keys_ref);
 bind("KeysLabel", api.keys_label);
 bind("KeysBounds", api.keys_bounds);
 bind("KeysPick", api.keys_pick);
 bind("KeysClose", api.keys_close);
 bind("KeysPage", api.keys_page);
 bind("KeysRow", api.keys_row);
 bind("KeysWindow", api.keys_window);
 bind("KeysRail", api.keys_rail);
 bind("VideoOpen", api.video_open);
 bind("VideoRef", api.video_ref);
 bind("VideoLabel", api.video_label);
 bind("VideoBounds", api.video_bounds);
 bind("VideoPick", api.video_pick);
 bind("VideoClose", api.video_close);
 bind("VideoModes", api.video_modes);
 bind("VideoWindow", api.video_window);
 bind("VideoRail", api.video_rail);
 bind("EditPopupOpen", api.edit_popup_open);
 bind("DmPopupOpen", api.dm_popup_open);
 bind("StackPopupOpen", api.stack_popup_open);
 bind("InventorySplit", api.inventory_split);
 bind("EditPopupBounds", api.edit_popup_bounds);
 bind("EditPopupRef", api.edit_popup_ref);
 bind("EditPopupLabel", api.edit_popup_label);
 bind("EditPopupWindow", api.edit_popup_window);
 bind("EditPopupPick", api.edit_popup_pick);
 bind("EditPopupClose", api.edit_popup_close);
 bind("EditPopupInput", api.edit_popup_input);
 bind("EditPopupPointer", api.edit_popup_pointer);
 bind("EditPopupText", api.edit_popup_text);
 bind("BarterOpen", api.barter_open);
 bind("BarterLabel", api.barter_label);
 bind("BarterPortrait", api.barter_portrait);
 bind("BarterItem", api.barter_item);
 bind("BarterWindow", api.barter_window);
 bind("BarterDrag", api.barter_drag);
 bind("BarterBounds", api.barter_bounds);
 bind("BarterPick", api.barter_pick);
 bind("BarterRef", api.barter_ref);
 bind("BarterCell", api.barter_cell);
 bind("BarterGold", api.barter_gold);
 bind("BarterReturn", api.barter_return);
 bind("BarterClose", api.barter_close);
 bind("StoreOpen", api.store_open);
 bind("StoreLabel", api.store_label);
 bind("StoreItem", api.store_item);
 bind("StoreWindow", api.store_window);
 bind("StoreDrag", api.store_drag);
 bind("StoreBounds", api.store_bounds);
 bind("StorePick", api.store_pick);
 bind("StoreClose", api.store_close);
 bind("StoreMetrics", api.store_metrics);
 bind("StoreSpan", api.store_span);
 bind("StoreScroll", api.store_scroll);
 bind("ExamineOpen", api.examine_open);
 bind("ExamineBounds", api.examine_bounds);
 bind("ExamineRef", api.examine_ref);
 bind("ExamineLabel", api.examine_label);
 bind("ExamineImage", api.examine_image);
 bind("ExamineWindow", api.examine_window);
 bind("ExaminePick", api.examine_pick);
 bind("ExamineClose", api.examine_close);
 bind("ExamineMetrics", api.examine_metrics);
 bind("ExamineSpan", api.examine_span);
 bind("ExamineScroll", api.examine_scroll);
 bind("JournalOpen", api.journal_open);
 bind("JournalNoteOpen", api.journal_note_open);
 bind("JournalNoteFocus", api.journal_note_focus);
 bind("JournalNoteInput", api.journal_note_input);
 bind("JournalNotePointer", api.journal_note_pointer);
 bind("JournalNoteText", api.journal_note_text);
 bind("JournalNoteMetrics", api.journal_note_metrics);
 bind("JournalLabelRef", api.journal_label_ref);
 bind("JournalLabel", api.journal_label);
 bind("JournalRow", api.journal_row);
 bind("JournalRows", api.journal_rows);
 bind("JournalSpan", api.journal_span);
 bind("JournalScroll", api.journal_scroll);
 bind("JournalBounds", api.journal_bounds);
 bind("JournalWindow", api.journal_window);
 bind("JournalPick", api.journal_pick);
 bind("JournalClose", api.journal_close);
 bind("SheetOpen", api.sheet_open);
 bind("SheetCharacter", api.sheet_character);
 bind("SheetField", api.sheet_field);
 bind("SheetDetails", api.sheet_details);
 bind("SheetEntries", api.sheet_entries);
 bind("SheetRow", api.sheet_row);
 bind("SheetRows", api.sheet_rows);
 bind("SheetRowSpan", api.sheet_row_span);
 bind("SheetRowScroll", api.sheet_row_scroll);
 bind("SheetDrag", api.sheet_drag);
 bind("SheetDescription", api.sheet_description);
 bind("SheetDetailMetrics", api.sheet_detail_metrics);
 bind("SheetDetailSpan", api.sheet_detail_span);
 bind("SheetDetailScroll", api.sheet_detail_scroll);
 bind("SheetBounds", api.sheet_bounds);
 bind("SheetWindow", api.sheet_window);
 bind("SheetPick", api.sheet_pick);
 bind("SheetClose", api.sheet_close);
 bind("MapPanel", api.map_panel);
 bind("MapBounds", api.map_bounds);
 bind("SoftwarePointer", api.software_pointer);
 bind("MapDrag", api.map_drag);
 bind("MapViewport", api.map_viewport);
 bind("MapTile", api.map_tile);
 bind("MapButton", api.map_button);
 bind("MapPin", api.map_pin);
 bind("MapPlayer", api.map_player);
 bind("MapBar", api.map_bar);
 bind("PickMap", api.pick_map);
 bind("CloseMap", api.close_map);
 bind("PartyMember", api.party_member);
 bind("PartyLocator", api.party_locator);
 bind("PartyRoster", api.party_roster);
 bind("PartyScrollSpan", api.party_scroll_span);
 bind("PartyScroll", api.party_scroll);
 bind("PartyButton", api.party_button);
 bind("MeasureTooltip", api.measure_tooltip);
 bind("PlaceTooltip", api.place_tooltip);
 bind("PartyAnchor", api.party_anchor);
 bind("PartyBounds", api.party_bounds);
 bind("PickParty", api.pick_party);
 bind("DrawWithDrive", api.draw);
 bind("FrameDropStage", api.frame_drop_stage);
 bind("WorkMarker", api.work_marker);
 bind("HideWorld", api.hide_world);
 bind("Retire", api.retire);
 bind("Shutdown", api.shutdown);
 bind("Stats", api.stats);
 bind("PlayerSample", api.player_sample);
 bind("LastError", api.last_error);
#endif
 client = api;
}

std::string output(Client::Output read) {
 std::array<char, 16384> bytes{};
 int size = read(bytes.data(), static_cast<int>(bytes.size()));
 if (size < 0) throw std::runtime_error("Invalid Alloy diagnostic length");
 if (size < static_cast<int>(bytes.size())) return std::string(bytes.data(), static_cast<size_t>(size));
 // A full spell snapshot can exceed the small buffer. Keep room for the terminator.
 std::string expanded;
 do {
  if (size == INT_MAX) throw std::runtime_error("Alloy diagnostic is too large");
  expanded.resize(static_cast<size_t>(size) + 1);
  size = read(expanded.data(), static_cast<int>(expanded.size()));
  if (size < 0) throw std::runtime_error("Invalid Alloy diagnostic length");
 } while (size >= static_cast<int>(expanded.size()));
 expanded.resize(static_cast<size_t>(size));
 return expanded;
}

GDExtensionClassLibraryPtr library;
GDExtensionInterfaceClassdbRegisterExtensionClass6 register_class;
GDExtensionInterfaceClassdbRegisterExtensionClassMethod register_method;
#ifdef NWNANALOG_STANDALONE
GDExtensionInterfaceClassdbRegisterExtensionClassIntegerConstant register_constant;
#endif
GDExtensionInterfaceClassdbUnregisterExtensionClass unregister_class;
GDExtensionInterfaceVariantGetType type_of;
GDExtensionInterfaceVariantGetPtrDestructor destructor;
GDExtensionInterfaceStringNameNewWithUtf8Chars make_name;
GDExtensionInterfaceStringNewWithUtf8Chars make_string;
GDExtensionInterfaceStringToUtf8Chars utf8;
GDExtensionTypeFromVariantConstructorFunc as_int, as_double, as_string, as_bytes, as_vector3;
GDExtensionTypeFromVariantConstructorFunc as_vertices, as_indices, as_scalars;
#ifdef NWNANALOG_STANDALONE
GDExtensionVariantFromTypeConstructorFunc from_object;
#endif
GDExtensionVariantFromTypeConstructorFunc from_string, from_int, from_bool, from_double, from_vector2, from_vector3, from_rect2;
GDExtensionInterfaceVariantNewCopy copy_variant;
GDExtensionInterfaceVariantNewNil nil_variant;
GDExtensionInterfaceVariantConstruct construct_variant;
GDExtensionInterfaceVariantDestroy destroy_variant;
GDExtensionInterfaceVariantCall variant_call;
GDExtensionInterfaceVariantBooleanize booleanize;
GDExtensionInterfaceVariantGetIndexed get_indexed;
GDExtensionInterfaceVariantSetIndexed set_indexed;
GDExtensionInterfacePackedByteArrayOperatorIndexConst byte_at;
GDExtensionInterfacePackedByteArrayOperatorIndex writable_byte_at;
GDExtensionVariantGetInternalPtrFunc packed_byte_ptr;
GDExtensionInterfacePackedVector3ArrayOperatorIndexConst vertex_at;
GDExtensionInterfacePackedFloat32ArrayOperatorIndexConst scalar_at;
GDExtensionInterfacePackedInt32ArrayOperatorIndexConst index_at;
GDExtensionInterfaceVariantGetObjectInstanceId object_id;
GDExtensionInterfaceObjectGetInstanceFromId object_from_id;
GDExtensionInterfaceClassdbGetClassTag class_tag;
GDExtensionInterfaceObjectCastTo cast_object;
GDExtensionInterfaceGlobalGetSingleton singleton;
GDExtensionInterfaceClassdbGetMethodBind method_bind;
GDExtensionInterfaceObjectMethodBindPtrcall ptrcall;
GDExtensionInterfaceWorkerThreadPoolAddNativeTask add_task;
GDExtensionObjectPtr worker_pool;
GDExtensionMethodBindPtr task_completed, wait_task;

struct Name {
 alignas(8) uint8_t data[8];
 explicit Name(const char* value) { make_name(data, value); }
 ~Name() { destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(data); }
 Name(const Name&) = delete;
};
struct Text {
 alignas(8) uint8_t data[8];
 explicit Text(const char* value) { make_string(data, value); }
 explicit Text(GDExtensionConstVariantPtr value) { as_string(data, const_cast<void*>(value)); }
 ~Text() { destructor(GDEXTENSION_VARIANT_TYPE_STRING)(data); }
 Text(const Text&) = delete;
 std::string bytes() const {
  auto length = utf8(data, nullptr, 0);
  if (length < 0 || length > 131072) throw std::runtime_error("Invalid Alloy string length");
  if (length == 0) return {};
  std::string value(static_cast<size_t>(length), '\0');
  if (utf8(data, value.data(), length) != length || value.find('\0') != std::string::npos)
   throw std::runtime_error("Invalid Alloy UTF-8 argument");
  return value;
 }
};

// The session catalog owns lookup, aliasing and raw bytes. Keep the actual
// RefCounted alive from pregame or area admission through final managed disposal.
struct Variant {
 alignas(8) uint8_t data[24];
 // A preview of an appearance row has no associated world object.
 explicit Variant(const uint32_t* id) {
  if (!id) { nil_variant(data); return; }
  int64_t value = *id;
  from_int(data, &value);
 }
#ifdef NWNANALOG_STANDALONE
 explicit Variant(GDExtensionObjectPtr* object) { from_object(data, object); }
#endif
 explicit Variant(GDExtensionConstVariantPtr value) { copy_variant(data, value); }
 explicit Variant(const char* value) { from_string(data, Text(value).data); }
 explicit Variant(int64_t value) { from_int(data, &value); }
 explicit Variant(bool value) { GDExtensionBool flag = value ? 1 : 0; from_bool(data, &flag); }
 explicit Variant(double value) { from_double(data, &value); }
 explicit Variant(std::array<float, 2>& xy) { from_vector2(data, xy.data()); }
 explicit Variant(float* xyz) { from_vector3(data, xyz); }
 explicit Variant(std::array<float, 4>& rect) { from_rect2(data, rect.data()); }
 explicit Variant(GDExtensionVariantType kind) {
  GDExtensionCallError err{};
  construct_variant(kind, data, nullptr, 0, &err);
  if (err.error != GDEXTENSION_CALL_OK) throw std::runtime_error("Cannot construct Alloy result array");
 }
 Variant(const Variant& array, int index) {
  GDExtensionBool valid{}, oob{};
  get_indexed(array.data, index, data, &valid, &oob);
  if (!valid || oob) {
   destroy_variant(data);
   throw std::runtime_error("Cannot read Alloy segment endpoint");
  }
 }
 Variant(Variant& owner, const char* method, const GDExtensionConstVariantPtr* args, int count) {
  GDExtensionCallError err{};
  variant_call(owner.data, Name(method).data, args, count, data, &err);
  if (err.error != GDEXTENSION_CALL_OK) {
   destroy_variant(data);
   throw std::runtime_error(std::string("Alloy Variant call failed: ") + method);
  }
 }
 ~Variant() { destroy_variant(data); }
 Variant(const Variant&) = delete;
 void append(const Variant& item) {
  GDExtensionConstVariantPtr args[] = {item.data};
  Variant(*this, "append", args, 1);
 }
 int64_t integer() {
  if (type_of(data) != GDEXTENSION_VARIANT_TYPE_INT)
   throw std::runtime_error("Expected an integer from the Alloy catalog");
  int64_t result;
  as_int(&result, data);
  return result;
 }
};
void append_inventory_event(void* out, const char* action, uint32_t oid, uint32_t mask, int x, int y, uint32_t other,
   const char* text, const char* sound, int kind, uint32_t target, int type, double wx, double wy, double wz, uint32_t destination, int radial_flags, int64_t trade_serial, int amount) noexcept {
 auto& values = *static_cast<Variant*>(out);
 values.append(Variant(action));
 values.append(Variant(static_cast<int64_t>(oid)));
 values.append(Variant(static_cast<int64_t>(mask)));
 values.append(Variant(static_cast<int64_t>(x)));
 values.append(Variant(static_cast<int64_t>(y)));
 values.append(Variant(static_cast<int64_t>(other)));
 values.append(Variant(text));
 values.append(Variant(sound));
 values.append(Variant(static_cast<int64_t>(kind)));
 values.append(Variant(static_cast<int64_t>(target)));
 values.append(Variant(static_cast<int64_t>(type)));
 values.append(Variant(wx));
 values.append(Variant(wy));
 values.append(Variant(wz));
 values.append(Variant(static_cast<int64_t>(destination)));
 values.append(Variant(static_cast<int64_t>(radial_flags)));
 values.append(Variant(trade_serial));
 values.append(Variant(static_cast<int64_t>(amount)));
}

// One catalog binding at a time. Retiring a world must never detach pregame.
struct CatalogBinding : Variant {
 using Variant::Variant;
 bool pre_main = false;
 std::optional<Variant> key_source;
};
std::optional<CatalogBinding> catalog;
std::optional<Variant> hud_key_source;
std::optional<Variant> spell_owner;
std::optional<Variant> interact_owner;
#ifdef NWNANALOG_STANDALONE
std::optional<Variant> cursor_owner;
#endif
std::optional<Variant> chat_owner;
std::optional<Variant> menu_owner;

// Read the actual gameplay commands on demand, including child slots requested by
// CX during navigation or pin validation. Only the current session can supply them.
int self_action(int64_t source, uint32_t actor, const char* key, int64_t param, int spell,
                int cls, int domain, int meta, int spontaneous, int activate) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !menu_owner || !key ||
      static_cast<int64_t>(object_id(menu_owner->data)) != source || !object_from_id(source)) return -1;
  Variant player(static_cast<int64_t>(actor)), handler(key), raw(param), id(static_cast<int64_t>(spell)),
          class_index(static_cast<int64_t>(cls)), domain_level(static_cast<int64_t>(domain)),
          metamagic(static_cast<int64_t>(meta)), convert(static_cast<int64_t>(spontaneous)), fire(static_cast<int64_t>(activate));
  GDExtensionConstVariantPtr args[] = {player.data, handler.data, raw.data, id.data, class_index.data,
                                     domain_level.data, metamagic.data, convert.data, fire.data};
  const auto value = Variant(*menu_owner, "self_action", args, 9).integer();
  return value == 0 || value == 1 ? static_cast<int>(value) : -1;
 } catch (...) { return -1; }
}

int item_slots(int64_t owner, int parent, void* state, ItemSlot emit) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !menu_owner ||
      static_cast<int64_t>(object_id(menu_owner->data)) != owner || !object_from_id(owner)) return -1;
  Variant key(static_cast<int64_t>(parent));
  GDExtensionConstVariantPtr args[] = {key.data};
  Variant slots(*menu_owner, "get_slots", args, 1);
  if (type_of(slots.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto count = Variant(slots, "size", nullptr, 0).integer();
  if (count < 0 || count > 8) return -1;
  for (int i = 0; i < count; ++i) {
   Variant row(slots, i);
   if (type_of(row.data) != GDEXTENSION_VARIANT_TYPE_ARRAY || Variant(row, "size", nullptr, 0).integer() != 13) return -1;
   Variant slot(row, 0), label(row, 1), icon(row, 2), uses(row, 3), disabled(row, 4), verb(row, 5),
           param(row, 6), child(row, 7), action(row, 8), cls(row, 9), domain(row, 10), meta(row, 11), spontaneous(row, 12);
   if (type_of(label.data) != GDEXTENSION_VARIANT_TYPE_STRING || type_of(icon.data) != GDEXTENSION_VARIANT_TYPE_STRING ||
       type_of(uses.data) != GDEXTENSION_VARIANT_TYPE_STRING || type_of(verb.data) != GDEXTENSION_VARIANT_TYPE_STRING ||
       cls.integer() < 0 || cls.integer() > 255 || domain.integer() < 0 || domain.integer() > 255 ||
       meta.integer() < 0 || meta.integer() > 255 || spontaneous.integer() < 0 || spontaneous.integer() > 1 ||
       slot.integer() < 0 || slot.integer() >= 8 || action.integer() <= 0 || action.integer() > INT32_MAX ||
       disabled.integer() < 0 || disabled.integer() > 1 || child.integer() < 0 || child.integer() > 1) return -1;
   if (emit(state, static_cast<int>(slot.integer()), Text(label.data).bytes().c_str(), Text(icon.data).bytes().c_str(),
            Text(uses.data).bytes().c_str(), static_cast<int>(disabled.integer()), Text(verb.data).bytes().c_str(),
            param.integer(), static_cast<int>(child.integer()), static_cast<int>(action.integer()),
            static_cast<int>(cls.integer()), static_cast<int>(domain.integer()), static_cast<int>(meta.integer()),
            static_cast<int>(spontaneous.integer()))) return -1;
  }
  return static_cast<int>(count);
 } catch (...) { return -1; }
}

bool current_window_owner(std::optional<Variant>& owner, int64_t view) {
 return GetCurrentThreadId() == owner_thread && owner &&
        static_cast<int64_t>(object_id(owner->data)) == view && object_from_id(object_id(owner->data));
}

int window_key(std::optional<Variant>& owner, int64_t view, const char* name) noexcept {
 try {
  if (!name || !current_window_owner(owner, view)) return -1;
  Variant key(name);
  GDExtensionConstVariantPtr args[] = {key.data};
  Variant value(*owner, "window_key", args, 1);
  if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_INT) return -1;
  auto code = value.integer();
  return code >= 0 && code <= INT_MAX ? static_cast<int>(code) : -1;
 } catch (...) { return -1; }
}

int window_text(Variant& value, char* dst, int capacity) {
 if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_STRING || capacity < 0 || (capacity && !dst)) return -1;
 const auto text = Text(value.data).bytes();
 if (text.empty()) return 0;
 if (text.size() >= INT32_MAX) return -1;
 const int required = static_cast<int>(text.size()) + 1;
 if (capacity >= required) std::memcpy(dst, text.c_str(), required);
 return required;
}

int key_label(std::optional<Variant>& owner, const char* method, int64_t view, int code, char* name, int capacity) noexcept {
 try {
  if (!current_window_owner(owner, view) || capacity < 0 || (capacity && !name)) return -1;
  Variant key(static_cast<int64_t>(code));
  GDExtensionConstVariantPtr args[] = {key.data};
  Variant label(*owner, method, args, 1);
  return window_text(label, name, capacity);
 } catch (...) { return -1; }
}

int64_t hud_window_owner(GDExtensionConstVariantPtr keys) {
 const auto id = object_id(keys);
 auto source = object_from_id(id);
 return source && cast_object(source, class_tag(Name("RefCounted").data)) ? static_cast<int64_t>(id) : 0;
}

int hud_window_key(int64_t owner, const char* name) noexcept {
 return window_key(hud_key_source, owner, name);
}

int hud_window_name(int64_t owner, int code, char* name, int capacity) noexcept {
 return key_label(hud_key_source, "window_key_name", owner, code, name, capacity);
}

int pre_main_window_key(int64_t owner, const char* name) noexcept {
 return catalog && catalog->pre_main ? window_key(catalog->key_source, owner, name) : -1;
}

int pre_main_window_name(int64_t owner, int code, char* name, int capacity) noexcept {
 return catalog && catalog->pre_main ?
        key_label(catalog->key_source, "window_key_name", owner, code, name, capacity) : -1;
}

#ifdef NWNANALOG_STANDALONE
int window_key_down(std::optional<Variant>& owner, int64_t view, int code) noexcept {
 try {
  if (code <= 0 || !current_window_owner(owner, view)) return 0;
  Variant key(static_cast<int64_t>(code));
  GDExtensionConstVariantPtr args[] = {key.data};
  Variant state(*owner, "window_key_down", args, 1);
  return type_of(state.data) == GDEXTENSION_VARIANT_TYPE_INT && state.integer() == 1 ? 1 : 0;
 } catch (...) { return 0; }
}

int pre_main_key_down(int64_t view, int code) noexcept {
 return catalog && catalog->pre_main ? window_key_down(catalog->key_source, view, code) : 0;
}

int spell_key_down(int64_t view, int code) noexcept {
 return window_key_down(spell_owner, view, code);
}
#endif

int pre_main_copy(int64_t owner, const char* text) noexcept {
 try {
  if (!text || !catalog || !catalog->pre_main || !current_window_owner(catalog->key_source, owner)) return -1;
  Variant content(text);
  GDExtensionConstVariantPtr args[] = {content.data};
  return Variant(*catalog->key_source, "copy_text", args, 1).integer() == 1 ? 1 : 0;
 } catch (...) { return -1; }
}

int pre_main_paste(int64_t owner, char* dst, int capacity) noexcept {
 try {
  if (!catalog || !catalog->pre_main || !current_window_owner(catalog->key_source, owner)) return -1;
  Variant value(*catalog->key_source, "paste_text", nullptr, 0);
  return window_text(value, dst, capacity);
 } catch (...) { return -1; }
}

int spell_window_key(int64_t view, const char* name) noexcept {
 return window_key(spell_owner, view, name);
}

int spell_window_name(int64_t view, int code, char* name, int capacity) noexcept {
 return key_label(spell_owner, "window_key_name", view, code, name, capacity);
}

int interact_window_key(int64_t view, const char* name) noexcept {
 return window_key(interact_owner, view, name);
}

int interact_window_name(int64_t view, int code, char* name, int capacity) noexcept {
 return key_label(interact_owner, "window_key_name", view, code, name, capacity);
}

int interact_game_text(int64_t view, int ref, char* name, int capacity) noexcept {
 return key_label(interact_owner, "game_key_text", view, ref, name, capacity);
}

int spell_target(int64_t view, uint32_t id, int* type, int* attitude, float* xyz, char* name, int capacity) noexcept {
 try {
  if (!current_window_owner(spell_owner, view)) return -1;
  Variant oid(static_cast<int64_t>(id));
  GDExtensionConstVariantPtr args[] = {oid.data};
  Variant row(*spell_owner, "target", args, 1);
  if (type_of(row.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  auto count = Variant(row, "size", nullptr, 0).integer();
  if (count == 0) return 0;
  if (count != 4) return -1;
  Variant kind(row, 0), reaction(row, 1), label(row, 2), point(row, 3);
  if (type_of(label.data) != GDEXTENSION_VARIANT_TYPE_STRING ||
      type_of(point.data) != GDEXTENSION_VARIANT_TYPE_VECTOR3 ||
      kind.integer() < 0 || kind.integer() > 255 || reaction.integer() < 0 || reaction.integer() > 255) return -1;
  *type = static_cast<int>(kind.integer());
  *attitude = static_cast<int>(reaction.integer());
  as_vector3(xyz, point.data);
  auto text = Text(label.data).bytes();
  if (text.size() >= INT32_MAX) return -1;
  const int required = static_cast<int>(text.size()) + 1;
  if (capacity >= required) std::memcpy(name, text.c_str(), required);
  return required;
 } catch (...) { return -1; }
}

bool current_chat(int64_t view) {
 return GetCurrentThreadId() == owner_thread && chat_owner &&
        static_cast<int64_t>(object_id(chat_owner->data)) == view && object_from_id(object_id(chat_owner->data));
}

int chat_area(int64_t view, uint32_t* self, float* origin, void* context, ChatCreature emit) noexcept {
 try {
  if (!current_chat(view)) return -1;
  Variant area(*chat_owner, "completion_area", nullptr, 0);
  if (type_of(area.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  Variant id(area, 0), point(area, 1), rows(area, 2);
  if (id.integer() < 0 || id.integer() > UINT32_MAX || type_of(point.data) != GDEXTENSION_VARIANT_TYPE_VECTOR3 ||
      type_of(rows.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  *self = static_cast<uint32_t>(id.integer());
  as_vector3(origin, point.data);
  const auto count = Variant(rows, "size", nullptr, 0).integer();
  for (int i = 0; i < count; ++i) {
   Variant row(rows, i), actor(row, 0), visible(row, 1), name(row, 2), pos(row, 3);
   if (actor.integer() < 0 || actor.integer() > UINT32_MAX || type_of(visible.data) != GDEXTENSION_VARIANT_TYPE_BOOL ||
       type_of(name.data) != GDEXTENSION_VARIANT_TYPE_STRING || type_of(pos.data) != GDEXTENSION_VARIANT_TYPE_VECTOR3) return -1;
   float xyz[3];
   as_vector3(xyz, pos.data);
   const auto text = Text(name.data).bytes();
   if (emit(context, static_cast<uint32_t>(actor.integer()), booleanize(visible.data), text.c_str(), xyz)) return -1;
  }
  return static_cast<int>(count);
 } catch (...) { return -1; }
}

int read_ui_label(int64_t view, uint32_t ref, char* buffer, int capacity, const char* source) noexcept {
 try {
  if (!current_chat(view)) return -1;
  Variant key(static_cast<int64_t>(ref));
  GDExtensionConstVariantPtr args[] = {key.data};
  Variant label(*chat_owner, source, args, 1);
  if (type_of(label.data) != GDEXTENSION_VARIANT_TYPE_STRING) return -1;
  const auto bytes = Text(label.data).bytes();
  if (bytes.size() > INT32_MAX) return -1;
  if (bytes.size() <= static_cast<size_t>(capacity)) std::memcpy(buffer, bytes.data(), bytes.size());
  return static_cast<int>(bytes.size());
 } catch (...) { return -1; }
}

int chat_label(int64_t view, uint32_t ref, char* buffer, int capacity) noexcept {
 if (ref < 66751 || ref > 66756) return -1;
 return read_ui_label(view, ref, buffer, capacity, "channel_label");
}

int nui_label(int64_t view, uint32_t ref, char* buffer, int capacity) noexcept {
 return read_ui_label(view, ref, buffer, capacity, "nui_label");
}

// Return the UTF-8 byte count, -1 for unavailable, or -2 on callback failure.
int nui_appearance_text(Variant& result, char* buffer, int capacity) {
 if (type_of(result.data) == GDEXTENSION_VARIANT_TYPE_INT && result.integer() == -1) return -1;
 if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_STRING) return -2;
 const auto bytes = Text(result.data).bytes();
 if (bytes.size() > INT32_MAX) return -2;
 if (bytes.size() <= static_cast<size_t>(capacity)) std::memcpy(buffer, bytes.data(), bytes.size());
 return static_cast<int>(bytes.size());
}

int nui_appearance_resource(int64_t view, int row, int body, char* buffer, int capacity) noexcept {
 try {
  if (!current_chat(view) || row < 0 || (body != 0 && body != 1) || !buffer || capacity <= 0) return -2;
  Variant index(static_cast<int64_t>(row)), kind(static_cast<int64_t>(body));
  GDExtensionConstVariantPtr args[] = {index.data, kind.data};
  Variant name(*chat_owner, "nui_appearance_resource", args, 2);
  return nui_appearance_text(name, buffer, capacity);
 } catch (...) { return -2; }
}

int nui_effect_rows(int64_t view) noexcept {
 try {
  if (!current_chat(view)) return -2;
  const auto count = Variant(*chat_owner, "nui_effect_rows", nullptr, 0).integer();
  return count >= -1 && count <= INT32_MAX ? static_cast<int>(count) : -2;
 } catch (...) { return -2; }
}

int nui_effect(int64_t view, int appearance, uint16_t row, uint8_t part, int mute,
               char* root, char* impact, char* head, char* texture, int capacity, int* has_alpha, float* alpha,
               int* has_vector, float* tint, int* orient, void** pulse, NuiProgramInput* light) noexcept {
 try {
  if (!current_chat(view) || appearance < 0 || appearance > UINT16_MAX || (mute != 0 && mute != 1) ||
      !root || !impact || !head || !texture || capacity <= 0 || !has_alpha || !alpha || !has_vector || !tint || !orient || !pulse || *pulse ||
      !light || light->count < 0 || light->count > INT32_MAX / 2 || (light->count && !light->prior) ||
      !light->attached || !light->model || !light->clip || !light->anchor || !light->head) return -1;
  Variant prior(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY);
  for (int i = 0; i < light->count * 2; ++i) prior.append(Variant(static_cast<int64_t>(light->prior[i])));
  Variant actor(static_cast<int64_t>(appearance)), index(static_cast<int64_t>(row)),
          slot(static_cast<int64_t>(part)), muted(mute != 0);
  GDExtensionConstVariantPtr args[] = {actor.data, index.data, slot.data, muted.data, prior.data};
  Variant result(*chat_owner, "nui_effect", args, 5);
  if (type_of(result.data) == GDEXTENSION_VARIANT_TYPE_INT && result.integer() == -1) return 0;
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto fields = Variant(result, "size", nullptr, 0).integer();
  if (fields != 13 && fields != 14) return -1;
  auto resource = [&](const Variant& source, int field, char* dst) {
   Variant name(source, field);
   dst[0] = 0;
   const int length = window_text(name, dst, capacity);
   return length >= 0 && length <= capacity;
  };
  auto flag = [&](int field, int* dst) {
   const auto value = Variant(result, field).integer();
   if (value != 0 && value != 1) return false;
   *dst = static_cast<int>(value);
   return true;
  };
  auto scalar = [&](const Variant& source, int field, float* dst) {
   Variant value(source, field);
   if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_FLOAT) return false;
   double n;
   as_double(&n, value.data);
   if (!std::isfinite(n) || std::abs(n) > FLT_MAX) return false;
   *dst = static_cast<float>(n);
   return true;
  };
  if (!resource(result, 0, root) || !resource(result, 1, impact) || !resource(result, 2, head) || !resource(result, 10, texture) ||
      !flag(3, has_alpha) || !scalar(result, 4, alpha) ||
      !flag(5, has_vector) || !scalar(result, 6, tint) || !scalar(result, 7, tint + 1) || !scalar(result, 8, tint + 2) || !flag(9, orient)) return -1;
  int highlight, freeze;
  if (!flag(11, &highlight) || !flag(12, &freeze) || (highlight && !*has_vector)) return -1;
  light->highlight = static_cast<uint8_t>(highlight);
  light->freeze = static_cast<uint8_t>(freeze);
  if (fields == 14) {
   auto owner = std::make_unique<Variant>(result, 13);
   if (type_of(owner->data) == GDEXTENSION_VARIANT_TYPE_ARRAY) {
    if (Variant(*owner, "size", nullptr, 0).integer() != 9 ||
        !resource(*owner, 0, light->model) || !*light->model || !resource(*owner, 1, light->clip) || !*light->clip ||
        !scalar(*owner, 2, &light->speed) || !resource(*owner, 3, light->anchor) || !*light->anchor ||
        !resource(*owner, 4, light->head) || !scalar(*owner, 5, &light->forward) || !scalar(*owner, 6, &light->up)) return -1;
    const auto scope = Variant(*owner, 7).integer();
    Variant states(*owner, 8);
    if (scope < 0 || scope > UINT8_MAX || type_of(states.data) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY ||
        Variant(states, "size", nullptr, 0).integer() != light->count + 1) return -1;
    for (int i = 0; i <= light->count; ++i) {
     const auto attached = Variant(states, i).integer();
     if (attached != 0 && attached != 1) return -1;
     light->attached[i] = static_cast<uint8_t>(attached);
    }
    light->scope = static_cast<int>(scope);
    return 1;
   }
   if (type_of(owner->data) != GDEXTENSION_VARIANT_TYPE_OBJECT) return -1;
   auto object = object_from_id(object_id(owner->data));
   if (!object || !cast_object(object, class_tag(Name("RefCounted").data))) return -1;
   *pulse = owner.release();
  }
  return 1;
 } catch (...) { return -1; }
}

int nui_creature_count(int64_t view, uint32_t id) noexcept {
 try {
  if (!current_chat(view)) return -1;
  Variant oid(static_cast<int64_t>(id));
  GDExtensionConstVariantPtr args[] = {oid.data};
  const auto count = Variant(*chat_owner, "nui_creature_count", args, 1).integer();
  return count >= 0 && count <= INT32_MAX ? static_cast<int>(count) : -1;
 } catch (...) { return -1; }
}

int nui_creature_idle(int64_t view, uint32_t id, char* buffer, int capacity) noexcept {
 try {
  if (!current_chat(view) || !buffer || capacity <= 0) return -2;
  Variant oid(static_cast<int64_t>(id));
  GDExtensionConstVariantPtr args[] = {oid.data};
  Variant result(*chat_owner, "nui_creature_idle", args, 1);
  return nui_appearance_text(result, buffer, capacity);
 } catch (...) { return -2; }
}

// The caller releases this exact array immediately after the synchronous
// viewport build. No preview state is stored on the actor or chat session.
int nui_armor(int64_t view, const uint32_t* id, int appearance, const uint16_t* models, const uint8_t* colors,
              const uint8_t* part_colors, int cloak_row, const uint16_t* cloak_colors, void** output) noexcept {
 try {
  const bool armor = models != nullptr;
  if (!current_chat(view) || !output || *output || armor != (colors != nullptr) || armor != (part_colors != nullptr) ||
      cloak_row < -1 || cloak_row > UINT16_MAX || (cloak_row >= 0) != (cloak_colors != nullptr) ||
      (id && !armor && !cloak_colors)) return -1;
  Variant oid(id);
  Variant row(static_cast<int64_t>(appearance)), parts(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY),
          dyes(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY), part_dyes(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY),
          cloak(static_cast<int64_t>(cloak_row)), cloak_dyes(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY);
  if (armor) {
   for (int i = 0; i < 19; ++i) parts.append(Variant(static_cast<int64_t>(models[i])));
   for (int i = 0; i < 6; ++i) dyes.append(Variant(static_cast<int64_t>(colors[i])));
   for (int i = 0; i < 114; ++i) part_dyes.append(Variant(static_cast<int64_t>(part_colors[i])));
  }
  if (cloak_colors)
   for (int i = 0; i < 6; ++i) cloak_dyes.append(Variant(static_cast<int64_t>(cloak_colors[i])));
  GDExtensionConstVariantPtr args[] = {oid.data, parts.data, dyes.data, part_dyes.data, cloak.data, cloak_dyes.data, row.data};
  auto result = std::make_unique<Variant>(*chat_owner, "nui_armored_models", args, 7);
  if (type_of(result->data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto count = Variant(*result, "size", nullptr, 0).integer();
  if (count == 0) return 0;
  if (count < 0 || count > INT32_MAX) return -1;
  *output = result.release();
  return static_cast<int>(count);
 } catch (...) { return -1; }
}

void release_nui_armor(void* rows) noexcept { delete static_cast<Variant*>(rows); }

int nui_creature_piece(int64_t view, const uint32_t* id, const void* dressed, int index, char* model, char* anchor, float* scale,
                       int* follow, char* bitmap, int* is_plt, char* envmap, int* parent, int* graft,
                       char* item_palette, int capacity, int32_t* rows, int* row_count, int* scope, int* equipment_slot, int* optional_anchor, int* primary) noexcept {
 try {
  if (!current_chat(view) || index < 0 || !model || !anchor || !scale || !follow || !bitmap || !is_plt ||
      !envmap || !parent || !graft || !item_palette || capacity <= 0 || !rows || !row_count || !scope || !equipment_slot || !optional_anchor || !primary) return -1;
  Variant oid(id);
  Variant part(static_cast<int64_t>(index));
  GDExtensionConstVariantPtr args[] = {oid.data, part.data, dressed ? static_cast<const Variant*>(dressed)->data : nullptr};
  Variant result(*chat_owner, "nui_creature_piece", args, dressed ? 3 : 2);
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY ||
      Variant(result, "size", nullptr, 0).integer() != 15) return -1;
  const auto optional = Variant(result, 13).integer();
  const auto core = Variant(result, 14).integer();
  if (optional < 0 || optional > 1 || core < 0 || core > 1) return -1;
  *primary = static_cast<int>(core);
  *optional_anchor = static_cast<int>(optional);
  auto text = [&](int field, char* output) {
   Variant value(result, field);
   output[0] = 0;
   int length = window_text(value, output, capacity);
   return length >= 0 && length <= capacity;
  };
  if (!text(0, model) || !*model || !text(1, anchor) || !text(4, bitmap) ||
      !text(6, envmap) || !text(9, item_palette)) return -1;
  Variant size(result, 2), palette(result, 10);
  if (type_of(size.data) != GDEXTENSION_VARIANT_TYPE_FLOAT ||
      type_of(palette.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  double value;
  as_double(&value, size.data);
  *scale = static_cast<float>(value);
  const auto follows = Variant(result, 3).integer(), plt = Variant(result, 5).integer(),
             owner = Variant(result, 7).integer(), grafted = Variant(result, 8).integer(),
             visual = Variant(result, 11).integer(), slot = Variant(result, 12).integer(),
             count = Variant(palette, "size", nullptr, 0).integer();
  if (!std::isfinite(*scale) || follows < 0 || follows > 1 || plt < 0 || plt > 1 || grafted < 0 || grafted > 1 ||
      owner < INT32_MIN || owner > INT32_MAX || visual < INT32_MIN || visual > INT32_MAX || slot < 0 || slot > INT32_MAX ||
      (count != 0 && count != 10)) return -1;
  *follow = static_cast<int>(follows);
  *is_plt = static_cast<int>(plt);
  *parent = static_cast<int>(owner);
  *graft = static_cast<int>(grafted);
  *scope = static_cast<int>(visual);
  *equipment_slot = static_cast<int>(slot);
  *row_count = static_cast<int>(count);
  for (int i = 0; i < *row_count; ++i) {
   const auto row = Variant(palette, i).integer();
   if (row < INT32_MIN || row > INT32_MAX) return -1;
   rows[i] = static_cast<int32_t>(row);
  }
  return 1;
 } catch (...) { return -1; }
}

// A null column asks for the physical row count.
int nui_appearance(int64_t view, int row, const char* column, char* buffer, int capacity) noexcept {
 try {
  if (!current_chat(view)) return -2;
  if (column ? (row < 0 || !*column || !buffer || capacity <= 0) : (row != -1 || buffer || capacity != 0))
   return -2;
  Variant index(static_cast<int64_t>(row)), name(column ? column : "");
  GDExtensionConstVariantPtr args[] = {index.data, name.data};
  Variant result(*chat_owner, "nui_appearance", args, 2);
  if (column) return nui_appearance_text(result, buffer, capacity);
  const auto count = result.integer();
  return count >= -1 && count <= INT32_MAX ? static_cast<int>(count) : -2;
 } catch (...) { return -2; }
}

// A Node Variant does not keep a freed Node alive. Check the instance ID
// before calling, even if the gameplay rig disappeared without unbinding.
struct ActorEvents {
 int generation;
 int64_t serial;
 Variant rig;
 ActorEvents(int gen, int64_t binding, GDExtensionConstVariantPtr owner)
     : generation(gen), serial(binding), rig(owner) {}
 bool live() {
  return object_from_id(object_id(rig.data)) && !booleanize(Variant(rig, "is_queued_for_deletion", nullptr, 0).data);
 }
};
std::unordered_map<int64_t, ActorEvents> actor_events;

// Retain the packed array's shared storage while the host borrows its elements.
struct PackedInput {
 alignas(8) uint8_t data[16];
 GDExtensionVariantType kind;
 int count;
 PackedInput(GDExtensionConstVariantPtr arg, GDExtensionTypeFromVariantConstructorFunc convert) {
  Variant value(arg);
  kind = type_of(value.data);
  const auto length = Variant(value, "size", nullptr, 0).integer();
  if (length < 0 || length > INT32_MAX) throw std::runtime_error("Alloy trigger array length exceeds Int32");
  count = static_cast<int>(length);
  convert(data, value.data);
 }
 const int32_t* indices() const {
  if (kind != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY) throw std::runtime_error("Expected Int32 array");
  return count ? index_at(data, 0) : nullptr;
 }
 ~PackedInput() { destructor(kind)(data); }
 PackedInput(const PackedInput&) = delete;
};

int interact_game_keys(int64_t view, int32_t* destination, int capacity) noexcept {
 try {
  if (capacity < 0 || (capacity && !destination) || !current_window_owner(interact_owner, view)) return -1;
  Variant fields(*interact_owner, "game_key_inputs", nullptr, 0);
  if (type_of(fields.data) != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY) return -1;
  PackedInput input(fields.data, as_indices);
  if (input.count > 0 && input.count <= capacity)
   std::memcpy(destination, input.indices(), sizeof(int32_t) * input.count);
  return input.count;
 } catch (...) { return -1; }
}

int interact_game_cell(int64_t view, const char* row, const char* column, int32_t* value) noexcept {
 try {
  if (!row || !column || !value || !current_window_owner(interact_owner, view)) return -1;
  Variant label(row), field(column);
  GDExtensionConstVariantPtr args[] = {label.data, field.data};
  Variant cell(*interact_owner, "game_key_cell", args, 2);
  if (type_of(cell.data) != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY) return -1;
  PackedInput input(cell.data, as_indices);
  if (input.count != 2) return -1;
  *value = input.indices()[1];
  return input.indices()[0];
 } catch (...) { return -1; }
}

#ifdef NWNANALOG_STANDALONE
int menu_store_input(int64_t source, int32_t* destination, int capacity) noexcept {
 try {
  if (!destination || capacity <= 0 || !current_window_owner(menu_owner, source)) return -1;
  Variant facts(*menu_owner, "menu_store_input", nullptr, 0);
  if (type_of(facts.data) != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY) return -1;
  PackedInput input(facts.data, as_indices);
  if (input.count != capacity) return -1;
  std::memcpy(destination, input.indices(), sizeof(int32_t) * input.count);
  return input.count;
 } catch (...) { return -1; }
}
#endif

int nui_world_item(int64_t view, uint32_t item, NuiWorldItemInput* out,
                   char* name, int capacity, int* length, int* stack) noexcept {
 try {
  if (!current_chat(view) || !out) return -1;
  if (name ? (!length || !stack || capacity <= 0) : (length || stack || capacity)) return -1;
  Variant oid(static_cast<int64_t>(item));
  GDExtensionConstVariantPtr args[] = {oid.data};
  Variant result(*chat_owner, name ? "nui_card_world_item" : "nui_world_item", args, 1);
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto count = Variant(result, "size", nullptr, 0).integer();
  if (!count) return 0;
  if (count != (name ? 12 : 10)) return -1;
  if (name) {
   Variant title(result, 10), quantity(result, 11);
   if (type_of(quantity.data) != GDEXTENSION_VARIANT_TYPE_INT ||
       quantity.integer() < INT32_MIN || quantity.integer() > INT32_MAX) return -1;
   *length = nui_appearance_text(title, name, capacity);
   if (*length < 0) return -1;
   *stack = static_cast<int>(quantity.integer());
  }
  NuiWorldItemInput data{};
  data.owner_native = Variant(result, 0).integer();
  data.owner_known = Variant(result, 1).integer();
  data.item_native = Variant(result, 2).integer();
  data.item_known = Variant(result, 3).integer();
  const auto owner = Variant(result, 4).integer(), slot = Variant(result, 5).integer(),
             base = Variant(result, 6).integer(), gender = Variant(result, 7).integer();
  // Zero slot means a loose item. No wearer fields may accompany that admission.
  if (slot == 0 ? (owner || data.owner_native || data.owner_known)
                : (data.owner_native <= 0 || data.owner_known <= 0)) return -1;
  if (data.item_native <= 0 || data.item_known <= 0 ||
      owner < 0 || owner > UINT32_MAX || slot < 0 || slot > UINT32_MAX ||
      base < 0 || base > INT32_MAX || gender < 0 || gender > UINT8_MAX) return -1;
  data.owner = static_cast<uint32_t>(owner);
  data.slot = static_cast<uint32_t>(slot);
  data.base_item = static_cast<int32_t>(base);
  data.gender = static_cast<int32_t>(gender);
  Variant models(result, 8), colors(result, 9);
  if (type_of(models.data) != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY ||
      type_of(colors.data) != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY) return -1;
  PackedInput parts(models.data, as_indices), dyes(colors.data, as_indices);
  if (parts.count <= 0 || parts.count > 19 || dyes.count > 6) return -1;
  data.model_count = parts.count;
  data.color_count = dyes.count;
  const auto* words = parts.indices();
  const auto* bytes = dyes.indices();
  for (int i = 0; i < parts.count; ++i) {
   if (words[i] < 0 || words[i] > UINT16_MAX) return -1;
   data.models[i] = static_cast<uint16_t>(words[i]);
  }
  for (int i = 0; i < dyes.count; ++i) {
   if (bytes[i] < 0 || bytes[i] > UINT8_MAX) return -1;
   data.colors[i] = static_cast<uint8_t>(bytes[i]);
  }
  *out = data;
  return 1;
 } catch (...) { return -1; }
}

int nui_hand(int64_t view, const uint32_t* actor_id, int appearance, uint32_t slot, int base_item, char* anchor, int capacity,
             float* scale, int* occupies_both) noexcept {
 try {
  if (!current_chat(view) || !anchor || capacity <= 0 || !scale || !occupies_both) return -1;
  Variant actor(actor_id);
  Variant row(static_cast<int64_t>(appearance)),
          hand(static_cast<int64_t>(slot)), base(static_cast<int64_t>(base_item));
  GDExtensionConstVariantPtr args[] = {actor.data, row.data, hand.data, base.data};
  Variant result(*chat_owner, "nui_hand", args, 4);
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY ||
      Variant(result, "size", nullptr, 0).integer() != 3) return -1;
  Variant name(result, 0), size(result, 1), both(result, 2);
  const int length = window_text(name, anchor, capacity);
  if (length <= 0 || length > capacity || type_of(size.data) != GDEXTENSION_VARIANT_TYPE_FLOAT ||
      type_of(both.data) != GDEXTENSION_VARIANT_TYPE_BOOL) return -1;
  double value;
  as_double(&value, size.data);
  *scale = static_cast<float>(value);
  *occupies_both = booleanize(both.data) ? 1 : 0;
  return std::isfinite(*scale) ? 1 : -1;
 } catch (...) { return -1; }
}

int nui_look_row(int64_t view, int base_item, char* default_icon, int capacity,
                 int* visual_rows, int* cloak_rows, int* model_type, char* item_class, uint32_t* equip_slots) noexcept {
 try {
  if (!current_chat(view) || !default_icon || capacity <= 0 || !visual_rows || !cloak_rows ||
      !model_type || !item_class || !equip_slots) return -1;
  Variant base(static_cast<int64_t>(base_item));
  GDExtensionConstVariantPtr args[] = {base.data};
  Variant result(*chat_owner, "nui_look_row", args, 1);
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY || Variant(result, "size", nullptr, 0).integer() != 7)
   return -1;
  Variant known(result, 0), icon(result, 1), prefix(result, 5);
  const auto visual = Variant(result, 2).integer(), cloaks = Variant(result, 3).integer();
  const auto type = Variant(result, 4).integer(), slots = Variant(result, 6).integer();
  if (slots < 0 || slots > UINT32_MAX) return -1;
  if (type_of(known.data) != GDEXTENSION_VARIANT_TYPE_BOOL || type_of(icon.data) != GDEXTENSION_VARIANT_TYPE_STRING ||
      type_of(prefix.data) != GDEXTENSION_VARIANT_TYPE_STRING || type < -1 || type > 255 ||
      visual < -1 || visual > INT_MAX || cloaks < -1 || cloaks > INT_MAX) return -1;
  const bool found = booleanize(known.data);
  if (found) {
   const auto text = Text(icon.data).bytes();
   const auto item = Text(prefix.data).bytes();
   if (text.size() >= static_cast<size_t>(capacity) || item.size() >= static_cast<size_t>(capacity)) return -1;
   std::memcpy(default_icon, text.c_str(), text.size() + 1);
   std::memcpy(item_class, item.c_str(), item.size() + 1);
  }
  *model_type = static_cast<int>(type);
  *equip_slots = static_cast<uint32_t>(slots);
  *visual_rows = static_cast<int>(visual);
  *cloak_rows = static_cast<int>(cloaks);
  return found ? 1 : 0;
 } catch (...) { return -1; }
}

int nui_look_world(int64_t view, int base_item, const uint16_t* models, const uint8_t* colors,
                   int need_name, char* special, int capacity, int32_t* rows, int row_capacity, int* row_count) noexcept {
 try {
  if (!current_chat(view) || !models || !colors || (need_name != 0 && need_name != 1) ||
      !special || capacity <= 0 || !rows || row_capacity <= 0 || !row_count) return -1;
  Variant base(static_cast<int64_t>(base_item)), requested(static_cast<int64_t>(need_name));
  Variant parts(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY), dyes(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY);
  for (int i = 0; i < 19; ++i) parts.append(Variant(static_cast<int64_t>(models[i])));
  for (int i = 0; i < 6; ++i) dyes.append(Variant(static_cast<int64_t>(colors[i])));
  GDExtensionConstVariantPtr args[] = {base.data, parts.data, dyes.data, requested.data};
  Variant result(*chat_owner, "nui_look_world", args, 4);
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto count = Variant(result, "size", nullptr, 0).integer();
  if (!count) return 0;
  if (count != 2) return -1;
  Variant name(result, 0), palette(result, 1);
  if (type_of(name.data) != GDEXTENSION_VARIANT_TYPE_STRING ||
      type_of(palette.data) != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY) return -1;
  const auto bytes = Text(name.data).bytes();
  PackedInput values(palette.data, as_indices);
  if (bytes.size() >= static_cast<size_t>(capacity) || values.count > row_capacity) return -1;
  std::memcpy(special, bytes.c_str(), bytes.size() + 1);
  if (values.count) std::memcpy(rows, values.indices(), sizeof(int32_t) * values.count);
  *row_count = values.count;
  return 1;
 } catch (...) { return -1; }
}

int nui_look_icon(int64_t view, int base_item, int gender, int visual_effect,
                  const uint16_t* models, const uint8_t* colors, const uint8_t* part_colors,
                  int* kind, int* w, int* h, char* names, int layer_capacity,
                  int32_t* rows, int row_capacity, int* row_count, uint32_t item, int* can_rotate) noexcept {
 try {
  if (!current_chat(view) || !kind || !w || !h || !can_rotate || gender < 0 || gender > UINT8_MAX ||
      !names || layer_capacity <= 0 || row_capacity < 0 || (row_capacity && !rows) || !row_count) return -1;
  if (!item && (!models || !colors || !part_colors)) return -1;
  *can_rotate = 0;
  Variant result = [&]() -> Variant {
   Variant sex(static_cast<int64_t>(gender));
   if (item) {
    Variant oid(static_cast<int64_t>(item));
    GDExtensionConstVariantPtr args[] = {oid.data, sex.data};
    return Variant(*chat_owner, "nui_world_item", args, 2);
   }
   Variant base(static_cast<int64_t>(base_item)), effect(static_cast<int64_t>(visual_effect));
   Variant parts(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY), dyes(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY),
           part_dyes(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY);
   for (int i = 0; i < 19; ++i) parts.append(Variant(static_cast<int64_t>(models[i])));
   for (int i = 0; i < 6; ++i) dyes.append(Variant(static_cast<int64_t>(colors[i])));
   for (int i = 0; i < 114; ++i) part_dyes.append(Variant(static_cast<int64_t>(part_colors[i])));
   GDExtensionConstVariantPtr args[] = {base.data, sex.data, effect.data, parts.data, dyes.data, part_dyes.data};
   return Variant(*chat_owner, "nui_look_icon", args, 6);
  }();
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto count = Variant(result, "size", nullptr, 0).integer();
  if (!count) { *row_count = 0; return 0; }
  if (count != (item ? 6 : 5)) return -1;
  if (item) {
   const auto rotate = Variant(result, 5).integer();
   if (rotate < 0 || rotate > 1) return -1;
   *can_rotate = static_cast<int>(rotate);
  }
  const auto type = Variant(result, 0).integer(), width = Variant(result, 1).integer(),
             height = Variant(result, 2).integer();
  Variant layers(result, 3), palette(result, 4);
  if (type < INT_MIN || type > INT_MAX || width <= 0 || width > INT_MAX || height <= 0 || height > INT_MAX ||
      type_of(layers.data) != GDEXTENSION_VARIANT_TYPE_ARRAY ||
      type_of(palette.data) != GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY) return -1;
  const auto n = Variant(layers, "size", nullptr, 0).integer();
  if (n <= 0 || n > layer_capacity) return -1;
  PackedInput values(palette.data, as_indices);
  if (values.count > row_capacity) return -1;
  std::vector<std::array<char, 17>> slots(static_cast<size_t>(n));
  for (int i = 0; i < n; ++i) {
   Variant name(layers, i);
   if (type_of(name.data) != GDEXTENSION_VARIANT_TYPE_STRING) return -1;
   const auto bytes = Text(name.data).bytes();
   if (bytes.size() >= slots[i].size()) return -1;
   std::memcpy(slots[i].data(), bytes.c_str(), bytes.size() + 1);
  }
  for (int i = 0; i < n; ++i) std::memcpy(names + 17ull * i, slots[i].data(), 17);
  if (values.count) std::memcpy(rows, values.indices(), sizeof(int32_t) * values.count);
  *kind = static_cast<int>(type);
  *w = static_cast<int>(width);
  *h = static_cast<int>(height);
  *row_count = values.count;
  return static_cast<int>(n);
 } catch (...) { return -1; }
}

// The callback fills the player's pinned buffer. No retained object mirrors.
int mouse_actor(int64_t view, uint8_t* state, uint32_t* target) noexcept {
 try {
  if (!current_window_owner(interact_owner, view) || !state || !target) return -1;
  Variant actor(*interact_owner, "mouse_actor", nullptr, 0);
  if (type_of(actor.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto size = Variant(actor, "size", nullptr, 0).integer();
  if (!size) return 0;
  if (size != 2) return -1;
  const auto ai = Variant(actor, 0).integer(), id = Variant(actor, 1).integer();
  if (ai < 0 || ai > UINT8_MAX || id < 0 || id > UINT32_MAX) return -1;
  *state = static_cast<uint8_t>(ai);
  *target = static_cast<uint32_t>(id);
  return 1;
 } catch (...) { return -1; }
}

int mouse_area(int64_t view, MouseObject* (*borrow)(int)) noexcept {
 try {
  if (!current_window_owner(interact_owner, view) || !borrow) return -1;
  Variant rows(*interact_owner, "mouse_area", nullptr, 0);
  if (type_of(rows.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto count = Variant(rows, "size", nullptr, 0).integer();
  if (count < 0 || count > INT_MAX) return -1;
  if (!count) return 0;
  MouseObject* objects = borrow(static_cast<int>(count));
  if (!objects) return -1;
  for (int i = 0; i < count; ++i) {
   Variant row(rows, i);
   if (type_of(row.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
   const auto size = Variant(row, "size", nullptr, 0).integer();
   const auto id = Variant(row, 0).integer();
   if (id < 0 || id > UINT32_MAX) return -1;
   auto& item = objects[i];
   item = {};
   item.id = static_cast<uint32_t>(id);
   if (size == 1) continue;
   if (size != 5) return -1;
   const auto kind = Variant(row, 1).integer();
   Variant visible(row, 2), highlightable(row, 3), pos(row, 4);
   if (kind < 0 || kind > INT_MAX || type_of(visible.data) != GDEXTENSION_VARIANT_TYPE_BOOL ||
       type_of(highlightable.data) != GDEXTENSION_VARIANT_TYPE_BOOL ||
       type_of(pos.data) != GDEXTENSION_VARIANT_TYPE_VECTOR3) return -1;
   item.kind = static_cast<int>(kind);
   item.visible = booleanize(visible.data);
   item.highlightable = booleanize(highlightable.data);
   as_vector3(item.pos, pos.data);
  }
  return static_cast<int>(count);
 } catch (...) { return -1; }
}

int tab_area(int64_t view, uint32_t id, TabBorrow borrow, float* colors) noexcept {
 try {
  if (!current_window_owner(interact_owner, view) || !borrow || !colors) return -1;
  Variant oid(static_cast<int64_t>(id));
#ifdef NWNANALOG_STANDALONE
  Variant with_party(true);
  GDExtensionConstVariantPtr args[] = {oid.data, with_party.data};
  Variant area(*interact_owner, "tab_area", args, 2);
  constexpr int fields = 3;
#else
  GDExtensionConstVariantPtr args[] = {oid.data};
  Variant area(*interact_owner, "tab_area", args, 1);
  constexpr int fields = 2;
#endif
  auto size = [](Variant& array) -> int64_t {
   if (type_of(array.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
   return Variant(array, "size", nullptr, 0).integer();
  };
  auto read_vector = [](Variant& array, int index, float* xyz) {
   Variant value(array, index);
   if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_VECTOR3) return false;
   as_vector3(xyz, value.data);
   return std::isfinite(xyz[0]) && std::isfinite(xyz[1]) && std::isfinite(xyz[2]);
  };
  if (size(area) != fields) return -1;
  Variant palette(area, 0), rows(area, 1);
  if (size(palette) != 5) return -1;
  for (int i = 0; i < 5; ++i)
   if (!read_vector(palette, i, colors + 3 * i)) return -1;
  const auto count = size(rows);
  if (count < 0 || count > INT_MAX || (id && count > 2)) return -1;
  if (!count) return 0;
#ifdef NWNANALOG_STANDALONE
  Variant members(area, 2);
  const auto n = size(members);
  if (n < 0 || n > INT_MAX) return -1;
  uint32_t* party = nullptr;
  TabObject* objects = borrow(static_cast<int>(count), static_cast<int>(n), &party);
  if (!objects || (n && !party)) return -1;
  for (int i = 0; i < n; ++i) {
   const auto member = Variant(members, i).integer();
   if (member < 0 || member > UINT32_MAX) return -1;
   party[i] = static_cast<uint32_t>(member);
  }
#else
  TabObject* objects = borrow(static_cast<int>(count));
  if (!objects) return -1;
#endif
  for (int i = 0; i < count; ++i) {
   Variant row(rows, i);
   if (size(row) != 11) return -1;
   const auto target = Variant(row, 0).integer(), kind = Variant(row, 1).integer();
   Variant visible(row, 2), highlightable(row, 3);
   const auto ai = Variant(row, 5).integer(), attitude = Variant(row, 6).integer(), combat = Variant(row, 7).integer();
   const auto native = Variant(row, 9).integer(), known = Variant(row, 10).integer();
   auto& item = objects[i];
   if (target < 0 || target > UINT32_MAX || kind < 0 || kind > UINT8_MAX ||
       type_of(visible.data) != GDEXTENSION_VARIANT_TYPE_BOOL || type_of(highlightable.data) != GDEXTENSION_VARIANT_TYPE_BOOL ||
       !read_vector(row, 4, item.pos) || !read_vector(row, 8, item.color) ||
       ai < 0 || ai > UINT16_MAX || attitude < 0 || attitude > UINT8_MAX || combat < 0 || combat > 1 ||
       native < 0 || known < 0) return -1;
   item.id = static_cast<uint32_t>(target);
   item.kind = static_cast<int32_t>(kind);
   item.visible = booleanize(visible.data);
   item.highlightable = booleanize(highlightable.data);
   item.ai_flags = static_cast<int32_t>(ai);
   item.attitude = static_cast<int32_t>(attitude);
   item.combat = static_cast<int32_t>(combat);
   item.native_lifetime = native;
   item.known_lifetime = known;
  }
  return static_cast<int>(count);
 } catch (...) { return -1; }
}

// Borrow the disclosed rows only for this press. The managed receiver copies
// each outline before returning. Nothing here retains a second world or queue.
int interact_area(int64_t view, float* origin, uint32_t* hovered,
                  void* context, InteractThing thing, InteractQueue queued) noexcept {
 try {
  if (!current_window_owner(interact_owner, view) || !origin || !hovered || !thing || !queued) return -1;
  auto size = [](Variant& rows) {
   if (type_of(rows.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) throw std::runtime_error("Expected interaction rows");
   const auto n = Variant(rows, "size", nullptr, 0).integer();
   if (n < 0 || n > INT_MAX) throw std::runtime_error("Invalid interaction row count");
   return static_cast<int>(n);
  };
  auto id = [](const Variant& row, int index) {
   const auto n = Variant(row, index).integer();
   if (n < 0 || n > UINT32_MAX) throw std::runtime_error("Invalid interaction object ID");
   return static_cast<uint32_t>(n);
  };
  auto field = [](const Variant& row, int index) {
   const auto n = Variant(row, index).integer();
   if (n < INT_MIN || n > INT_MAX) throw std::runtime_error("Invalid interaction value");
   return static_cast<int>(n);
  };
  Variant area(*interact_owner, "interaction_area", nullptr, 0);
  if (size(area) != 5) return -1;
  Variant player(area, 0), things(area, 2), queue(area, 3), players(area, 4);
  const int count = size(players);
  std::vector<uint32_t> roster(static_cast<size_t>(count));
  for (int i = 0; i < count; ++i) roster[i] = id(players, i);
  if (type_of(player.data) != GDEXTENSION_VARIANT_TYPE_VECTOR3) return -1;
  as_vector3(origin, player.data);
  *hovered = id(area, 1);
  const int objects = size(things), actions = size(queue);
  for (int i = 0; i < objects; ++i) {
   Variant row(things, i);
   if (size(row) != 18) return -1;
   Variant point(row, 2), outline(row, 3);
   if (type_of(point.data) != GDEXTENSION_VARIANT_TYPE_VECTOR3 ||
       type_of(outline.data) != GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY) return -1;
   float pos[3];
   as_vector3(pos, point.data);
   PackedInput vertices(outline.data, as_vertices);
   const auto* xyz = vertices.count ? static_cast<const float*>(vertex_at(vertices.data, 0)) : nullptr;
   int64_t facts[14];
   for (int k = 0; k < 14; ++k) facts[k] = Variant(row, 4 + k).integer();
   if (thing(context, id(row, 0), field(row, 1), pos, xyz, vertices.count, facts, roster.data(), count)) return -1;
  }
  for (int i = 0; i < actions; ++i) {
   Variant row(queue, i);
   if (size(row) != 3 || queued(context, field(row, 0), field(row, 1), id(row, 2))) return -1;
  }
  return 0;
 } catch (...) { return -1; }
}

int interact_result(const char* method, Variant& first, Variant* second = nullptr, Variant* third = nullptr, Variant* fourth = nullptr) {
 GDExtensionConstVariantPtr args[] = {first.data, second ? second->data : nullptr,
                                     third ? third->data : nullptr, fourth ? fourth->data : nullptr};
 Variant sent(*interact_owner, method, args, fourth ? 4 : third ? 3 : second ? 2 : 1);
 if (type_of(sent.data) != GDEXTENSION_VARIANT_TYPE_BOOL) return -1;
 return booleanize(sent.data) ? 1 : 0;
}

int interact_cancel(int64_t view, int type, int group) noexcept {
 try {
  if (!current_window_owner(interact_owner, view)) return -1;
  Variant action(static_cast<int64_t>(type)), number(static_cast<int64_t>(group));
  return interact_result("cancel_action", action, &number);
 } catch (...) { return -1; }
}

int interact_target(int64_t view, uint32_t id, const char* method) noexcept {
 try {
  if (!current_window_owner(interact_owner, view)) return -1;
  Variant target(static_cast<int64_t>(id));
  return interact_result(method, target);
 } catch (...) { return -1; }
}

int interact_act(int64_t view, uint32_t id) noexcept {
 return interact_target(view, id, "default_action");
}

int interact_toggle_door(int64_t view, uint32_t id) noexcept {
 return interact_target(view, id, "toggle_door");
}

#ifdef NWNANALOG_STANDALONE
int tab_attack(int64_t view, uint32_t id, int64_t native, int64_t known) noexcept {
 try {
  if (!current_window_owner(interact_owner, view)) return -1;
  Variant target(static_cast<int64_t>(id)), native_lifetime(native), known_lifetime(known);
  return interact_result("target_attack", target, &native_lifetime, &known_lifetime);
 } catch (...) { return -1; }
}

int tab_queue(int64_t view, TabButton* rows, int capacity, void* context, TabLabel label) noexcept {
 try {
  if (!current_window_owner(interact_owner, view) || capacity < 0 || (capacity && !rows) || !context || !label) return -1;
  Variant limit(static_cast<int64_t>(capacity));
  GDExtensionConstVariantPtr args[] = {limit.data};
  Variant panel(*interact_owner, "target_queue", args, 1);
  auto size = [](Variant& array) -> int64_t {
   if (type_of(array.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
   return Variant(array, "size", nullptr, 0).integer();
  };
  const auto fields = size(panel);
  if (!fields) return 0;
  if (fields != 2) return -1;
  Variant buttons(panel, 0), labels(panel, 1);
  const auto count = size(buttons), entries = size(labels);
  if (count < 0 || count > capacity || entries < 0 || entries > INT_MAX) return -1;
  for (int i = 0; i < count; ++i) {
   Variant button(buttons, i);
   if (size(button) != 4) return -1;
   const auto target = Variant(button, 0).integer(), type = Variant(button, 1).integer();
   const auto group = Variant(button, 2).integer(), serial = Variant(button, 3).integer();
   if (target < 0 || target > UINT32_MAX || type < 0 || type > UINT16_MAX ||
       group < 0 || group > UINT16_MAX || serial < 0) return -1;
   rows[i] = {static_cast<uint32_t>(target), static_cast<uint16_t>(type), static_cast<uint16_t>(group), serial};
  }
  for (int i = 0; i < entries; ++i) {
   Variant cell(labels, i);
   if (type_of(cell.data) != GDEXTENSION_VARIANT_TYPE_STRING) return -1;
   const auto bytes = Text(cell.data).bytes();
   label(context, i, reinterpret_cast<const uint8_t*>(bytes.data()), bytes.size());
  }
  return static_cast<int>(count);
 } catch (...) { return -1; }
}

int tab_cancel(int64_t view, int type, int group, uint32_t target, int64_t serial) noexcept {
 try {
  if (!current_window_owner(interact_owner, view)) return -1;
  Variant action(static_cast<int64_t>(type)), number(static_cast<int64_t>(group));
  Variant id(static_cast<int64_t>(target)), widget(serial);
  return interact_result("target_cancel", action, &number, &id, &widget);
 } catch (...) { return -1; }
}
#endif

int interact_walk(int64_t view, uint32_t id, float* point) noexcept {
 try {
  if (!point || !current_window_owner(interact_owner, view)) return -1;
  Variant target(static_cast<int64_t>(id)), position(point);
  return interact_result("walk_to", target, &position);
 } catch (...) { return -1; }
}

int interact_sound(int64_t view, const char* name) noexcept {
 try {
  if (!name || !current_window_owner(interact_owner, view)) return -1;
  Variant resource(name);
  return interact_result("play_sound", resource);
 } catch (...) { return -1; }
}

struct PackedBytes {
 alignas(8) uint8_t data[16];
 explicit PackedBytes(Variant& value) { as_bytes(data, value.data); }
 ~PackedBytes() { destructor(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)(data); }
 PackedBytes(const PackedBytes&) = delete;
};

// Synchronous read. No references to the view or Godot's packed array escape.
int nui_material_params(int64_t view, uint32_t id, int source, uint8_t* data, int capacity) noexcept {
 try {
  if (!current_chat(view) || !data || capacity <= 0) return -1;
  Variant object(static_cast<int64_t>(id)), kind(static_cast<int64_t>(source));
  GDExtensionConstVariantPtr args[] = {object.data, kind.data};
  Variant result(*chat_owner, "nui_material_params", args, 2);
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) return -1;
  const auto size = Variant(result, "size", nullptr, 0).integer();
  if (size < 0 || size > INT32_MAX) return -1;
  if (size > 0 && size <= capacity) {
   PackedBytes bytes(result);
   const uint8_t* begin = byte_at(bytes.data, 0);
   if (!begin) return -1;
   std::memcpy(data, begin, static_cast<size_t>(size));
  }
  return static_cast<int>(size);
 } catch (...) { return -1; }
}

// Only acquisition depends on the current chat view. The returned Variant owns
// the private curve RefCounted until the preview releases it on the scene thread.
void* nui_effect_curves(int64_t view, int physical) noexcept {
 try {
  if (!current_chat(view) || physical <= 0) return nullptr;
  Variant id(static_cast<int64_t>(physical));
  GDExtensionConstVariantPtr args[] = {id.data};
  auto owner = std::make_unique<Variant>(*chat_owner, "nui_effect_curves", args, 1);
  if (type_of(owner->data) != GDEXTENSION_VARIANT_TYPE_OBJECT) return nullptr;
  auto object = object_from_id(object_id(owner->data));
  if (!object || !cast_object(object, class_tag(Name("RefCounted").data))) return nullptr;
  return owner.release();
 } catch (...) { return nullptr; }
}

// Borrow the current physical effect for this call only. The new shell
// receives a private curve owner, released by the same path as other effects.
int view_light_input(void* runtime, int effect, uint8_t* declaration, void** owner) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !runtime || effect <= 0 || !declaration || !owner || *owner) return -1;
  Variant id(static_cast<int64_t>(effect));
  GDExtensionConstVariantPtr args[] = {id.data};
  Variant result(*static_cast<Variant*>(runtime), "view_light_input", args, 1);
  if (type_of(result.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  auto count = Variant(result, "size", nullptr, 0).integer();
  if (!count) return 0;
  if (count != 2) return -1;
  Variant data(result, 0);
  if (type_of(data.data) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY ||
      Variant(data, "size", nullptr, 0).integer() != 640) return -1;
  auto curves = std::make_unique<Variant>(result, 1);
  if (type_of(curves->data) != GDEXTENSION_VARIANT_TYPE_OBJECT) return -1;
  auto object = object_from_id(object_id(curves->data));
  if (!object || !cast_object(object, class_tag(Name("RefCounted").data))) return -1;
  PackedBytes bytes(data);
  auto src = byte_at(bytes.data, 0);
  if (!src) return -1;
  std::memcpy(declaration, src, 640);
  *owner = curves.release();
  return 1;
 } catch (...) { return -1; }
}

int nui_curve_sample(void* owner, int index, float* output) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !owner || !output || index < 0 || index >= 10) return -1;
  Variant channel(static_cast<int64_t>(index));
  GDExtensionConstVariantPtr args[] = {channel.data};
  Variant value(*static_cast<Variant*>(owner), "sample", args, 1);
  if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_FLOAT) return -1;
  double n;
  as_double(&n, value.data);
  if (!std::isfinite(n) || std::abs(n) > FLT_MAX) return -1;
  *output = static_cast<float>(n);
  return 1;
 } catch (...) { return -1; }
}

int nui_pulse_advance(void* owner, float seconds, float* output, int capacity) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !owner || !output || capacity != 3 || !std::isfinite(seconds)) return -1;
  Variant delta(static_cast<double>(seconds));
  GDExtensionConstVariantPtr args[] = {delta.data};
  Variant value(*static_cast<Variant*>(owner), "advance", args, 1);
  if (type_of(value.data) == GDEXTENSION_VARIANT_TYPE_VECTOR3) {
   as_vector3(output, value.data);
   return 3;
  }
  if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_FLOAT) return -1;
  double n;
  as_double(&n, value.data);
  if (!std::isfinite(n) || std::abs(n) > FLT_MAX) return -1;
  *output = static_cast<float>(n);
  return 1;
 } catch (...) { return -1; }
}

int nui_pulse_published(void* owner) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !owner) return -1;
  Variant result(*static_cast<Variant*>(owner), "published", nullptr, 0);
  return type_of(result.data) == GDEXTENSION_VARIANT_TYPE_BOOL && booleanize(result.data) ? 1 : -1;
 } catch (...) { return -1; }
}

// The game supplies its ordinary effect timer when a duration request is
// pending. Only the synchronous playback result and clip length go in.
int nui_model_phase(int64_t view, int played, float length, void** output) noexcept {
 try {
  if (!current_chat(view) || !output || *output || (played != 0 && played != 1)) return -1;
  Variant accepted(played != 0), seconds(static_cast<double>(length));
  GDExtensionConstVariantPtr args[] = {accepted.data, seconds.data};
  auto value = std::make_unique<Variant>(*chat_owner, "nui_model_phase", args, 2);
  if (type_of(value->data) == GDEXTENSION_VARIANT_TYPE_BOOL) return booleanize(value->data) ? 1 : 0;
  if (type_of(value->data) != GDEXTENSION_VARIANT_TYPE_OBJECT) return -1;
  auto object = object_from_id(object_id(value->data));
  if (!object || !cast_object(object, class_tag(Name("RefCounted").data))) return -1;
  *output = value.release();
  return 0;
 } catch (...) { return -1; }
}

int nui_model_step(void* owner, float seconds) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !owner || !std::isfinite(seconds) || seconds < 0) return -1;
  Variant delta(static_cast<double>(seconds));
  GDExtensionConstVariantPtr args[] = {delta.data};
  Variant value(*static_cast<Variant*>(owner), "advance", args, 1);
  if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_BOOL) return -1;
  return booleanize(value.data) ? 1 : 0;
 } catch (...) { return -1; }
}

// Private curve, pulse and model phase owners retire by dropping their held Variant.
int nui_curve_release(void* owner) noexcept {
 if (GetCurrentThreadId() != owner_thread || !owner) return -1;
 delete static_cast<Variant*>(owner);
 return 1;
}

// The private playback owner, not the chat or the source actor, receives
// subsequent movement and the final release. All positions are game XYZ.
int nui_effect_audio(int64_t view, uint16_t row, float x, float y, float z, void** output) noexcept {
 try {
  if (!current_chat(view) || !output || *output ||
      !std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) return -1;
  Variant number(static_cast<int64_t>(row)), px(double{x}), py(double{y}), pz(double{z});
  GDExtensionConstVariantPtr args[] = {number.data, px.data, py.data, pz.data};
  auto owner = std::make_unique<Variant>(*chat_owner, "nui_effect_audio", args, 4);
  if (type_of(owner->data) == GDEXTENSION_VARIANT_TYPE_INT) return owner->integer() == 0 ? 0 : -1;
  if (type_of(owner->data) != GDEXTENSION_VARIANT_TYPE_OBJECT) return -1;
  auto object = object_from_id(object_id(owner->data));
  if (!object || !cast_object(object, class_tag(Name("RefCounted").data))) return -1;
  *output = owner.release();
  return 1;
 } catch (...) { return -1; }
}

int nui_audio_move(void* owner, float x, float y, float z) noexcept {
 try {
  if (GetCurrentThreadId() != owner_thread || !owner ||
      !std::isfinite(x) || !std::isfinite(y) || !std::isfinite(z)) return -1;
  Variant px(double{x}), py(double{y}), pz(double{z});
  GDExtensionConstVariantPtr args[] = {px.data, py.data, pz.data};
  Variant moved(*static_cast<Variant*>(owner), "move", args, 3);
  return type_of(moved.data) == GDEXTENSION_VARIANT_TYPE_BOOL && booleanize(moved.data) ? 1 : -1;
 } catch (...) { return -1; }
}

int nui_audio_release(void* owner) noexcept {
 if (GetCurrentThreadId() != owner_thread || !owner) return -2;
 try {
  std::unique_ptr<Variant> held(static_cast<Variant*>(owner));
  Variant released(*held, "release", nullptr, 0);
  return type_of(released.data) == GDEXTENSION_VARIANT_TYPE_BOOL && booleanize(released.data) ? 1 : -1;
 } catch (...) { return -1; }
}

int nui_effect_sources(int64_t view, uint32_t actor, void* context, NuiEffectEmit emit) noexcept {
 try {
  if (!current_chat(view) || !context || !emit) return -1;
  Variant id(static_cast<int64_t>(actor));
  GDExtensionConstVariantPtr args[] = {id.data};
  Variant sources(*chat_owner, "nui_effect_sources", args, 1);
  if (type_of(sources.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
  const auto count = Variant(sources, "size", nullptr, 0).integer();
  if (count < 0 || count > 512) return -1;
  auto text = [](const Variant& fields, int at) {
   Variant value(fields, at);
   if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_STRING)
    throw std::runtime_error("Invalid NUI source string");
   return Text(value.data).bytes();
  };
  auto scalar = [](const Variant& fields, int at) {
   Variant value(fields, at);
   if (type_of(value.data) != GDEXTENSION_VARIANT_TYPE_FLOAT)
    throw std::runtime_error("Invalid NUI light scalar");
   double n;
   as_double(&n, value.data);
   if (!std::isfinite(n) || std::abs(n) > FLT_MAX)
    throw std::runtime_error("Invalid NUI light value");
   return static_cast<float>(n);
  };
  for (int i = 0; i < count; ++i) {
   Variant fields(sources, i);
   if (type_of(fields.data) != GDEXTENSION_VARIANT_TYPE_ARRAY ||
       Variant(fields, "size", nullptr, 0).integer() != 10) return -1;
   const auto serial = Variant(fields, 0).integer(), row = Variant(fields, 1).integer(),
              shown = Variant(fields, 2).integer(), lasting = Variant(fields, 3).integer(),
              source = Variant(fields, 4).integer(), transforms = Variant(fields, 6).integer(),
              scope = Variant(fields, 7).integer();
   if (serial <= 0 || serial > INT32_MAX || row < 0 || row > UINT16_MAX ||
       shown < 0 || shown > UINT8_MAX || lasting < 0 || lasting > UINT8_MAX ||
       source < 0 || source > UINT32_MAX || transforms < 0 || transforms > INT32_MAX ||
       scope < INT32_MIN || scope > INT32_MAX) return -1;
   const auto node = text(fields, 5);
   Variant declared(fields, 8), light(fields, 9);
   if (type_of(declared.data) != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY ||
       type_of(light.data) != GDEXTENSION_VARIANT_TYPE_ARRAY) return -1;
   const auto size = Variant(declared, "size", nullptr, 0).integer();
   if (size != (transforms ? 640 : 0)) return -1;
   PackedBytes data(declared);
   NuiEffectSourceInput input{};
   input.id = static_cast<int32_t>(serial);
   input.row = static_cast<uint16_t>(row);
   input.shown = static_cast<uint8_t>(shown);
   input.lasting = static_cast<uint8_t>(lasting);
   input.source = static_cast<uint32_t>(source);
   input.count = static_cast<int32_t>(transforms);
   input.first_scope = static_cast<int32_t>(scope);
   input.declared_size = static_cast<int32_t>(size);
   input.node = node.c_str();
   input.declared = size ? byte_at(data.data, 0) : nullptr;
   if (size && !input.declared) return -1;
   std::string model, clip, anchor, head;
   const auto light_count = Variant(light, "size", nullptr, 0).integer();
   if (light_count != 0) {
    if (light_count != 8) return -1;
    const auto attached = Variant(light, 7).integer();
    if (attached != 0 && attached != 1) return -1;
    model = text(light, 0);
    clip = text(light, 1);
    anchor = text(light, 3);
    head = text(light, 4);
    input.model = model.c_str();
    input.clip = clip.c_str();
    input.anchor = anchor.c_str();
    input.head = head.c_str();
    input.speed = scalar(light, 2);
    input.forward = scalar(light, 5);
    input.up = scalar(light, 6);
    input.attached = static_cast<int32_t>(attached);
   }
   if (emit(context, &input)) return -1;
  }
  return static_cast<int>(count);
 } catch (...) { return -1; }
}

// Storage belongs to this read. A synchronous call borrows it from the
// invocation, a scheduled call from the worker stack until CompleteRead returns.
int catalog_bytes(Variant& source, Variant& resource, int type_id,
                  std::optional<PackedBytes>& storage, const uint8_t** data) {
 storage.reset();
 Variant kind(static_cast<int64_t>(type_id));
 GDExtensionConstVariantPtr args[] = {resource.data, kind.data};
 Variant result(source, "resource_bytes", args, 2);
 const auto tag = type_of(result.data);
 if (tag == GDEXTENSION_VARIANT_TYPE_NIL) return 0;
 if (tag == GDEXTENSION_VARIANT_TYPE_STRING)
  throw std::runtime_error(Text(result.data).bytes());
 if (tag != GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY)
  throw std::runtime_error("Expected raw catalog bytes");
 const auto count = Variant(result, "size", nullptr, 0).integer();
 if (count <= 0 || count > INT32_MAX) throw std::runtime_error("Invalid catalog payload length");
 storage.emplace(result);
 *data = byte_at(storage->data, 0);
 if (!*data) throw std::runtime_error("Missing catalog byte storage");
 return static_cast<int>(count);
}

// The scene thread owns the list and all task IDs. Stable nodes keep the
// independent catalog and original key alive through Godot's completion fence.
struct CatalogRead {
 Variant reader, resource;
 int type_id;
 void* context;
 CompleteRead complete;
 int64_t trace_parent = 0;
 std::string trace_resource;
 int64_t task = -1;
 CatalogRead(Variant& source, Variant& key, int kind, void* ctx, CompleteRead callback)
  : reader(source, "fork", nullptr, 0), resource(key.data), type_id(kind), context(ctx), complete(callback) {
  if (type_of(reader.data) != GDEXTENSION_VARIANT_TYPE_OBJECT ||
      object_id(reader.data) == object_id(source.data))
   throw std::runtime_error("Expected an independent Alloy catalog fork");
  auto object = object_from_id(object_id(reader.data));
  if (!object || !cast_object(object, class_tag(Name("RefCounted").data)))
   throw std::runtime_error("Missing RefCounted Alloy catalog fork");
 }
};
std::list<CatalogRead> reads;

void read_on_worker(void* userdata) noexcept {
 auto& job = *static_cast<CatalogRead*>(userdata);
 std::optional<PackedBytes> storage;
 const uint8_t* data = nullptr;
 int count;
 // Only immutable request data crosses the queue. The off switch and
 // started flag belong to the scene thread. A worker never reads either.
 TraceWork trace;
 if (job.trace_parent)
  trace.token = client.work_marker(1, "job.catalog.read", -1, -1, -1, -1, job.trace_resource.c_str(),
                                   "alloy.cpp:read_on_worker", nullptr, 0, job.trace_parent);
 try {
  count = catalog_bytes(job.reader, job.resource, job.type_id, storage, &data);
 } catch (const std::exception& ex) {
  job.complete(job.context, nullptr, 0, ex.what());
  return;
 } catch (...) {
  job.complete(job.context, nullptr, 0, "Alloy catalog worker failed");
  return;
 }
 trace.finish(count ? "delivered" : "missing");
 job.complete(job.context, data, count, count ? nullptr : "Located Alloy resource disappeared");
}

bool reap_reads(bool all) noexcept {
 bool ok = true;
 for (auto it = reads.begin(); it != reads.end();) {
  GDExtensionConstTypePtr args[] = {&it->task};
  if (!all) {
   GDExtensionBool done = 0;
   ptrcall(task_completed, worker_pool, args, &done);
   if (!done) { ++it; continue; }
  }
  int64_t error = -1;
  ptrcall(wait_task, worker_pool, args, &error);
  if (error != 0) { ok = false; ++it; continue; }
  it = reads.erase(it);
 }
 return ok;
}

struct Invocation;
Invocation* active = nullptr;
struct Invocation {
 Invocation* outer = active;
 const char* name;
 bool drop_catalog = false;
 bool cursor_failed = false;
 bool reading = false;
 bool calling_rig = false;
 int64_t rig_id = -1;
 std::string failure;
 // A read lends a packed array until the next read or end of this call.
 // The managed owner copies the original payload immediately.
 std::optional<PackedBytes> bytes;
 explicit Invocation(const char* method_name) : name(method_name) { active = this; }
 ~Invocation() {
  bytes.reset();
  if (drop_catalog) {
   actor_events.clear();
   if (reap_reads(true)) catalog.reset();
  }
  active = outer;
 }
 Invocation(const Invocation&) = delete;
 void bind(GDExtensionConstVariantPtr source) {
  if (catalog) throw std::runtime_error("Alloy already owns a resource catalog");
  auto object = object_from_id(object_id(source));
  if (!object || !cast_object(object, class_tag(Name("RefCounted").data)))
   throw std::runtime_error("Alloy requires a live RefCounted resource catalog");
  drop_catalog = true;
  catalog.emplace(source);
 }
};

#ifdef NWNANALOG_STANDALONE
int cursor_visibility(int64_t view, int toggle) noexcept {
 try {
  if (current_window_owner(cursor_owner, view)) {
   Variant request(static_cast<int64_t>(toggle));
   GDExtensionConstVariantPtr args[] = {request.data};
   Variant answer(*cursor_owner, "window_cursor_visibility", args, 1);
   if (type_of(answer.data) == GDEXTENSION_VARIANT_TYPE_INT) {
    const auto visible = answer.integer();
    if (visible == 0 || visible == 1) return static_cast<int>(visible);
   }
  }
 } catch (...) {}
 if (active) active->cursor_failed = true;
 return -1;
}
#endif

int actor_event(int64_t generation, int64_t id, int64_t serial, int model, const char* name) noexcept {
 if (GetCurrentThreadId() != owner_thread || !active || active->reading || active->calling_rig) return 0;
 try {
  auto it = actor_events.find(id);
  if (it == actor_events.end() || it->second.generation != generation ||
      it->second.serial != serial || !it->second.live()) return 0;
  Variant gen(generation), object(id), binding(serial), index(static_cast<int64_t>(model)), event(name ? name : "");
  GDExtensionConstVariantPtr args[] = {gen.data, object.data, binding.data, index.data, event.data};
  struct CallbackScope {
   Invocation& invocation;
   explicit CallbackScope(Invocation& current) : invocation(current) { invocation.calling_rig = true; }
   ~CallbackScope() { invocation.calling_rig = false; invocation.rig_id = -1; }
  } scope(*active);
  active->rig_id = id;
  TraceWork trace;
  trace.begin(name ? "callback.animation" : "callback.footfall", id);
  Variant accepted(it->second.rig, name ? "alloy_animation_event" : "alloy_footfall", args, name ? 5 : 3);
  const bool ok = type_of(accepted.data) == GDEXTENSION_VARIANT_TYPE_BOOL && booleanize(accepted.data);
  trace.finish(ok ? "accepted" : "rejected");
  return ok ? 1 : 0;
 } catch (...) { return 0; }
}

#ifdef NWNANALOG_STANDALONE
// A world can retire between a lightning strike and its delayed sound.
// Never hold a Node pointer or a borrowed Variant across frames.
int storm_audio(uint64_t owner, int generation, int rolling) noexcept {
 if (!active || GetCurrentThreadId() != owner_thread || active->reading) return 0;
 try {
  auto object = object_from_id(owner);
  if (!object) return 0;
  Variant audio(&object), gen(static_cast<int64_t>(generation)), kind(static_cast<int64_t>(rolling));
  GDExtensionConstVariantPtr args[] = {gen.data, kind.data};
  Variant accepted(audio, "alloy_thunder", args, 2);
  return type_of(accepted.data) == GDEXTENSION_VARIANT_TYPE_BOOL && booleanize(accepted.data) ? 1 : 0;
 } catch (...) { return 0; }
}

#include "ui_audio.bridge.inl"

// Physical rows come from the same live table that supplies ordinary sound.
int actor_step_row(void* owner, int64_t id, int row, char* cells, int stride) noexcept {
 if (GetCurrentThreadId() != owner_thread || !active || !active->outer || active->outer->rig_id != id ||
     !owner || !cells || row < 0 || stride <= 0) return 0;
 try {
  Variant actor(id), index(static_cast<int64_t>(row));
  GDExtensionConstVariantPtr args[] = {actor.data, index.data};
  Variant fields(*static_cast<Variant*>(owner), "actor_step_row", args, 2);
  if (type_of(fields.data) != GDEXTENSION_VARIANT_TYPE_ARRAY ||
      Variant(fields, "size", nullptr, 0).integer() != 3) return 0;
  for (int i = 0; i < 3; ++i) {
   Variant field(fields, i);
   if (type_of(field.data) != GDEXTENSION_VARIANT_TYPE_STRING) return 0;
   const auto bytes = Text(field.data).bytes();
   const size_t n = (std::min)(bytes.size(), static_cast<size_t>(stride - 1));
   std::memcpy(cells, bytes.data(), n);
   cells[n] = 0;
   cells += stride;
  }
  return 1;
 } catch (...) { return 0; }
}

// Same rig event and borrowed world as the sound. The terrain query uses
// native NWN X/Y coordinates, including the physical order of stacked faces.
int actor_step_surface(void* owner, int64_t id, float x, float y, int* result) noexcept {
 if (GetCurrentThreadId() != owner_thread || !active || !active->outer || active->outer->rig_id != id ||
     !owner || !result || !std::isfinite(x) || !std::isfinite(y)) return 0;
 try {
  Variant actor(id), px(static_cast<double>(x)), py(static_cast<double>(y));
  GDExtensionConstVariantPtr args[] = {actor.data, px.data, py.data};
  Variant row(*static_cast<Variant*>(owner), "actor_step_surface", args, 3);
  int64_t index = row.integer();
  if (index < 0 || index > INT32_MAX) return 0;
  *result = static_cast<int>(index);
  return 1;
 } catch (...) { return 0; }
}
#endif

// The table and audio owner is borrowed for the duration of ActorFootstep.
int play_actor_step(void* owner, int64_t id, int row, int group, const char* column, int surface) noexcept {
 if (GetCurrentThreadId() != owner_thread || !active || !owner || !column) return -1;
 try {
  Variant actor(id), type(static_cast<int64_t>(row)), priority(static_cast<int64_t>(group)),
          cell(column), material(static_cast<int64_t>(surface));
  GDExtensionConstVariantPtr args[] = {actor.data, type.data, priority.data, cell.data, material.data};
  Variant played(*static_cast<Variant*>(owner), "play_actor_step", args, 5);
  if (type_of(played.data) != GDEXTENSION_VARIANT_TYPE_BOOL) return -1;
  return booleanize(played.data) ? 1 : 0;
 } catch (...) { return -1; }
}

// The managed owner walks its own queue synchronously. Copy each native
// tuple in that order while the clip pointer is valid.
int actor_run(void* context, const char* clip, int flags, float rate, float time,
              float blend, float blend_time) noexcept {
 if (GetCurrentThreadId() != owner_thread || !active || !context || !clip) return 0;
 try {
  Variant row(GDEXTENSION_VARIANT_TYPE_ARRAY);
  row.append(Variant(clip));
  row.append(Variant(static_cast<int64_t>(flags)));
  for (float value : {rate, time, blend, blend_time}) row.append(Variant(static_cast<double>(value)));
  static_cast<Variant*>(context)->append(row);
  return 1;
 } catch (...) { return 0; }
}

template<class R = int, class F> R with_catalog_access(const char* name, F fn) noexcept {
 if (GetCurrentThreadId() != owner_thread || !active || !catalog || active->reading ||
     !active->failure.empty() || !name || !*name) return -1;
 active->reading = true;
 try {
  R result = fn();
  active->reading = false;
  return result;
 } catch (const std::exception& ex) {
  try { active->failure = std::string(name) + ": " + ex.what(); } catch (...) {}
 } catch (...) {}
 active->reading = false;
 return -1;
}

template<class R = int, class F> R with_catalog(const char* name, F fn) noexcept {
 return with_catalog_access<R>(name, [&]() {
  Variant resource(name);
  return fn(resource);
 });
}

int read_resource(const char* name, int type_id, const uint8_t** data) noexcept {
 if (!data) return -1;
 *data = nullptr;
 if (type_id == 2002 || type_id == 2016) return -1; // Only the scheduled catalog can supply model workers.
 if (type_id < 0 || type_id > UINT16_MAX) return -1;
 return with_catalog(name, [&](Variant& resource) {
  return catalog_bytes(*catalog, resource, type_id, active->bytes, data);
 });
}

int64_t locate_resource(const char* name, int type_id, void* context, CompleteRead complete) noexcept {
 if (type_id < 0 || type_id > UINT16_MAX || (!context != !complete)) return -1;
 return with_catalog<int64_t>(name, [&](Variant& resource) -> int64_t {
  Variant kind(static_cast<int64_t>(type_id));
  GDExtensionConstVariantPtr args[] = {resource.data, kind.data};
  const int64_t stamp = Variant(*catalog, "resource_stamp", args, 2).integer();
  if (stamp <= 0 || !complete) return stamp;
  if (!worker_pool || !task_completed || !wait_task)
   throw std::runtime_error("Alloy requires the Godot worker pool");
  if (!reap_reads(false)) throw std::runtime_error("Cannot reap an Alloy resource task");
  // Allocate everything before submission. Even immediate completion cannot
  // release the node, and a positive stamp transfers exactly one completion.
  Text description("NWNAnalog catalog read");
  auto& job = reads.emplace_back(*catalog, resource, type_id, context, complete);
  if (tracing_work) {
   job.trace_parent = client.work_marker(4, nullptr, -1, -1, -1, -1, nullptr, nullptr, nullptr, 0, 0);
   if (job.trace_parent && std::strlen(name) <= 128) job.trace_resource = name;
  }
  job.task = add_task(worker_pool, read_on_worker, &job, 1, description.data);
  if (job.task < 0) {
   reads.pop_back();
   throw std::runtime_error("Godot refused the Alloy resource task");
  }
  return stamp;
 });
}

int resource_kind(const char* name, int type_id) noexcept {
 if (type_id < 0 || type_id > UINT16_MAX) return -1;
 return with_catalog(name, [&](Variant& resource) {
  Variant type(static_cast<int64_t>(type_id));
  GDExtensionConstVariantPtr args[] = {resource.data, type.data};
  const auto kind = Variant(*catalog, "resource_kind", args, 2).integer();
  if (kind < 0 || kind > INT32_MAX) throw std::runtime_error("Invalid catalog storage class");
  return static_cast<int>(kind);
 });
}

#include "texture_file.bridge.inl"
#include "model_catalog.bridge.inl"

enum class Op {
#if defined(NWNANALOG_STANDALONE) && !defined(NWNANALOG_TEXTURE_CHECK)
 CompileCatalog,
#endif
 AreaClockVersion, AreaLightTurn,
#ifdef NWNANALOG_STANDALONE
 AreaDayNight, AreaFogRange, WeatherModels, StormAudio, UiAudio,
#else
 AreaPalette, AreaLights, AreaFog,
#endif
#ifdef NWNANALOG_STANDALONE
 CursorOpen, CursorSoftware, CursorClose, ReleaseWorldFollow, CxDrivePermitted, CxDriveWire,
#endif
 PrimaryModel, CursorPixels, Start, DeviceOpen, DeviceReceive, DeviceEvent, DeviceClose, NuiReceive, NuiEvent, NuiPointer, NuiUpdate, NuiDebug, NuiWindowPointer, NuiCursor, NuiEscape, NuiEditing, NuiMenuKey, NuiKey,
                DebugSync, DebugEvent, DebugClose, DebugPointer, DebugKey, DirectorInput, DirectorTrial,
                ConfigOpen, ConfigSync, ConfigEvent, ConfigClose, ConfigPointer, ConfigKey, ConfigFlags, ConfigBounds,
                CheckServerNui, StartOffscreenCheck, CheckTilePixels, CheckPartyPanel, CheckTileMotion, CheckAdmission, CheckPropAnimation, CheckDoorOwner, AreaLoaded, CheckBakeInputs, CheckCreature, CheckEquipment, CheckOutfit, CheckPlayback, CheckPose, BeginArea, ReloadModels, CheckCatalog, GrassOptions, GrassMaterial, TilesetEnvironment, CheckEnvironmentFrame, CheckCoverOpen, CheckKeyholeFrame, AreaSky, ShinyWater, ParticleOptions, SkyAlpha, CheckSceneSky, TileTime, PlaceTile, PlaceBorder, CheckBorders, SetFoggedByWar, CheckExploration, CheckTileFade, SetTileFlames, CheckTileFlames, SetTileLights, Light, Unlight, ViewLight, RemoveViewLight, BlindLights, FocusLighting, CheckBlindLights, ActionMarker, Place, PlaceStatic, CheckStaticScenery, CheckStaticCount, CheckStaticCell, Pose, PlacementVisual, PlaceablePoint, Remove, TriggerCreate, TriggerRemove,
                NotePanel, NoteControl, NoteView, NoteClip, NoteBounds, NoteHit, NoteInput, NotePointer, NoteText, NoteMetrics, NoteScrollSpan, NoteScroll, NoteClose,
                CxSpellBegin, CxSpellTable, CxSpellPlayer, CxSpellClass, CxSpellState, CxSpellKey, CxSpellWindow, CxSpellEvent, CxSpellEnd,
#ifdef NWNANALOG_STANDALONE
                CxSpellKeyHeld,
#endif
                CxInteractBegin, CxInteractKey, CxTabKey, CxTabClick, CxTabState,
                CxMouseRequest, CxMouseActivate, CxMouseWindow, CxMouseWalk, CxMouseHide, CxMouseDialogCamera, CxInteractUp, CxInteractEnd, CxInteractClose,
                CxDialogEntry, CxDialogReplies, CxDialogReject, CxDialogHit, CxDialogEvent, CxDialogClose,
#ifdef NWNANALOG_STANDALONE
                CxPlateHilite, CxPlateBands, CxPlateLanguage, CxPlateOverride,
#else
                CxPlateWord,
#endif
                CxPlatesFrame, CxPlateObject, CxPlateLine, CxCombatText, CxPlateNote, CxPlateWithdraw, CxPlateSpeakers,
                CxChatBegin, CxChatState, CxVoicePage, CxChatRoster, CxChatSpeakerLine, CxChatKey, CxChatPointer, CxOptionsPointer, CxOptionsPressLost, CxChatHit, CxChatBounds, CxChatTell, CxChatEvent, CxChatClose,
                CxMenuOpen, CxMenuEvent, CxMenuClose, CxMenuHit,
                CxInvBegin, CxInvEnd, CxInvPossess, CxInvShow, CxInvStats, CxInvIcon, CxInvItem, CxInvRemove, CxInvEquipment, CxInvAdd, CxInvBarter, CxInvLoot, CxInvKey, CxInvHit, CxInvFlags, CxInvPointer, CxInvToggle, CxInvState, CxInvTarget, CxInvEvent,
                CxBarFlags, CxTooltipDelay, CxBarOpen, CxBarCheckLayout,
                CxBarSlot,
                CxBarShortcut,
                CxBarState,
                CxBarClose,
                CxBarBounds,
                CxBarPick,
                CxBarKey,
                CxBarBind,
                CxBarEvent,
                CxBarItem, CxBarSpellTables, CheckCxBarSpell,
                QuickbarOpen, QuickbarOrigin, QuickbarButton, QuickbarBounds, QuickbarPick, QuickbarClose,
                QuickbarIcon, QuickbarItem,
                ActionQueueArt, ActionQueueOpen, ActionQueueButton, ActionQueueBounds, ActionQueuePick, ActionQueueClose,
                EffectOpen, EffectButton, EffectBounds, EffectPick, EffectClose,
                PvpOpen, PvpBounds, PvpRowBoxes, PvpRef, PvpLabel, PvpAction, PvpWindow, PvpPick, PvpClose, PvpRow, PvpRows, PvpSpan, PvpScroll,
                DmTreeOpen, DmTreeBounds, DmTreeRef, DmTreeLabel, DmTreeWindow, DmTreePick, DmTreeClose,
                DmTreeLine, DmTreeSelect, DmTreeSpan, DmTreeScroll, DmTreeMetrics,
                InviteOpen, InviteBounds, InviteRef, InviteLabel, InviteWindow, InvitePick, InviteClose,
                LoadingUpdate, LoadingDraw, LoadingArtReady, LoadingPick, LoadingClose,
                LoadingCoverOwner, LoadingCoverKey, LoadingCoverButton,
                StartupDraw, StartupClose, MovieDraw, MovieClose, PreMainOpenWithFiles, PreMainSelect, PreKeysOpen, PreVideoOpen, PreMainClose, PanelSurface, PreMainKeys, PreMainKey, PreMainDraw, PreMainRef, PreMainLabel, PreMainPlace, PreMainBounds, PreMainPick, PreMainPointer, PreMainPressLost,
                PreBrowserOpen, PreBrowserRef, PreBrowserLabel, PreResourceProgress, PreBrowserPlace, PreDetailsPlace, PreDetailsRail, LevelOpen, LevelPresented, PreLoginOpen, PreLoginPlace, PreLoginDrop, PreRecordBegin, PreRecordField, PreRecordDetails, PreLobbyInfo, PreRecordRow, PreRecordDescription, PreCreationPlace, PreRadioPlace, PreSkillsPlace, PreFeatsPlace, PreInformationVoice, PreAppearanceBegin, PreAppearancePiece, PreAppearancePose, PreAppearanceColor, PreAppearancePlace, PreDomainsPlace, PreSpellsPlace, PrePortraitBegin, PreListPlace, PreListBegin, PreListRow, PreListWindow, PreListRail, PreBrowserBounds, PreBrowserPick, PreBrowserInput, PreBrowserPointer, PreBrowserText, PreBrowserClose,
                OptionsOpen, OptionsRef, OptionsLabel, OptionsWindow, OptionsBounds, OptionsPick, OptionsClose,
                KeysOpen, KeysRef, KeysLabel, KeysBounds, KeysPick, KeysClose, KeysPage, KeysRow, KeysWindow, KeysRail,
                VideoOpen, VideoRef, VideoLabel, VideoBounds, VideoPick, VideoClose, VideoModes, VideoWindow, VideoRail,
                EditPopupOpen, DmPopupOpen, StackPopupOpen, InventorySplit, EditPopupBounds, EditPopupRef, EditPopupLabel, EditPopupWindow, EditPopupPick, EditPopupClose, EditPopupInput, EditPopupPointer, EditPopupText,
                BarterOpen, BarterLabel, BarterPortrait, BarterItem, BarterWindow, BarterDrag, BarterBounds, BarterPick, BarterRef, BarterCell, BarterGold, BarterReturn, BarterClose,
                StoreOpen, StoreLabel, StoreItem, StoreWindow, StoreDrag, StoreBounds, StorePick, StoreClose, StoreMetrics, StoreSpan, StoreScroll,
                ExamineOpen, ExamineBounds, ExamineRef, ExamineLabel, ExamineImage, ExamineWindow,
                ExaminePick, ExamineClose, ExamineMetrics, ExamineSpan, ExamineScroll,
                JournalOpen, JournalBounds, JournalWindow, JournalPick, JournalClose,
                JournalNoteOpen, JournalNoteFocus, JournalNoteInput, JournalNotePointer, JournalNoteText, JournalNoteMetrics,
                JournalLabelRef, JournalLabel, JournalRow, JournalRows, JournalSpan, JournalScroll,
                SheetOpen, SheetCharacter, SheetField, SheetDetails, SheetEntries,
                SheetRow, SheetRows, SheetRowSpan, SheetRowScroll, SheetDrag,
                SheetDescription, SheetDetailMetrics, SheetDetailSpan, SheetDetailScroll,
                SheetBounds, SheetWindow, SheetPick, SheetClose,
                HudTextInputs, MapPanel, MapBounds, SoftwarePointer, MapDrag, MapViewport, MapTile, MapButton, MapPin, MapPlayer, MapBar, PickMap, CloseMap,
                TriggerHighlight, TriggerParams, TriggerBounds, TriggerWalkPoint, NameplateHook, WeatherTileset, WeatherPlaced, AreaWeather, PartyPanel, DesktopNotices, HudCompass, PartyButton, PartyMember, PartyLocator, PartyRoster, PartyScrollSpan, PartyScroll, MeasureTooltip, PlaceTooltip, PartyAnchor, PartyBounds, PickParty,
                FrameDropStage, WorkMarker, BindActorEvents, UnbindActorEvents, ActorRuns, ActorPartPose, ActorFootstep, AnimationTimes,
                EffectModel, EffectPrefetch, CheckEffectPixels, EffectCurves, EffectPose, EffectReference, EffectPlay, EffectInfo, EffectPart, EffectSetPart, EffectColour, EquipmentColour, EffectAdvance, EffectFades,
                EffectResetTextures,
                Actor, Item, Piece, ItemPalette, Dye, ActorPose, ReplaceActorTexture, RestoreActorTexture, CheckProgramTexture, ProgrammedActorPart, ActorMotion, BeginLookAt, EndLookAt, RemoveActor, SeedActorRun, SealActor, AdvanceWorldScene, AdvanceWorldFollow, CxFreeWindow, CxDriveBegin, CxDriveEnd, GetAnimation, LoadAddInAnimations, RemoveAddInAnimations, CheckAddIn, CheckChunkRetirement, PlayAnimation, RequestAnimation, ActorWind, AreaWind, CheckHighlightStyle, Highlight, Target, Camera, KeyholeInputs, CheckCameraCut, MapToScreen, PickSegment, CastGround, PickWorld, CastSight, Draw, HideWorld, Retire, Shutdown, Stats, PlayerSample, CheckCasterWorld };
constexpr uint32_t MaxArgs = 21;
struct Method {
 Op op;
 const char* name;
 char signature[MaxArgs + 1];
 const char* args[MaxArgs];
};
Method methods[] = {
 {Op::Start, "start", "li", {"window_handle", "shadow_lights"}},
 {Op::DeviceOpen, "device_open", "lBs", {"connection", "feedback_minors", "endpoint"}},
 {Op::DeviceReceive, "device_receive", "lB", {"connection", "message"}},
 {Op::DeviceEvent, "device_event", "l", {"connection"}},
 {Op::DeviceClose, "device_close", "l", {"connection"}},
 {Op::NuiReceive, "nui_receive", "lB", {"connection", "data"}},
 {Op::NuiEvent, "nui_event", "l", {"connection"}},
 {Op::NuiPointer, "nui_pointer", "liiiii", {"connection", "x", "y", "button", "down", "scroll"}},
 {Op::NuiUpdate, "nui_update", "li", {"connection", "generation"}},
 {Op::NuiDebug, "nui_debug", "li", {"connection", "enabled"}},
 {Op::NuiWindowPointer, "nui_window_pointer", "liii", {"connection", "x", "y", "modifiers"}},
 {Op::NuiCursor, "nui_cursor", "liiii", {"connection", "x", "y", "requested", "target"}},
 {Op::NuiEscape, "nui_escape", "liiii", {"connection", "modifiers", "modal", "cutscene", "typing"}},
 {Op::NuiEditing, "nui_editing", "l", {"connection"}},
 {Op::NuiMenuKey, "nui_menu_key", "lii", {"connection", "key", "modifiers"}},
 {Op::NuiKey, "nui_key", "liiii", {"connection", "key", "down", "unicode", "modifiers"}},
 {Op::ConfigOpen, "config_open", "iils", {"view", "pre", "connection", "settings"}},
 {Op::DebugSync, "debug_sync", "is", {"view", "facts"}},
 {Op::DirectorInput, "director_input", "is", {"generation", "facts"}},
 {Op::DirectorTrial, "director_trial", "iuffff", {"generation", "controlled", "delta", "x", "y", "z"}},
 {Op::DebugEvent, "debug_event", "i", {"view"}},
 {Op::DebugClose, "debug_close", "i", {"view"}},
 {Op::DebugPointer, "debug_pointer", "iiiiii", {"view", "x", "y", "button", "down", "scroll"}},
 {Op::DebugKey, "debug_key", "iiiis", {"view", "key", "unicode", "modifiers", "paste"}},
 {Op::ConfigSync, "config_sync", "is", {"view", "settings"}},
 {Op::ConfigEvent, "config_event", "i", {"view"}},
 {Op::ConfigClose, "config_close", "i", {"view"}},
 {Op::ConfigPointer, "config_pointer", "iiiiii", {"view", "x", "y", "button", "down", "scroll"}},
 {Op::ConfigKey, "config_key", "iiiii", {"view", "key", "down", "unicode", "modifiers"}},
 {Op::ConfigFlags, "config_flags", "i", {"view"}},
 {Op::ConfigBounds, "config_bounds", "is", {"view", "field"}},
 {Op::CheckServerNui, "check_server_nui", "sssso", {"jui", "key", "child", "label", "window_keys"}},
 {Op::StartOffscreenCheck, "start_offscreen_check", "i", {"shadow_lights"}},
 {Op::PrimaryModel, "primary_model", "os", {"catalog", "resref"}},
 {Op::CursorPixels, "cursor_pixels", "B", {"tga"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CursorOpen, "cursor_open", "lo", {"view", "window"}},
 {Op::CursorSoftware, "cursor_software", "li", {"view", "active"}},
 {Op::CursorClose, "cursor_close", "l", {"view"}},
#endif
 {Op::CheckTilePixels, "check_tile_pixels", "", {}},
 {Op::CheckPartyPanel, "check_party_panel", "iiiiiiiissfIa", {"generation", "screen_w", "screen_h", "x", "y", "width", "height", "step", "portrait", "clip", "sample", "keys", "words"}},
 {Op::CheckTileMotion, "check_tile_motion", "", {}},
 {Op::CheckPropAnimation, "check_prop_animation", "sf", {"stage", "delta"}},
 {Op::CheckDoorOwner, "check_door_owner", "ils", {"generation", "object_id", "stage"}},
 {Op::AreaLoaded, "area_loaded", "i", {"generation"}},
 {Op::CheckBakeInputs, "check_bake_inputs", "i", {"generation"}},
 {Op::CheckCasterWorld, "check_caster_world", "ii", {"generation", "stage"}},
 {Op::CheckAdmission, "check_admission", "ui", {"object", "step"}},
 {Op::CheckCreature, "check_creature", "uii", {"actor", "frame", "population"}},
 {Op::CheckEquipment, "check_equipment", "ui", {"actor", "turn"}},
 {Op::CheckOutfit, "check_outfit", "ussff", {"actor", "stage", "clip", "time", "delta"}},
 {Op::CheckPlayback, "check_playback", "usffff", {"actor", "stage", "delta", "x", "y", "z"}},
 {Op::CheckPose, "check_pose", "usfffffff", {"actor", "stage", "delta", "x", "y", "z", "dx", "dy", "scale"}},
 {Op::LoadingUpdate, "loading_update", "iissssfiii", {"owner", "epoch", "art", "title", "description", "tip", "percent", "compact", "hover", "pressed"}},
 {Op::LoadingDraw, "loading_draw", "iiiiff", {"owner", "epoch", "width", "height", "delta", "gui_scale"}},
 {Op::LoadingArtReady, "loading_art_ready", "ii", {"owner", "epoch"}},
 {Op::LoadingCoverOwner, "loading_cover_owner", "iii", {"generation", "button", "down"}},
 {Op::LoadingCoverKey, "loading_cover_key", "iiiiiii", {"generation", "key", "modifiers", "modal", "cutscene", "typing", "targeting"}},
 {Op::LoadingCoverButton, "loading_cover_button", "iiiiii", {"generation", "button", "down", "x", "y", "gui"}},
 {Op::LoadingPick, "loading_pick", "iiii", {"owner", "epoch", "x", "y"}},
 {Op::LoadingClose, "loading_close", "ii", {"owner", "epoch"}},
 {Op::StartupDraw, "startup_draw", "iiffsii", {"width", "height", "delta", "gui_scale", "text", "completed", "total"}},
 {Op::StartupClose, "startup_close", "", {}},
 {Op::MovieDraw, "movie_draw", "iiffiiiiB", {"width", "height", "delta", "gui_scale", "frame_width", "frame_height", "display_width", "display_height", "rgba"}},
 {Op::MovieClose, "movie_close", "", {}},
 {Op::PreMainOpenWithFiles, "pre_main_open", "ioi", {"view", "catalog", "role"}},
 {Op::PreMainSelect, "pre_main_select", "iii", {"view", "next_view", "options"}},
 {Op::PreKeysOpen, "pre_keys_open", "ii", {"parent_view", "view"}},
 {Op::PreVideoOpen, "pre_video_open", "ii", {"parent_view", "view"}},
 {Op::PreMainClose, "pre_main_close", "i", {"view"}},
 {Op::PanelSurface, "panel_surface", "ii", {"generation","keep"}},
 {Op::PreMainKeys, "pre_main_keys", "ioI", {"view", "source", "keys"}},
 {Op::PreMainKey, "pre_main_key", "iiiiiis", {"view", "focused", "shift", "ctrl", "alt", "key", "entered"}},
 {Op::PreMainDraw, "pre_main_draw", "iiiffiiiiiiifs", {"view", "width", "height", "delta", "gui_scale", "visible", "keys_view", "video_view", "covered", "browser_view", "notice_view", "splash_active", "splash_alpha", "startup_notice"}},
 {Op::PreMainRef, "pre_main_ref", "ii", {"view", "slot"}},
 {Op::PreMainLabel, "pre_main_label", "iis", {"view", "slot", "text"}},
 {Op::PreMainPlace, "pre_main_place", "iiiiii", {"view", "x", "y", "pressed", "hover", "enabled_mask"}},
 {Op::PreMainBounds, "pre_main_bounds", "ii", {"view", "slot"}},
 {Op::PreMainPick, "pre_main_pick", "iii", {"view", "x", "y"}},
 {Op::PreMainPointer, "pre_main_pointer", "iiiiiiiiis", {"view", "x", "y", "button", "pressed", "clicks", "wheel", "gui", "slot", "unavailable"}},
 {Op::PreMainPressLost, "pre_main_press_lost", "i", {"view"}},
 {Op::PreBrowserOpen, "pre_browser_open", "iii", {"parent_view", "view", "role"}},
 {Op::PreBrowserRef, "pre_browser_ref", "ii", {"view", "slot"}},
 {Op::PreBrowserLabel, "pre_browser_label", "iis", {"view", "slot", "text"}},
 {Op::PreResourceProgress, "pre_resource_progress", "iii", {"view", "completed", "total"}},
 {Op::PreBrowserPlace, "pre_browser_place", "iiiiiiii", {"view", "x", "y", "pressed", "hover", "focus", "checked_state", "pending"}},
 {Op::PreDetailsPlace, "pre_details_place", "iiiiiiiif", {"view", "x", "y", "pressed", "hover", "enabled", "checks", "scroll", "size_time"}},
 {Op::PreDetailsRail, "pre_details_rail", "iffss", {"view", "time", "offset", "up", "down"}},
 {Op::LevelPresented, "level_presented", "i", {"view"}},
 {Op::LevelOpen, "level_open", "iiuil", {"view", "generation", "actor", "role", "request"}},
 {Op::PreLoginOpen, "pre_login_open", "iii", {"view", "owner", "world"}},
 {Op::PreLoginPlace, "pre_login_place", "iiiiiiii", {"view", "x", "y", "pressed", "hover", "focus", "enabled", "selected"}},
 {Op::PreLoginDrop, "pre_login_drop", "iiiii", {"view", "action", "x", "y", "value"}},
 {Op::PreCreationPlace, "pre_creation_place", "iiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "encouraged"}},
 {Op::PreSkillsPlace, "pre_skills_place", "iiiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "selected", "busy"}},
 {Op::PreDomainsPlace, "pre_domains_place", "iiiiiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "one_id", "two_id", "available_index", "chosen_index"}},
 {Op::PreInformationVoice, "pre_information_voice", "ii", {"view", "selected"}},
 {Op::PreAppearanceBegin, "pre_appearance_begin", "ii", {"view", "revision"}},
 {Op::PreAppearancePiece, "pre_appearance_piece", "iissfisisiiI", {"view", "revision", "model", "anchor", "scale", "follow", "bitmap", "is_plt", "envmap", "parent", "graft", "rows"}},
 {Op::PreAppearancePose, "pre_appearance_pose", "iifffs", {"view", "revision", "yaw", "pitch", "zoom", "animation"}},
 {Op::PreAppearanceColor, "pre_appearance_color", "iii", {"view", "x", "y"}},
 {Op::PreAppearancePlace, "pre_appearance_place", "iiiiiiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "board", "skin", "hair", "tattoo1", "tattoo2"}},
 {Op::PreFeatsPlace, "pre_feats_place", "iiiiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "available_selected", "known_selected", "busy"}},
 {Op::PreSpellsPlace, "pre_spells_place", "iiiiiiiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "available_selected", "known_selected", "busy", "level", "empty", "cannot_learn"}},
 {Op::PrePortraitBegin, "pre_portrait_begin", "iiiiiii", {"view", "count", "selected", "choices", "range", "step", "columns"}},
 {Op::PreRadioPlace, "pre_radio_place", "iiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "selected"}},
 {Op::PreListPlace, "pre_list_place", "iiiiiiiii", {"view", "x", "y", "pressed", "hover", "enabled", "checks", "sort", "pages"}},
 {Op::PreRecordBegin, "pre_record_begin", "iiiss", {"view", "page", "enabled", "title", "portrait"}},
 {Op::PreRecordField, "pre_record_field", "iss", {"view", "hook", "text"}},
 {Op::PreRecordDetails, "pre_record_details", "isB", {"view", "font", "payload"}},
 {Op::PreLobbyInfo, "pre_lobby_info", "isB", {"view", "font", "payload"}},
 {Op::PreRecordRow, "pre_record_row", "iiiisssi", {"view", "page", "index", "definition", "label", "icon", "value", "lostAbilities"}},
 {Op::PreRecordDescription, "pre_record_description", "iiiiB", {"view", "page", "index", "definition", "payload"}},
 {Op::PreListBegin, "pre_list_begin", "iiii", {"view", "list", "count", "selected"}},
 {Op::PreListRow, "pre_list_row", "iiiissssss", {"view", "list", "index", "flags", "first", "second", "third", "fourth", "fifth", "sixth"}},
 {Op::PreListWindow, "pre_list_window", "iiif", {"view", "list", "top", "size_time"}},
 {Op::PreListRail, "pre_list_rail", "iiffss", {"view", "list", "time", "offset", "up", "down"}},
 {Op::PreBrowserBounds, "pre_browser_bounds", "ii", {"view", "slot"}},
 {Op::PreBrowserPick, "pre_browser_pick", "iii", {"view", "x", "y"}},
 {Op::PreBrowserInput, "pre_browser_input", "issii", {"view", "action", "text", "value", "mods"}},
 {Op::PreBrowserPointer, "pre_browser_pointer", "iiis", {"view", "x", "y", "mode"}},
 {Op::PreBrowserText, "pre_browser_text", "ii", {"view", "slot"}},
 {Op::PreBrowserClose, "pre_browser_close", "i", {"view"}},
 {Op::BeginArea, "begin_area", "iiifio", {"generation", "width", "height", "transition", "profile", "catalog"}},
 {Op::ReloadModels, "reload_models", "iaaa", {"generation", "keys", "materials", "textures"}},
#ifdef NWNANALOG_TEXTURE_CHECK
 {Op::CheckCatalog, "check_catalog_menu", "oo", {"catalog", "menu"}},
#else
 {Op::CheckCatalog, "check_catalog", "o", {"catalog"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CompileCatalog, "compile_catalog", "o", {"catalog"}},
#endif
#endif
 {Op::GrassOptions, "grass_options", "iiffffi", {"generation", "mode", "far_squared", "near_squared", "density_scale", "wind_scale", "parting"}},
 {Op::GrassMaterial, "grass_material", "iisffffffffffff", {"generation", "index", "texture", "density", "height",
     "ambient_r", "ambient_g", "ambient_b", "diffuse_r", "diffuse_g", "diffuse_b", "q0", "q1", "q2", "q3"}},
 {Op::AreaClockVersion, "area_clock_version", "", {}},
 {Op::AreaLightTurn, "area_light_turn", "vvf", {"from", "to", "progress"}},
#ifdef NWNANALOG_STANDALONE
 {Op::WeatherModels, "weather_models", "ia", {"generation", "models"}},
 {Op::StormAudio, "storm_audio", "io", {"generation", "audio"}},
 {Op::UiAudio, "ui_audio", "io", {"generation", "audio"}},
 {Op::AreaDayNight, "area_day_night", "iIvvvfff", {"generation", "fields", "moon", "sun", "curve", "elapsed", "duration", "delta"}},
 {Op::AreaFogRange, "area_fog_range", "iffff", {"generation", "start", "end", "near", "far"}},
#else
 {Op::AreaPalette, "area_palette", "Iff", {"fields", "elapsed", "duration"}},
 {Op::AreaLights, "area_lights", "iiiiffffffffffff", {"generation", "area_flags", "night", "shadows",
    "ambient_r", "ambient_g", "ambient_b", "diffuse_r", "diffuse_g", "diffuse_b", "to_x", "to_y", "to_z",
    "radius_multiplier", "at_range", "maximum"}},
 {Op::AreaFog, "area_fog", "iffffffff", {"generation", "red", "green", "blue", "amount",
    "start", "end", "near", "far"}},
#endif
 {Op::TilesetEnvironment, "tileset_environment", "is", {"generation", "resref"}},
 {Op::WeatherTileset, "weather_tileset", "is", {"generation", "resref"}},
 {Op::WeatherPlaced, "weather_placed", "i", {"generation"}},
 {Op::AreaWeather, "area_weather", "iifa", {"generation", "row", "percent", "feedback"}},
 {Op::CheckEnvironmentFrame, "check_environment_frame", "i", {"generation"}},
 {Op::CheckCoverOpen, "check_cover_open", "ifff", {"generation", "x", "y", "z"}},
 {Op::CheckKeyholeFrame, "check_keyhole_frame", "ii", {"generation", "expected_open"}},
 {Op::AreaSky, "area_sky", "iiissss", {"generation", "row", "enabled", "dawn", "day", "dusk", "night"}},
 {Op::ShinyWater, "shiny_water", "ii", {"generation", "enabled"}},
 {Op::ParticleOptions, "particle_options", "iii", {"generation", "enabled", "shadows"}},
 {Op::SkyAlpha, "sky_alpha", "ifi", {"generation", "value", "mode"}},
 {Op::CheckSceneSky, "check_scene_sky", "iiissss", {"generation", "row", "enabled", "dawn", "day", "dusk", "night"}},
 {Op::TileTime, "tile_time", "iiiiff", {"generation", "period", "cycle", "fixed_night", "elapsed", "duration"}},
 {Op::PlaceBorder, "place_border", "isiiiii", {"generation", "model", "x", "y", "height", "orientation", "border"}},
 {Op::CheckBorders, "check_borders", "iii", {"generation", "seeds", "width"}},
 {Op::SetFoggedByWar, "set_fogged_by_war", "iii", {"generation", "index", "fogged"}},
 {Op::CheckExploration, "check_exploration", "iiii", {"generation", "index", "fogged", "reveal"}},
 {Op::CheckTileFade, "check_tile_fade", "iiiiii", {"generation", "index", "geometry", "fade", "reveal", "ticks"}},
 {Op::SetTileFlames, "set_tile_flames", "iiii", {"generation", "index", "first", "second"}},
 {Op::CheckTileFlames, "check_tile_flames", "iiii", {"generation", "index", "first", "second"}},
 {Op::PlaceTile, "place_tile", "iisiiffffffsiii", {"generation", "index", "resref", "elevation", "orientation", "r1", "g1", "b1", "r2", "g2", "b2", "replacement", "loop1", "loop2", "loop3"}},
 {Op::SetTileLights, "set_tile_lights", "iiffffff", {"generation", "index", "r1", "g1", "b1", "r2", "g2", "b2"}},
 {Op::Light, "light", "iuiffffff", {"generation", "id", "dynamic", "x", "y", "z", "r", "g", "b"}},
 {Op::Unlight, "unlight", "iu", {"generation", "id"}},
 {Op::ViewLight, "view_light", "iuiissfssffio", {"generation", "id", "effect", "program", "model", "clip", "speed", "anchor", "head", "forward", "up", "attached", "runtime"}},
 {Op::RemoveViewLight, "remove_view_light", "ii", {"generation", "effect"}},
 {Op::BlindLights, "blind_lights", "ii", {"generation", "effect"}},
 {Op::FocusLighting, "focus_lighting", "iuia", {"generation", "controlled", "effect", "color"}},
 {Op::CheckBlindLights, "check_blind_lights", "iii", {"generation", "selected", "count"}},
 {Op::PlaceStatic, "place_static", "iusfffffff", {"generation", "id", "model", "x", "y", "z", "qx", "qy", "qz", "qw"}},
 {Op::CheckStaticScenery, "check_static_scenery", "iusfffffff", {"generation", "id", "model", "x", "y", "z", "qx", "qy", "qz", "qw"}},
 {Op::CheckStaticCell, "check_static_cell", "i", {"generation"}},
 {Op::CheckStaticCount, "check_static_count", "iii", {"generation", "statics", "dynamic"}},
 {Op::Place, "place", "iusi", {"generation", "id", "resref", "kind"}},
 {Op::ActionMarker, "action_marker", "ilsufff", {"generation", "serial", "model", "target", "x", "y", "z"}},
 {Op::PlacementVisual, "placement_visual", "iuiBo", {"generation", "id", "kind", "declaration", "curves"}},
 {Op::PlaceablePoint, "placeable_point", "iufa", {"generation", "id", "height", "output"}},
 {Op::Pose, "pose", "iuffffffff", {"generation", "id", "x", "y", "z", "qx", "qy", "qz", "qw", "scale"}},
 {Op::Remove, "remove", "iu", {"generation", "id"}},
 {Op::TriggerCreate, "trigger_create", "iuVI", {"generation", "id", "vertices", "indices"}},
 {Op::TriggerBounds, "trigger_bounds", "iua", {"generation", "id", "result"}},
 {Op::TriggerWalkPoint, "trigger_walk_point", "iuuvvViia", {"generation", "id", "player_id", "player", "position", "vertices", "transition", "trap", "result"}},
 {Op::NameplateHook, "nameplate_hook", "iuia", {"generation", "id", "kind", "output"}},
 {Op::TriggerRemove, "trigger_remove", "iu", {"generation", "id"}},
 {Op::TriggerHighlight, "trigger_highlight", "iuifi", {"generation", "id", "on", "height", "half"}},
 {Op::TriggerParams, "trigger_params", "iuffff", {"generation", "id", "red", "green", "blue", "alpha"}},
 {Op::Actor, "actor", "iu", {"generation", "id"}},
 {Op::Item, "item", "iu", {"generation", "id"}},
 {Op::Piece, "piece", "iussfisisii", {"generation", "id", "model", "anchor", "scale", "follow", "bitmap", "is_plt", "envmap", "parent_model", "graft"}},
 {Op::ItemPalette, "item_palette", "ius", {"generation", "id", "bitmap"}},
 {Op::Dye, "dye", "iuiiiiiiiiii", {"generation", "id", "row0", "row1", "row2", "row3", "row4", "row5", "row6", "row7", "row8", "row9"}},
 {Op::ReplaceActorTexture, "replace_actor_texture", "iuis", {"generation", "id", "model_index", "texture"}},
 {Op::RestoreActorTexture, "restore_actor_texture", "iuisi", {"generation", "id", "model_index", "bitmap", "is_plt"}},
 {Op::CheckProgramTexture, "check_program_texture", "ius", {"generation", "id", "expected"}},
 {Op::ProgrammedActorPart, "programmed_actor_part", "iusfff", {"generation", "id", "name", "x", "y", "z"}},
 {Op::ActorPose, "actor_pose", "iuffffff", {"generation", "id", "x", "y", "z", "yaw", "visual_scale", "opacity"}},
 {Op::ActorFootstep, "actor_footstep", "iuiiiiiio", {"generation", "id", "own", "appearance_type", "size", "soft", "skip", "material", "audio"}},
 {Op::ActorMotion, "actor_motion", "iuiiffiiiffiffi", {"generation", "id", "appearance", "animation", "walk_rate", "run_rate",
                                                     "waypoint_count", "driving", "path_from_server", "special_walk", "speed_factor", "step_ms",
                                                     "desired_x", "desired_y", "correction_ms"}},
 {Op::BeginLookAt, "begin_look_at", "iuussfff", {"generation", "id", "target", "target_part", "own_part", "yaw", "pitch", "range"}},
 {Op::EndLookAt, "end_look_at", "iu", {"generation", "id"}},
 {Op::RemoveActor, "remove_actor", "iu", {"generation", "id"}},
 {Op::SeedActorRun, "seed_actor_run", "iuiisfifff", {"generation", "id", "model", "queue_index", "clip", "speed", "flags", "time", "weight", "transition"}},
 {Op::SealActor, "seal_actor", "iu", {"generation", "id"}},
 {Op::CxFreeWindow, "cx_free_window", "iuIvf", {"generation", "player", "fields", "position", "server_max"}},
 {Op::CxDriveBegin, "cx_drive_begin", "iuI", {"generation", "player", "fields"}},
 {Op::CxDriveEnd, "cx_drive_end", "iuui", {"generation", "player", "ticket", "sent"}},
#ifdef NWNANALOG_STANDALONE
 {Op::AdvanceWorldFollow, "advance_world_follow", "iflivuvIFfll", {"generation", "delta", "controlled_id", "geometry", "focus", "attached", "orientation", "state", "controls", "fov", "nativeLifetime", "knownLifetime"}},
 {Op::CxDrivePermitted, "cx_drive_permitted", "iii", {"kind", "flags", "enabled"}},
 {Op::CxDriveWire, "cx_drive_wire", "v", {"orientation"}},
 {Op::ReleaseWorldFollow, "release_world_follow", "iull", {"generation", "controlled_id", "nativeLifetime", "knownLifetime"}},
#else
 {Op::AdvanceWorldFollow, "advance_world_follow", "iflivuvIFf", {"generation", "delta", "controlled_id", "geometry", "focus", "attached", "orientation", "state", "controls", "fov"}},
#endif
 {Op::AdvanceWorldScene, "advance_world_scene", "iflifff", {"generation", "delta", "controlled_id", "geometry", "focus_x", "focus_y", "focus_z"}},
 {Op::BindActorEvents, "bind_actor_events", "iuol", {"generation", "id", "rig", "binding_serial"}},
 {Op::UnbindActorEvents, "unbind_actor_events", "iul", {"generation", "id", "binding_serial"}},
 {Op::ActorPartPose, "actor_part_pose", "iuis", {"generation", "id", "model_index", "part"}},
 {Op::EffectCurves, "effect_curves", "iiBo", {"generation", "serial", "declaration", "curves"}},
 {Op::EffectPrefetch, "effect_prefetch", "is", {"generation", "model"}},
 {Op::CheckEffectPixels, "check_effect_pixels", "ii", {"generation", "serial"}},
 {Op::EffectModel, "effect_model", "iis", {"generation", "serial", "model"}},
 {Op::EffectPose, "effect_pose", "iiffffffffiuiisi", {"generation", "serial", "x", "y", "z", "w", "qx", "qy", "qz", "scale",
                                                     "visible", "parent", "piece", "parent_effect", "part", "mode"}},
 {Op::EffectReference, "effect_reference", "iiuiis", {"generation", "serial", "parent", "piece", "parent_effect", "part"}},
 {Op::EffectPlay, "effect_play", "iisfif", {"generation", "serial", "clip", "speed", "flags", "time"}},
 {Op::EffectInfo, "effect_info", "iis", {"generation", "serial", "clip"}},
 {Op::EffectPart, "effect_part", "iisi", {"generation", "serial", "part", "world"}},
 {Op::EffectSetPart, "effect_set_part", "iisfffffffi", {"generation", "serial", "part", "x", "y", "z", "w", "qx", "qy", "qz", "reset_world"}},
 {Op::EquipmentColour, "equipment_colour", "iuifff", {"generation", "id", "piece", "r", "g", "b"}},
 {Op::EffectColour, "effect_colour", "iiifff", {"generation", "serial", "scope", "r", "g", "b"}},
 {Op::EffectAdvance, "effect_advance", "iif", {"generation", "serial", "seconds"}},
 {Op::EffectFades, "effect_fades", "i", {"generation"}},
 {Op::EffectResetTextures, "effect_reset_textures", "is", {"generation", "resource"}},
 {Op::ActorRuns, "actor_runs", "iui", {"generation", "id", "model_index"}},
 {Op::AnimationTimes, "animation_times", "iuis", {"generation", "id", "index", "clip"}},
 {Op::GetAnimation, "get_animation", "iuisa", {"generation", "id", "index", "clip", "times"}},
 {Op::LoadAddInAnimations, "load_add_in_animations", "iuis", {"generation", "id", "index", "resref"}},
 {Op::RemoveAddInAnimations, "remove_add_in_animations", "iui", {"generation", "id", "index"}},
 {Op::CheckAddIn, "check_add_in", "iuissi", {"generation", "id", "index", "source", "clip", "playing"}},
 {Op::CheckChunkRetirement, "check_chunk_retirement", "iui", {"generation", "object_id", "step"}},
 {Op::RequestAnimation, "request_animation", "iuisfif", {"generation", "id", "index", "clip", "speed", "flags", "start"}},
 {Op::PlayAnimation, "play_animation", "iuisfifi", {"generation", "id", "index", "clip", "speed", "flags", "start", "initial_run"}},
 {Op::ActorWind, "actor_wind", "iui", {"generation", "id", "enabled"}},
 {Op::AreaWind, "area_wind", "ifffff", {"generation", "x", "y", "z", "yaw", "pitch"}},
 {Op::CheckHighlightStyle, "check_highlight_style", "ii", {"generation", "outline"}},
 {Op::Highlight, "highlight", "iuiVII", {"generation", "id", "enabled", "colours", "active", "glow"}},
 {Op::Target, "target", "iiiiiiffffffffff", {"generation", "type", "shape", "flags", "spell", "feat",
    "size_x", "size_y", "range", "x", "y", "z", "r", "g", "b", "a"}},
 {Op::Camera, "camera", "iffffffffi", {"generation", "x", "y", "z", "w", "qx", "qy", "qz", "fovy", "cut"}},
 {Op::KeyholeInputs, "keyhole_inputs", "iiiiifff", {"generation", "free_camera", "cutscene", "enabled", "draw", "dia_a", "dia_b", "min_z"}},
 {Op::CheckCameraCut, "check_camera_cut", "ii", {"generation", "expected"}},
 {Op::MapToScreen, "map_to_screen", "iviiia", {"generation", "point", "width", "height", "front_only", "output"}},
 {Op::PickSegment, "pick_segment", "iiiiia", {"generation", "px", "py", "width", "height", "endpoints"}},
 {Op::CastGround, "cast_ground", "ilvva", {"generation", "surface_mask", "from", "to", "point"}},
 {Op::CastSight, "cast_sight", "ivvaa", {"generation", "from", "to", "doors", "result"}},
 {Op::PickWorld, "pick_world", "ilvvaa", {"generation", "surface_mask", "from", "to", "eligible", "result"}},
 {Op::DesktopNotices, "desktop_notices", "iliisss", {"generation", "owner", "width", "height", "target", "preparing", "font"}},
 {Op::HudCompass, "hud_compass", "iliis", {"generation", "owner", "show", "width", "font"}},
 {Op::PartyPanel, "party_panel", "iliiiissf", {"generation", "owner", "x", "y", "width", "height", "portrait", "clip", "sample"}},
 {Op::HudTextInputs, "hud_text_inputs", "IIiio", {"codepoints", "keys", "ctrl_mask", "shift_mask", "window_keys"}},
 {Op::NotePanel, "note_panel", "iiis", {"generation", "view", "serial", "model"}},
 {Op::NoteControl, "note_control", "iiissfffffssffffff", {"generation", "view", "serial", "tag", "model", "x", "y", "z", "width", "height", "font", "label", "align_h", "align_v", "red", "green", "blue", "alpha"}},
 {Op::NoteView, "note_view", "iiiiiiis", {"generation", "view", "serial", "x", "y", "editable", "focus", "notice"}},
 {Op::NoteClip, "note_clip", "iiiss", {"generation", "view", "serial", "tag", "clip"}},
 {Op::NoteBounds, "note_bounds", "iiis", {"generation", "view", "serial", "tag"}},
 {Op::NoteHit, "note_hit", "iiiii", {"generation", "view", "serial", "x", "y"}},
 {Op::NoteInput, "note_input", "iiissii", {"generation", "view", "serial", "action", "text", "value", "mods"}},
 {Op::NotePointer, "note_pointer", "iiiiis", {"generation", "view", "serial", "x", "y", "mode"}},
 {Op::NoteText, "note_text", "iiii", {"generation", "view", "serial", "selected"}},
 {Op::NoteMetrics, "note_metrics", "iii", {"generation", "view", "serial"}},
 {Op::NoteScrollSpan, "note_scroll_span", "iiif", {"generation", "view", "serial", "time"}},
 {Op::NoteScroll, "note_scroll", "iiiffss", {"generation", "view", "serial", "time", "offset", "up", "down"}},
 {Op::NoteClose, "note_close", "iii", {"generation", "view", "serial"}},
 {Op::CxSpellBegin, "cx_spell_begin", "ilousI", {"generation", "view", "owner", "player", "character", "keys"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CxSpellTable, "cx_spell_catalog", "ilaIIIi", {"generation", "view", "labels", "fields", "costs", "domains", "class_rows"}},
#else
 {Op::CxSpellTable, "cx_spell_table", "ilaIII", {"generation", "view", "labels", "fields", "costs", "domains"}},
#endif
 {Op::CxSpellPlayer, "cx_spell_player", "ilIIi", {"generation", "view", "feats", "bonus_feats", "class_count"}},
 {Op::CxSpellClass, "cx_spell_class", "ilisIIIII", {"generation", "view", "index", "name", "fields", "spell_levels", "levels", "known", "slots"}},
 {Op::CxSpellState, "cx_spell_state", "iluvI", {"generation", "view", "hovered", "player_position", "input"}},
 {Op::CxSpellKey, "cx_spell_key", "iliss", {"generation", "view", "key", "entered", "paste"}},
 {Op::CxSpellWindow, "cx_spell_window", "iliii", {"generation", "view", "command", "x", "y"}},
 {Op::CxSpellEvent, "cx_spell_event", "il", {"generation", "view"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CxSpellKeyHeld, "cx_spell_key_held", "ili", {"generation", "view", "key"}},
#endif
 {Op::CxSpellEnd, "cx_spell_end", "il", {"generation", "view"}},
 {Op::CxInteractBegin, "cx_interact_begin", "ilouI", {"generation", "view", "owner", "player", "keys"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CxTabKey, "cx_tab_key", "ilIiuiiI", {"generation", "view", "input", "keyboardMode", "hovered", "hoveredKind", "spell", "pairs"}},
 {Op::CxTabClick, "cx_tab_click", "ilullii", {"generation", "view", "id", "nativeLifetime", "knownLifetime", "portrait", "ctrl"}},
#else
 {Op::CxTabKey, "cx_tab_key", "ilI", {"generation", "view", "input"}},
 {Op::CxTabClick, "cx_tab_click", "ilu", {"generation", "view", "id"}},
#endif
 {Op::CxTabState, "cx_tab_state", "il", {"generation", "view"}},
 {Op::CxInteractKey, "cx_interact_key", "iliiiiiii", {"generation", "view", "code", "down", "repeat", "gameplay", "focused", "typing", "modal"}},
 {Op::CxMouseRequest, "cx_mouse_request", "ilB", {"generation", "view", "bytes"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CxMouseDialogCamera, "cx_mouse_dialog_camera", "ili", {"generation", "view", "state"}},
 {Op::CxMouseActivate, "cx_mouse_activate", "iliuiiI", {"generation", "view", "serial", "hovered", "hoveredKind", "spell", "pairs"}},
#else
 {Op::CxMouseActivate, "cx_mouse_activate", "iliuI", {"generation", "view", "serial", "hovered", "types"}},
#endif
 {Op::CxMouseWindow, "cx_mouse_window", "ilI", {"generation", "view", "input"}},
 {Op::CxMouseHide, "cx_mouse_hide", "ilu", {"generation", "view", "hit"}},
 {Op::CxMouseWalk, "cx_mouse_walk", "il", {"generation", "view"}},
 {Op::CxInteractUp, "cx_interact_up", "i", {"code"}},
 {Op::CxDialogEntry, "cx_dialog_entry", "iliuusss", {"generation","view","serial","owner","speaker","text","name","portrait"}},
 {Op::CxDialogReplies, "cx_dialog_replies", "iliuiiaa", {"generation","view","serial","page","old","continue_flag","ids","lines"}},
 {Op::CxDialogReject, "cx_dialog_reject", "iliu", {"generation","view","serial","page"}},
 {Op::CxDialogHit, "cx_dialog_hit", "iliii", {"generation","view","serial","x","y"}},
 {Op::CxDialogEvent, "cx_dialog_event", "il", {"generation","view"}},
 {Op::CxDialogClose, "cx_dialog_close", "il", {"generation","view"}},
 {Op::CxInteractEnd, "cx_interact_end", "il", {"generation", "view"}},
 {Op::CxInteractClose, "cx_interact_close", "l", {"last_view"}},
 {Op::CxPlatesFrame, "cx_plates_frame", "iuliiiaa", {"generation", "area", "revision", "feedback_word", "cutscene", "options_open", "active", "eye"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CxPlateBands, "cx_plate_bands", "iaa", {"generation", "columns", "rows"}},
 {Op::CxPlateLanguage, "cx_plate_language", "iiB", {"generation", "custom", "bytes"}},
 {Op::CxPlateOverride, "cx_plate_override", "iuB", {"generation", "strref", "bytes"}},
#else
 {Op::CxPlateWord, "cx_plate_word", "iis", {"generation", "row", "word"}},
#endif
 {Op::CxPlateObject, "cx_plate_object", "iulliviiviiiissssssi", {"generation", "id", "native_lifetime", "known_lifetime", "kind", "position", "visible", "has_anchor", "anchor", "plated", "attitude", "damage", "mode", "name", "first", "last", "override_name", "override_text", "portrait", "metadata_ready"}},
#ifdef NWNANALOG_STANDALONE
 {Op::CxPlateHilite, "cx_plate_hilite", "ii", {"generation", "on"}},
#endif
 {Op::CxPlateLine, "cx_plate_line", "iulliBffl", {"generation", "id", "native_lifetime", "known_lifetime", "channel", "line", "per_char", "forced", "age_ms"}},
 {Op::CxCombatText, "cx_combat_text", "iullBsv", {"generation", "id", "native_lifetime", "known_lifetime", "line", "font", "colour"}},
 {Op::CxPlateNote, "cx_plate_note", "iull", {"generation", "id", "native_lifetime", "known_lifetime"}},
 {Op::CxPlateWithdraw, "cx_plate_withdraw", "iull", {"generation", "id", "native_lifetime", "known_lifetime"}},
 {Op::CxPlateSpeakers, "cx_plate_speakers", "ia", {"generation", "speakers"}},
 {Op::CxChatBegin, "cx_chat_begin", "iloI", {"generation", "view", "owner", "keys" }},
 {Op::CxChatState, "cx_chat_state", "iliiiii", {"generation", "view", "focused", "hour", "minutes_per_hour", "foreground", "modal" }},
 {Op::CxVoicePage, "cx_voice_page", "illIa", {"generation", "view", "revision", "hotkeys", "labels" }},
 {Op::CxChatRoster, "cx_chat_roster", "iluIaaII", {"generation", "view", "local_player", "players", "characters", "accounts", "creatures", "party_objects" }},
 {Op::CxChatSpeakerLine, "cx_chat_speaker_line", "iluiusBs", {"generation", "view", "mask", "minor", "player", "portrait", "line", "account" }},
 {Op::CxChatKey, "cx_chat_key", "iliiiiiiiiss", {"generation", "view", "key", "shift", "ctrl", "alt", "modal", "cutscene", "typing", "targeting", "entered", "paste" }},
 {Op::CxChatPointer, "cx_chat_pointer", "iliiiiiii", {"generation", "view", "button", "down", "x", "y", "wheel", "shift", "stock_gui" }},
#ifdef NWNANALOG_STANDALONE
 {Op::CxChatPointer, "cx_spell_pointer", "iliiiiiiil", {"generation", "view", "button", "down", "x", "y", "wheel", "shift", "stock_gui", "spell_view" }},
#endif
 {Op::CxOptionsPressLost, "cx_options_press_lost", "i", {"generation"}},
 {Op::CxOptionsPointer, "cx_options_pointer", "iiiiiiii", {"generation", "x", "y", "button", "pressed", "clicks", "wheel", "gui"}},
 {Op::CxChatHit, "cx_chat_hit", "ilii", {"generation", "view", "x", "y" }},
 {Op::CxChatBounds, "cx_chat_bounds", "il", {"generation", "view" }},
 {Op::CxChatTell, "cx_chat_tell", "ilsi", {"generation", "view", "name", "account" }},
 {Op::CxChatEvent, "cx_chat_event", "il", {"generation", "view" }},
 {Op::CxChatClose, "cx_chat_close", "l", {"view" }},
 {Op::CxInvBegin, "cx_inv_begin", "iulIauii", {"generation", "owner", "view", "keys", "words", "controlled", "serial", "receipt"}},
 {Op::CxInvEnd, "cx_inv_end", "iul", {"generation", "owner", "view"}},
 {Op::CxMenuOpen, "cx_menu_open", "iuluoiissiii", {"generation", "owner", "view", "target", "commands", "x", "y", "title", "server", "root_kind", "inventory_item", "merchant_view"}},
 {Op::CxMenuEvent, "cx_menu_event", "iulo", {"generation", "owner", "view", "commands"}},
 {Op::CxMenuClose, "cx_menu_close", "iulo", {"generation", "owner", "view", "commands"}},
 {Op::CxMenuHit, "cx_menu_hit", "iuloii", {"generation", "owner", "view", "commands", "x", "y"}},
 {Op::CxInvPossess, "cx_inv_possess", "iul", {"generation", "owner", "view"}},
 {Op::CxInvShow, "cx_inv_show", "iulii", {"generation", "owner", "view", "show", "notify"}},
 {Op::CxInvStats, "cx_inv_stats", "iuliiss", {"generation", "owner", "view", "gold", "weight_tenths", "armor_class", "max_weight"}},
 {Op::CxInvIcon, "cx_inv_icon", "iuluiiiiaI", {"generation", "owner", "view", "item", "kind", "width", "height", "rotate", "textures", "rows"}},
 {Op::CxInvItem, "cx_inv_item", "iuluuiiiiiiiiuiiIsiII", {"generation", "owner", "view", "item", "possessor", "repo_x", "repo_y", "base_item", "stack", "ghost", "usable", "identified", "in_container", "slot_mask", "stacking", "container", "properties", "name", "gender", "models", "colors"}},
 {Op::CxInvRemove, "cx_inv_remove", "iulu", {"generation", "owner", "view", "item"}},
 {Op::CxInvEquipment, "cx_inv_equipment", "iulII", {"generation", "owner", "view", "slots", "worn"}},
 {Op::CxInvAdd, "cx_inv_add", "iului", {"generation", "owner", "view", "item", "repo_y"}},
 {Op::CxInvBarter, "cx_inv_barter", "iulu", {"generation", "owner", "view", "item"}},
 {Op::CxInvLoot, "cx_inv_loot", "iuluiisiIii", {"generation", "owner", "view", "container", "is_item", "pages", "title", "page", "grid", "arrived_page", "receipt"}},
 {Op::CxInvKey, "cx_inv_key", "iuliiiis", {"generation", "owner", "view", "key", "shift", "ctrl", "alt", "text"}},
 {Op::CxInvHit, "cx_inv_hit", "iulii", {"generation", "owner", "view", "x", "y"}},
 {Op::CxInvFlags, "cx_inv_flags", "iul", {"generation", "owner", "view"}},
 {Op::CxInvState, "cx_inv_state", "iuliiiiiiiiiiiiiiuii", {"generation", "owner", "view", "modal", "shift", "ctrl", "alt", "x", "y", "targeting", "dragging", "clicks", "inventory_wanted", "presentation_enabled", "associate_type", "all_associates_can_interact", "revealed", "store_item", "store_w", "store_h"}},
 {Op::CxInvPointer, "cx_inv_pointer", "iuliiiii", {"generation", "owner", "view", "button", "down", "x", "y", "wheel"}},
 {Op::CxInvToggle, "cx_inv_toggle", "iuli", {"generation", "owner", "view", "down"}},
 {Op::CxInvTarget, "cx_inv_target", "iuliiiuifffiui", {"generation", "owner", "view", "slot", "gui_tag", "kind", "target", "type", "x", "y", "z", "associate_type", "master", "container"}},
 {Op::CxInvEvent, "cx_inv_event", "iul", {"generation", "owner", "view"}},
 {Op::CxBarFlags, "cx_bar_flags", "iu", {"generation", "owner"}},
 {Op::CxTooltipDelay, "cx_tooltip_delay", "", {}},
 {Op::CxBarOpen, "cx_bar_open", "iulff", {"generation", "owner", "view", "x", "y"}},
 {Op::CxBarCheckLayout, "cx_bar_check_layout", "iuiifiii", {"generation", "owner", "banks", "side", "scale", "locked", "hidden", "compass"}},
 {Op::CxBarSlot, "cx_bar_slot", "iuliiuuiiisss", {"generation", "owner", "view", "index", "type", "item", "item2", "param", "disabled", "outline", "icon", "count", "tooltip"}},
 {Op::CxBarShortcut, "cx_bar_shortcut", "iuliiii", {"generation", "owner", "view", "key", "shift", "ctrl", "alt"}},
 {Op::CxBarState, "cx_bar_state", "iuliiiiiiiiiiiiiii", {"generation", "owner", "view", "mouse_x", "mouse_y", "left", "shift", "ctrl", "alt", "focused", "typing", "modal", "nui_covered", "gui_covered", "has_creature", "ai_active", "options_open", "dragging"}},
 {Op::CxBarClose, "cx_bar_close", "iul", {"generation", "owner", "view"}},
 {Op::CxBarBounds, "cx_bar_bounds", "iuli", {"generation", "owner", "view", "index"}},
 {Op::CxBarPick, "cx_bar_pick", "iuliiii", {"generation", "owner", "view", "x", "y", "nui_covered", "gui_covered"}},
 {Op::CxBarKey, "cx_bar_key", "iulisiiii", {"generation", "owner", "view", "key", "name", "modifier", "escape", "backspace", "del"}},
 {Op::CxBarBind, "cx_bar_bind", "iuli", {"generation", "owner", "view", "active"}},
 {Op::CxBarEvent, "cx_bar_event", "iul", {"generation", "owner", "view"}},
 {Op::CxBarItem, "cx_bar_item", "iuluiiiiaIiII", {"generation", "owner", "view", "item", "kind", "width", "height", "rotate", "textures", "rows", "base_item", "property_types", "property_subtypes"}},
 {Op::CheckCxBarSpell, "check_cx_bar_spell", "iuliiiis", {"generation", "owner", "view", "base_item", "property", "subtype", "param", "expected"}},
 {Op::CxBarSpellTables, "cx_bar_spell_tables", "iulIaII", {"generation", "owner", "view", "spell_indices", "icons", "offsets", "children"}},
 {Op::QuickbarOpen, "quickbar_open", "iuliiis", {"generation", "owner", "view", "page", "width", "height", "font"}},
 {Op::QuickbarOrigin, "quickbar_origin", "iulii", {"generation", "owner", "view", "x", "y"}},
 {Op::QuickbarButton, "quickbar_button", "iulisssi", {"generation", "owner", "view", "index", "clip", "caption", "count", "enabled"}},
 {Op::QuickbarBounds, "quickbar_bounds", "iuli", {"generation", "owner", "view", "index"}},
 {Op::QuickbarPick, "quickbar_pick", "iulii", {"generation", "owner", "view", "x", "y"}},
 {Op::QuickbarClose, "quickbar_close", "iul", {"generation", "owner", "view"}},
 {Op::QuickbarItem, "quickbar_item", "iuliusaIuiiII", {"generation", "owner", "view", "index", "item", "model", "textures", "rows", "other", "param", "base_item", "property_types", "property_subtypes"}},
 {Op::QuickbarIcon, "quickbar_icon", "iuliisaI", {"generation", "owner", "view", "index", "secondary", "model", "textures", "rows"}},
 {Op::ActionQueueArt, "action_queue_art", "iua", {"generation", "owner", "icons"}},
 {Op::ActionQueueOpen, "action_queue_open", "iuliii", {"generation", "owner", "view", "width", "height", "count"}},
 {Op::ActionQueueButton, "action_queue_button", "iulilssi", {"generation", "owner", "view", "index", "serial", "clip", "icon", "pending"}},
 {Op::ActionQueueBounds, "action_queue_bounds", "iuli", {"generation", "owner", "view", "index"}},
 {Op::ActionQueuePick, "action_queue_pick", "iulii", {"generation", "owner", "view", "x", "y"}},
 {Op::ActionQueueClose, "action_queue_close", "iul", {"generation", "owner", "view"}},
 {Op::EffectOpen, "effect_open", "iuliii", {"generation", "owner", "view", "width", "height", "count"}},
 {Op::EffectButton, "effect_button", "iuliilsi", {"generation", "owner", "view", "index", "effect_id", "serial", "resource", "flashing"}},
 {Op::EffectBounds, "effect_bounds", "iuli", {"generation", "owner", "view", "index"}},
 {Op::EffectPick, "effect_pick", "iulii", {"generation", "owner", "view", "x", "y"}},
 {Op::EffectClose, "effect_close", "iul", {"generation", "owner", "view"}},
 {Op::PvpOpen, "pvp_open", "iiu", {"generation", "view", "owner"}},
 {Op::PvpBounds, "pvp_bounds", "iii", {"generation", "view", "slot"}},
 {Op::PvpRowBoxes, "pvp_row_boxes", "iia", {"generation", "view", "boxes"}},
 {Op::PvpRef, "pvp_ref", "iii", {"generation", "view", "slot"}},
 {Op::PvpLabel, "pvp_label", "iiis", {"generation", "view", "slot", "caption"}},
 {Op::PvpAction, "pvp_action", "iiisi", {"generation", "view", "slot", "icon", "enabled"}},
 {Op::PvpWindow, "pvp_window", "iiiiii", {"generation", "view", "x", "y", "pressed", "hover"}},
 {Op::PvpPick, "pvp_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::PvpClose, "pvp_close", "ii", {"generation", "view"}},
 {Op::PvpRow, "pvp_row", "iiiuiiiisss", {"generation", "view", "index", "player_id", "own_likes", "incoming_likes", "member", "reaction", "name", "attitude", "reaction_label"}},
 {Op::PvpRows, "pvp_rows", "iiiiiiii", {"generation", "view", "count", "top", "selected", "pressed", "hover", "locked"}},
 {Op::PvpSpan, "pvp_span", "iif", {"generation", "view", "time"}},
 {Op::PvpScroll, "pvp_scroll", "iiffss", {"generation", "view", "time", "offset", "up", "down"}},
 {Op::DmTreeOpen, "dm_tree_open", "iiui", {"generation", "view", "owner", "chooser"}},
 {Op::DmTreeBounds, "dm_tree_bounds", "iii", {"generation", "view", "slot"}},
 {Op::DmTreeRef, "dm_tree_ref", "iii", {"generation", "view", "slot"}},
 {Op::DmTreeLabel, "dm_tree_label", "iiis", {"generation", "view", "slot", "caption"}},
 {Op::DmTreeWindow, "dm_tree_window", "iiiiiiiii", {"generation", "view", "x", "y", "pressed", "hover", "enabled", "height", "order"}},
 {Op::DmTreePick, "dm_tree_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::DmTreeClose, "dm_tree_close", "ii", {"generation", "view"}},
 {Op::DmTreeLine, "dm_tree_line", "iiis", {"generation", "view", "index", "caption"}},
 {Op::DmTreeSelect, "dm_tree_select", "iiiii", {"generation", "view", "count", "selected", "hovered"}},
 {Op::DmTreeSpan, "dm_tree_span", "iif", {"generation", "view", "time"}},
 {Op::DmTreeScroll, "dm_tree_scroll", "iiffss", {"generation", "view", "time", "offset", "up", "down"}},
 {Op::DmTreeMetrics, "dm_tree_metrics", "iii", {"generation", "view", "top"}},
 {Op::InviteOpen, "invite_open", "iiuui", {"generation", "view", "owner", "inviter", "notice"}},
 {Op::InviteBounds, "invite_bounds", "iii", {"generation", "view", "slot"}},
 {Op::InviteRef, "invite_ref", "iii", {"generation", "view", "slot"}},
 {Op::InviteLabel, "invite_label", "iiis", {"generation", "view", "slot", "caption"}},
 {Op::InviteWindow, "invite_window", "iiiiiiii", {"generation", "view", "x", "y", "pressed", "hover", "checked_state", "pending"}},
 {Op::InvitePick, "invite_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::InviteClose, "invite_close", "ii", {"generation", "view"}},
 {Op::OptionsOpen, "options_open", "iiui", {"generation", "view", "owner", "kind"}},
 {Op::OptionsRef, "options_ref", "iii", {"generation", "view", "slot"}},
 {Op::OptionsLabel, "options_label", "iiis", {"generation", "view", "slot", "text"}},
 {Op::OptionsWindow, "options_window", "iiiiiii", {"generation", "view", "x", "y", "pressed", "hover", "enabled_mask"}},
 {Op::OptionsBounds, "options_bounds", "iii", {"generation", "view", "slot"}},
 {Op::OptionsPick, "options_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::OptionsClose, "options_close", "ii", {"generation", "view"}},
 {Op::KeysOpen, "keys_open", "iiu", {"generation", "view", "owner"}},
 {Op::KeysRef, "keys_ref", "iii", {"generation", "view", "slot"}},
 {Op::KeysLabel, "keys_label", "iiis", {"generation", "view", "slot", "text"}},
 {Op::KeysBounds, "keys_bounds", "iii", {"generation", "view", "slot"}},
 {Op::KeysPick, "keys_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::KeysClose, "keys_close", "ii", {"generation", "view"}},
 {Op::KeysPage, "keys_page", "iiii", {"generation", "view", "page", "count"}},
 {Op::KeysRow, "keys_row", "iiiiss", {"generation", "view", "index", "flags", "name", "binding"}},
 {Op::KeysWindow, "keys_window", "iiiiiiiif", {"generation", "view", "x", "y", "top", "selected", "pressed", "hover", "size_time"}},
 {Op::KeysRail, "keys_rail", "iiffss", {"generation", "view", "time", "offset", "up", "down"}},
 {Op::VideoOpen, "video_open", "iiu", {"generation", "view", "owner"}},
 {Op::VideoRef, "video_ref", "iii", {"generation", "view", "slot"}},
 {Op::VideoLabel, "video_label", "iiis", {"generation", "view", "slot", "text"}},
 {Op::VideoBounds, "video_bounds", "iii", {"generation", "view", "slot"}},
 {Op::VideoPick, "video_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::VideoClose, "video_close", "ii", {"generation", "view"}},
 {Op::VideoModes, "video_modes", "iiis", {"generation", "view", "count", "text"}},
 {Op::VideoWindow, "video_window", "iiiiiiiiif", {"generation", "view", "x", "y", "top", "selected", "pressed", "hover", "pending", "size_time"}},
 {Op::VideoRail, "video_rail", "iiffss", {"generation", "view", "time", "offset", "up", "down"}},
 {Op::StackPopupOpen, "stack_popup_open", "iiuui", {"generation", "view", "owner", "item", "serial"}},
 {Op::InventorySplit, "inventory_split", "iului", {"generation", "owner", "view", "item", "amount"}},
 {Op::EditPopupOpen, "edit_popup_open", "iiuii", {"generation", "view", "owner", "slot", "serial"}},
 {Op::DmPopupOpen, "dm_popup_open", "iiuii", {"generation", "view", "owner", "object_type", "serial"}},
 {Op::EditPopupBounds, "edit_popup_bounds", "iii", {"generation", "view", "slot"}},
 {Op::EditPopupRef, "edit_popup_ref", "iii", {"generation", "view", "slot"}},
 {Op::EditPopupLabel, "edit_popup_label", "iiis", {"generation", "view", "slot", "caption"}},
 {Op::EditPopupWindow, "edit_popup_window", "iiiiiii", {"generation", "view", "x", "y", "pressed", "hover", "focus"}},
 {Op::EditPopupPick, "edit_popup_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::EditPopupClose, "edit_popup_close", "ii", {"generation", "view"}},
 {Op::EditPopupInput, "edit_popup_input", "iiissii", {"generation", "view", "serial", "action", "text", "value", "mods"}},
 {Op::EditPopupPointer, "edit_popup_pointer", "iiiiis", {"generation", "view", "serial", "x", "y", "mode"}},
 {Op::EditPopupText, "edit_popup_text", "iiii", {"generation", "view", "serial", "selected"}},
 {Op::BarterOpen, "barter_open", "iiuiui", {"generation", "view", "owner", "serial", "partner", "locked"}},
 {Op::BarterLabel, "barter_label", "iiis", {"generation", "view", "slot", "caption"}},
 {Op::BarterPortrait, "barter_portrait", "iiis", {"generation", "view", "slot", "name"}},
 {Op::BarterItem, "barter_item", "iiiuiiiiisaIiii", {"generation", "view", "slot", "item", "x", "y", "width", "height", "stack", "model", "names", "rows", "kind", "rotate", "own"}},
 {Op::BarterWindow, "barter_window", "iiiiiii", {"generation", "view", "x", "y", "pressed", "hover", "flags"}},
 {Op::BarterDrag, "barter_drag", "iiiiiii", {"generation", "view", "slot", "x", "y", "width", "height"}},
 {Op::BarterBounds, "barter_bounds", "iii", {"generation", "view", "slot"}},
 {Op::BarterPick, "barter_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::BarterRef, "barter_ref", "iii", {"generation", "view", "slot"}},
 {Op::BarterCell, "barter_cell", "iiiiii", {"generation", "view", "x", "y", "width", "height"}},
 {Op::BarterGold, "barter_gold", "ii", {"generation", "view"}},
 {Op::BarterReturn, "barter_return", "iiuii", {"generation", "view", "item", "x", "y"}},
 {Op::BarterClose, "barter_close", "ii", {"generation", "view"}},
 {Op::StoreOpen, "store_open", "iiuiiii", {"generation", "view", "owner", "serial", "tab", "page", "pages"}},
 {Op::StoreLabel, "store_label", "iiis", {"generation", "view", "slot", "caption"}},
 {Op::StoreItem, "store_item", "iiiuiiiiisaIii", {"generation", "view", "slot", "item", "x", "y", "width", "height", "stack", "model", "names", "rows", "kind", "rotate"}},
 {Op::StoreWindow, "store_window", "iiiiiiiii", {"generation", "view", "x", "y", "pressed", "hover", "flags", "confirm_x", "confirm_y"}},
 {Op::StoreDrag, "store_drag", "iiiiiii", {"generation", "view", "slot", "x", "y", "width", "height"}},
 {Op::StoreBounds, "store_bounds", "iii", {"generation", "view", "slot"}},
 {Op::StorePick, "store_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::StoreMetrics, "store_metrics", "iii", {"generation", "view", "top"}},
 {Op::StoreSpan, "store_span", "iif", {"generation", "view", "time"}},
 {Op::StoreScroll, "store_scroll", "iiffss", {"generation", "view", "time", "offset", "up", "down"}},
 {Op::StoreClose, "store_close", "ii", {"generation", "view"}},
 {Op::ExamineOpen, "examine_open", "iiuuii", {"generation", "view", "owner", "target", "revision", "form"}},
 {Op::ExamineBounds, "examine_bounds", "iii", {"generation", "view", "slot"}},
 {Op::ExamineRef, "examine_ref", "iii", {"generation", "view", "slot"}},
 {Op::ExamineLabel, "examine_label", "iiiB", {"generation", "view", "slot", "bytes"}},
 {Op::ExamineImage, "examine_image", "iisaI", {"generation", "view", "model", "names", "rows"}},
 {Op::ExamineWindow, "examine_window", "iiiiiii", {"generation", "view", "x", "y", "pressed", "hover", "identify"}},
 {Op::ExaminePick, "examine_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::ExamineClose, "examine_close", "ii", {"generation", "view"}},
 {Op::ExamineMetrics, "examine_metrics", "iii", {"generation", "view", "top"}},
 {Op::ExamineSpan, "examine_span", "iif", {"generation", "view", "time"}},
 {Op::ExamineScroll, "examine_scroll", "iiffss", {"generation", "view", "time", "offset", "up", "down"}},
 {Op::JournalOpen, "journal_open", "iiui", {"generation", "view", "owner", "page"}},
 {Op::JournalBounds, "journal_bounds", "iii", {"generation", "view", "index"}},
 {Op::JournalWindow, "journal_window", "iiiiiiis", {"generation", "view", "x", "y", "pressed", "hover", "sort", "caption"}},
 {Op::JournalNoteOpen, "journal_note_open", "iis", {"generation", "view", "text"}},
 {Op::JournalNoteFocus, "journal_note_focus", "iiis", {"generation", "view", "focus", "notice"}},
 {Op::JournalNoteInput, "journal_note_input", "iiissii", {"generation", "view", "page", "action", "text", "value", "mods"}},
 {Op::JournalNotePointer, "journal_note_pointer", "iiiiis", {"generation", "view", "page", "x", "y", "mode"}},
 {Op::JournalNoteText, "journal_note_text", "iiii", {"generation", "view", "page", "selected"}},
 {Op::JournalNoteMetrics, "journal_note_metrics", "iii", {"generation", "view", "page"}},
 {Op::JournalLabelRef, "journal_label_ref", "iii", {"generation", "view", "slot"}},
 {Op::JournalLabel, "journal_label", "iiis", {"generation", "view", "slot", "caption"}},
 {Op::JournalRow, "journal_row", "iiiiiiBB", {"generation", "view", "page", "index", "expanded", "unread", "title", "detail"}},
 {Op::JournalRows, "journal_rows", "iiiiiii", {"generation", "view", "page", "count", "requested_top", "pressed", "hover"}},
 {Op::JournalSpan, "journal_span", "iiif", {"generation", "view", "page", "time"}},
 {Op::JournalScroll, "journal_scroll", "iiiffss", {"generation", "view", "page", "time", "offset", "up", "down"}},
 {Op::JournalPick, "journal_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::JournalClose, "journal_close", "ii", {"generation", "view"}},
 {Op::SheetOpen, "sheet_open", "iiuus", {"generation", "view", "owner", "subject", "caption"}},
 {Op::SheetCharacter, "sheet_character", "iiss", {"generation", "view", "portrait", "level_caption"}},
 {Op::SheetField, "sheet_field", "iissfff", {"generation", "view", "hook", "text", "r", "g", "b"}},
 {Op::SheetDetails, "sheet_details", "iisB", {"generation", "view", "font", "payload"}},
 {Op::SheetEntries, "sheet_entries", "iii", {"generation", "view", "page"}},
 {Op::SheetRow, "sheet_row", "iiiiisss", {"generation", "view", "page", "entry_id", "definition_id", "label", "icon", "value"}},
 {Op::SheetRows, "sheet_rows", "iiiiiii", {"generation", "view", "page", "count", "requested_top", "pressed", "hover"}},
 {Op::SheetRowSpan, "sheet_row_span", "iiif", {"generation", "view", "page", "time"}},
 {Op::SheetRowScroll, "sheet_row_scroll", "iiiffss", {"generation", "view", "page", "time", "offset", "up", "down"}},
 {Op::SheetDrag, "sheet_drag", "iiiiiiii", {"generation", "view", "page", "entry", "x", "y", "width", "height"}},
 {Op::SheetDescription, "sheet_description", "iiiiiB", {"generation", "view", "page", "entry_id", "definition_id", "payload"}},
 {Op::SheetDetailMetrics, "sheet_detail_metrics", "iiii", {"generation", "view", "page", "requested_top"}},
 {Op::SheetDetailSpan, "sheet_detail_span", "iiif", {"generation", "view", "page", "time"}},
 {Op::SheetDetailScroll, "sheet_detail_scroll", "iiiffss", {"generation", "view", "page", "time", "offset", "up", "down"}},
 {Op::SheetBounds, "sheet_bounds", "iii", {"generation", "view", "index"}},
 {Op::SheetWindow, "sheet_window", "iiiiiii", {"generation", "view", "x", "y", "height", "page", "pressed"}},
 {Op::SheetPick, "sheet_pick", "iiii", {"generation", "view", "x", "y"}},
 {Op::SheetClose, "sheet_close", "ii", {"generation", "view"}},
 {Op::MapPanel, "map_panel", "iilsiii", {"generation", "view", "owner", "frame", "columns", "rows", "pixels"}},
 {Op::MapBounds, "map_bounds", "iis", {"generation", "view", "model"}},
 {Op::SoftwarePointer, "software_pointer", "isiiiii", {"owner", "resource", "centered", "x", "y", "width", "height"}},
 {Op::MapDrag, "map_drag", "iiiiii", {"generation", "view", "x", "y", "width", "height"}},
 {Op::MapViewport, "map_viewport", "iiiiii", {"generation", "view", "x", "y", "pan_x", "pan_y"}},
 {Op::MapTile, "map_tile", "iiisi", {"generation", "view", "index", "texture", "orientation"}},
 {Op::MapButton, "map_button", "iiss", {"generation", "view", "model", "clip"}},
 {Op::MapPin, "map_pin", "iiiuffs", {"generation", "view", "kind", "reference", "x", "y", "clip"}},
 {Op::MapPlayer, "map_player", "iifff", {"generation", "view", "x", "y", "heading"}},
 {Op::MapBar, "map_bar", "iiiffi", {"generation", "view", "horizontal", "size_time", "thumb_time", "offset"}},
 {Op::PickMap, "pick_map", "iiii", {"generation", "view", "x", "y"}},
 {Op::CloseMap, "close_map", "ii", {"generation", "view"}},
 {Op::PartyMember, "party_member", "iliussssfsi", {"generation", "owner", "entry", "id", "portrait", "label", "font", "clip", "sample", "state", "available"}},
 {Op::PartyLocator, "party_locator", "iliusf", {"generation", "owner", "entry", "id", "clip", "sample"}},
 {Op::PartyRoster, "party_roster", "iliii", {"generation", "owner", "count", "leader", "offset"}},
 {Op::PartyScrollSpan, "party_scroll_span", "ilf", {"generation", "owner", "size_time"}},
 {Op::PartyScroll, "party_scroll", "ilffss", {"generation", "owner", "thumb_time", "offset", "up", "down"}},
 {Op::PartyButton, "party_button", "ilsss", {"generation", "owner", "model", "hook", "clip"}},
 {Op::MeasureTooltip, "measure_tooltip", "ilisBsi", {"generation", "owner", "column", "model", "label", "font", "width"}},
 {Op::PlaceTooltip, "place_tooltip", "ilisiiiiii", {"generation", "owner", "column", "bubble", "x", "y", "width", "height", "screen_w", "screen_h"}},
 {Op::PartyAnchor, "party_anchor", "ils", {"generation", "owner", "hook"}},
 {Op::PartyBounds, "party_bounds", "ils", {"generation", "owner", "model"}},
 {Op::PickParty, "pick_party", "ilii", {"generation", "owner", "x", "y"}},
 {Op::Draw, "draw", "iiifuiffffiiIi", {"generation", "width", "height",
                                     "delta", "controlled_id", "world_ms", "wind_x", "wind_y", "wind_z", "gui_scale",
                                     "options_active", "options_shown", "drive_keys", "drive_walk"}},
 {Op::HideWorld, "hide_world", "i", {"generation"}},
 {Op::Retire, "retire", "", {}},
 {Op::Shutdown, "shutdown", "", {}},
 {Op::PlayerSample, "player_sample", "", {}},
 {Op::FrameDropStage, "frame_drop_stage", "ii", {"stage", "frame_limit"}},
 {Op::WorkMarker, "work_trace", "isllllsssll",
  {"action", "op", "entity", "life", "source", "source_life", "resource", "site", "result", "bytes", "token"}},
 {Op::Stats, "stats", "", {}}
};

GDExtensionVariantType type(char code) {
 return code == 'o' ? GDEXTENSION_VARIANT_TYPE_OBJECT :
        code == 'a' ? GDEXTENSION_VARIANT_TYPE_ARRAY :
        code == 'v' ? GDEXTENSION_VARIANT_TYPE_VECTOR3 :
        code == 'V' ? GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY :
        code == 'F' ? GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY :
        code == 'I' ? GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY :
        code == 'B' ? GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY :
        code == 's' ? GDEXTENSION_VARIANT_TYPE_STRING :
        code == 'f' ? GDEXTENSION_VARIANT_TYPE_FLOAT : GDEXTENSION_VARIANT_TYPE_INT;
}

std::string invoke(const Method& method, const GDExtensionConstVariantPtr* args, GDExtensionInt count,
                   std::optional<Variant>& result) {
 if (GetCurrentThreadId() != owner_thread) return "Alloy must run on the scene thread";
 if (active && (!active->calling_rig || (method.op != Op::RequestAnimation &&
     method.op != Op::PlayAnimation && method.op != Op::GetAnimation && method.op != Op::AnimationTimes &&
     method.op != Op::ActorFootstep && method.op != Op::ActorPartPose)))
  return std::string("Alloy calls cannot reenter the managed host: ") + method.name + " during " + active->name;
 Invocation invocation(method.name);
 if (!invocation.outer && method.op != Op::FrameDropStage && !reap_reads(method.op == Op::Retire || method.op == Op::Shutdown ||
                                      method.op == Op::PreMainClose))
  return "Godot could not finish the Alloy resource tasks";
 if (count != static_cast<GDExtensionInt>(std::strlen(method.signature))) return "Wrong Alloy argument count";
 int integers[MaxArgs]{};
 uint32_t object_ids[MaxArgs]{};
 double numbers[MaxArgs]{};
 int64_t signed64 = 0, id = 0, target = 0, button_serial = 0;
 // Keep every UTF-8 argument alive through the direct call, including empty piece fields.
 std::array<std::string, 6> text;
 int64_t lifetimes[2]{};
 size_t strings = 0;
 for (int i = 0; i < count; ++i) {
  auto value = const_cast<void*>(args[i]);
  const auto kind = type_of(value);
  const char code = method.signature[i];
  if (kind != type(code) && !(code == 'f' && kind == GDEXTENSION_VARIANT_TYPE_INT))
   return std::string("Wrong Alloy argument type for ") + method.args[i];
  if (kind == GDEXTENSION_VARIANT_TYPE_OBJECT || kind == GDEXTENSION_VARIANT_TYPE_ARRAY ||
      kind == GDEXTENSION_VARIANT_TYPE_VECTOR3 || kind == GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY ||
      kind == GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY ||
      kind == GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY || kind == GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY) continue;
  if (kind == GDEXTENSION_VARIANT_TYPE_STRING) {
   if (strings == text.size()) return "Too many Alloy string arguments";
   text[strings++] = Text(args[i]).bytes();
  } else if (kind == GDEXTENSION_VARIANT_TYPE_FLOAT) {
   as_double(&numbers[i], value);
   // A zero weather FadeTime produces +infinity before the stop endpoint.
   // Only this density belongs to CX's native percentage normalizer.
   if (!std::isfinite(numbers[i]) && !(method.op == Op::AreaWeather && i == 2 && numbers[i] > 0))
    return "Nonfinite Alloy argument";
  } else {
   int64_t number;
   as_int(&number, value);
   if (code == 'l' && ((method.op == Op::ActionQueueButton && i == 4) ||
                      (method.op == Op::EffectButton && i == 5) ||
                      (method.op == Op::CxVoicePage && i == 2))) button_serial = number;
#ifdef NWNANALOG_STANDALONE
   else if (method.op == Op::CxChatPointer && i == 9)
    lifetimes[0] = number;
   else if (method.op == Op::AdvanceWorldFollow && (i == 10 || i == 11))
    lifetimes[i - 10] = number;
   else if (method.op == Op::ReleaseWorldFollow && (i == 2 || i == 3))
    lifetimes[i - 2] = number;
#endif
   else if (code == 'l' && method.op == Op::CxTabClick && (i == 3 || i == 4))
    lifetimes[i - 3] = number;
   else if (code == 'l' && (i == 2 || i == 3) &&
            (method.op == Op::CxPlateObject || method.op == Op::CxPlateLine ||
             method.op == Op::CxPlateNote || method.op == Op::CxCombatText || method.op == Op::CxPlateWithdraw))
    lifetimes[i - 2] = number;
   else if (code == 'l') signed64 = number;
   else if (code == 'u') {
    if (number < 0 || number > UINT32_MAX) return "Alloy object ID exceeds UInt32";
    object_ids[i] = static_cast<uint32_t>(number);
    if (method.op == Op::BeginLookAt && i == 2) target = number;
    else if (i == 1 || (method.op != Op::CxBarSlot && method.op != Op::CxBarItem)) id = number;
   }
   else if (code == 'f') numbers[i] = static_cast<double>(number);
   else if (number < INT32_MIN || number > INT32_MAX) return "Alloy integer exceeds Int32";
   else integers[i] = static_cast<int>(number);
  }
 }
#ifdef NWNANALOG_TEXTURE_CHECK
 if (method.op != Op::CheckCatalog && method.op != Op::EffectCurves && method.op != Op::AreaClockVersion &&
     method.op != Op::AreaLightTurn && method.op != Op::WeatherModels && method.op != Op::StormAudio &&
     method.op != Op::CursorPixels &&
#ifdef NWNANALOG_STANDALONE
     method.op != Op::CursorOpen && method.op != Op::CursorSoftware && method.op != Op::CursorClose &&
     method.op != Op::CxDrivePermitted && method.op != Op::CxDriveWire &&
#endif
     method.op != Op::UiAudio) return "Isolated texture check only";
#endif
 // A timing marker must never start the client or process pending catalog work.
 if (method.op == Op::FrameDropStage) {
  result.emplace(static_cast<int64_t>(started ? client.frame_drop_stage(integers[0], integers[1]) : 0));
  return {};
 }
 if (method.op != Op::AreaClockVersion) bind_client();
 int rc;
 switch (method.op) {
  case Op::Start:
   rc = client.start_window(signed64, integers[1]);
   if (!rc) started = true;
   break;
  case Op::DeviceOpen: {
   Variant data(args[1]);
   const auto length = Variant(data, "size", nullptr, 0).integer();
   if (length != 6) return "Invalid CX player request IDs";
   if (text[0].empty()) return "Missing CX server endpoint";
   PackedBytes storage(data);
   rc = client.device_open(signed64, byte_at(storage.data, 0), static_cast<int>(length), text[0].c_str());
   break;
  }
  case Op::DeviceReceive: {
   Variant data(args[1]);
   const auto length = Variant(data, "size", nullptr, 0).integer();
   if (length < 3 || length > INT32_MAX) return "Invalid CX device frame size";
   PackedBytes storage(data);
   rc = client.device_receive(signed64, byte_at(storage.data, 0), static_cast<int>(length));
   break;
  }
  case Op::DeviceEvent: {
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   rc = client.device_event(signed64, &*result, [](void* out, const char* kind, int number, const char* body) noexcept {
    auto& values = *static_cast<Variant*>(out);
    values.append(Variant(kind));
    values.append(Variant(static_cast<int64_t>(number)));
    values.append(Variant(body));
   });
   break;
  }
  case Op::DeviceClose: rc = client.device_close(signed64); break;
  case Op::NuiReceive: {
   Variant data(args[1]);
   const auto length = Variant(data, "size", nullptr, 0).integer();
   if (length < 1 || length > INT32_MAX) return "Invalid CX NUI input size";
   PackedBytes storage(data);
   rc = client.nui_receive(signed64, byte_at(storage.data, 0), static_cast<int>(length));
   break;
  }
  case Op::ConfigOpen:
   rc = client.config_open(integers[0], integers[1], signed64, text[0].c_str());
   break;
  case Op::DebugSync: rc = client.debug_sync(integers[0], text[0].c_str()); break;
  case Op::DirectorInput:
   switch (client.director_input(integers[0], text[0].c_str())) {
    case 0: return {};
    case 1: return "active";
    case 2: return "saving";
    case 3: return "incomplete";
    default: return "Director capture unavailable";
   }
  case Op::DirectorTrial:
   rc = client.director_trial(integers[0], id, numbers[2], numbers[3], numbers[4], numbers[5]); break;
  case Op::DebugClose: rc = client.debug_close(integers[0]); break;
  case Op::DebugKey: {
   int consumed{};
   rc = client.debug_key(integers[0], integers[1], integers[2], integers[3], text[0].c_str(), &consumed);
   if (!rc) result.emplace(static_cast<int64_t>(consumed));
   break;
  }
  case Op::ConfigSync: rc = client.config_sync(integers[0], text[0].c_str()); break;
  case Op::ConfigClose: rc = client.config_close(integers[0]); break;
  case Op::ConfigFlags: {
   int flags{};
   rc = client.config_flags(integers[0], &flags);
   if (!rc) result.emplace(static_cast<int64_t>(flags));
   break;
  }
  case Op::DebugEvent:
  case Op::ConfigEvent:
  case Op::NuiEvent: {
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   struct Output { Variant* values; bool received{}, failed{}; } output{&*result};
   auto emit = [](void* out, const char* json) noexcept {
    auto& event = *static_cast<Output*>(out);
    if (!json || event.received) { event.failed = true; return; }
    event.received = true;
    try { event.values->append(Variant(json)); }
    catch (...) { event.failed = true; }
   };
   rc = method.op == Op::DebugEvent ? client.debug_event(integers[0], &output, emit)
      : method.op == Op::ConfigEvent ? client.config_event(integers[0], &output, emit)
                                     : client.nui_event(signed64, &output, emit);
   if (!rc && output.failed) return "Cannot read CX NUI event";
   break;
  }
  case Op::DebugPointer:
  case Op::ConfigPointer:
  case Op::NuiPointer: {
   int covered{};
   rc = method.op == Op::DebugPointer
       ? client.debug_pointer(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], &covered)
       : method.op == Op::ConfigPointer
       ? client.config_pointer(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], &covered)
       : client.nui_pointer(signed64, integers[1], integers[2], integers[3], integers[4], integers[5], &covered);
   if (!rc) result.emplace(static_cast<int64_t>(covered));
   break;
  }
  case Op::NuiUpdate:
   rc = client.nui_update(signed64, integers[1]);
   break;
  case Op::NuiDebug: {
   int unknownBinds{};
   rc = client.nui_debug(signed64, integers[1], &unknownBinds);
   if (!rc) result.emplace(static_cast<int64_t>(unknownBinds));
   break;
  }
  case Op::NuiWindowPointer:
   rc = client.nui_window_pointer(signed64, integers[1], integers[2], integers[3]);
   break;
  case Op::NuiCursor: {
   int selected{};
   rc = client.nui_cursor(signed64, integers[1], integers[2], integers[3], integers[4], &selected);
   if (!rc) result.emplace(static_cast<int64_t>(selected));
   break;
  }
  case Op::NuiEditing: {
   int editing{};
   rc = client.nui_editing(signed64, &editing);
   if (!rc) result.emplace(static_cast<int64_t>(editing));
   break;
  }
  case Op::NuiMenuKey: {
   int consumed{};
   rc = client.nui_menu_key(signed64, integers[1], integers[2], &consumed);
   if (!rc) result.emplace(static_cast<int64_t>(consumed));
   break;
  }
  case Op::NuiEscape: {
   int consumed{};
   rc = client.nui_escape(signed64, integers[1], integers[2], integers[3], integers[4], &consumed);
   if (!rc) result.emplace(static_cast<int64_t>(consumed));
   break;
  }
  case Op::ConfigKey:
  case Op::NuiKey: {
   int consumed{};
   rc = method.op == Op::ConfigKey
       ? client.config_key(integers[0], integers[1], integers[2], integers[3], integers[4], &consumed)
       : client.nui_key(signed64, integers[1], integers[2], integers[3], integers[4], &consumed);
   if (!rc) result.emplace(static_cast<int64_t>(consumed));
   break;
  }
  case Op::CheckServerNui: {
   if (started || hud_key_source) return "Server NUI check requires an inactive Alloy renderer";
   const auto owner = hud_window_owner(args[4]);
   if (!owner) return "Missing HUD window key source";
   hud_key_source.emplace(args[4]);
   struct ReleaseKeys { ~ReleaseKeys() { hud_key_source.reset(); } } release;
   rc = client.check_server_nui(text[0].c_str(), text[1].c_str(), text[2].c_str(), text[3].c_str(),
                                owner, hud_window_key, hud_window_name);
   break;
  }
  case Op::StartOffscreenCheck:
   rc = client.start_offscreen_check(integers[0]);
   if (!rc) started = true;
   break;
#ifdef NWNANALOG_STANDALONE
  case Op::CursorOpen: {
   auto window = object_from_id(object_id(args[1]));
   if (cursor_owner || !window || static_cast<int64_t>(object_id(args[1])) != signed64 ||
       !cast_object(window, class_tag(Name("RefCounted").data))) return "Invalid CX cursor window";
   cursor_owner.emplace(args[1]);
   rc = client.cursor_window(signed64, cursor_visibility);
   if (rc) cursor_owner.reset();
   break;
  }
  case Op::CursorSoftware:
   if (!current_window_owner(cursor_owner, signed64)) return "Stale CX cursor window";
   rc = client.cursor_software(signed64, integers[1]);
   break;
  case Op::CursorClose:
   if (!current_window_owner(cursor_owner, signed64)) return "Stale CX cursor window";
   rc = client.cursor_window(signed64, nullptr);
   if (!rc) cursor_owner.reset();
   break;
#endif
  case Op::CursorPixels: {
   // A pregame pointer can precede the renderer. Keep both packed arrays
   // local to this call and let CX alone interpret the installed TGA.
   Variant data(args[0]);
   const auto length = Variant(data, "size", nullptr, 0).integer();
   if (length <= 0 || length > INT32_MAX) return "Invalid cursor TGA length";
   PackedBytes storage(data);
   constexpr int limit = 256, capacity = limit * limit * 4;
   Variant pixels(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
   const auto resize = [&](int bytes_needed) {
    Variant size(static_cast<int64_t>(bytes_needed));
    GDExtensionConstVariantPtr values[] = {size.data};
    return Variant(pixels, "resize", values, 1).integer() == 0;
   };
   if (!resize(capacity)) return "Cannot allocate cursor RGBA storage";
   auto* bytes = packed_byte_ptr(pixels.data);
   if (!bytes) return "Missing cursor RGBA storage";
   int width{}, height{};
   rc = client.cursor_pixels(byte_at(storage.data, 0), static_cast<int>(length),
                             writable_byte_at(bytes, 0), capacity, &width, &height);
   if (rc) break;
   if (width < 1 || width > limit || height < 1 || height > limit) return "Invalid CX cursor dimensions";
   if (!resize(width * height * 4)) return "Cannot size cursor RGBA storage";
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   result->append(Variant(static_cast<int64_t>(width)));
   result->append(Variant(static_cast<int64_t>(height)));
   result->append(pixels);
   break;
  }
  case Op::PrimaryModel: {
   // A model request can precede begin_area. Never replace the active
   // catalog or bind the caller's catalog beyond this synchronous read.
   Variant source(args[0]), resource(args[1]);
   const uint8_t* data = nullptr;
   const int size = catalog_bytes(source, resource, 2078, invocation.bytes, &data);
   char name[256]{};
   rc = client.primary_model(text[0].c_str(), data, size, name, sizeof(name));
   if (!rc) return name;
   break;
  }
  case Op::AreaLoaded: rc = client.area_loaded(integers[0]); break;
  case Op::CheckBakeInputs: rc = client.check_bake_inputs(integers[0]); break;
  case Op::CheckCasterWorld: rc = client.check_caster_world(integers[0], integers[1]); break;
  case Op::CheckDoorOwner: rc = client.check_door_owner(integers[0], signed64, text[0].c_str()); break;
  case Op::CheckPropAnimation:
   rc = client.check_prop_animation(text[0].c_str(), numbers[1]);
   break;
  case Op::CheckAdmission:
   rc = client.check_admission(id, integers[1]);
   break;
  case Op::CheckCreature:
   rc = client.check_creature(id, integers[1], integers[2]);
   break;
  case Op::CheckOutfit:
   rc = client.check_outfit(id, text[0].c_str(), text[1].c_str(), numbers[3], numbers[4]);
   break;
  case Op::CheckPlayback:
   rc = client.check_playback(id, text[0].c_str(), numbers[2], numbers[3], numbers[4], numbers[5]);
   break;
  case Op::CheckPose:
   rc = client.check_pose(id, text[0].c_str(), numbers[2], numbers[3], numbers[4], numbers[5], numbers[6], numbers[7], numbers[8]);
   break;
  case Op::CheckEquipment:
   rc = client.check_equipment(id, integers[1]);
   break;
  case Op::CheckTileMotion:
   rc = client.check_tile_motion();
   break;
  case Op::CheckTilePixels:
   rc = client.check_tile_pixels();
   break;
  case Op::LoadingUpdate:
   rc = client.loading_update(integers[0], integers[1], text[0].c_str(), text[1].c_str(), text[2].c_str(),
                              text[3].c_str(), numbers[6], integers[7], integers[8], integers[9]);
   break;
  case Op::LoadingDraw:
   rc = client.loading_draw(integers[0], integers[1], integers[2], integers[3], numbers[4], numbers[5]);
   break;
  case Op::LoadingArtReady: {
   int ready{};
   rc = client.loading_art_ready(integers[0], integers[1], &ready);
   if (!rc) result.emplace(static_cast<int64_t>(ready));
   break;
  }
  case Op::LoadingCoverOwner: {
   int value{};
   rc = client.loading_cover_owner(integers[0], integers[1], integers[2], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::LoadingCoverKey: {
   int value{};
   rc = client.loading_cover_key(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::LoadingCoverButton: {
   int value{};
   rc = client.loading_cover_button(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::LoadingPick: {
   int hit{};
   rc = client.loading_pick(integers[0], integers[1], integers[2], integers[3], &hit);
   if (!rc) result.emplace(static_cast<int64_t>(hit));
   break;
  }
  case Op::LoadingClose:
   rc = client.loading_close(integers[0], integers[1]);
   break;
  case Op::StartupDraw:
   rc = client.startup_draw(integers[0], integers[1], numbers[2], numbers[3], text[0].c_str(), integers[5], integers[6]);
   break;
  case Op::StartupClose:
   rc = client.startup_close();
   break;
  case Op::MovieDraw: {
   Variant data(args[8]);
   const auto length = Variant(data, "size", nullptr, 0).integer();
   if (length <= 0 || length > INT32_MAX) return "Invalid CX movie rows";
   PackedBytes storage(data);
   rc = client.movie_draw(integers[0], integers[1], numbers[2], numbers[3], integers[4], integers[5],
                          integers[6], integers[7], byte_at(storage.data, 0), static_cast<int>(length));
   break;
  }
  case Op::MovieClose:
   rc = client.movie_close();
   break;
  case Op::PreMainOpenWithFiles:
   invocation.bind(args[1]);
   catalog->pre_main = true;
   rc = client.pre_main_open(integers[0], read_resource, resource_kind, locate_resource, texture_file, resource_names, integers[2]);
   if (!rc) {
    // If a callback failed despite admission, unwind the admitted view before
    // dropping its source. A rejected close leaves the binding for shutdown.
    invocation.drop_catalog = false;
    if (!invocation.failure.empty()) {
     rc = client.pre_main_close(integers[0]);
     invocation.drop_catalog = !rc;
     if (!rc) rc = client.panel_surface(-1,0);
    }
   }
   break;
  case Op::PreMainSelect:
   rc = client.pre_main_select(integers[0], integers[1], integers[2]);
   break;
  case Op::PreKeysOpen:
   rc = client.pre_keys_open(integers[0], integers[1]);
   break;
  case Op::PreVideoOpen:
   rc = client.pre_video_open(integers[0], integers[1]);
   break;
  case Op::PreMainClose:
   if (!catalog || !catalog->pre_main) return "No active pregame catalog";
   rc = client.pre_main_close(integers[0]);
   invocation.drop_catalog = !rc;
   break;
  case Op::PanelSurface:
   rc = client.panel_surface(integers[0],integers[1]);
   break;
  case Op::PreMainKeys: {
   if (!catalog || !catalog->pre_main || catalog->key_source)
    return "Missing or already bound pregame keyboard";
   auto source = object_from_id(object_id(args[1]));
   if (!source || !cast_object(source, class_tag(Name("RefCounted").data)))
    return "Expected a live pregame key source";
   PackedInput keys(args[2], as_indices);
   catalog->key_source.emplace(args[1]);
   rc = client.pre_main_keys(integers[0], static_cast<int64_t>(object_id(args[1])), keys.indices(), keys.count,
                             pre_main_window_key, pre_main_window_name,
#ifdef NWNANALOG_STANDALONE
                             pre_main_key_down,
#endif
                             pre_main_copy, pre_main_paste);
   if (rc) catalog->key_source.reset();
   break;
  }
  case Op::PreMainKey: {
   if (!catalog || !catalog->key_source) return "No pregame keyboard source";
   int flags{};
   rc = client.pre_main_key(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
                            text[0].c_str(), &flags);
   if (!rc) result.emplace(static_cast<int64_t>(flags));
   break;
  }
  case Op::PreMainDraw:
   rc = client.pre_main_draw(integers[0], integers[1], integers[2], numbers[3], numbers[4], integers[5], integers[6], integers[7], integers[8], integers[9], integers[10], integers[11], numbers[12], text[0].c_str());
   break;
  case Op::PreBrowserOpen:
   rc = client.pre_browser_open(integers[0], integers[1], integers[2]);
   break;
  case Op::PreBrowserClose:
   rc = client.pre_browser_close(integers[0]);
   break;
  case Op::PreBrowserPointer:
   rc = client.pre_browser_pointer(integers[0], integers[1], integers[2], text[0].c_str());
   break;
  case Op::PreBrowserRef:
  case Op::PreMainRef: {
   auto get_ref = method.op == Op::PreBrowserRef ? client.pre_browser_ref : client.pre_main_ref;
   int ref{};
   rc = get_ref(integers[0], integers[1], &ref);
   if (!rc) result.emplace(static_cast<int64_t>(ref));
   break;
  }
  case Op::PreBrowserLabel:
  case Op::PreMainLabel: {
   auto label = method.op == Op::PreBrowserLabel ? client.pre_browser_label : client.pre_main_label;
   rc = label(integers[0], integers[1], text[0].c_str());
   break;
  }
  case Op::PreRecordBegin:
   rc = client.pre_record_begin(integers[0], integers[1], integers[2], text[0].c_str(), text[1].c_str());
   break;
  case Op::PreRecordField:
   rc = client.pre_record_field(integers[0], text[0].c_str(), text[1].c_str());
   break;
  case Op::PreLobbyInfo:
  case Op::PreRecordDetails: {
   Variant payload(args[2]);
   const auto length = Variant(payload, "size", nullptr, 0).integer();
   if (length < 0 || length > INT32_MAX) return "Invalid chooser document length";
   PackedBytes storage(payload);
   auto submit = method.op == Op::PreLobbyInfo ? client.pre_lobby_info : client.pre_record_details;
   rc = submit(integers[0], text[0].c_str(),
               length ? byte_at(storage.data, 0) : nullptr, static_cast<int>(length));
   break;
  }
  case Op::PreRecordRow:
   rc = client.pre_record_row(integers[0], integers[1], integers[2], integers[3], text[0].c_str(),
                              text[1].c_str(), text[2].c_str(), integers[4]);
   break;
  case Op::PreRecordDescription: {
   Variant payload(args[4]);
   const auto length = Variant(payload, "size", nullptr, 0).integer();
   if (length < 0 || length > INT32_MAX) return "Invalid character record description length";
   PackedBytes storage(payload);
   rc = client.pre_record_description(integers[0], integers[1], integers[2], integers[3],
                                       length ? byte_at(storage.data, 0) : nullptr, static_cast<int>(length));
   break;
  }
  case Op::PreListBegin:
   rc = client.pre_list_begin(integers[0], integers[1], integers[2], integers[3]);
   break;
  case Op::PreListRow:
   rc = client.pre_list_row(integers[0], integers[1], integers[2], integers[3], text[0].c_str(), text[1].c_str(),
                            text[2].c_str(), text[3].c_str(), text[4].c_str(), text[5].c_str());
   break;
  case Op::LevelPresented: {
   int shown{};
   rc = client.level_presented(integers[0], &shown);
   if (!rc) result.emplace(static_cast<int64_t>(shown));
   break;
  }
  case Op::LevelOpen:
   rc = client.level_open(integers[0], integers[1], object_ids[2], integers[3], signed64);
   break;
  case Op::PreLoginOpen:
   rc = client.pre_login_open(integers[0], integers[1], integers[2]);
   break;
  case Op::PreLoginPlace:
   rc = client.pre_login_place(integers[0], integers[1], integers[2], integers[3], integers[4],
                               integers[5], integers[6], integers[7]);
   break;
  case Op::PreLoginDrop: {
   int selected{};
   rc = client.pre_login_drop(integers[0], integers[1], integers[2], integers[3], integers[4], &selected);
   if (!rc) result.emplace(static_cast<int64_t>(selected));
   break;
  }
  case Op::PreCreationPlace:
   rc = client.pre_creation_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::PreSkillsPlace:
   rc = client.pre_skills_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], integers[7]);
   break;
  case Op::PreDomainsPlace:
   rc = client.pre_domains_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
     integers[6], integers[7], integers[8], integers[9]);
   break;
  case Op::PreInformationVoice:
   rc = client.pre_information_voice(integers[0], integers[1]);
   break;
  case Op::PreAppearanceBegin:
   rc = client.pre_appearance_begin(integers[0], integers[1]);
   break;
  case Op::PreAppearancePiece: {
   PackedInput rows(args[11], as_indices);
   rc = client.pre_appearance_piece(integers[0], integers[1], text[0].c_str(), text[1].c_str(), numbers[4], integers[5],
                                    text[2].c_str(), integers[7], text[3].c_str(), integers[9], integers[10], rows.indices(), rows.count);
   break;
  }
  case Op::PreAppearancePose:
   rc = client.pre_appearance_pose(integers[0], integers[1], numbers[2], numbers[3], numbers[4], text[0].c_str());
   break;
  case Op::PreAppearanceColor: {
   std::array<float, 2> point{};
   rc = client.pre_appearance_color(integers[0], integers[1], integers[2], point.data());
   if (!rc) result.emplace(point);
   break;
  }
  case Op::PreAppearancePlace:
   rc = client.pre_appearance_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
     integers[6], integers[7], integers[8], integers[9], integers[10]);
   break;
  case Op::PreFeatsPlace:
   rc = client.pre_feats_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
     integers[6], integers[7], integers[8]);
   break;
  case Op::PreSpellsPlace:
   rc = client.pre_spells_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
     integers[6], integers[7], integers[8], integers[9], integers[10], integers[11]);
   break;
  case Op::PrePortraitBegin:
   rc = client.pre_portrait_begin(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::PreRadioPlace:
   rc = client.pre_radio_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::PreListPlace:
   rc = client.pre_list_place(integers[0], integers[1], integers[2], integers[3], integers[4],
                              integers[5], integers[6], integers[7], integers[8]);
   break;
  case Op::PreResourceProgress:
   rc = client.pre_resource_progress(integers[0], integers[1], integers[2]);
   break;
  case Op::PreBrowserPlace:
   rc = client.pre_browser_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], integers[7]);
   break;
  case Op::PreMainPlace:
   rc = client.pre_main_place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5]);
   break;
  case Op::ConfigBounds:
  case Op::PreBrowserBounds:
  case Op::PreMainBounds: {
   auto bounds = method.op == Op::PreBrowserBounds ? client.pre_browser_bounds : client.pre_main_bounds;
   std::array<float, 4> rect{};
   rc = method.op == Op::ConfigBounds ? client.config_bounds(integers[0], text[0].c_str(), rect.data())
                                      : bounds(integers[0], integers[1], rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::PreBrowserPick:
  case Op::PreMainPick: {
   auto pick = method.op == Op::PreBrowserPick ? client.pre_browser_pick : client.pre_main_pick;
   int hit{};
   rc = pick(integers[0], integers[1], integers[2], &hit);
   if (!rc) result.emplace(static_cast<int64_t>(hit));
   break;
  }
  case Op::BeginArea:
   invocation.bind(args[5]);
   rc = client.open_area(integers[0], integers[1], integers[2], numbers[3], integers[4],
                         read_resource, resource_kind, locate_resource, texture_file, resource_names);
   if (!rc && invocation.failure.empty()) invocation.drop_catalog = false;
   break;
  case Op::ReloadModels: {
   if (!catalog) return "area_pending";
   // Preserve the lists of resrefs and their UTF-8 storage through the synchronous call.
   std::vector<std::string> names[3];
   std::vector<const char*> pointers[3];
   for (int list = 0; list < 3; ++list) {
    Variant keys(args[1 + list]);
    const auto n = Variant(keys, "size", nullptr, 0).integer();
    if (n < 0 || n > INT32_MAX) return "Invalid Alloy reload key count";
    names[list].resize(static_cast<size_t>(n));
    pointers[list].resize(static_cast<size_t>(n));
    for (int i = 0; i < n; ++i) {
     Variant key(keys, i);
     if (type_of(key.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Expected string Alloy reload keys";
     names[list][i] = Text(key.data).bytes();
     pointers[list][i] = names[list][i].c_str();
    }
   }
   rc = client.reload_models(integers[0], pointers[0].data(), static_cast<int>(pointers[0].size()),
                             pointers[1].data(), static_cast<int>(pointers[1].size()),
                             pointers[2].data(), static_cast<int>(pointers[2].size()));
   break;
  }
#if defined(NWNANALOG_STANDALONE) && !defined(NWNANALOG_TEXTURE_CHECK)
  case Op::CompileCatalog: {
   if (started || catalog) return "The CX model compiler requires its own session";
   invocation.bind(args[0]);
   int exit_code = 0;
   rc = client.compile_catalog(read_resource, resource_kind, locate_resource, texture_file, resource_names, &exit_code);
   if (!rc) result.emplace(static_cast<int64_t>(exit_code));
   break;
  }
#endif
  case Op::CheckCatalog:
   invocation.bind(args[0]);
#ifdef NWNANALOG_TEXTURE_CHECK
   if (menu_owner || !object_from_id(object_id(args[1]))) return "Invalid item command source";
   {
    Variant events(GDEXTENSION_VARIANT_TYPE_ARRAY);
    menu_owner.emplace(args[1]);
    rc = client.check_catalog(read_resource, resource_kind, locate_resource, texture_file, resource_names,
        static_cast<int64_t>(object_id(args[1])), item_slots, menu_store_input, self_action,
        &events, append_inventory_event);
    menu_owner.reset();
    if (!rc && Variant(events, "size", nullptr, 0).integer() > 0) {
     Variant receiver(args[1]);
     GDExtensionConstVariantPtr inputs[] = {events.data};
     if (Variant(receiver, "inventory_actions", inputs, 1).integer()) return "Inventory action handoff failed";
    }
   }
#else
   rc = client.check_catalog(read_resource, resource_kind, locate_resource, texture_file, resource_names);
#endif
   break;
  case Op::GrassOptions:
   rc = client.grass_options(integers[0], integers[1], numbers[2], numbers[3], numbers[4], numbers[5], integers[6]); break;
  case Op::GrassMaterial:
   rc = client.grass_material(integers[0], integers[1], text[0].c_str(), numbers[3], numbers[4],
     numbers[5], numbers[6], numbers[7], numbers[8], numbers[9], numbers[10],
     numbers[11], numbers[12], numbers[13], numbers[14]); break;
  case Op::AreaClockVersion:
#ifdef NWNANALOG_STANDALONE
   result.emplace(int64_t{18});
#else
   result.emplace(int64_t{16});
#endif
   return {};
  case Op::AreaLightTurn: {
   float source[3], target_dir[3], value[3];
   as_vector3(source, const_cast<void*>(args[0]));
   as_vector3(target_dir, const_cast<void*>(args[1]));
   if (client.area_light_turn(source, target_dir, numbers[2], value)) return "CX refused the area light turn";
   result.emplace(value);
   return {};
  }
#ifdef NWNANALOG_STANDALONE
  case Op::UiAudio: {
   const auto owner = object_id(args[1]);
   if (!object_from_id(owner)) return "Missing UI audio owner";
   rc = client.ui_audio(integers[0], owner, ui_audio);
   break;
  }
  case Op::StormAudio: {
   const auto owner = object_id(args[1]);
   if (!object_from_id(owner)) return "Missing world audio owner";
   rc = client.storm_audio(integers[0], owner, storm_audio);
   break;
  }
  case Op::WeatherModels: {
   Variant rows(args[1]);
   const auto n = Variant(rows, "size", nullptr, 0).integer();
   if (n < 1 || n > 256) return "Invalid CX weather table length";
   std::vector<std::string> names(static_cast<size_t>(n));
   std::vector<const char*> cells(static_cast<size_t>(n));
   for (int i = 0; i < n; ++i) {
    Variant cell(rows, i);
    if (type_of(cell.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Expected ModelLightning cell";
    names[i] = Text(cell.data).bytes();
    cells[i] = names[i].c_str();
   }
   rc = client.weather_models(integers[0], cells.data(), static_cast<int>(n));
   break;
  }
  case Op::AreaDayNight: {
   PackedInput fields(args[1], as_indices);
   float moon[3], sun[3], curve[3], receipt[16]{};
   as_vector3(moon, const_cast<void*>(args[2]));
   as_vector3(sun, const_cast<void*>(args[3]));
   as_vector3(curve, const_cast<void*>(args[4]));
   rc = client.area_day_night(integers[0], fields.indices(), fields.count, moon, sun, curve,
                              numbers[5], numbers[6], numbers[7], receipt);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float x : receipt) result->append(Variant(static_cast<double>(x)));
   }
   break;
  }
  case Op::AreaFogRange:
   rc = client.area_fog_range(integers[0], numbers[1], numbers[2], numbers[3], numbers[4]);
   break;
#else
  case Op::AreaPalette: {
   PackedInput fields(args[0], as_indices);
   float receipt[11]{};
   if (client.area_palette(fields.indices(), fields.count, numbers[1], numbers[2], receipt))
    return "CX refused the area palette";
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   for (float x : receipt) result->append(Variant(static_cast<double>(x)));
   return {};
  }
  case Op::AreaLights:
   rc = client.area_lights(integers[0], integers[1], integers[2], integers[3],
                           numbers[4], numbers[5], numbers[6], numbers[7], numbers[8], numbers[9],
                           numbers[10], numbers[11], numbers[12], numbers[13], numbers[14], numbers[15]);
   break;
  case Op::AreaFog:
   rc = client.area_fog(integers[0], numbers[1], numbers[2], numbers[3], numbers[4],
                        numbers[5], numbers[6], numbers[7], numbers[8]);
   break;
#endif
  case Op::ShinyWater: rc = client.shiny_water(integers[0], integers[1]); break;
  case Op::ParticleOptions: rc = client.particle_options(integers[0], integers[1], integers[2]); break;
  case Op::SkyAlpha: rc = client.sky_alpha(integers[0], numbers[1], integers[2]); break;
  case Op::TilesetEnvironment:
   if (text[0].find('\0') != std::string::npos) return "Embedded NUL in environment CResRef";
   rc = client.tileset_environment(integers[0], text[0].c_str());
   break;
  case Op::WeatherTileset: rc = client.weather_tileset(integers[0], text[0].c_str()); break;
  case Op::WeatherPlaced: rc = client.weather_placed(integers[0]); break;
  case Op::AreaWeather: {
   Variant feedback(args[3]);
   if (Variant(feedback, "size", nullptr, 0).integer() != 1 ||
       booleanize(Variant(feedback, "is_read_only", nullptr, 0).data) ||
       type_of(Variant(feedback, 0).data) != GDEXTENSION_VARIANT_TYPE_INT)
    return "Expected one writable integer for the current weather row";
   int current = 0;
   rc = client.area_weather(integers[0], integers[1], numbers[2], &current);
   if (rc || !invocation.failure.empty()) break;
   Variant value(static_cast<int64_t>(current));
   GDExtensionBool valid{}, oob{};
   set_indexed(feedback.data, 0, value.data, &valid, &oob);
   if (!valid || oob) return "Cannot write the current weather row";
   break;
  }
  case Op::CheckEnvironmentFrame: rc = client.check_environment_frame(integers[0]); break;
  case Op::CheckCoverOpen:
   rc = client.check_cover_open(integers[0], numbers[1], numbers[2], numbers[3]);
   if (rc == 2) return "sheltered";
   break;
  case Op::CheckKeyholeFrame: rc = client.check_keyhole_frame(integers[0], integers[1]); break;
  case Op::AreaSky:
  case Op::CheckSceneSky:
   rc = (method.op == Op::AreaSky ? client.area_sky : client.check_scene_sky)(
           integers[0], integers[1], integers[2], text[0].c_str(), text[1].c_str(), text[2].c_str(), text[3].c_str());
   break;
  case Op::TileTime:
   rc = client.tile_time(integers[0], integers[1], integers[2], integers[3], numbers[4], numbers[5]);
   break;
  case Op::PlaceBorder:
   rc = client.place_border(integers[0], text[0].c_str(), integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::CheckBorders: rc = client.check_borders(integers[0], integers[1], integers[2]); break;
  case Op::SetFoggedByWar: rc = client.set_fogged_by_war(integers[0], integers[1], integers[2]); break;
  case Op::CheckExploration: rc = client.check_exploration(integers[0], integers[1], integers[2], integers[3]); break;
  case Op::CheckTileFade: rc = client.check_tile_fade(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5]); break;
  case Op::SetTileFlames: rc = client.set_tile_flames(integers[0], integers[1], integers[2], integers[3]); break;
  case Op::CheckTileFlames: rc = client.check_tile_flames(integers[0], integers[1], integers[2], integers[3]); break;
  case Op::PlaceTile:
   rc = client.place_tile(integers[0], integers[1], text[0].c_str(), integers[3], integers[4],
                          numbers[5], numbers[6], numbers[7], numbers[8], numbers[9], numbers[10], text[1].c_str(), integers[12], integers[13], integers[14]);
   break;
  case Op::SetTileLights:
   rc = client.set_tile_lights(integers[0], integers[1], numbers[2], numbers[3], numbers[4], numbers[5], numbers[6], numbers[7]);
   break;
  case Op::Light:
   rc = client.light(integers[0], id, integers[2], numbers[3], numbers[4], numbers[5],
                     numbers[6], numbers[7], numbers[8]);
   break;
  case Op::Unlight: rc = client.unlight(integers[0], id); break;
  case Op::ViewLight: {
   Variant runtime(args[12]);
   rc = client.view_light(integers[0], id, integers[2], integers[3], text[0].c_str(), text[1].c_str(),
                          numbers[6], text[2].c_str(), text[3].c_str(), numbers[9], numbers[10], integers[11],
                          &runtime, view_light_input, nui_curve_sample, nui_curve_release);
   break;
  }
  case Op::RemoveViewLight: rc = client.remove_view_light(integers[0], integers[1]); break;
  case Op::BlindLights: rc = client.blind_lights(integers[0], integers[1]); break;
  case Op::CheckBlindLights: rc = client.check_blind_lights(integers[0], integers[1], integers[2]); break;
  case Op::PlaceStatic:
  case Op::CheckStaticScenery:
   rc = (method.op == Op::PlaceStatic ? client.place_static : client.check_static_scenery)(
           integers[0], id, text[0].c_str(), numbers[3], numbers[4], numbers[5], numbers[6], numbers[7], numbers[8], numbers[9]);
   break;
  case Op::CheckStaticCell: rc = client.check_static_cell(integers[0]); break;
  case Op::CheckStaticCount: rc = client.check_static_count(integers[0], integers[1], integers[2]); break;
  case Op::Place: rc = client.place(integers[0], id, text[0].c_str(), integers[3]); break;
  case Op::ActionMarker:
   rc = client.action_marker(integers[0], signed64, text[0].c_str(), id, numbers[4], numbers[5], numbers[6]); break;
  case Op::Pose:
   rc = client.pose(integers[0], id, numbers[2], numbers[3], numbers[4], numbers[5],
                    numbers[6], numbers[7], numbers[8], numbers[9]);
   break;
  case Op::Remove: rc = client.remove(integers[0], id); break;
  case Op::TriggerCreate: {
   PackedInput vertices(args[2], as_vertices), indices(args[3], as_indices);
   const auto* xyz = vertices.count ? static_cast<const float*>(vertex_at(vertices.data, 0)) : nullptr;
   const auto* order = indices.count ? index_at(indices.data, 0) : nullptr;
   if ((vertices.count && !xyz) || (indices.count && !order)) return "Missing Alloy trigger array storage";
   rc = client.trigger_create(integers[0], id, xyz, vertices.count, order, indices.count);
   break;
  }
  case Op::TriggerRemove: rc = client.trigger_remove(integers[0], id); break;
  case Op::TriggerHighlight: rc = client.trigger_highlight(integers[0], id, integers[2], numbers[3], integers[4]); break;
  case Op::TriggerParams: rc = client.trigger_params(integers[0], id, numbers[2], numbers[3], numbers[4], numbers[5]); break;
  case Op::Actor: rc = client.actor(integers[0], id); break;
  case Op::Item: rc = client.item(integers[0], id); break;
  case Op::Piece:
   rc = client.piece(integers[0], id, text[0].c_str(), text[1].c_str(), numbers[4], integers[5],
                     text[2].c_str(), integers[7], text[3].c_str(), integers[9], integers[10]);
   break;
  case Op::ItemPalette:
   rc = client.item_palette(integers[0], id, text[0].c_str());
   break;
  case Op::Dye:
   rc = client.dye_rows(integers[0], id, integers + 2, static_cast<int>(count - 2));
   break;
  case Op::ReplaceActorTexture: rc = client.replace_actor_texture(integers[0], id, integers[2], text[0].c_str()); break;
  case Op::RestoreActorTexture: rc = client.restore_actor_texture(integers[0], id, integers[2], text[0].c_str(), integers[4]); break;
  case Op::CheckProgramTexture: rc = client.check_program_texture(integers[0], id, text[0].c_str()); break;
  case Op::ProgrammedActorPart:
   rc = client.programmed_actor_part(integers[0], id, text[0].c_str(), numbers[3], numbers[4], numbers[5]);
   break;
  case Op::ActorPose: rc = client.actor_pose(integers[0], id, numbers[2], numbers[3], numbers[4], numbers[5], numbers[6], numbers[7]); break;
  case Op::ActorFootstep: {
   if (!invocation.outer || invocation.outer->rig_id != id) return "No active Alloy footstep owner";
   Variant audio(args[8]);
   rc = client.actor_footstep(integers[0], id, integers[2], integers[3], integers[4],
                              integers[5], integers[6], integers[7],
#ifdef NWNANALOG_STANDALONE
                              actor_step_surface, actor_step_row,
#endif
                              play_actor_step, &audio);
   break;
  }
  case Op::ActorMotion:
   rc = client.actor_motion(integers[0], id, integers[2], integers[3], numbers[4], numbers[5], integers[6],
                            integers[7], integers[8], numbers[9], numbers[10], integers[11],
                            numbers[12], numbers[13], integers[14]); break;
  case Op::BeginLookAt:
   rc = client.begin_look_at(integers[0], id, target, text[0].c_str(), text[1].c_str(), numbers[5], numbers[6], numbers[7]); break;
  case Op::EndLookAt: rc = client.end_look_at(integers[0], id); break;
  case Op::RemoveActor: rc = client.remove_actor(integers[0], id); break;
  case Op::SeedActorRun:
   rc = client.seed_actor_run(integers[0], id, integers[2], integers[3], text[0].c_str(), numbers[5],
                              integers[6], numbers[7], numbers[8], numbers[9]); break;
  case Op::SealActor: rc = client.seal_actor(integers[0], id); break;
  case Op::CxFreeWindow: {
   PackedInput fields(args[2], as_indices);
   int reply[12]{};
   float position[3], state[10]{};
   as_vector3(position, const_cast<void*>(args[3]));
   rc = client.cx_free_window(integers[0], object_ids[1], fields.indices(), fields.count,
                              position, numbers[4], reply, state);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (int x : reply) result->append(Variant(static_cast<int64_t>(x)));
    for (float x : state) result->append(Variant(static_cast<double>(x)));
   }
   break;
  }
  case Op::CxDriveBegin: {
   PackedInput fields(args[2], as_indices);
   int reply[14]{};
   float facing[3]{};
   rc = client.cx_drive_begin(integers[0], object_ids[1], fields.indices(), fields.count, reply, facing);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (int i = 0; i < 13; ++i) result->append(Variant(static_cast<int64_t>(reply[i])));
    result->append(Variant(static_cast<int64_t>(static_cast<uint32_t>(reply[13]))));
    for (float x : facing) result->append(Variant(static_cast<double>(x)));
   }
   break;
  }
  case Op::CxDriveEnd: {
   int reply[11]{};
   rc = client.cx_drive_end(integers[0], object_ids[1], object_ids[2], integers[3], reply);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (int x : reply) result->append(Variant(static_cast<int64_t>(x)));
   }
   break;
  }
#ifdef NWNANALOG_STANDALONE
  case Op::CxDrivePermitted: {
   int allowed = 0;
   rc = client.cx_drive_permitted(integers[0], integers[1], integers[2], &allowed);
   if (!rc) result.emplace(static_cast<int64_t>(allowed));
   break;
  }
  case Op::CxDriveWire: {
   float orientation[3], facing[2]{};
   int tenths = 0;
   as_vector3(orientation, const_cast<void*>(args[0]));
   rc = client.cx_drive_wire(orientation, &tenths, facing);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    result->append(Variant(static_cast<int64_t>(tenths)));
    for (float x : facing) result->append(Variant(static_cast<double>(x)));
   }
   break;
  }
  case Op::ReleaseWorldFollow:
   rc = client.release_world_follow(integers[0], object_ids[1], lifetimes[0], lifetimes[1]);
   break;
#endif
  case Op::AdvanceWorldFollow: {
   float focus[3], direction[3], pose[16]{};
   int receipt[7]{};
   as_vector3(focus, const_cast<void*>(args[4]));
   as_vector3(direction, const_cast<void*>(args[6]));
   PackedInput fields(args[7], as_indices), controls(args[8], as_scalars);
   rc = client.advance_world_follow(integers[0], numbers[1], signed64, integers[3], focus, object_ids[5],
                                     direction, fields.indices(), fields.count,
                                     controls.count ? scalar_at(controls.data, 0) : nullptr, controls.count,
                                     numbers[9],
#ifdef NWNANALOG_STANDALONE
                                     lifetimes[0], lifetimes[1],
#endif
                                     receipt, pose);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (int x : receipt) result->append(Variant(static_cast<int64_t>(x)));
    for (float x : pose) result->append(Variant(static_cast<double>(x)));
   }
   break;
  }
  case Op::AdvanceWorldScene: rc = client.advance_world_scene(integers[0], numbers[1], signed64, integers[3], numbers[4], numbers[5], numbers[6]); break;
  case Op::BindActorEvents: {
   if (!object_from_id(object_id(args[2]))) return "Invalid Alloy animation rig";
   Variant rig(args[2]), method_name("alloy_animation_event");
   GDExtensionConstVariantPtr query[] = {method_name.data};
   if (booleanize(Variant(rig, "is_queued_for_deletion", nullptr, 0).data) ||
       !booleanize(Variant(rig, "has_method", query, 1).data))
    return "Expected a live Alloy animation event receiver";
   auto [it, inserted] = actor_events.try_emplace(id, integers[0], signed64, args[2]);
   if (!inserted) return "Duplicate Alloy animation event binding";
   rc = client.bind_actor_events(integers[0], id, signed64, actor_event);
   if (rc || !invocation.failure.empty()) actor_events.erase(it);
   break;
  }
  case Op::UnbindActorEvents: {
   auto it = actor_events.find(id);
   if (it == actor_events.end() || it->second.generation != integers[0] || it->second.serial != signed64)
    return "Stale Alloy animation event binding";
   rc = client.unbind_actor_events(integers[0], id, signed64);
   if (!rc) actor_events.erase(it);
   break;
  }
  case Op::PlacementVisual:
  case Op::EffectCurves: {
   Variant data(args[count - 2]);
   if (Variant(data, "size", nullptr, 0).integer() != 640) return "Invalid visual transform declaration";
   PackedBytes storage(data);
   auto curves = std::make_unique<Variant>(args[count - 1]);
   rc = method.op == Op::PlacementVisual
        ? client.placement_visual(integers[0], id, integers[2], byte_at(storage.data, 0), curves.get(), nui_curve_sample, nui_curve_release)
        : client.effect_curves(integers[0], integers[1], byte_at(storage.data, 0), curves.get(), nui_curve_sample, nui_curve_release);
   if (!rc) curves.release();
   break;
  }
  case Op::EffectPrefetch: rc = client.effect_prefetch(integers[0], text[0].c_str()); break;
  case Op::CheckEffectPixels: rc = client.check_effect_pixels(integers[0], integers[1]); break;
  case Op::EffectModel:
   rc = client.effect_model(integers[0], integers[1], text[0].c_str());
   break;
  case Op::EffectPose:
   rc = client.effect_pose(integers[0], integers[1], numbers[2], numbers[3], numbers[4],
       numbers[5], numbers[6], numbers[7], numbers[8], numbers[9], integers[10], object_ids[11],
       integers[12], integers[13], text[0].c_str(), integers[15]);
   break;
  case Op::EffectReference:
   rc = client.effect_reference(integers[0], integers[1], object_ids[2], integers[3], integers[4], text[0].c_str());
   break;
  case Op::EffectPlay:
   rc = client.effect_play(integers[0], integers[1], text[0].c_str(), numbers[3], integers[4], numbers[5]);
   break;
  case Op::EffectInfo: {
   float times[2]{};
   rc = client.effect_info(integers[0], integers[1], text[0].c_str(), times);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float value : times) result->append(Variant(static_cast<double>(value)));
   }
   break;
  }
  case Op::EffectPart: {
   float pose[7]{};
   rc = client.effect_part(integers[0], integers[1], text[0].c_str(), integers[3], pose);
   if (rc == 0 || rc == 2) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    if (!rc) for (float component : pose) result->append(Variant(static_cast<double>(component)));
    rc = 0;
   }
   break;
  }
  case Op::EffectSetPart:
   rc = client.effect_set_part(integers[0], integers[1], text[0].c_str(), numbers[3], numbers[4], numbers[5],
       numbers[6], numbers[7], numbers[8], numbers[9], integers[10]);
   break;
  case Op::EquipmentColour:
   rc = client.equipment_colour(integers[0], id, integers[2], numbers[3], numbers[4], numbers[5]);
   break;
  case Op::EffectColour:
   rc = client.effect_colour(integers[0], integers[1], integers[2], numbers[3], numbers[4], numbers[5]);
   break;
  case Op::EffectAdvance:
   rc = client.effect_advance(integers[0], integers[1], numbers[2]);
   break;
  case Op::EffectFades: {
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   for (;;) {
    int serial = 0;
    rc = client.effect_fades(integers[0], &serial);
    if (rc || !serial) break;
    result->append(Variant(static_cast<int64_t>(serial)));
   }
   break;
  }
  case Op::EffectResetTextures:
   rc = client.effect_reset_textures(integers[0], text[0].c_str());
   break;
  case Op::ActorPartPose: {
   float pose[7]{};
   rc = client.actor_part_pose(integers[0], id, integers[2], text[0].c_str(), pose);
   if (rc == 0 || rc == 2) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    if (!rc) for (float component : pose) result->append(Variant(static_cast<double>(component)));
    rc = 0;
   }
   break;
  }
  case Op::ActorRuns:
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   rc = client.actor_runs(integers[0], id, integers[2], actor_run, &*result);
   break;
  case Op::AnimationTimes: {
   // Return both CX floats by value, including unresolved clips and inactive runs.
   std::array<float, 2> times{};
   rc = client.get_animation(integers[0], id, integers[2], text[0].c_str(), times.data());
   if (!rc) result.emplace(times);
   break;
  }
  case Op::GetAnimation: {
   Variant output(args[4]);
   if (Variant(output, "size", nullptr, 0).integer() != 2 ||
       booleanize(Variant(output, "is_read_only", nullptr, 0).data) ||
       type_of(Variant(output, 0).data) != GDEXTENSION_VARIANT_TYPE_FLOAT ||
       type_of(Variant(output, 1).data) != GDEXTENSION_VARIANT_TYPE_FLOAT)
    return "Expected two writable floats for Alloy animation time and length";
   float times[2];
   rc = client.get_animation(integers[0], id, integers[2], text[0].c_str(), times);
   if (rc || !invocation.failure.empty()) break;
   for (int i = 0; i < 2; ++i) {
    Variant value(static_cast<double>(times[i]));
    GDExtensionBool valid{}, oob{};
    set_indexed(output.data, i, value.data, &valid, &oob);
    if (!valid || oob) return "Cannot write Alloy animation time and length";
   }
   break;
  }
  case Op::LoadAddInAnimations:
   rc = client.load_add_in_animations(integers[0], id, integers[2], text[0].c_str()); break;
  case Op::RemoveAddInAnimations:
   rc = client.remove_add_in_animations(integers[0], id, integers[2]); break;
  case Op::CheckAddIn:
   rc = client.check_add_in(integers[0], id, integers[2], text[0].c_str(), text[1].c_str(), integers[5]); break;
  case Op::CheckChunkRetirement:
   rc = client.check_chunk_retirement(integers[0], id, integers[2]); break;
  case Op::RequestAnimation:
  case Op::PlayAnimation:
   rc = client.play_animation(integers[0], id, integers[2], text[0].c_str(), numbers[4], integers[5], numbers[6],
                              method.op == Op::PlayAnimation ? integers[7] : 0); break;
  case Op::ActorWind: rc = client.actor_wind(integers[0], id, integers[2]); break;
  case Op::AreaWind: rc = client.area_wind(integers[0], numbers[1], numbers[2], numbers[3], numbers[4], numbers[5]); break;
  case Op::CheckHighlightStyle: rc = client.check_highlight_style(integers[0], integers[1]); break;
  case Op::Highlight: {
   if (integers[2] != 0 && integers[2] != 1) return "Invalid CX highlight state";
   PackedInput colours(args[3], as_vertices), channels(args[4], as_indices), glow(args[5], as_indices);
   const int size = integers[2] ? 5 : 0;
   if (colours.count != size || channels.count != size || glow.count != size) return "Invalid CX highlight channels";
   const auto* rgb = size ? static_cast<const float*>(vertex_at(colours.data, 0)) : nullptr;
   const auto* a = channels.indices();
   const auto* g = glow.indices();
   if (size && (!rgb || !a || !g)) return "Missing CX highlight channel storage";
   int member = -1;
   rc = client.highlight(integers[0], id, integers[2], rgb, a, g, &member);
   if (!rc) {
    if (member != 0 && member != 1) return "Invalid CX highlight membership";
    result.emplace(static_cast<int64_t>(member));
   }
   break;
  }
  case Op::Target:
   rc = client.target(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
                      numbers[6], numbers[7], numbers[8], numbers[9], numbers[10], numbers[11],
                      numbers[12], numbers[13], numbers[14], numbers[15]);
   break;
  case Op::KeyholeInputs:
   rc = client.keyhole_inputs(integers[0], integers[1], integers[2], integers[3], integers[4],
                              numbers[5], numbers[6], numbers[7]); break;
  case Op::Camera:
   rc = client.camera(integers[0], numbers[1], numbers[2], numbers[3], numbers[4],
                      numbers[5], numbers[6], numbers[7], numbers[8], integers[9]);
   break;
  case Op::CheckCameraCut:
   rc = client.check_camera_cut(integers[0], integers[1]);
   break;
  case Op::TriggerBounds:
  case Op::TriggerWalkPoint:
  case Op::FocusLighting:
  case Op::PlaceablePoint:
  case Op::NameplateHook:
  case Op::MapToScreen:
  case Op::PickSegment:
  case Op::CastSight:
  case Op::PickWorld:
  case Op::CastGround: {
   // Array storage is shared by Variant copies. Publish only a complete result.
   const bool ground = method.op == Op::CastGround;
   const bool sight = method.op == Op::CastSight;
   const bool world = method.op == Op::PickWorld || sight;
   const bool project = method.op == Op::MapToScreen;
   const bool bounds = method.op == Op::TriggerBounds;
   const int slots = bounds || method.op == Op::PickSegment ? 2 : 1;
   Variant endpoints(args[count - 1]);
   if (Variant(endpoints, "size", nullptr, 0).integer() != (world ? 2 : slots) ||
       booleanize(Variant(endpoints, "is_read_only", nullptr, 0).data))
    return world ? "Expected a writable Alloy pick result" :
           slots == 1 ? "Expected one writable Alloy point" : "Expected two writable Alloy segment endpoints";
   if (world && (booleanize(Variant(endpoints, "is_typed", nullptr, 0).data) ||
                 type_of(Variant(endpoints, 1).data) != GDEXTENSION_VARIANT_TYPE_INT))
    return "Expected an untyped Alloy pick result [Vector3, int]";
   for (int i = 0; i < slots; ++i)
    if (type_of(Variant(endpoints, i).data) != GDEXTENSION_VARIANT_TYPE_VECTOR3)
     return slots == 1 ? "Expected a Vector3 Alloy point" : "Expected Vector3 Alloy segment endpoints";
   float xyz[6]{};
   int64_t picked = -2;
   if (bounds) {
    rc = client.trigger_bounds(integers[0], id, xyz);
   } else if (method.op == Op::TriggerWalkPoint) {
    float player[3], position[3];
    as_vector3(player, const_cast<void*>(args[3]));
    as_vector3(position, const_cast<void*>(args[4]));
    PackedInput vertices(args[5], as_vertices);
    const auto* outline = vertices.count ? static_cast<const float*>(vertex_at(vertices.data, 0)) : nullptr;
    rc = client.trigger_walk_point(integers[0], object_ids[1], object_ids[2], player, position, outline,
                                   vertices.count, integers[6], integers[7], xyz);
   } else if (method.op == Op::FocusLighting) {
    rc = client.focus_lighting(integers[0], id, integers[2], xyz);
   } else if (method.op == Op::PlaceablePoint) {
    rc = client.placeable_point(integers[0], id, numbers[2], xyz);
   } else if (method.op == Op::NameplateHook) {
    rc = client.nameplate_hook(integers[0], id, integers[2], xyz);
   } else if (project) {
    float point[3];
    as_vector3(point, const_cast<void*>(args[1]));
    rc = client.map_to_screen(integers[0], point, integers[2], integers[3], integers[4], xyz);
   } else if (ground || world) {
    float from[3], to[3];
    const int start = sight ? 1 : 2;
    as_vector3(from, const_cast<void*>(args[start]));
    as_vector3(to, const_cast<void*>(args[start + 1]));
    for (int i = 0; i < 3; ++i)
     if (!std::isfinite(from[i]) || !std::isfinite(to[i])) return "Nonfinite Alloy pick segment";
    if (world) {
     Variant eligible(args[start + 2]);
     const auto n = Variant(eligible, "size", nullptr, 0).integer();
     if (n < 0 || n > INT32_MAX) return "Invalid Alloy eligible count";
     std::vector<uint32_t> ids;
     ids.reserve(static_cast<size_t>(n));
     for (int i = 0; i < n; ++i) {
      Variant entry(eligible, i);
      if (type_of(entry.data) != GDEXTENSION_VARIANT_TYPE_INT) return "Expected integer Alloy eligible IDs";
      const auto value = entry.integer();
      if (value < 0 || value > UINT32_MAX) return "Alloy eligible ID exceeds UInt32";
      ids.push_back(static_cast<uint32_t>(value));
     }
     auto* data = ids.empty() ? nullptr : ids.data();
     rc = sight ? client.cast_sight(integers[0], from, to, data, static_cast<int>(n), xyz, &picked)
                : client.pick_world(integers[0], signed64, from, to, data, static_cast<int>(n), xyz, &picked);
    } else rc = client.cast_ground(integers[0], signed64, from, to, xyz);
   } else {
    rc = client.pick_segment(integers[0], integers[1], integers[2], integers[3], integers[4], xyz);
   }
   if (rc || !invocation.failure.empty()) break;
   if (world && (picked < -1 || picked > UINT32_MAX ||
                 !std::isfinite(xyz[0]) || !std::isfinite(xyz[1]) || !std::isfinite(xyz[2])))
    return "Invalid Alloy pick result";
   for (int i = 0; i < slots; ++i) {
    Variant point(xyz + 3 * i);
    GDExtensionBool valid{}, oob{};
    set_indexed(endpoints.data, i, point.data, &valid, &oob);
    if (!valid || oob) return slots == 1 ? "Cannot write Alloy point" : "Cannot write Alloy segment endpoint";
   }
   if (world) {
    Variant hit_id(picked);
    GDExtensionBool valid{}, oob{};
    set_indexed(endpoints.data, 1, hit_id.data, &valid, &oob);
    if (!valid || oob) return "Cannot write Alloy pick ID";
   }
   break;
  }
  case Op::DesktopNotices:
   rc = client.desktop_notices(integers[0], signed64, integers[2], integers[3],
                               text[0].c_str(), text[1].c_str(), text[2].c_str());
   break;
  case Op::HudCompass:
   rc = client.hud_compass(integers[0], signed64, integers[2], integers[3], text[0].c_str());
   break;
  case Op::PartyPanel:
   rc = client.party_panel(integers[0], signed64, integers[2], integers[3], integers[4], integers[5],
                           text[0].c_str(), text[1].c_str(), numbers[8]);
   break;
  case Op::HudTextInputs: {
   PackedInput points(args[0], as_indices), keys(args[1], as_indices);
   const auto owner = hud_window_owner(args[4]);
   if (!owner) return "Missing HUD window key source";
   if (hud_key_source && !current_window_owner(hud_key_source, owner)) return "HUD key owner changed within a window";
   rc = client.hud_text_inputs(points.indices(), points.count, keys.indices(), keys.count, integers[2], integers[3],
                               owner, hud_window_key, hud_window_name);
   if (!rc && !hud_key_source) hud_key_source.emplace(args[4]);
   break;
  }
  case Op::NotePanel:
   rc = client.note_panel(integers[0], integers[1], integers[2], text[0].c_str());
   break;
  case Op::NoteControl:
   rc = client.note_control(integers[0], integers[1], integers[2], text[0].c_str(), text[1].c_str(), numbers[5], numbers[6], numbers[7], numbers[8], numbers[9], text[2].c_str(), text[3].c_str(), numbers[12], numbers[13], numbers[14], numbers[15], numbers[16], numbers[17]);
   break;
  case Op::NoteView:
   rc = client.note_view(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], text[0].c_str());
   break;
  case Op::NoteClip:
   rc = client.note_clip(integers[0], integers[1], integers[2], text[0].c_str(), text[1].c_str());
   break;
  case Op::NoteBounds: {
   std::array<float, 4> value{};
   rc = client.note_bounds(integers[0], integers[1], integers[2], text[0].c_str(), value.data());
   if (!rc) result.emplace(value);
   break;
  }
  case Op::NoteHit: {
   char name[256]{};
   rc = client.note_hit(integers[0], integers[1], integers[2], integers[3], integers[4], name, sizeof(name));
   if (!rc) { result.emplace(name); return {}; }
   break;
  }
  case Op::JournalNoteOpen:
   rc = client.journal_note_open(integers[0], integers[1], text[0].c_str());
   break;
  case Op::JournalNoteFocus:
   rc = client.journal_note_focus(integers[0], integers[1], integers[2], text[0].c_str());
   break;
  case Op::PreBrowserInput:
  case Op::EditPopupInput:
  case Op::JournalNoteInput:
  case Op::NoteInput: {
   std::optional<Variant> copied;
   auto clipboard = [](void* out, const char* copied_text) noexcept {
    static_cast<std::optional<Variant>*>(out)->emplace(copied_text);
   };
   if (method.op == Op::PreBrowserInput)
    rc = client.pre_browser_input(integers[0], text[0].c_str(), text[1].c_str(), integers[3], integers[4], &copied, clipboard);
   else {
    auto input = method.op == Op::EditPopupInput ? client.edit_popup_input :
                 method.op == Op::JournalNoteInput ? client.journal_note_input : client.note_input;
    rc = input(integers[0], integers[1], integers[2], text[0].c_str(), text[1].c_str(),
               integers[5], integers[6], &copied, clipboard);
   }
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    if (copied) result->append(*copied);
   }
   break;
  }
  case Op::EditPopupPointer:
  case Op::JournalNotePointer:
  case Op::NotePointer: {
   auto pointer = method.op == Op::EditPopupPointer ? client.edit_popup_pointer :
                 method.op == Op::JournalNotePointer ? client.journal_note_pointer : client.note_pointer;
   rc = pointer(integers[0], integers[1], integers[2], integers[3], integers[4], text[0].c_str());
   break;
  }
  case Op::PreBrowserText:
  case Op::EditPopupText:
  case Op::JournalNoteText:
  case Op::NoteText: {
   auto read_text = [&](char* dst, int capacity, int* out_length) {
    if (method.op == Op::PreBrowserText)
     return client.pre_browser_text(integers[0], integers[1], dst, capacity, out_length);
    auto read = method.op == Op::EditPopupText ? client.edit_popup_text :
                method.op == Op::JournalNoteText ? client.journal_note_text : client.note_text;
    return read(integers[0], integers[1], integers[2], integers[3], dst, capacity, out_length);
   };
   int length{};
   rc = read_text(nullptr, 0, &length);
   if (rc) break;
   if (length <= 0) return "Invalid Alloy edit text length";
   std::vector<char> bytes(length);
   rc = read_text(bytes.data(), length, &length);
   if (!rc) { result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY); result->append(Variant(bytes.data())); }
   if (method.op == Op::PreBrowserText) SecureZeroMemory(bytes.data(), bytes.size());
   break;
  }
  case Op::JournalNoteMetrics:
  case Op::NoteMetrics: {
   auto metrics = method.op == Op::JournalNoteMetrics ? client.journal_note_metrics : client.note_metrics;
   std::array<float, 4> value{};
   rc = metrics(integers[0], integers[1], integers[2], value.data());
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float n : value) result->append(Variant(static_cast<double>(n)));
   }
   break;
  }
  case Op::NoteScrollSpan: {
   float value{};
   rc = client.note_scroll_span(integers[0], integers[1], integers[2], numbers[3], &value);
   if (!rc) result.emplace(static_cast<double>(value));
   break;
  }
  case Op::NoteScroll:
   rc = client.note_scroll(integers[0], integers[1], integers[2], numbers[3], numbers[4], text[0].c_str(), text[1].c_str());
   break;
  case Op::NoteClose:
   rc = client.note_close(integers[0], integers[1], integers[2]);
   break;
  case Op::CxSpellBegin: {
   if (spell_owner || !object_from_id(object_id(args[2])) || static_cast<int64_t>(object_id(args[2])) != signed64)
    return "Invalid or repeated spellbook owner";
   PackedInput keys(args[5], as_indices);
   spell_owner.emplace(args[2]);
   rc = client.cx_spell_begin(integers[0], signed64, object_ids[3], text[0].c_str(), keys.indices(), keys.count, spell_target,
#ifdef NWNANALOG_STANDALONE
                              spell_key_down,
#endif
                              spell_window_key, spell_window_name);
   if (rc) spell_owner.reset();
   break;
  }
  case Op::CxSpellTable: {
   Variant spell_text(args[2]);
   auto size = Variant(spell_text, "size", nullptr, 0).integer();
   PackedInput data(args[3], as_indices), costs(args[4], as_indices), domains(args[5], as_indices);
#ifdef NWNANALOG_STANDALONE
   constexpr int width = 16;
#else
   constexpr int width = 15;
#endif
   if (size <= 0 || size > INT32_MAX || size % 5 != 0 || size / 5 * width != data.count) return "Incomplete spell table";
   std::vector<std::string> storage(static_cast<size_t>(size));
   std::vector<const char*> labels(storage.size());
   for (int i = 0; i < size; i++) {
    Variant label(spell_text, i);
    if (type_of(label.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Invalid spell text";
    storage[i] = Text(label.data).bytes();
    labels[i] = storage[i].c_str();
   }
   rc = client.cx_spell_table(integers[0], signed64, labels.data(), static_cast<int>(size), data.indices(), data.count,
                              costs.indices(), costs.count, domains.indices(), domains.count
#ifdef NWNANALOG_STANDALONE
                              , integers[6]
#endif
                              );
   break;
  }
  case Op::CxSpellPlayer: {
   PackedInput feats(args[2], as_indices), bonus(args[3], as_indices);
   rc = client.cx_spell_player(integers[0], signed64, feats.indices(), feats.count, bonus.indices(), bonus.count, integers[4]);
   break;
  }
  case Op::CxSpellClass: {
   PackedInput fields(args[4], as_indices), spells(args[5], as_indices), levels(args[6], as_indices);
   PackedInput known(args[7], as_indices), slots(args[8], as_indices);
   rc = client.cx_spell_class(integers[0], signed64, integers[2], text[0].c_str(), fields.indices(), fields.count,
                             spells.indices(), spells.count, levels.indices(), levels.count, known.indices(), known.count,
                             slots.indices(), slots.count);
   break;
  }
  case Op::CxSpellState: {
   float xyz[3];
   as_vector3(xyz, const_cast<void*>(args[3]));
   PackedInput input(args[4], as_indices);
   rc = client.cx_spell_state(integers[0], signed64, object_ids[2], xyz, input.indices(), input.count);
   break;
  }
  case Op::CxSpellKey:
  case Op::CxSpellWindow: {
   int value{};
   rc = method.op == Op::CxSpellKey
        ? client.cx_spell_key(integers[0], signed64, integers[2], text[0].c_str(), text[1].c_str(), &value)
        : client.cx_spell_window(integers[0], signed64, integers[2], integers[3], integers[4], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxSpellEvent: {
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   rc = client.cx_spell_event(integers[0], signed64, &*result,
      [](void* out, const char* kind, uint32_t spell, uint32_t target, int cls, int domain, int meta, int spontaneous,
         int slot, float* xyz, const char* value) noexcept {
       auto& row = *static_cast<Variant*>(out);
       row.append(Variant(kind));
       row.append(Variant(static_cast<int64_t>(spell)));
       row.append(Variant(static_cast<int64_t>(target)));
       for (int x : {cls, domain, meta, spontaneous, slot}) row.append(Variant(static_cast<int64_t>(x)));
       row.append(Variant(xyz));
       row.append(Variant(value));
      });
   break;
  }
#ifdef NWNANALOG_STANDALONE
  case Op::CxSpellKeyHeld:
   rc = client.cx_spell_key_held(integers[0], signed64, integers[2]);
   break;
#endif
  case Op::CxSpellEnd: {
   rc = client.cx_spell_end(integers[0], signed64);
   if (!rc) spell_owner.reset();
   break;
  }
  case Op::CxInteractBegin: {
   if (interact_owner || !object_from_id(object_id(args[2])) || static_cast<int64_t>(object_id(args[2])) != signed64)
    return "Invalid or repeated interaction owner";
   PackedInput keys(args[4], as_indices);
   interact_owner.emplace(args[2]);
   rc = client.cx_interact_begin(integers[0], signed64, object_ids[3], keys.indices(), keys.count,
                                 interact_window_key, interact_window_name, interact_game_text,
                                 interact_game_keys, interact_game_cell, interact_area,
                                 interact_cancel, interact_act, interact_walk, interact_sound, mouse_area, mouse_actor,
#ifdef NWNANALOG_STANDALONE
                                 tab_area, interact_toggle_door, tab_attack, tab_queue, tab_cancel);
#else
                                 tab_area, interact_toggle_door);
#endif
   if (rc) interact_owner.reset();
   break;
  }
  case Op::CxInteractKey: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale interaction key owner";
   int used{};
   rc = client.cx_interact_key(integers[0], signed64, integers[2], integers[3], integers[4], integers[5],
                               integers[6], integers[7], integers[8], &used);
   if (!rc) result.emplace(static_cast<int64_t>(used));
   break;
  }
  case Op::CxTabKey: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale TabTarget key owner";
   PackedInput fields(args[2], as_indices);
   int used{};
   int64_t fire = -1;
#ifdef NWNANALOG_STANDALONE
   PackedInput pairs(args[7], as_indices);
   rc = client.cx_tab_key(integers[0], signed64, fields.indices(), fields.count, integers[3], object_ids[4],
                          integers[5], integers[6], pairs.indices(), pairs.count, &used, &fire);
#else
   rc = client.cx_tab_key(integers[0], signed64, fields.indices(), fields.count, &used, &fire);
#endif
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    result->append(Variant(static_cast<int64_t>(used)));
    result->append(Variant(fire));
   }
   break;
  }
  case Op::CxTabClick: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale TabTarget click owner";
   int used{};
#ifdef NWNANALOG_STANDALONE
   rc = client.cx_tab_click(integers[0], signed64, object_ids[2], lifetimes[0], lifetimes[1],
                            integers[5], integers[6], &used);
#else
   rc = client.cx_tab_click(integers[0], signed64, object_ids[2], &used);
#endif
   if (!rc) result.emplace(static_cast<int64_t>(used));
   break;
  }
  case Op::CxTabState: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale TabTarget state owner";
#ifdef NWNANALOG_STANDALONE
   constexpr int field_count = 9;
#else
   constexpr int field_count = 6;
#endif
   int64_t fields[field_count]{};
   float rgb[3]{};
   rc = client.cx_tab_state(integers[0], signed64, fields, field_count, rgb);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (int i = 0; i < 6; ++i) result->append(Variant(fields[i]));
    for (float value : rgb) result->append(Variant(static_cast<double>(value)));
    for (int i = 6; i < field_count; ++i) result->append(Variant(fields[i]));
   }
   break;
  }
  case Op::CxMouseRequest: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale CX action owner";
   Variant data(args[2]);
   const auto length = Variant(data, "size", nullptr, 0).integer();
   if (length < 3 || length > INT32_MAX) return "Invalid CX action request size";
   PackedBytes storage(data);
   rc = client.cx_mouse_request(integers[0], signed64, byte_at(storage.data, 0), static_cast<int>(length));
   break;
  }
  case Op::CxMouseActivate: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale mouse target owner";
   int64_t fire = -1;
#ifdef NWNANALOG_STANDALONE
   PackedInput pairs(args[6], as_indices);
   rc = client.cx_mouse_activate(integers[0], signed64, integers[2], object_ids[3], integers[4], integers[5],
                                 pairs.indices(), pairs.count, &fire);
#else
   PackedInput types(args[4], as_indices);
   rc = client.cx_mouse_activate(integers[0], signed64, integers[2], object_ids[3], types.indices(), types.count, &fire);
#endif
   if (!rc) result.emplace(fire);
   break;
  }
  case Op::CxMouseWindow: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale mouse input owner";
   PackedInput fields(args[2], as_indices);
   int reply[11]{};
   float turns[2]{};
   rc = client.cx_mouse_window(integers[0], signed64, fields.indices(), fields.count, reply, turns);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (int x : reply) result->append(Variant(static_cast<int64_t>(x)));
    for (float x : turns) result->append(Variant(static_cast<double>(x)));
   }
   break;
  }
  case Op::CxMouseHide: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale mouse pick owner";
   int hidden{};
   rc = client.cx_mouse_hide(integers[0], signed64, object_ids[2], &hidden);
   if (!rc) result.emplace(static_cast<int64_t>(hidden));
   break;
  }
#ifdef NWNANALOG_STANDALONE
  case Op::CxMouseDialogCamera: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale dialogue camera owner";
   int suppressed{};
   rc = client.cx_mouse_dialog_camera(integers[0], signed64, integers[2], &suppressed);
   if (!rc) result.emplace(static_cast<int64_t>(suppressed));
   break;
  }
#endif
  case Op::CxMouseWalk: {
   if (!current_window_owner(interact_owner, signed64)) return "Stale mouse walk owner";
   int allowed{};
   rc = client.cx_mouse_walk(integers[0], signed64, &allowed);
   if (!rc) result.emplace(static_cast<int64_t>(allowed));
   break;
  }
  case Op::CxInteractUp:
   rc = client.cx_interact_up(integers[0]);
   break;
  case Op::CxDialogEntry:
   rc = client.cx_dialog_entry(integers[0], signed64, integers[2], object_ids[3], object_ids[4],
                               text[0].c_str(), text[1].c_str(), text[2].c_str());
   break;
  case Op::CxDialogReplies: {
   Variant ids(args[6]), lines(args[7]);
   const auto n = Variant(ids, "size", nullptr, 0).integer();
   if (n < 0 || n > INT32_MAX || n != Variant(lines, "size", nullptr, 0).integer())
    return "Inconsistent CX conversation replies";
   std::vector<uint32_t> indices(static_cast<size_t>(n));
   std::vector<std::string> names(static_cast<size_t>(n));
   std::vector<const char*> pointers(static_cast<size_t>(n));
   for (int i = 0; i < n; i++) {
    Variant index(ids, i), line(lines, i);
    if (type_of(index.data) != GDEXTENSION_VARIANT_TYPE_INT || index.integer() < 0 || index.integer() > UINT32_MAX ||
        type_of(line.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Invalid CX conversation reply";
    indices[i] = static_cast<uint32_t>(index.integer());
    names[i] = Text(line.data).bytes();
    pointers[i] = names[i].c_str();
   }
   rc = client.cx_dialog_replies(integers[0], signed64, integers[2], object_ids[3], integers[4], integers[5],
                                 indices.data(), pointers.data(), static_cast<int>(n));
   break;
  }
  case Op::CxDialogReject:
   rc = client.cx_dialog_reject(integers[0], signed64, integers[2], object_ids[3]);
   break;
  case Op::CxDialogHit: {
   int hit{};
   rc = client.cx_dialog_hit(integers[0], signed64, integers[2], integers[3], integers[4], &hit);
   if (!rc) result.emplace(static_cast<int64_t>(hit));
   break;
  }
  case Op::CxDialogEvent: {
   int64_t fields[6]{};
   rc = client.cx_dialog_event(integers[0], signed64, fields);
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   if (!rc && fields[0]) for (const auto field : fields) result->append(Variant(field));
   break;
  }
  case Op::CxDialogClose:
   rc = client.cx_dialog_close(integers[0], signed64);
   break;
  case Op::CxInteractClose:
   rc = client.cx_interact_close(signed64);
   break;
  case Op::CxInteractEnd:
   if (!current_window_owner(interact_owner, signed64)) return "Stale interaction end owner";
   rc = client.cx_interact_end(integers[0], signed64);
   if (!rc) interact_owner.reset();
   break;
  case Op::CxPlatesFrame:
  case Op::CxPlateSpeakers: {
   const bool frame = method.op == Op::CxPlatesFrame;
   Variant ids(args[frame ? 6 : 1]);
   if (Variant(ids, "size", nullptr, 0).integer() != 0 ||
       booleanize(Variant(ids, "is_read_only", nullptr, 0).data) ||
       booleanize(Variant(ids, "is_typed", nullptr, 0).data)) return "Expected an empty writable array for CX nameplate IDs";
   auto append = [](void* out, uint32_t value) noexcept {
    static_cast<Variant*>(out)->append(Variant(static_cast<int64_t>(value)));
   };
   if (!frame) {
    rc = client.cx_plate_speakers(integers[0], &ids, append);
    break;
   }
   Variant eye(args[7]);
   if (Variant(eye, "size", nullptr, 0).integer() != 1 ||
       booleanize(Variant(eye, "is_read_only", nullptr, 0).data) ||
       type_of(Variant(eye, 0).data) != GDEXTENSION_VARIANT_TYPE_VECTOR3)
    return "Expected a writable camera position for CX nameplates";
   float position[3]{};
   rc = client.cx_plates_frame(integers[0], object_ids[1], signed64, integers[3], integers[4], integers[5],
                               &ids, append, position);
   if (!rc) {
    Variant point(position);
    GDExtensionBool valid{}, oob{};
    set_indexed(eye.data, 0, point.data, &valid, &oob);
    if (!valid || oob) return "Cannot write nameplate camera position";
   }
   break;
  }
#ifdef NWNANALOG_STANDALONE
  case Op::CxPlateBands: {
   Variant columns(args[1]), rows(args[2]);
   const auto width = Variant(columns, "size", nullptr, 0).integer();
   const auto height = Variant(rows, "size", nullptr, 0).integer();
   if (width < 0 || width > INT32_MAX || height < 0 || height >= INT32_MAX ||
       (!width && height) || width * (height + 1) > INT32_MAX) return "Invalid damagelevels dimensions";
   std::vector<std::string> storage;
   storage.reserve(static_cast<size_t>(width * (height + 1)));
   auto append = [&](const Variant& fields) {
    for (int i = 0; i < width; ++i) {
     Variant field(fields, i);
     if (type_of(field.data) != GDEXTENSION_VARIANT_TYPE_STRING) return false;
     storage.emplace_back(Text(field.data).bytes());
    }
    return true;
   };
   if (!append(columns)) return "Invalid damagelevels header";
   for (int i = 0; i < height; ++i) {
    Variant row(rows, i);
    if (type_of(row.data) != GDEXTENSION_VARIANT_TYPE_ARRAY ||
        Variant(row, "size", nullptr, 0).integer() != width || !append(row)) return "Invalid damagelevels row";
   }
   std::vector<const char*> fields;
   fields.reserve(storage.size());
   for (const auto& cell : storage) fields.push_back(cell.c_str());
   rc = client.cx_plate_bands(integers[0], fields.data(), static_cast<int>(fields.size()), static_cast<int>(width));
   break;
  }
  case Op::CxPlateLanguage:
  case Op::CxPlateOverride: {
   Variant input(args[2]);
   const auto size = Variant(input, "size", nullptr, 0).integer();
   if (size < 0 || size > INT32_MAX) return "Invalid CX damage language bytes";
   PackedBytes storage(input);
   auto* data = size ? byte_at(storage.data, 0) : nullptr;
   rc = method.op == Op::CxPlateLanguage
    ? client.cx_plate_language(integers[0], integers[1], data, static_cast<int>(size))
    : client.cx_plate_override(integers[0], object_ids[1], data, static_cast<int>(size));
   break;
  }
#else
  case Op::CxPlateWord:
   rc = client.cx_plate_word(integers[0], integers[1], text[0].c_str());
   break;
#endif
  case Op::CxPlateObject: {
   float position[3], anchor[3];
   as_vector3(position, const_cast<void*>(args[5]));
   as_vector3(anchor, const_cast<void*>(args[8]));
   rc = client.cx_plate_object(integers[0], object_ids[1], lifetimes[0], lifetimes[1], integers[4], position,
                               integers[6], integers[7], anchor, integers[9], integers[10], integers[11], integers[12],
                               text[0].c_str(), text[1].c_str(), text[2].c_str(), text[3].c_str(),
                               text[4].c_str(), text[5].c_str(), integers[19]);
   break;
  }
#ifdef NWNANALOG_STANDALONE
  case Op::CxPlateHilite:
   rc = client.cx_plate_hilite(integers[0], integers[1]);
   break;
#endif
  case Op::CxPlateLine: {
   Variant line(args[5]);
   const auto length = Variant(line, "size", nullptr, 0).integer();
   if (length < 0 || length > INT32_MAX) return "Invalid CX speech byte count";
   PackedBytes storage(line);
   rc = client.cx_plate_line(integers[0], object_ids[1], lifetimes[0], lifetimes[1], integers[4],
                             length ? byte_at(storage.data, 0) : nullptr, static_cast<int>(length),
                             numbers[6], numbers[7], signed64);
   break;
  }
  case Op::CxCombatText: {
   Variant line(args[4]);
   const auto length = Variant(line, "size", nullptr, 0).integer();
   if (length <= 0 || length > INT32_MAX) return "Invalid CX combat text byte count";
   PackedBytes storage(line);
   float colour[3];
   as_vector3(colour, const_cast<void*>(args[6]));
   rc = client.cx_combat_text(integers[0], object_ids[1], lifetimes[0], lifetimes[1],
                              byte_at(storage.data, 0), static_cast<int>(length), text[0].c_str(), colour);
   break;
  }
  case Op::CxPlateNote:
   rc = client.cx_plate_note(integers[0], object_ids[1], lifetimes[0], lifetimes[1]);
   break;
  case Op::CxPlateWithdraw:
   rc = client.cx_plate_withdraw(integers[0], object_ids[1], lifetimes[0], lifetimes[1]);
   break;
  case Op::CxChatBegin: {
   if (!object_from_id(object_id(args[2])) || static_cast<int64_t>(object_id(args[2])) != signed64)
    return "Invalid CX chat owner";
   PackedInput keys(args[3], as_indices);
   chat_owner.emplace(args[2]);
   rc = client.cx_chat_begin(integers[0], signed64, keys.indices(), keys.count, nui_label, chat_area, chat_label,
                             nui_look_row, nui_look_icon, nui_look_world, nui_appearance, nui_appearance_resource,
                             nui_creature_count, nui_creature_idle, nui_creature_piece, nui_hand, nui_world_item,
                             nui_armor, release_nui_armor, nui_material_params, nui_effect_rows, nui_effect, nui_effect_sources,
                             nui_effect_curves, nui_curve_sample, nui_curve_release,
                             nui_effect_audio, nui_audio_move, nui_audio_release,
                             nui_pulse_advance, nui_pulse_published, nui_model_phase, nui_model_step);
   if (rc) chat_owner.reset();
   break;
  }
  case Op::CxChatState: {
   rc = client.cx_chat_state(integers[0], signed64, integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  }
  case Op::CxVoicePage: {
   PackedInput keys(args[3], as_indices);
   Variant labels(args[4]);
   if (Variant(labels, "size", nullptr, 0).integer() != keys.count) return "Inconsistent Quick Chat category";
   std::vector<std::string> names(keys.count);
   std::vector<const char*> rows(keys.count);
   for (int i = 0; i < keys.count; i++) {
    Variant label(labels, i);
    if (type_of(label.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Invalid Quick Chat label";
    names[i] = Text(label.data).bytes();
    rows[i] = names[i].c_str();
   }
   rc = client.cx_voice_page(integers[0], signed64, button_serial, keys.count, keys.indices(), rows.data());
   break;
  }
  case Op::CxChatRoster: {
   PackedInput players(args[3], as_indices), creatures(args[6], as_indices), party(args[7], as_indices);
   Variant chars(args[4]), accounts(args[5]);
   if (creatures.count != players.count || party.count != players.count ||
       Variant(chars, "size", nullptr, 0).integer() != players.count ||
       Variant(accounts, "size", nullptr, 0).integer() != players.count) return "Inconsistent player roster";
   std::vector<std::string> names(players.count), logins(players.count);
   std::vector<const char*> a(players.count), b(players.count);
   for (int i = 0; i < players.count; i++) {
    Variant name(chars, i), login(accounts, i);
    if (type_of(name.data) != GDEXTENSION_VARIANT_TYPE_STRING || type_of(login.data) != GDEXTENSION_VARIANT_TYPE_STRING)
     return "Invalid chat roster name";
    names[i] = Text(name.data).bytes();
    logins[i] = Text(login.data).bytes();
    a[i] = names[i].c_str();
    b[i] = logins[i].c_str();
   }
   rc = client.cx_chat_roster(integers[0], signed64, object_ids[2], players.indices(), a.data(), b.data(),
                              creatures.indices(), party.indices(), players.count);
   break;
  }
  case Op::CxChatSpeakerLine: {
   Variant line(args[6]);
   const auto length = Variant(line, "size", nullptr, 0).integer();
   if (length < 0 || length > INT32_MAX) return "Invalid chat byte count";
   PackedBytes storage(line);
   rc = client.cx_chat_speaker_line(integers[0], signed64, object_ids[2], integers[3], object_ids[4], text[0].c_str(),
                                    length ? byte_at(storage.data, 0) : nullptr, static_cast<int>(length), text[1].c_str());
   break;
  }
  case Op::CxChatKey: {
   int handled{};
   rc = client.cx_chat_key(integers[0], signed64, integers[2], integers[3], integers[4], integers[5],
                           integers[6], integers[7], integers[8], integers[9],
                           text[0].c_str(), text[1].c_str(), &handled);
   if (!rc) result.emplace(static_cast<int64_t>(handled));
   break;
  }
  case Op::CxChatPointer: {
   int handled{};
   rc = client.cx_chat_pointer(integers[0], signed64, integers[2], integers[3], integers[4], integers[5],
                               integers[6], integers[7], integers[8],
#ifdef NWNANALOG_STANDALONE
                               lifetimes[0],
#endif
                               &handled);
   if (!rc) result.emplace(static_cast<int64_t>(handled));
   break;
  }
  case Op::PreMainPressLost:
   rc = client.pre_main_press_lost(integers[0]);
   break;
  case Op::CxOptionsPressLost:
   rc = client.cx_options_press_lost(integers[0]);
   break;
  case Op::PreMainPointer: {
   int flags{};
   rc = client.pre_main_pointer(integers[0], integers[1], integers[2], integers[3], integers[4],
                                integers[5], integers[6], integers[7], integers[8], text[0].c_str(), &flags);
   if (!rc) result.emplace(static_cast<int64_t>(flags));
   break;
  }
  case Op::CxOptionsPointer: {
   int flags{};
   rc = client.cx_options_pointer(integers[0], integers[1], integers[2], integers[3], integers[4],
                                  integers[5], integers[6], integers[7], &flags);
   if (!rc) result.emplace(static_cast<int64_t>(flags));
   break;
  }
  case Op::CxChatHit: {
   int hit{};
   rc = client.cx_chat_hit(integers[0], signed64, integers[2], integers[3], &hit);
   if (!rc) result.emplace(static_cast<int64_t>(hit));
   break;
  }
  case Op::CxChatBounds: {
   std::array<float, 4> rect{};
   rc = client.cx_chat_bounds(integers[0], signed64, rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::CxChatTell: {
   rc = client.cx_chat_tell(integers[0], signed64, text[0].c_str(), integers[3]);
   break;
  }
  case Op::CxChatEvent: {
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   rc = client.cx_chat_event(integers[0], signed64, &*result,
       [](void* out, const char* kind, int code, int64_t id, const char* name, const char* body) noexcept {
        auto& values = *static_cast<Variant*>(out);
        values.append(Variant(kind));
        values.append(Variant(static_cast<int64_t>(code)));
        values.append(Variant(id));
        values.append(Variant(name));
        values.append(Variant(body));
       });
   break;
  }
  case Op::CxChatClose: {
   rc = client.cx_chat_close(signed64);
   if (!rc) chat_owner.reset();
   break;
  }
  case Op::CheckPartyPanel:
  case Op::CxInvBegin: {
   const bool check = method.op == Op::CheckPartyPanel;
   const int first = check ? 11 : 3;
   PackedInput keys(args[first], as_indices);
   Variant refs(args[first + 1]);
   const auto n = Variant(refs, "size", nullptr, 0).integer();
   if (n < 1 || n > 64) return "Invalid CX inventory string count";
   std::vector<std::string> names(static_cast<size_t>(n));
   std::vector<const char*> pointers(static_cast<size_t>(n));
   for (int i = 0; i < n; ++i) {
    Variant key(refs, i);
    if (type_of(key.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Expected CX inventory strings";
    names[i] = Text(key.data).bytes();
    pointers[i] = names[i].c_str();
   }
   if (check) {
    rc = client.check_party_panel(integers[0], integers[1], integers[2], integers[3],
                                  integers[4], integers[5], integers[6], integers[7],
                                  text[0].c_str(), text[1].c_str(), numbers[10],
                                  keys.indices(), keys.count, pointers.data(), static_cast<int>(n));
    break;
   }
   rc = client.cx_inv_begin(integers[0], object_ids[1], signed64, keys.indices(), keys.count, pointers.data(),
                            static_cast<int>(n), object_ids[5], integers[6], integers[7]);
   break;
  }
  case Op::CxMenuOpen: {
   if (menu_owner || !object_from_id(object_id(args[4]))) return "Invalid CX menu source";
   menu_owner.emplace(args[4]);
   rc = client.cx_menu_open(integers[0], object_ids[1], signed64, object_ids[3],
       static_cast<int64_t>(object_id(args[4])), integers[5], integers[6], text[0].c_str(), text[1].c_str(), integers[9], integers[10], integers[11], item_slots,
#ifdef NWNANALOG_STANDALONE
       menu_store_input,
#endif
       self_action);
   if (rc) menu_owner.reset();
   break;
  }
  case Op::CxMenuEvent:
  case Op::CxMenuHit:
  case Op::CxMenuClose: {
   const auto source = static_cast<int64_t>(object_id(args[3]));
   if (method.op == Op::CxMenuClose) {
    rc = client.cx_menu_close(integers[0], object_ids[1], signed64, source);
    if (!rc) menu_owner.reset();
   } else {
    int value{};
    rc = method.op == Op::CxMenuHit
     ? client.cx_menu_hit(integers[0], object_ids[1], signed64, source, integers[4], integers[5], &value)
     : client.cx_menu_event(integers[0], object_ids[1], signed64, source, &value);
    if (!rc) result.emplace(static_cast<int64_t>(value));
   }
   break;
  }
  case Op::CxInvEnd: {
   rc = client.cx_inv_end(integers[0], object_ids[1], signed64);
   break;
  }
  case Op::CxInvPossess:
   rc = client.cx_inv_possess(integers[0], object_ids[1], signed64);
   break;
  case Op::CxInvShow: {
   rc = client.cx_inv_show(integers[0], object_ids[1], signed64, integers[3], integers[4]);
   break;
  }
  case Op::CxInvStats: {
   rc = client.cx_inv_stats(integers[0], object_ids[1], signed64, integers[3], integers[4], text[0].c_str(),
       text[1].c_str());
   break;
  }
  case Op::CxInvIcon: {
   Variant refs(args[8]);
   const auto n = Variant(refs, "size", nullptr, 0).integer();
   if (n < 1 || n > 64) return "Invalid CX inventory string count";
   std::vector<std::string> names(static_cast<size_t>(n));
   std::vector<const char*> pointers(static_cast<size_t>(n));
   for (int i = 0; i < n; ++i) {
    Variant key(refs, i);
    if (type_of(key.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Expected CX inventory strings";
    names[i] = Text(key.data).bytes();
    pointers[i] = names[i].c_str();
   }
   PackedInput rows(args[9], as_indices);
   rc = client.cx_inv_icon(integers[0], object_ids[1], signed64, object_ids[3], integers[4], integers[5],
       integers[6], integers[7], pointers.data(), static_cast<int>(n), rows.indices(), rows.count);
   break;
  }
  case Op::CxInvItem: {
   PackedInput properties(args[16], as_indices);
   PackedInput models(args[19], as_indices), colors(args[20], as_indices);
   rc = client.cx_inv_item(integers[0], object_ids[1], signed64, object_ids[3], object_ids[4], integers[5],
       integers[6], integers[7], integers[8], integers[9], integers[10], integers[11],
       integers[12], object_ids[13], integers[14], integers[15], properties.indices(), properties.count, text[0].c_str(),
       integers[18], models.indices(), models.count, colors.indices(), colors.count);
   break;
  }
  case Op::CxInvRemove: {
   rc = client.cx_inv_remove(integers[0], object_ids[1], signed64, object_ids[3]);
   break;
  }
  case Op::CxInvEquipment: {
   PackedInput slots(args[3], as_indices);
   PackedInput worn(args[4], as_indices);
   rc = client.cx_inv_equipment(integers[0], object_ids[1], signed64, slots.indices(), slots.count, worn.indices(), worn.count);
   break;
  }
  case Op::CxInvAdd: {
   rc = client.cx_inv_add(integers[0], object_ids[1], signed64, object_ids[3], integers[4]);
   break;
  }
  case Op::CxInvBarter: {
   rc = client.cx_inv_barter(integers[0], object_ids[1], signed64, object_ids[3]);
   break;
  }
  case Op::CxInvLoot: {
   PackedInput grid(args[8], as_indices);
   rc = client.cx_inv_loot(integers[0], object_ids[1], signed64, object_ids[3], integers[4], integers[5],
       text[0].c_str(), integers[7], grid.indices(), grid.count, integers[9], integers[10]);
   break;
  }
  case Op::CxInvKey: {
   int value{};
   rc = client.cx_inv_key(integers[0], object_ids[1], signed64, integers[3], integers[4], integers[5],
       integers[6], text[0].c_str(), &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxInvHit: {
   int value{};
   rc = client.cx_inv_hit(integers[0], object_ids[1], signed64, integers[3], integers[4], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxInvFlags: {
   int value{};
   rc = client.cx_inv_flags(integers[0], object_ids[1], signed64, &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxInvState: {
   rc = client.cx_inv_state(integers[0], object_ids[1], signed64, integers[3], integers[4], integers[5],
       integers[6], integers[7], integers[8], integers[9], integers[10], integers[11],
       integers[12], integers[13], integers[14], integers[15], integers[16], object_ids[17], integers[18], integers[19]);
   break;
  }
  case Op::CxInvPointer: {
   int value{};
   rc = client.cx_inv_pointer(integers[0], object_ids[1], signed64, integers[3], integers[4],
       integers[5], integers[6], integers[7], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxInvToggle: {
   int value{};
   rc = client.cx_inv_toggle(integers[0], object_ids[1], signed64, integers[3], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxInvTarget: {
   rc = client.cx_inv_target(integers[0], object_ids[1], signed64, integers[3], integers[4], integers[5],
       object_ids[6], integers[7], numbers[8], numbers[9], numbers[10], integers[11],
       object_ids[12], integers[13]);
   break;
  }
  case Op::CxInvEvent: {
   result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
   rc = client.cx_inv_event(integers[0], object_ids[1], signed64, &*result, append_inventory_event);
   break;
  }
  case Op::CxBarFlags: {
   int flags{};
   rc = client.cx_bar_flags(integers[0], id, &flags);
   if (!rc) result.emplace(static_cast<int64_t>(flags));
   break;
  }
  case Op::CxTooltipDelay: {
   int usec{};
   rc = client.cx_tooltip_delay(&usec);
   if (!rc) result.emplace(static_cast<int64_t>(usec));
   break;
  }
  case Op::CxBarOpen:
   rc = client.cx_bar_open(integers[0], id, signed64, numbers[3], numbers[4]);
   break;
  case Op::CxBarCheckLayout:
   rc = client.cx_bar_check_layout(integers[0], id, integers[2], integers[3], numbers[4],
      integers[5], integers[6], integers[7]);
   break;
  case Op::CxBarSlot: {
   rc = client.cx_bar_slot(integers[0], id, signed64, integers[3], integers[4], object_ids[5], object_ids[6],
      integers[7], integers[8], integers[9], text[0].c_str(), text[1].c_str(), text[2].c_str());
   break;
  }
  case Op::CxBarShortcut: {
   int value{};
   rc = client.cx_bar_shortcut(integers[0], id, signed64, integers[3], integers[4], integers[5], integers[6], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxBarState: {
   rc = client.cx_bar_state(integers[0], id, signed64, integers[3], integers[4], integers[5], integers[6],
      integers[7], integers[8], integers[9], integers[10], integers[11], integers[12], integers[13], integers[14],
      integers[15], integers[16], integers[17]);
   break;
  }
  case Op::CxBarClose: {
   rc = client.cx_bar_close(integers[0], id, signed64);
   break;
  }
  case Op::CxBarBounds: {
   std::array<float, 4> rect{};
   rc = client.cx_bar_bounds(integers[0], id, signed64, integers[3], rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::CxBarPick: {
   int value{};
   rc = client.cx_bar_pick(integers[0], id, signed64, integers[3], integers[4], integers[5], integers[6], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxBarKey: {
   int value{};
   rc = client.cx_bar_key(integers[0], id, signed64, integers[3], text[0].c_str(), integers[5], integers[6],
      integers[7], integers[8], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::CxBarBind: {
   rc = client.cx_bar_bind(integers[0], id, signed64, integers[3]);
   break;
  }
  case Op::CxBarEvent: {
   char action[16]{}; int length{}, values[5]{}; float position[2]{};
   rc = client.cx_bar_event(integers[0], id, signed64, action, &length, values, position);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    if (*action) result->append(Variant(action));
    if (length == -2) for (float component : position) result->append(Variant(static_cast<double>(component)));
    else for (int i = 0; i < length; ++i) result->append(Variant(static_cast<int64_t>(values[i])));
   }
   break;
  }
  case Op::CxBarItem: {
   Variant refs(args[8]);
   const auto n = Variant(refs, "size", nullptr, 0).integer();
   if (n < 1 || n > 6) return "Expected between one and six CX item textures";
   std::vector<std::string> names(static_cast<size_t>(n));
   std::vector<const char*> pointers(static_cast<size_t>(n));
   for (int i = 0; i < n; ++i) {
    Variant key(refs, i);
    if (type_of(key.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Expected CX item texture names";
    names[i] = Text(key.data).bytes();
    pointers[i] = names[i].c_str();
   }
   PackedInput rows(args[9], as_indices), props(args[11], as_indices), subs(args[12], as_indices);
   if (props.count != subs.count) return "Mismatched active item property columns";
   rc = client.cx_bar_item(integers[0], id, signed64, object_ids[3], integers[4], integers[5], integers[6],
      integers[7], pointers.data(), static_cast<int>(n), rows.indices(), rows.count,
      integers[10], props.indices(), subs.indices(), props.count);
   break;
  }
  case Op::CheckCxBarSpell:
   rc = client.check_cx_bar_spell(integers[0], id, signed64, integers[3], integers[4], integers[5], integers[6], text[0].c_str());
   break;
  case Op::CxBarSpellTables: {
   PackedInput spells(args[3], as_indices), offsets(args[5], as_indices), children(args[6], as_indices);
   Variant refs(args[4]);
   const auto n = Variant(refs, "size", nullptr, 0).integer();
   if (n < 1 || n >= INT32_MAX || offsets.count != n + 1) return "Incomplete CX spell columns";
   std::vector<std::string> names(static_cast<size_t>(n));
   std::vector<const char*> pointers(static_cast<size_t>(n));
   for (int i = 0; i < n; ++i) {
    Variant icon(refs, i);
    if (type_of(icon.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Expected CX spell resource name";
    names[i] = Text(icon.data).bytes();
    pointers[i] = names[i].c_str();
   }
   rc = client.cx_bar_spell_tables(integers[0], id, signed64, spells.indices(), spells.count,
      pointers.data(), static_cast<int>(n), offsets.indices(), offsets.count, children.indices(), children.count);
   break;
  }
  case Op::ActionQueueOpen:
   rc = client.action_queue_open(integers[0], id, signed64, integers[3], integers[4], integers[5]);
   break;
  case Op::ActionQueueButton:
   rc = client.action_queue_button(integers[0], id, signed64, integers[3], button_serial, text[0].c_str(), text[1].c_str(), integers[7]);
   break;
  case Op::EffectOpen:
   rc = client.effect_open(integers[0], id, signed64, integers[3], integers[4], integers[5]);
   break;
  case Op::EffectButton:
   rc = client.effect_button(integers[0], id, signed64, integers[3], integers[4], button_serial, text[0].c_str(), integers[7]);
   break;
  case Op::EffectBounds:
  case Op::ActionQueueBounds: {
   std::array<float, 4> rect{};
   auto bounds = method.op == Op::EffectBounds ? client.effect_bounds : client.action_queue_bounds;
   rc = bounds(integers[0], id, signed64, integers[3], rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::EffectPick:
  case Op::ActionQueuePick: {
   int slot{};
   auto pick = method.op == Op::EffectPick ? client.effect_pick : client.action_queue_pick;
   rc = pick(integers[0], id, signed64, integers[3], integers[4], &slot);
   if (!rc) result.emplace(static_cast<int64_t>(slot));
   break;
  }
  case Op::ActionQueueClose:
   rc = client.action_queue_close(integers[0], id, signed64);
   break;
  case Op::EffectClose:
   rc = client.effect_close(integers[0], id, signed64);
   break;
  case Op::JournalOpen: {
   int ref{};
   rc = client.journal_open(integers[0], integers[1], object_ids[2], integers[3], &ref);
   if (!rc) result.emplace(static_cast<int64_t>(ref));
   break;
  }
  case Op::InviteOpen:
   rc = client.invite_open(integers[0], integers[1], object_ids[2], object_ids[3], integers[4]);
   break;
  case Op::InviteWindow:
   rc = client.invite_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
                             integers[6], integers[7]);
   break;
  case Op::OptionsOpen:
   rc = client.options_open(integers[0], integers[1], object_ids[2], integers[3]);
   break;
  case Op::KeysPage:
   rc = client.keys_page(integers[0], integers[1], integers[2], integers[3]);
   break;
  case Op::KeysRow:
   rc = client.keys_row(integers[0], integers[1], integers[2], integers[3], text[0].c_str(), text[1].c_str());
   break;
  case Op::PreListWindow:
  case Op::PreDetailsPlace:
  case Op::VideoWindow:
  case Op::KeysWindow: {
   const double time = numbers[method.op == Op::PreListWindow ? 3 : method.op == Op::VideoWindow ? 9 : 8];
   if (std::abs(time) > FLT_MAX) return "Alloy size time exceeds Float32";
   std::array<float, 4> metrics{};
   if (method.op == Op::PreListWindow)
    rc = client.pre_list_window(integers[0], integers[1], integers[2], static_cast<float>(time), metrics.data());
   else if (method.op == Op::VideoWindow)
    rc = client.video_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
                             integers[6], integers[7], integers[8], static_cast<float>(time), metrics.data());
   else {
    auto place = method.op == Op::PreDetailsPlace ? client.pre_details_place : client.keys_window;
    rc = place(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
               integers[6], integers[7], static_cast<float>(time), metrics.data());
   }
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float n : metrics) result->append(Variant(static_cast<double>(n)));
   }
   break;
  }
  case Op::PreDetailsRail:
   if (std::abs(numbers[1]) > FLT_MAX || std::abs(numbers[2]) > FLT_MAX) return "Alloy rail argument exceeds Float32";
   rc = client.pre_details_rail(integers[0], static_cast<float>(numbers[1]), static_cast<float>(numbers[2]),
                                text[0].c_str(), text[1].c_str());
   break;
  case Op::PreListRail:
  case Op::VideoRail:
  case Op::KeysRail: {
   if (std::abs(numbers[2]) > FLT_MAX || std::abs(numbers[3]) > FLT_MAX) return "Alloy rail argument exceeds Float32";
   auto rail = method.op == Op::PreListRail ? client.pre_list_rail :
               method.op == Op::VideoRail ? client.video_rail : client.keys_rail;
   rc = rail(integers[0], integers[1], static_cast<float>(numbers[2]), static_cast<float>(numbers[3]),
             text[0].c_str(), text[1].c_str());
   break;
  }
  case Op::VideoClose:
  case Op::KeysClose:
  case Op::OptionsClose:
  case Op::InviteClose:
   rc = (method.op == Op::VideoClose ? client.video_close :
         method.op == Op::KeysClose ? client.keys_close :
         method.op == Op::OptionsClose ? client.options_close : client.invite_close)(integers[0], integers[1]);
   break;
  case Op::StackPopupOpen:
   rc = client.stack_popup_open(integers[0], integers[1], object_ids[2], object_ids[3], integers[4]);
   break;
  case Op::InventorySplit:
   rc = client.inventory_split(integers[0], object_ids[1], signed64, object_ids[3], integers[4]);
   break;
  case Op::DmPopupOpen:
   rc = client.dm_popup_open(integers[0], integers[1], object_ids[2], integers[3], integers[4]);
   break;
  case Op::EditPopupOpen:
   rc = client.edit_popup_open(integers[0], integers[1], object_ids[2], integers[3], integers[4]);
   break;
  case Op::OptionsWindow:
  case Op::EditPopupWindow:
   rc = (method.op == Op::OptionsWindow ? client.options_window : client.edit_popup_window)(
       integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::EditPopupClose:
   rc = client.edit_popup_close(integers[0], integers[1]);
   break;
  case Op::BarterOpen:
   rc = client.barter_open(integers[0], integers[1], object_ids[2], integers[3], object_ids[4], integers[5]);
   break;
  case Op::BarterLabel:
   rc = client.barter_label(integers[0], integers[1], integers[2], text[0].c_str());
   break;
  case Op::BarterPortrait:
   rc = client.barter_portrait(integers[0], integers[1], integers[2], text[0].c_str());
   break;
  case Op::BarterWindow:
   rc = client.barter_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::BarterDrag:
   rc = client.barter_drag(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::BarterRef: {
   int value{};
   rc = client.barter_ref(integers[0], integers[1], integers[2], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::BarterCell: {
   int value{};
   rc = client.barter_cell(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::BarterGold: {
   int value{};
   rc = client.barter_gold(integers[0], integers[1], &value);
   if (!rc) result.emplace(static_cast<int64_t>(value));
   break;
  }
  case Op::BarterReturn: {
   int cell{};
   rc = client.barter_return(integers[0], integers[1], object_ids[2], integers[3], integers[4], &cell);
   if (!rc) result.emplace(static_cast<int64_t>(cell));
   break;
  }
  case Op::BarterClose:
   rc = client.barter_close(integers[0], integers[1]);
   break;
  case Op::StoreOpen:
   rc = client.store_open(integers[0], integers[1], object_ids[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::StoreWindow:
   rc = client.store_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], integers[7], integers[8]);
   break;
  case Op::StoreDrag:
   rc = client.store_drag(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::StoreClose:
   rc = client.store_close(integers[0], integers[1]);
   break;
  case Op::ExamineOpen:
   rc = client.examine_open(integers[0], integers[1], object_ids[2], object_ids[3], integers[4], integers[5]);
   break;
  case Op::ExamineLabel: {
   Variant payload(args[3]);
   const auto length = Variant(payload, "size", nullptr, 0).integer();
   if (length < 0 || length > INT32_MAX) return "Invalid Examine label byte count";
   PackedBytes storage(payload);
   rc = client.examine_label(integers[0], integers[1], integers[2],
                             length ? byte_at(storage.data, 0) : nullptr, static_cast<int>(length));
   break;
  }
  case Op::ExamineWindow:
   rc = client.examine_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::ExamineClose:
   rc = client.examine_close(integers[0], integers[1]);
   break;
  case Op::VideoOpen:
  case Op::KeysOpen:
  case Op::PvpOpen:
   rc = (method.op == Op::VideoOpen ? client.video_open :
         method.op == Op::KeysOpen ? client.keys_open : client.pvp_open)(integers[0], integers[1], object_ids[2]);
   break;
  case Op::DmTreeOpen:
   rc = client.dm_tree_open(integers[0], integers[1], object_ids[2], integers[3]);
   break;
  case Op::DmTreeWindow:
   rc = client.dm_tree_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], integers[7], integers[8]);
   break;
  case Op::DmTreeSelect:
   rc = client.dm_tree_select(integers[0], integers[1], integers[2], integers[3], integers[4]);
   break;
  case Op::PvpAction:
   rc = client.pvp_action(integers[0], integers[1], integers[2], text[0].c_str(), integers[4]);
   break;
  case Op::PvpWindow:
   rc = client.pvp_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5]);
   break;
  case Op::PvpRowBoxes: {
   Variant output(args[2]);
   const auto box_count = Variant(output, "size", nullptr, 0).integer();
   if (box_count <= 0 || box_count > INT_MAX / 4 || box_count % 2 != 0 ||
       booleanize(Variant(output, "is_read_only", nullptr, 0).data) ||
       booleanize(Variant(output, "is_typed", nullptr, 0).data))
    return "Expected two writable player control boxes per row";
   static_assert(sizeof(std::array<float, 4>) == 4 * sizeof(float));
   std::vector<std::array<float, 4>> boxes(static_cast<size_t>(box_count));
   rc = client.pvp_row_boxes(integers[0], integers[1], static_cast<int>(box_count), boxes.front().data());
   if (rc || !invocation.failure.empty()) break;
   for (size_t i = 0; i < boxes.size(); ++i) {
    Variant value(boxes[i]);
    GDExtensionBool valid{}, oob{};
    set_indexed(output.data, static_cast<int64_t>(i), value.data, &valid, &oob);
    if (!valid || oob) return "Cannot write player control bounds";
   }
   break;
  }
  case Op::PvpRow:
   rc = client.pvp_row(integers[0], integers[1], integers[2], object_ids[3], integers[4], integers[5],
                       integers[6], integers[7], text[0].c_str(), text[1].c_str(), text[2].c_str());
   break;
  case Op::StoreMetrics:
  case Op::ExamineMetrics:
  case Op::DmTreeMetrics:
  case Op::PvpRows: {
   std::array<float, 4> value{};
   auto metrics = method.op == Op::DmTreeMetrics ? client.dm_tree_metrics :
                  method.op == Op::ExamineMetrics ? client.examine_metrics : client.store_metrics;
   rc = method.op != Op::PvpRows
        ? metrics(integers[0], integers[1], integers[2], value.data())
        : client.pvp_rows(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
                          integers[6], integers[7], value.data());
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float n : value) result->append(Variant(static_cast<double>(n)));
   }
   break;
  }
  case Op::StoreSpan:
  case Op::ExamineSpan:
  case Op::DmTreeSpan:
  case Op::PvpSpan: {
   float value{};
   auto span = method.op == Op::StoreSpan ? client.store_span :
                 method.op == Op::DmTreeSpan ? client.dm_tree_span :
                 method.op == Op::ExamineSpan ? client.examine_span : client.pvp_span;
   rc = span(integers[0], integers[1], numbers[2], &value);
   if (!rc) result.emplace(static_cast<double>(value));
   break;
  }
  case Op::StoreScroll:
  case Op::ExamineScroll:
  case Op::DmTreeScroll:
  case Op::PvpScroll: {
   auto scroll = method.op == Op::StoreScroll ? client.store_scroll :
                 method.op == Op::DmTreeScroll ? client.dm_tree_scroll :
                 method.op == Op::ExamineScroll ? client.examine_scroll : client.pvp_scroll;
   rc = scroll(integers[0], integers[1], numbers[2], numbers[3], text[0].c_str(), text[1].c_str());
   break;
  }
  case Op::DmTreeClose:
   rc = client.dm_tree_close(integers[0], integers[1]);
   break;
  case Op::PvpClose:
   rc = client.pvp_close(integers[0], integers[1]);
   break;
  case Op::JournalWindow:
   rc = client.journal_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], text[0].c_str());
   break;
  case Op::ExamineRef:
  case Op::EditPopupRef:
  case Op::InviteRef:
  case Op::OptionsRef:
  case Op::KeysRef:
  case Op::VideoRef:
  case Op::DmTreeRef:
  case Op::PvpRef:
  case Op::JournalLabelRef: {
   int ref{};
   rc = (method.op == Op::ExamineRef ? client.examine_ref : method.op == Op::EditPopupRef ? client.edit_popup_ref :
                 method.op == Op::InviteRef ? client.invite_ref :
                 method.op == Op::OptionsRef ? client.options_ref :
                 method.op == Op::KeysRef ? client.keys_ref :
                 method.op == Op::VideoRef ? client.video_ref :
                 method.op == Op::DmTreeRef ? client.dm_tree_ref :
                 method.op == Op::PvpRef ? client.pvp_ref : client.journal_label_ref)(integers[0], integers[1], integers[2], &ref);
   if (!rc) result.emplace(static_cast<int64_t>(ref));
   break;
  }
  case Op::JournalRow: {
   Variant title(args[6]), detail(args[7]);
   auto n = Variant(title, "size", nullptr, 0).integer();
   auto m = Variant(detail, "size", nullptr, 0).integer();
   if (n < 0 || m < 0 || n > INT32_MAX || m > INT32_MAX) return "Invalid journal byte count";
   PackedBytes a(title), b(detail);
   rc = client.journal_row(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5],
                           n ? byte_at(a.data, 0) : nullptr, static_cast<int>(n),
                           m ? byte_at(b.data, 0) : nullptr, static_cast<int>(m));
   break;
  }
  case Op::StoreLabel:
  case Op::EditPopupLabel:
  case Op::InviteLabel:
  case Op::OptionsLabel:
  case Op::KeysLabel:
  case Op::VideoLabel:
  case Op::VideoModes:
  case Op::DmTreeLabel:
  case Op::DmTreeLine:
  case Op::PvpLabel:
  case Op::JournalLabel:
   rc = (method.op == Op::StoreLabel ? client.store_label :
                 method.op == Op::EditPopupLabel ? client.edit_popup_label :
                 method.op == Op::InviteLabel ? client.invite_label :
                 method.op == Op::OptionsLabel ? client.options_label :
                 method.op == Op::KeysLabel ? client.keys_label :
                 method.op == Op::VideoLabel ? client.video_label :
                 method.op == Op::VideoModes ? client.video_modes :
                 method.op == Op::DmTreeLabel ? client.dm_tree_label :
                 method.op == Op::DmTreeLine ? client.dm_tree_line :
                 method.op == Op::PvpLabel ? client.pvp_label : client.journal_label)(integers[0], integers[1], integers[2], text[0].c_str());
   break;
  case Op::SheetOpen:
   rc = client.sheet_open(integers[0], integers[1], object_ids[2], object_ids[3], text[0].c_str());
   break;
  case Op::SheetCharacter:
   rc = client.sheet_character(integers[0], integers[1], text[0].c_str(), text[1].c_str());
   break;
  case Op::SheetField:
   for (int i = 4; i <= 6; ++i)
    if (std::abs(numbers[i]) > FLT_MAX) return "Alloy sheet field component exceeds Float32";
   rc = client.sheet_field(integers[0], integers[1], text[0].c_str(), text[1].c_str(),
                           static_cast<float>(numbers[4]), static_cast<float>(numbers[5]), static_cast<float>(numbers[6]));
   break;
  case Op::SheetDetails: {
   Variant payload(args[3]);
   const auto length = Variant(payload, "size", nullptr, 0).integer();
   if (length < 0 || length > INT32_MAX) return "Invalid sheet detail byte count";
   PackedBytes storage(payload);
   rc = client.sheet_details(integers[0], integers[1], text[0].c_str(),
                             length ? byte_at(storage.data, 0) : nullptr, static_cast<int>(length));
   break;
  }
  case Op::SheetEntries:
   rc = client.sheet_entries(integers[0], integers[1], integers[2]);
   break;
  case Op::SheetRow:
   rc = client.sheet_row(integers[0], integers[1], integers[2], integers[3], integers[4],
                         text[0].c_str(), text[1].c_str(), text[2].c_str());
   break;
  case Op::SheetDrag:
   rc = client.sheet_drag(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], integers[7]);
   break;
  case Op::SheetDescription: {
   Variant payload(args[5]);
   const auto length = Variant(payload, "size", nullptr, 0).integer();
   if (length < 0 || length > INT32_MAX) return "Invalid sheet description byte count";
   PackedBytes storage(payload);
   rc = client.sheet_description(integers[0], integers[1], integers[2], integers[3], integers[4],
                                 length ? byte_at(storage.data, 0) : nullptr, static_cast<int>(length));
   break;
  }
  case Op::JournalRows:
  case Op::SheetRows:
  case Op::SheetDetailMetrics: {
   std::array<float, 4> value{};
   auto rows = method.op == Op::JournalRows ? client.journal_rows : client.sheet_rows;
   rc = method.op != Op::SheetDetailMetrics
        ? rows(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6], value.data())
        : client.sheet_detail_metrics(integers[0], integers[1], integers[2], integers[3], value.data());
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float n : value) result->append(Variant(static_cast<double>(n)));
   }
   break;
  }
  case Op::JournalSpan:
  case Op::SheetRowSpan:
  case Op::SheetDetailSpan: {
   auto span = method.op == Op::JournalSpan ? client.journal_span : method.op == Op::SheetRowSpan ? client.sheet_row_span : client.sheet_detail_span;
   float value{};
   rc = span(integers[0], integers[1], integers[2], numbers[3], &value);
   if (!rc) result.emplace(static_cast<double>(value));
   break;
  }
  case Op::JournalScroll:
  case Op::SheetRowScroll:
  case Op::SheetDetailScroll: {
   auto scroll = method.op == Op::JournalScroll ? client.journal_scroll : method.op == Op::SheetRowScroll ? client.sheet_row_scroll : client.sheet_detail_scroll;
   rc = scroll(integers[0], integers[1], integers[2], numbers[3], numbers[4], text[0].c_str(), text[1].c_str());
   break;
  }
  case Op::BarterBounds:
  case Op::StoreBounds:
  case Op::ExamineBounds:
  case Op::EditPopupBounds:
  case Op::InviteBounds:
  case Op::OptionsBounds:
  case Op::KeysBounds:
  case Op::VideoBounds:
  case Op::DmTreeBounds:
  case Op::PvpBounds:
  case Op::JournalBounds:
  case Op::SheetBounds: {
   std::array<float, 4> rect{};
   auto bounds = method.op == Op::BarterBounds ? client.barter_bounds :
                 method.op == Op::StoreBounds ? client.store_bounds :
                 method.op == Op::ExamineBounds ? client.examine_bounds : method.op == Op::EditPopupBounds ? client.edit_popup_bounds :
                 method.op == Op::InviteBounds ? client.invite_bounds :
                 method.op == Op::OptionsBounds ? client.options_bounds :
                 method.op == Op::KeysBounds ? client.keys_bounds :
                 method.op == Op::VideoBounds ? client.video_bounds :
                 method.op == Op::DmTreeBounds ? client.dm_tree_bounds :
                 method.op == Op::PvpBounds ? client.pvp_bounds : method.op == Op::JournalBounds ? client.journal_bounds : client.sheet_bounds;
   rc = bounds(integers[0], integers[1], integers[2], rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::SheetWindow:
   rc = client.sheet_window(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::BarterPick:
  case Op::StorePick:
  case Op::ExaminePick:
  case Op::EditPopupPick:
  case Op::InvitePick:
  case Op::OptionsPick:
  case Op::KeysPick:
  case Op::VideoPick:
  case Op::DmTreePick:
  case Op::PvpPick:
  case Op::JournalPick:
  case Op::SheetPick: {
   int slot{};
   auto pick = method.op == Op::BarterPick ? client.barter_pick :
                 method.op == Op::StorePick ? client.store_pick :
                 method.op == Op::ExaminePick ? client.examine_pick : method.op == Op::EditPopupPick ? client.edit_popup_pick :
                 method.op == Op::InvitePick ? client.invite_pick :
                 method.op == Op::OptionsPick ? client.options_pick :
                 method.op == Op::KeysPick ? client.keys_pick :
                 method.op == Op::VideoPick ? client.video_pick :
                 method.op == Op::DmTreePick ? client.dm_tree_pick :
                 method.op == Op::PvpPick ? client.pvp_pick : method.op == Op::JournalPick ? client.journal_pick : client.sheet_pick;
   rc = pick(integers[0], integers[1], integers[2], integers[3], &slot);
   if (!rc) result.emplace(static_cast<int64_t>(slot));
   break;
  }
  case Op::JournalClose:
  case Op::SheetClose:
   rc = (method.op == Op::JournalClose ? client.journal_close : client.sheet_close)(integers[0], integers[1]);
   break;
  case Op::QuickbarOpen:
   rc = client.quickbar_open(integers[0], id, signed64, integers[3], integers[4], integers[5], text[0].c_str());
   break;
  case Op::QuickbarOrigin:
   rc = client.quickbar_origin(integers[0], id, signed64, integers[3], integers[4]);
   break;
  case Op::QuickbarButton:
   rc = client.quickbar_button(integers[0], id, signed64, integers[3], text[0].c_str(), text[1].c_str(), text[2].c_str(), integers[7]);
   break;
  case Op::QuickbarBounds: {
   std::array<float, 4> rect{};
   rc = client.quickbar_bounds(integers[0], id, signed64, integers[3], rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::QuickbarPick: {
   int slot{};
   rc = client.quickbar_pick(integers[0], id, signed64, integers[3], integers[4], &slot);
   if (!rc) result.emplace(static_cast<int64_t>(slot));
   break;
  }
  case Op::QuickbarClose:
   rc = client.quickbar_close(integers[0], id, signed64);
   break;
  case Op::ActionQueueArt:
  case Op::BarterItem:
  case Op::StoreItem:
  case Op::ExamineImage:
  case Op::QuickbarItem:
  case Op::QuickbarIcon: {
   Variant refs(args[method.op == Op::ActionQueueArt ? 2 : method.op == Op::ExamineImage ? 3 : (method.op == Op::StoreItem || method.op == Op::BarterItem) ? 10 : 6]);
   const auto n = Variant(refs, "size", nullptr, 0).integer();
   if (n < 0 || n > INT32_MAX) return "Invalid Alloy icon texture count";
   std::vector<std::string> names(static_cast<size_t>(n));
   std::vector<const char*> pointers(static_cast<size_t>(n));
   for (int i = 0; i < n; ++i) {
    Variant key(refs, i);
    if (type_of(key.data) != GDEXTENSION_VARIANT_TYPE_STRING) return "Expected Alloy icon texture names";
    names[i] = Text(key.data).bytes();
    pointers[i] = names[i].c_str();
   }
   if (method.op == Op::ActionQueueArt) {
    rc = client.action_queue_art(integers[0], id, pointers.empty() ? nullptr : pointers.data(), static_cast<int>(n));
    break;
   }
   if (method.op == Op::BarterItem) {
    PackedInput rows(args[11], as_indices);
    rc = client.barter_item(integers[0], integers[1], integers[2], object_ids[3], integers[4], integers[5],
                            integers[6], integers[7], integers[8], text[0].c_str(),
                            pointers.empty() ? nullptr : pointers.data(), static_cast<int>(n),
                            rows.count ? index_at(rows.data, 0) : nullptr, rows.count, integers[12], integers[13], integers[14]);
    break;
   }
   if (method.op == Op::StoreItem) {
    PackedInput rows(args[11], as_indices);
    rc = client.store_item(integers[0], integers[1], integers[2], object_ids[3], integers[4], integers[5],
                           integers[6], integers[7], integers[8], text[0].c_str(),
                           pointers.empty() ? nullptr : pointers.data(), static_cast<int>(n),
                           rows.count ? index_at(rows.data, 0) : nullptr, rows.count, integers[12], integers[13]);
    break;
   }
   if (method.op == Op::ExamineImage) {
    PackedInput rows(args[4], as_indices);
    rc = client.examine_image(integers[0], integers[1], text[0].c_str(),
                              pointers.empty() ? nullptr : pointers.data(), static_cast<int>(n),
                              rows.count ? index_at(rows.data, 0) : nullptr, rows.count);
    break;
   }
   PackedInput rows(args[7], as_indices);
   if (method.op == Op::QuickbarItem) {
    PackedInput props(args[11], as_indices), subs(args[12], as_indices);
    if (props.count != subs.count) return "Mismatched stock quickbar property columns";
    rc = client.quickbar_item(integers[0], object_ids[1], signed64, integers[3], object_ids[4], object_ids[8],
                              integers[9], integers[10], props.indices(), subs.indices(), props.count,
                              text[0].c_str(), pointers.data(), static_cast<int>(n), rows.indices(), rows.count);
    break;
   }
   rc = client.quickbar_icon(integers[0], id, signed64, integers[3], integers[4], text[0].c_str(),
                             pointers.empty() ? nullptr : pointers.data(), static_cast<int>(n),
                             rows.count ? index_at(rows.data, 0) : nullptr, rows.count);
   break;
  }
  case Op::MapPanel:
   rc = client.map_panel(integers[0], integers[1], signed64, text[0].c_str(), integers[4], integers[5], integers[6]);
   break;
  case Op::MapBounds: {
   std::array<float, 4> rect{};
   rc = client.map_bounds(integers[0], integers[1], text[0].c_str(), rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::SoftwarePointer:
   rc = client.software_pointer(integers[0], text[0].c_str(), integers[2], integers[3], integers[4], integers[5], integers[6]);
   break;
  case Op::MapDrag:
   rc = client.map_drag(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5]);
   break;
  case Op::MapViewport:
   rc = client.map_viewport(integers[0], integers[1], integers[2], integers[3], integers[4], integers[5]);
   break;
  case Op::MapTile:
   rc = client.map_tile(integers[0], integers[1], integers[2], text[0].c_str(), integers[4]);
   break;
  case Op::MapButton:
   rc = client.map_button(integers[0], integers[1], text[0].c_str(), text[1].c_str());
   break;
  case Op::MapPin:
   rc = client.map_pin(integers[0], integers[1], integers[2], id, numbers[4], numbers[5], text[0].c_str());
   break;
  case Op::MapPlayer:
   rc = client.map_player(integers[0], integers[1], numbers[2], numbers[3], numbers[4]);
   break;
  case Op::MapBar:
   rc = client.map_bar(integers[0], integers[1], integers[2], numbers[3], numbers[4], integers[5]);
   break;
  case Op::PickMap: {
   char name[256]{};
   rc = client.pick_map(integers[0], integers[1], integers[2], integers[3], name, sizeof(name));
   if (!rc) { result.emplace(name); return {}; }
   break;
  }
  case Op::CloseMap:
   rc = client.close_map(integers[0], integers[1]);
   break;
  case Op::PartyMember: {
   float geometry[5]{};
   rc = client.party_member(integers[0], signed64, integers[2], id, text[0].c_str(), text[1].c_str(),
                            text[2].c_str(), text[3].c_str(), numbers[8], text[4].c_str(), integers[10], geometry);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float value : geometry) result->append(Variant(static_cast<double>(value)));
   }
   break;
  }
  case Op::PartyLocator:
   rc = client.party_locator(integers[0], signed64, integers[2], id, text[0].c_str(), numbers[5]);
   break;
  case Op::PartyRoster:
   rc = client.party_roster(integers[0], signed64, integers[2], integers[3], integers[4]);
   break;
  case Op::PartyScrollSpan: {
   float span{};
   rc = client.party_scroll_span(integers[0], signed64, numbers[2], &span);
   if (!rc) result.emplace(static_cast<double>(span));
   break;
  }
  case Op::PartyScroll:
   rc = client.party_scroll(integers[0], signed64, numbers[2], numbers[3], text[0].c_str(), text[1].c_str());
   break;
  case Op::PartyButton:
   rc = client.party_button(integers[0], signed64, text[0].c_str(), text[1].c_str(), text[2].c_str());
   break;
  case Op::MeasureTooltip: {
   float metrics[3]{};
   Variant label(args[4]);
   const auto length = Variant(label, "size", nullptr, 0).integer();
   if (length <= 0 || length > INT32_MAX) return "Invalid native tooltip bytes";
   PackedBytes storage(label);
   rc = client.measure_tooltip(integers[0], signed64, integers[2], text[0].c_str(),
                               byte_at(storage.data, 0), static_cast<int>(length), text[1].c_str(), integers[6], metrics);
   if (!rc) {
    result.emplace(GDEXTENSION_VARIANT_TYPE_ARRAY);
    for (float value : metrics) result->append(Variant(static_cast<double>(value)));
   }
   break;
  }
  case Op::PlaceTooltip:
   rc = client.place_tooltip(integers[0], signed64, integers[2], text[0].c_str(), integers[4],
                             integers[5], integers[6], integers[7], integers[8], integers[9]);
   break;
  case Op::PartyAnchor: {
   float position[3]{};
   rc = client.party_anchor(integers[0], signed64, text[0].c_str(), position);
   if (!rc) result.emplace(position);
   break;
  }
  case Op::PartyBounds: {
   std::array<float, 4> rect{};
   rc = client.party_bounds(integers[0], signed64, text[0].c_str(), rect.data());
   if (!rc) result.emplace(rect);
   break;
  }
  case Op::PickParty: {
   char name[256]{};
   rc = client.pick_party(integers[0], signed64, integers[2], integers[3], name, sizeof(name));
   if (!rc) { result.emplace(name); return {}; }
   break;
  }
  case Op::Draw: {
   PackedInput keys(args[12], as_indices);
   rc = client.draw(integers[0], integers[1], integers[2], numbers[3], id, integers[5],
                    numbers[6], numbers[7], numbers[8], numbers[9], integers[10], integers[11],
                    keys.count ? keys.indices() : nullptr, keys.count, integers[13]);
   break;
  }
  case Op::HideWorld:
   rc = client.hide_world(integers[0]);
   break;
  case Op::Retire:
   if (catalog && catalog->pre_main) return "Close the pregame menu before retiring a world";
   invocation.drop_catalog = true;
   rc = client.retire();
   menu_owner.reset();
   spell_owner.reset();
   interact_owner.reset();
   break;
  case Op::Shutdown:
   invocation.drop_catalog = true;
   rc = client.shutdown();
   menu_owner.reset();
   chat_owner.reset();
   spell_owner.reset();
   interact_owner.reset();
   if (!rc) { hud_key_source.reset(); tracing_work = false; started = false; }
   break;
  case Op::PlayerSample: return output(client.player_sample);
  case Op::Stats: return output(client.stats);
  default: return "Unknown Alloy entry";
 }
 if (!rc && (method.op == Op::Remove || method.op == Op::RemoveActor)) actor_events.erase(id);
 if (invocation.drop_catalog && !reap_reads(true)) return "Godot could not finish the Alloy resource tasks";
 if (method.op == Op::ReloadModels && rc == 4) {
  auto detail = output(client.last_error);
  if (!invocation.failure.empty()) detail += " " + invocation.failure;
  return "applied_with_error " + detail;
 }
 if (invocation.cursor_failed) return "CX cursor window callback failed";
 if (!invocation.failure.empty()) return "Alloy catalog read failed for " + invocation.failure;
 if (!rc) return {};
 if (method.op == Op::ReloadModels && rc == 3) return "area_pending";
 if (method.op == Op::RequestAnimation && rc == 2) return "unplayed";
 if (method.op == Op::PlayAnimation && rc == 2) return "Alloy rejected '" + text[0] + "'";
 if ((method.op == Op::PickSegment || method.op == Op::MapToScreen) && rc == 2) return "view_pending";
 if (method.op == Op::MapToScreen && rc == 3) return "not_projected";
 if (method.op == Op::PlaceablePoint && rc == 3) return "collapsed";
 if ((method.op == Op::NameplateHook || method.op == Op::PlaceablePoint) && rc == 2) return "model_pending";
 if (method.op == Op::NameplateHook && rc == 3) return "no_hook";
 if ((method.op == Op::CastGround || method.op == Op::PickWorld || method.op == Op::CastSight) && rc == 2) return "miss";
 if ((method.op == Op::CastGround || method.op == Op::PickWorld) && rc == 3) return "view_pending";
 if (method.op == Op::PanelSurface && rc == 3) return "window_pending";
 if ((method.op == Op::LoadingDraw || method.op == Op::PreMainDraw) && rc == 4) return "art_pending";
 if (method.op == Op::Draw || method.op == Op::PreMainDraw || method.op == Op::LoadingDraw || method.op == Op::StartupDraw || method.op == Op::MovieDraw) {
  if (rc == 2) return "textures_pending";
  if (rc == 3) return "window_pending";
 }
 auto message = output(client.last_error);
 return message.empty() ? "Alloy call failed " + std::to_string(rc) : message;
}

// Diagnostics can run inside an existing rig callback. They never dispatch a
// game operation, reap jobs, alter Invocation or retain the supplied Variants.
int64_t work_marker(const Method& method, const GDExtensionConstVariantPtr* args, GDExtensionInt count) {
 if (GetCurrentThreadId() != owner_thread || !started || !client.work_marker || count != 11) return 0;
 int64_t n[11]{};
 for (int i = 0; i < 11; ++i) {
  auto arg = const_cast<void*>(args[i]);
  if (type_of(arg) != type(method.signature[i])) return 0;
  if (method.signature[i] != 's') as_int(&n[i], arg);
 }
 if (!n[0]) {
  tracing_work = client.work_marker(0, nullptr, n[2], -1, -1, -1, nullptr, nullptr, nullptr, 0, 0) == 1;
  return tracing_work ? 1 : 0;
 }
 if (!tracing_work || n[0] < 1 || n[0] > 4) return 0;
 if (n[0] == 2 || n[0] == 4)
  return client.work_marker(static_cast<int>(n[0]), nullptr, -1, -1, -1, -1, nullptr, nullptr,
                            Text(args[8]).bytes().c_str(), n[9], n[10]);
 return client.work_marker(static_cast<int>(n[0]), Text(args[1]).bytes().c_str(), n[2], n[3], n[4], n[5],
                           Text(args[6]).bytes().c_str(), Text(args[7]).bytes().c_str(),
                           Text(args[8]).bytes().c_str(), n[9], n[10]);
}

void call(void* userdata, GDExtensionClassInstancePtr, const GDExtensionConstVariantPtr* args,
          GDExtensionInt count, GDExtensionVariantPtr result, GDExtensionCallError* error) {
 error->error = GDEXTENSION_CALL_OK;
 const auto& method = *static_cast<Method*>(userdata);
 std::string message;
 try {
  std::optional<Variant> value;
  if (method.op == Op::WorkMarker) {
   int64_t id = work_marker(method, args, count);
   from_int(result, &id);
   return;
  }
  TraceWork trace;
  if (GetCurrentThreadId() == owner_thread && tracing_work && started &&
      method.op != Op::Draw && method.op != Op::Retire && method.op != Op::Shutdown &&
      method.op != Op::FrameDropStage && count == static_cast<GDExtensionInt>(std::strlen(method.signature))) {
   int64_t entity = -1;
   if (count > 1 && method.signature[1] == 'u' && (!std::strcmp(method.args[1], "id") ||
       !std::strcmp(method.args[1], "actor")) && type_of(args[1]) == GDEXTENSION_VARIANT_TYPE_INT)
    as_int(&entity, const_cast<void*>(args[1]));
   int index = method.op == Op::Piece ? 2 : method.op == Op::RequestAnimation ||
               method.op == Op::PlayAnimation || method.op == Op::ActorPartPose ? 3 : -1;
   if (index >= 0 && index < count && type_of(args[index]) == GDEXTENSION_VARIANT_TYPE_STRING)
    trace.begin(method.name, entity, Text(args[index]).bytes().c_str());
   else trace.begin(method.name, entity);
  }
  message = invoke(method, args, count, value);
  trace.finish(message.empty() ? "returned" : "error");
  if (value && message.empty()) { copy_variant(result, value->data); return; }
 } catch (const std::exception& ex) {
  message = ex.what();
 }
 // A pick returns a model name or an empty string. Keep every diagnostic
 // distinct from those values without interpreting the resource names.
 if (method.op == Op::NoteHit) message.insert(0, "note_hit_error ");
 if (method.op == Op::PickMap) message.insert(0, "pick_map_error ");
 if (method.op == Op::PickParty) message.insert(0, "pick_party_error ");
 from_string(result, Text(message.c_str()).data);
}

void free_instance(void*, GDExtensionClassInstancePtr) {}
void initialize(void*, GDExtensionInitializationLevel level) {
 if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
 owner_thread = GetCurrentThreadId();
 // Godot 4.7.2 extension_api.json, WorkerThreadPool task IDs are int64.
 Name pool_name("WorkerThreadPool");
 worker_pool = singleton(pool_name.data);
 task_completed = method_bind(pool_name.data, Name("is_task_completed").data, 1116898809);
 wait_task = method_bind(pool_name.data, Name("wait_for_task_completion").data, 844576869);
 Name owner("NwnAlloy"), base("RefCounted"), empty("");
 Text hint("");
 GDExtensionClassCreationInfo6 info{};
 info.is_abstract = info.is_exposed = info.is_runtime = true;
 info.free_instance_func = free_instance;
 register_class(library, owner.data, base.data, &info);
#ifdef NWNANALOG_STANDALONE
 register_constant(library, owner.data, empty.data, Name("CX_ARMOR_CANDIDATES").data, 1, false);
 register_constant(library, owner.data, empty.data, Name("CX_INVENTORY_WORN").data, 18, false);
#endif
 for (auto& method : methods) {
  Name name(method.name);
  GDExtensionPropertyInfo result{};
  result.type = GDEXTENSION_VARIANT_TYPE_STRING;
  result.name = result.class_name = empty.data;
  result.hint_string = hint.data;
  result.usage = 6;
  GDExtensionPropertyInfo args[MaxArgs]{};
  GDExtensionClassMethodArgumentMetadata metadata[MaxArgs]{};
  alignas(8) uint8_t names[MaxArgs][8];
  GDExtensionClassMethodInfo binding{};
  binding.name = name.data;
  binding.method_userdata = &method;
  binding.call_func = call;
  binding.method_flags = GDEXTENSION_METHOD_FLAG_NORMAL | GDEXTENSION_METHOD_FLAG_STATIC;
  binding.has_return_value = true;
  binding.return_value_info = &result;
  binding.argument_count = static_cast<uint32_t>(std::strlen(method.signature));
  for (uint32_t i = 0; i < binding.argument_count; ++i) {
   make_name(names[i], method.args[i]);
   args[i] = result;
   args[i].type = type(method.signature[i]);
   args[i].name = names[i];
  }
  binding.arguments_info = args;
  binding.arguments_metadata = metadata;
  if (method.op == Op::AreaClockVersion || method.op == Op::AreaLightTurn ||
#ifdef NWNANALOG_STANDALONE
       method.op == Op::AreaDayNight || method.op == Op::CxDrivePermitted || method.op == Op::CxDriveWire ||
#else
       method.op == Op::AreaPalette ||
#endif
       method.op == Op::AnimationTimes ||
       method.op == Op::CursorPixels || method.op == Op::ActorRuns || method.op == Op::ActorPartPose || method.op == Op::MeasureTooltip ||
       method.op == Op::EffectInfo || method.op == Op::EffectPart || method.op == Op::EffectFades ||
       method.op == Op::Highlight || method.op == Op::NoteBounds ||
       method.op == Op::NoteInput || method.op == Op::NoteText ||
       method.op == Op::EditPopupInput || method.op == Op::EditPopupText ||
       method.op == Op::NoteMetrics ||
       method.op == Op::JournalNoteInput || method.op == Op::JournalNoteText || method.op == Op::JournalNoteMetrics ||
       method.op == Op::NoteScrollSpan ||
       method.op == Op::CxSpellKey || method.op == Op::CxSpellEvent || method.op == Op::CxSpellWindow ||
       method.op == Op::AdvanceWorldFollow || method.op == Op::CxFreeWindow || method.op == Op::CxDriveBegin || method.op == Op::CxDriveEnd ||
       method.op == Op::CxTabKey || method.op == Op::CxTabClick || method.op == Op::CxTabState ||
       method.op == Op::CxInteractKey || method.op == Op::CxMouseActivate || method.op == Op::CxMouseWindow || method.op == Op::CxMouseWalk || method.op == Op::CxMouseHide || method.op == Op::CxMouseDialogCamera ||
       method.op == Op::CxDialogHit || method.op == Op::CxDialogEvent ||
       method.op == Op::CxChatKey ||
       method.op == Op::LoadingCoverOwner || method.op == Op::LoadingCoverKey || method.op == Op::LoadingCoverButton ||
       method.op == Op::LevelPresented || method.op == Op::LoadingArtReady || method.op == Op::LoadingPick || method.op == Op::PreMainRef || method.op == Op::PreMainBounds || method.op == Op::PreMainPick ||
       method.op == Op::PreMainPointer || method.op == Op::PreMainKey ||
       method.op == Op::PreAppearanceColor || method.op == Op::PreBrowserRef || method.op == Op::PreBrowserBounds || method.op == Op::PreBrowserPick ||
       method.op == Op::PreBrowserInput || method.op == Op::PreBrowserText || method.op == Op::PreDetailsPlace || method.op == Op::PreListWindow || method.op == Op::PreLoginDrop ||
       method.op == Op::CxChatPointer || method.op == Op::CxOptionsPointer ||
       method.op == Op::CxChatHit || method.op == Op::CxChatBounds ||
       method.op == Op::DeviceEvent || method.op == Op::CxChatEvent ||
       method.op == Op::NuiEvent || method.op == Op::NuiDebug || method.op == Op::NuiPointer || method.op == Op::NuiCursor || method.op == Op::NuiEscape ||
       method.op == Op::NuiEditing || method.op == Op::NuiMenuKey || method.op == Op::NuiKey ||
       method.op == Op::DebugEvent || method.op == Op::DebugPointer || method.op == Op::DebugKey ||
       method.op == Op::ConfigEvent || method.op == Op::ConfigPointer || method.op == Op::ConfigKey ||
       method.op == Op::ConfigFlags || method.op == Op::ConfigBounds ||
       method.op == Op::CxMenuHit || method.op == Op::CxMenuEvent ||
       method.op == Op::CxInvKey ||
       method.op == Op::CxInvHit ||
       method.op == Op::CxInvFlags || method.op == Op::CxInvToggle || method.op == Op::CxInvPointer ||
       method.op == Op::CxInvEvent ||
       method.op == Op::CxBarBounds ||
       method.op == Op::CxBarPick || method.op == Op::CxBarFlags || method.op == Op::CxTooltipDelay ||
       method.op == Op::CxBarKey || method.op == Op::CxBarShortcut ||
       method.op == Op::CxBarEvent ||
       method.op == Op::QuickbarBounds || method.op == Op::QuickbarPick ||
       method.op == Op::ActionQueueBounds || method.op == Op::ActionQueuePick ||
       method.op == Op::EffectBounds || method.op == Op::EffectPick ||
       method.op == Op::BarterBounds || method.op == Op::BarterPick || method.op == Op::BarterRef ||
       method.op == Op::BarterCell || method.op == Op::BarterReturn || method.op == Op::BarterGold ||
       method.op == Op::StoreBounds || method.op == Op::StorePick ||
       method.op == Op::StoreMetrics || method.op == Op::StoreSpan ||
       method.op == Op::ExamineRef || method.op == Op::ExamineBounds || method.op == Op::ExaminePick ||
       method.op == Op::ExamineMetrics || method.op == Op::ExamineSpan ||
       method.op == Op::InviteRef || method.op == Op::InviteBounds || method.op == Op::InvitePick ||
       method.op == Op::OptionsRef || method.op == Op::OptionsBounds || method.op == Op::OptionsPick ||
       method.op == Op::KeysRef || method.op == Op::KeysBounds || method.op == Op::KeysPick || method.op == Op::KeysWindow ||
       method.op == Op::VideoRef || method.op == Op::VideoBounds || method.op == Op::VideoPick || method.op == Op::VideoWindow ||
       method.op == Op::EditPopupRef || method.op == Op::EditPopupBounds || method.op == Op::EditPopupPick ||
       method.op == Op::DmTreeRef || method.op == Op::DmTreeBounds || method.op == Op::DmTreePick ||
       method.op == Op::DmTreeMetrics || method.op == Op::DmTreeSpan ||
       method.op == Op::PvpRef || method.op == Op::PvpBounds || method.op == Op::PvpPick ||
       method.op == Op::PvpRows || method.op == Op::PvpSpan ||
       method.op == Op::JournalLabelRef || method.op == Op::JournalRows || method.op == Op::JournalSpan ||
       method.op == Op::JournalOpen || method.op == Op::JournalBounds || method.op == Op::JournalPick ||
       method.op == Op::SheetBounds || method.op == Op::SheetPick ||
       method.op == Op::SheetRows || method.op == Op::SheetRowSpan ||
       method.op == Op::SheetDetailMetrics || method.op == Op::SheetDetailSpan ||
       method.op == Op::MapBounds ||
       method.op == Op::PartyMember || method.op == Op::PartyScrollSpan ||
       method.op == Op::PartyAnchor || method.op == Op::PartyBounds) {
   result.type = GDEXTENSION_VARIANT_TYPE_NIL;
   result.usage |= 131072; // PROPERTY_USAGE_NIL_IS_VARIANT: Array, Vector3, Rect2 or diagnostic String.
  }
  register_method(library, owner.data, &binding);
  for (uint32_t i = 0; i < binding.argument_count; ++i)
   destructor(GDEXTENSION_VARIANT_TYPE_STRING_NAME)(names[i]);
 }
}

void deinitialize(void*, GDExtensionInitializationLevel level) {
 if (level != GDEXTENSION_INITIALIZATION_SCENE) return;
 if (!reap_reads(true)) return;
 if (started && GetCurrentThreadId() == owner_thread) client.shutdown();
#ifdef NWNANALOG_STANDALONE
 if (cursor_owner && GetCurrentThreadId() == owner_thread)
  client.cursor_window(static_cast<int64_t>(object_id(cursor_owner->data)), nullptr);
 cursor_owner.reset();
#endif
 actor_events.clear();
 menu_owner.reset();
 chat_owner.reset();
 spell_owner.reset();
 interact_owner.reset();
 hud_key_source.reset();
 catalog.reset();
 started = false;
 unregister_class(library, Name("NwnAlloy").data);
}
}

extern "C" __declspec(dllexport) GDExtensionBool nwn_alloy_init(
 GDExtensionInterfaceGetProcAddress address, GDExtensionClassLibraryPtr lib, GDExtensionInitialization* init) {
 library = lib;
 GDExtensionInterfaceGetVariantFromTypeConstructor from_type;
 GDExtensionInterfaceGetVariantToTypeConstructor to_type;
 GDExtensionInterfaceGetVariantGetInternalPtrFunc internal_getter;
#define LOAD(field, symbol) field = reinterpret_cast<decltype(field)>(address(symbol)); if (!field) return false
 LOAD(register_class, "classdb_register_extension_class6");
 LOAD(register_method, "classdb_register_extension_class_method");
#ifdef NWNANALOG_STANDALONE
 LOAD(register_constant, "classdb_register_extension_class_integer_constant");
#endif
 LOAD(unregister_class, "classdb_unregister_extension_class");
 LOAD(type_of, "variant_get_type");
 LOAD(copy_variant, "variant_new_copy");
 LOAD(nil_variant, "variant_new_nil");
 LOAD(construct_variant, "variant_construct");
 LOAD(destroy_variant, "variant_destroy");
 LOAD(variant_call, "variant_call");
 LOAD(booleanize, "variant_booleanize");
 LOAD(get_indexed, "variant_get_indexed");
 LOAD(set_indexed, "variant_set_indexed");
 LOAD(byte_at, "packed_byte_array_operator_index_const");
 LOAD(writable_byte_at, "packed_byte_array_operator_index");
 LOAD(internal_getter, "variant_get_ptr_internal_getter");
 LOAD(vertex_at, "packed_vector3_array_operator_index_const");
 LOAD(scalar_at, "packed_float32_array_operator_index_const");
 LOAD(index_at, "packed_int32_array_operator_index_const");
 LOAD(object_id, "variant_get_object_instance_id");
 LOAD(object_from_id, "object_get_instance_from_id");
 LOAD(class_tag, "classdb_get_class_tag");
 LOAD(cast_object, "object_cast_to");
 LOAD(singleton, "global_get_singleton");
 LOAD(method_bind, "classdb_get_method_bind");
 LOAD(ptrcall, "object_method_bind_ptrcall");
 LOAD(add_task, "worker_thread_pool_add_native_task");
 LOAD(destructor, "variant_get_ptr_destructor");
 LOAD(make_name, "string_name_new_with_utf8_chars");
 LOAD(make_string, "string_new_with_utf8_chars");
 LOAD(utf8, "string_to_utf8_chars");
 LOAD(from_type, "get_variant_from_type_constructor");
 LOAD(to_type, "get_variant_to_type_constructor");
#undef LOAD
 as_int = to_type(GDEXTENSION_VARIANT_TYPE_INT);
 as_double = to_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
 as_string = to_type(GDEXTENSION_VARIANT_TYPE_STRING);
 as_bytes = to_type(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
 packed_byte_ptr = internal_getter(GDEXTENSION_VARIANT_TYPE_PACKED_BYTE_ARRAY);
 if (!packed_byte_ptr) return false;
 as_vector3 = to_type(GDEXTENSION_VARIANT_TYPE_VECTOR3);
 as_vertices = to_type(GDEXTENSION_VARIANT_TYPE_PACKED_VECTOR3_ARRAY);
 as_scalars = to_type(GDEXTENSION_VARIANT_TYPE_PACKED_FLOAT32_ARRAY);
 as_indices = to_type(GDEXTENSION_VARIANT_TYPE_PACKED_INT32_ARRAY);
 if (!as_vertices || !as_indices || !as_scalars) return false;
#ifdef NWNANALOG_STANDALONE
 from_object = from_type(GDEXTENSION_VARIANT_TYPE_OBJECT);
 if (!from_object) return false;
#endif
 from_string = from_type(GDEXTENSION_VARIANT_TYPE_STRING);
 from_int = from_type(GDEXTENSION_VARIANT_TYPE_INT);
 from_bool = from_type(GDEXTENSION_VARIANT_TYPE_BOOL);
 from_double = from_type(GDEXTENSION_VARIANT_TYPE_FLOAT);
 from_vector2 = from_type(GDEXTENSION_VARIANT_TYPE_VECTOR2);
 from_vector3 = from_type(GDEXTENSION_VARIANT_TYPE_VECTOR3);
 from_rect2 = from_type(GDEXTENSION_VARIANT_TYPE_RECT2);
 if (!as_int || !as_double || !as_string || !as_bytes || !as_vector3 || !from_string || !from_int || !from_bool || !from_double || !from_vector2 || !from_vector3 || !from_rect2) return false;
 init->minimum_initialization_level = GDEXTENSION_INITIALIZATION_SCENE;
 init->userdata = nullptr;
 init->initialize = initialize;
 init->deinitialize = deinitialize;
 return true;
}
