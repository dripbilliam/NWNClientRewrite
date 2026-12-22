extends "res://systems/native_data/menu_definition.gd"
const TargetOptions = preload("res://systems/native_data/target_selection_options.gd")
const NearbyOptions = preload("res://systems/native_data/nearby_interaction_options.gd")
const CameraProfileEditor = preload("res://systems/native_data/camera_profile_editor.gd")
const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
const TooltipPreferences = preload("res://systems/native_data/tooltip_preferences.gd")
const ShadowTuning = preload("res://systems/native_render/shadow_tuning.gd")
const VIOLENCE_LABELS := ["Low", "Full", "Special"] # Stock TLK 66092, 66194, 66195
# Source captions shared with the local Game Options editor.
const CHOICES := {
	"loot_placement": ["Docked", "Floating", "Inline beside equipment"],
	"quickbar_banks": [["One", 1], ["Two", 2], ["Three", 3]],
	"quickbar_labels_always": [["Always show", 1], ["Occupied slots only", 0]],
	"water": [["Original", 0], ["Low", 1], ["Medium", 2], ["High", 3]],
	"atmosphere_torch_dust_density": [["Off", 0], ["Low", 1], ["Medium", 2], ["High", 3]],
	"material_detail": [["Off", 0], ["Materials", 1], ["Local reflections", 2], ["Screen-space reflections", 3]],
	"spatial_audio_mode": ["Original", "Headphones", "Speakers"],
	"hilite_style": ["Glow", "Outline"],
	"dialog_text_shadow_thickness": [["Standard",1],["Thick",2],["Extra thick",3]],
	"inventory_background": ["Installed artwork","Adjustable","Classic opaque"],
	"radial_submenu_mode": ["Off","Hovered branch","All branches"],
	"radial_text_mode": ["Off","Hovered action","All actions"],
}
const CHECKS := {
	"backpack_search_enabled": ["Search all backpack tabs",
		"Adds a search box to your inventory. Type an item name to see match counts on each tab. Press Enter to jump between matches."],
	"continuous_backpack_enabled": ["Scroll through backpack pages",
		"Shows all six backpack pages in one vertical list. Page headings keep their slot boundaries clear when you move items."],
	"take_all_enabled": ["Show Take All in loot windows",
		"Adds a Take All button to supported containers and corpses. Each item moves after server confirmation, and the transfer stops if an item is refused."],
	"combined_backpack": ["Show all backpack pages in one window",
		"Shows all six backpack pages together. Items stay in their original pages and slots."],
	"quickbar_side_by_side": ["Arrange quickbar banks side by side",
		"Place multiple visible banks in a row. Turn this off to stack them vertically."],
	"quickbar_lock_slots": ["Lock quickbar slots",
		"Prevents dragging existing shortcuts between quickbar slots."],
	"quickbar_position_locked": ["Lock quickbar position",
		"Prevents moving the quickbar banks by dragging them."],
	"quickbar_hover_bind_enabled": ["Enable quickbar hover-to-bind mode",
		"Adds a Bind keys button. Click it, hover a slot, then press a key or key combination. Backspace clears the binding. Esc exits binding mode."],
	"quickbar_hidden": ["Hide quickbars",
		"Hides the quickbars to free up HUD space. Use Keep hidden quickbar keys active to keep their shortcuts working."],
	"quickbar_hidden_bindings_enabled": ["Keep hidden quickbar keys active",
		"Allows quickbar shortcuts while the bars are hidden. Typing and modal windows still take priority."],
	"quickbar_compass_visible": ["Show HUD compass",
		"Shows the camera heading in the lower-right HUD, even with hidden quickbars. Turn this off to hide the compass on every server."],
	"context_drawer_customization_enabled": ["Customize context drawers",
		"Adds controls to pin, move, hide, and group actions in drawer-style menus. Layouts are saved per character and menu."],
	"context_drawer_hover_enabled": ["Open drawer submenus on hover",
		"Opens a drawer submenu when you pause over its row. Clicking still works."],
	"block_gameplay_input_in_options": ["Block gameplay input in Options",
		"Turn this off to move, control the camera, and interact with the world while Game Options is open. The window and its controls still capture their own input."],
	"arelith_door_checks_enabled": ["Enable Arelith quarter-door checks",
		"Shows door checks in recognized Arelith quarter-door dialogs. Check again repeats the current conversation once. Lockpicking and bashing rules are saved per character."],
	"arelith_door_block_pick": ["Block Pick Lock for this character",
		"Prevents this character from choosing Pick Lock in recognized Arelith quarter-door dialogs."],
	"arelith_door_block_bash": ["Block Bash Door for this character",
		"Prevents this character from choosing Bash Door in recognized Arelith quarter-door dialogs."],
	"arelith_crafting_enabled": ["Enable Arelith crafting menu",
		"Search all recipes at Arelith workstations. Choosing a result sends its ID to you in a private Tell, then selects Create new production by ID."],
	"chat_enhancements_enabled": ["Enable chat tabs and tools",
		"Adds channel and pinned tell tabs, separate drafts, name completion, snippets, and history search. Configure tell routing and optional notifications from the chat tools."],
	"audio_crossfade_enabled": ["Crossfade music and ambience",
		"Overlaps outgoing and incoming area tracks, so music and ambience can change without a silent gap."],
	"audio_source_loudness_enabled": ["Normalize area music and ambience",
		"Reduces loudness differences between area tracks while keeping their volume controls and fades."],
	"audio_ducking_enabled": ["Soften background audio during voices",
		"Lowers area music and ambience while speech or voice cues play, then brings the background level back."],
	"spatial_audio_distance": ["Soften distant sounds",
		"Reduces high frequencies as positional sources get farther away. Applies in Headphones or Speakers mode."],
	"spatial_audio_walls": ["Muffle sounds behind walls",
		"Checks nearby positional sources against the area geometry and softens blocked sound. Applies in Headphones or Speakers mode."],
	"spatial_audio_reverb": ["Add indoor room reverb",
		"Adds a small room reflection to nearby sounds in enclosed areas. Applies in Headphones or Speakers mode."],
	"reduced_flash_enabled": ["Reduce intense flashes",
		"Softens bright effects and bloom during play while preserving their timing."],
	"show_dust_light_bounds": ["Show torch dust light bounds",
		"Cyan marks the selected light and amber outlines its dust bounds. Dim rose marks lights with no valid dust placement."],
	"recover_invalid_visuals": ["Recover from damaged visuals",
		"On the next area load, skips some damaged tile models or held item visuals and uses the base color for certain corrupt tile or static placeable textures. The area still needs valid walkmesh data."],
	"show_server_ping": ["Show server ping",
		"Shows an estimate of your round-trip time to the game server. A dash means a recent estimate is unavailable."],
	"show_asset_streaming": ["Show asset streaming status",
		"Shows queued and active asset work, plus pending tiles or placements while the area loads."],
}

enum LootPlacement { DOCKED, FLOATING, INLINE }
# Replacement-only Client Options: contents, not widget construction or actions.
static func definition(combined_backpack_available: bool, atmosphere_min_distance: float, atmosphere_max_distance: float,
		render_scales: Array, upscalers: Array, alloy_spellbook: bool = false, alloy_interact: bool = false, alloy_nameplates: bool = false) -> Array:
	var items_title := "Items" if alloy_spellbook else "Items and spells"
	var water_choices: Array = CHOICES.water
	var shadows: Array = [label("Soft shadows")]
	for field: String in ShadowTuning.ROWS:
		var row: Dictionary = ShadowTuning.ROWS[field]
		if field == "shadow_filter_quality":
			shadows.append(world_visual_choice(row.label, field, ShadowTuning.FILTER_CHOICES))
		else:
			shadows.append(world_visual_range(row.label, field, row.min, row.max, row.step, false))
	var inventory: Array = [
		label("Inventory"),
		preference_check("backpack_search_enabled_toggle", "backpack_search_enabled"),
		preference_check("continuous_backpack_enabled_toggle", "continuous_backpack_enabled"),
		preference_check("take_all_enabled_toggle", "take_all_enabled"),
	]
	if combined_backpack_available:
		inventory.append(preference_check("combined_backpack_toggle", "combined_backpack"))
		inventory.append(control("row", "", {}, [label("Container and corpse loot"),
			choice("loot_placement", CHOICES.loot_placement, {
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
				"focus_mode": Control.FOCUS_ALL,
				"tooltip_text": "Choose whether loot opens against the backpack, in a separate window, or beside equipment.",
			})]))
	var spacing_help := "Adds space between quickbar slots before scaling. Set to 0 to use the standard spacing."
	var quickbars: Array = [
		label("Quickbars and compass"),
		control("row", "", {}, [label("Visible quickbar banks"),
			choice("quickbar_banks_select", CHOICES.quickbar_banks, {
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
				"focus_mode": Control.FOCUS_ALL,
				"tooltip_text": "Choose how many of the regular, Shift, and Ctrl quickbar banks to show at once.",
			})]),
		preference_check("quickbar_side_by_side_toggle", "quickbar_side_by_side"),
		control("row", "", {}, [label("Quickbar key labels"),
			choice("quickbar_labels_select", CHOICES.quickbar_labels_always, {
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
				"focus_mode": Control.FOCUS_ALL,
				"tooltip_text": "Choose whether key labels appear on empty slots as well as occupied ones.",
			})]),
		control("row", "", {}, [label("Quickbar scale"),
			control("number", "quickbar_scale_control", {
				"min_value": 50.0, "max_value": 200.0, "step": 1.0,
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
				"tooltip_text": "Resize the quickbars. Set to 100% for their standard size.",
			})]),
		control("row", "", {"tooltip_text": spacing_help}, [label("Extra quickbar slot spacing"),
			control("number", "quickbar_slot_spacing_control", {
				"min_value": 0, "max_value": 12, "step": 1,
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL, "tooltip_text": spacing_help,
			})]),
		preference_check("quickbar_lock_slots_toggle", "quickbar_lock_slots"),
		preference_check("quickbar_position_lock_toggle", "quickbar_position_locked"),
		preference_check("quickbar_hover_bind_enabled_toggle", "quickbar_hover_bind_enabled"),
		preference_check("quickbar_hidden_toggle", "quickbar_hidden"),
		preference_check("quickbar_hidden_bindings_enabled_toggle", "quickbar_hidden_bindings_enabled"),
		preference_check("quickbar_compass_visible_toggle", "quickbar_compass_visible"),
		control("button", "quickbar_position_reset", {
			"text": "Reset quickbar positions", "size_flags_horizontal": Control.SIZE_SHRINK_BEGIN,
			"tooltip_text": "Returns the quickbar banks to their default positions.",
		}),
	]
	return [control("column","sections",{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"size_flags_vertical":Control.SIZE_EXPAND_FILL},[
		control("column", "enhancements", {"name": "Enhancements"}, [
			label("Enhancements"),
			control("column", "enhancements_group_items_spells", {"name": items_title}, [
				label(items_title),
				control("column", "enhancements_inventory", {"name": "Inventory"}, inventory),
			] + ([] if alloy_spellbook else [
				control("column", "enhancements_spellbook", {"name": "Spellbook"}, [
					label("Spellbook"),
					help_check("spellbook_enhancements_enabled_toggle", "Enable spell search and memorization loadouts",
						"Adds spell search and named loadouts to the spellbook. Loadouts use your current class and preparation rules, and take effect slot by slot after server confirmation."),
					help_check("quickcast_enabled_toggle", "Show Quickcast tools in the spellbook",
						"Opens ready spells and remaining uses in a compact panel. Bind a key there to open the paged spell radial. Casting uses the ordinary targeting controls."),
					help_check("quickcast_target_hints_toggle", "Show Quickcast target hints",
						"Shows what kinds of targets each spell accepts. The normal spell cursor and server still validate the target."),
				]),
			])),
			control("column", "enhancements_group_controls_camera", {"name": "Controls and camera"}, [
				label("Controls and camera"),
				control("column", "enhancements_context", {"name": "Context menus"}, [
					label("Context menus"),
					check("drawer_context_menu_toggle", "Use drawer-style context menus"),
					preference_check("context_drawer_customization_enabled_toggle", "context_drawer_customization_enabled"),
					preference_check("context_drawer_hover_enabled_toggle", "context_drawer_hover_enabled"),
				]),
				control("column", "enhancements_interaction", {"name": "Interaction"}, [
					label("Interaction"),
					preference_check("block_gameplay_input_in_options_toggle", "block_gameplay_input_in_options"),
					preference_check("arelith_door_checks_enabled_toggle", "arelith_door_checks_enabled"),
					preference_check("arelith_door_block_pick_toggle", "arelith_door_block_pick"),
					preference_check("arelith_door_block_bash_toggle", "arelith_door_block_bash"),
					preference_check("arelith_crafting_enabled_toggle", "arelith_crafting_enabled"),
				] + ([] if alloy_interact else [
					help_check("nearby_interaction_enabled_toggle", "Enable nearby interaction shortcuts",
						"Bind keys or Mouse 4/5 to use or cycle nearby targets. Using a target sends the same request as a click."),
				] + NearbyOptions.definition())),
			] + ([] if alloy_interact else [
				control("column", "enhancements_targeting", {"name": "Target selection"}, [
					label("Target selection"),
					help_check("target_selection_enabled_toggle", "Enable target selection shortcuts",
						"Adds separate shortcuts for cycling, clearing and locking targets. Held Tab continues to highlight the world."),
				] + TargetOptions.definition(alloy_spellbook)),
			]) + [
				control("column", "enhancements_camera", {"name": "Camera controls"}, [
					label("Camera controls"),
				] + ([label("Camera profiles, steering and free camera are in CX settings.")] if alloy_interact else [
					help_check("camera_profiles_enabled_toggle", "Use separate camera profiles",
						"Applies your saved camera preferences separately in Chase, Top-down, and Driving modes."),
				] + CameraProfileEditor.definition() + [
					help_check("detached_camera_enabled_toggle", "Enable detached screenshot camera",
						"Move the camera around the loaded scene in local play or multiplayer. Press Ctrl+Alt+F12 to enter or leave. Tab opens framing controls, the Show/Hide GUI binding toggles the HUD, and Esc returns to your character. WASD moves, Space/C changes height, Q/E rolls, and the wheel changes speed."),
				])),
			]),
			control("column", "enhancements_group_interface_hud", {"name": "Interface and HUD"}, [
				label("Interface and HUD"),
				control("column", "enhancements_quickbars", {"name": "Quickbars and compass"}, quickbars),
				control("column", "enhancements_chat", {"name": "Chat"}, [
					label("Chat"),
					preference_check("chat_enhancements_enabled_toggle", "chat_enhancements_enabled"),
				]),
			] + ([] if alloy_nameplates else [
				control("column", "enhancements_overhead", {"name": "Overhead text"}, [
					label("Overhead text"),
					help_check("overhead_enhancements_enabled_toggle", "Customize overhead text",
						"Applies these preferences to character nameplates, speech bubbles, and floating combat text."),
					help_check("overhead_portraits", "Show overhead portraits", "Shows a portrait next to the name or speech when one is available."),
					help_check("overhead_titles", "Show additional titles", "Shows separate titles sent by the server alongside the character name."),
					help_check("overhead_fade", "Fade captions in and out", "Fades speech and nameplates around their existing appearance and expiry points."),
					control("row", "", {}, [label("Overlapping captions"),
						choice("overhead_overlap", ["Standard", "Allow overlap", "Declutter"], {"tooltip_text":
							"Declutter keeps the highest-priority captions when they overlap. Standard retains the ordinary layout."})]),
					control("row", "", {}, [label("Speech bubbles per speaker"),
						choice("overhead_speech_stack", [["One", 1], ["Two", 2], ["Three", 3]], {"tooltip_text":
							"Keeps up to this many recent speech bubbles visible for each speaker until they expire."})]),
					help_check("overhead_click_to_tell", "Click a caption to compose a tell",
						"Opens the tell composer when the caption belongs to a currently verified player. You decide whether to send the message."),
					control("row", "", {}, [label("Floating combat text"),
						choice("overhead_floating_style", ["Standard", "High contrast", "Compact"], {"tooltip_text":
							"Changes the size and outline of floating combat text."})]),
				]),
			]) + [
				control("column", "enhancements_nui", {"name": "Server windows"}, [
					label("Server windows"),
					help_check("nui_smooth_scroll_toggle", "Smooth wheel scrolling",
						"Scrolls smoothly in compatible server windows while retaining their normal wheel actions."),
					help_check("nui_visible_rows_toggle", "Limit passive lists to visible rows",
						"Keeps controls for the visible part of long, fixed-height server lists. Interactive or layout-sensitive lists keep their normal behavior."),
					help_check("nui_clear_scrollbars_toggle", "Make server scrollbars easier to see",
						"Improves the scrollbar track and thumb in supported layouts while respecting the server's visibility settings."),
				]),
				control("column", "enhancements_appearance", {"name": "Window appearance"}, [
					label("Window appearance"),
					control("button", "window_appearance_button", {
						"text": "Edit dialogue and window presets…",
						"tooltip_text": "Enable, edit, import, or export a preset for dialogue and supported client utility windows.",
					}),
				]),
			]),
			control("column", "enhancements_group_world_visuals", {"name": "World visuals"}, [
				label("World visuals"),
				control("row", "", {}, [
					control("label", "", {"text": "Weather-affected surfaces", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					check("weather_surfaces_enabled", ""),
					control("label", "weather_surfaces_enabled_status", {"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "weather_surfaces_enabled_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				control("row", "", {}, [
					control("label", "", {"custom_minimum_size": Vector2(14, 0)}),
					control("label", "", {"text": "Low cost mode", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					check("weather_surfaces_low_cost", ""),
					control("label", "weather_surfaces_low_cost_status", {"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "weather_surfaces_low_cost_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				control("row", "", {}, [
					control("label", "", {"text": "Atmospheric effects", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					check("atmosphere_enabled", ""),
					control("label", "atmosphere_enabled_status", {"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "atmosphere_enabled_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				world_visual_range("Outdoor atmosphere density", "atmosphere_density", 0.0, 1.0, 0.01),
				control("row", "", {}, [
					control("label", "", {"custom_minimum_size": Vector2(14, 0)}),
					control("label", "", {"text": "Torch dust density", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					choice("atmosphere_torch_dust_density", CHOICES.atmosphere_torch_dust_density,
						{"custom_minimum_size": Vector2(106, 0)}),
					control("label", "atmosphere_torch_dust_density_status",
						{"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "atmosphere_torch_dust_density_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				world_visual_range("Atmosphere distance", "atmosphere_distance", atmosphere_min_distance, atmosphere_max_distance, 1.0),
				control("row", "", {}, [
					control("label", "", {"text": "Focused fixture lights", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					check("focused_fixture_lights", ""),
					control("label", "focused_fixture_lights_status", {"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "focused_fixture_lights_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				control("row", "", {}, [
					control("label", "", {"text": "Enhanced material shading", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					choice("material_detail", CHOICES.material_detail,
						{"custom_minimum_size": Vector2(180, 0)}),
					control("label", "material_detail_status",
						{"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "material_detail_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				world_visual_range("Grass density", "grass_density_scale", 0.0, 4.0, 0.05, false),
				world_visual_range("Grass wind strength", "grass_wind_scale", 0.0, 4.0, 0.05, false),
				control("row", "", {}, [
					control("label", "", {"text": "Grass parts around characters", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					check("grass_character_parting", ""),
					control("label", "grass_character_parting_status",
						{"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "grass_character_parting_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				control("row", "", {}, [
					control("label", "", {"text": "Wind on flexible models", "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
					check("flexible_mesh_wind_enabled", ""),
					control("label", "flexible_mesh_wind_enabled_status",
						{"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
					control("button", "flexible_mesh_wind_enabled_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
				]),
				control("column", "enhancements_render_scale", {"name": "Render scale"}, [
					label("Render scale"),
					world_visual_choice("3D render scale", "scene_render_scale_percent",
						render_scales.map(func(percent: int): return ["%d%%" % percent, percent])),
					world_visual_choice("Upscaling", "scene_upscaler", upscalers),
				]),
				control("column", "enhancements_water", {"name": "Water"}, [
					label("Water"),
					world_visual_choice("Water wave detail", "water_wave_quality", water_choices),
					world_visual_choice("Water reflection detail", "water_reflection_quality", water_choices),
				]),
				control("column", "enhancements_soft_shadows", {"name": "Soft shadows"}, shadows),
			]),
			control("column", "enhancements_group_audio_accessibility", {"name": "Audio and accessibility"}, [
				label("Audio and accessibility"),
				control("column", "enhancements_audio", {"name": "Audio"}, [
					label("Audio"),
					preference_check("audio_crossfade_enabled_toggle", "audio_crossfade_enabled"),
					control("row", "", {}, [label("Crossfade duration"),
						control("number", "audio_crossfade_duration_control", {
							"min_value": 0.25, "max_value": 5.0, "step": 0.25,
							"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
							"tooltip_text": "Sets how long tracks overlap when crossfading is enabled.",
						})]),
					control("row", "", {}, [label("Area ambience volume"),
						control("number", "audio_ambience_gain_control", {
							"min_value": 0.0, "max_value": 100.0, "step": 1.0,
							"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
							"tooltip_text": "Adjusts background ambience and placed ambient sounds independently of music. At 100%, ambience uses its existing volume.",
						})]),
					preference_check("audio_source_loudness_enabled_toggle", "audio_source_loudness_enabled"),
					preference_check("audio_ducking_enabled_toggle", "audio_ducking_enabled"),
					control("row", "", {}, [label("Spatial audio output"),
						choice("spatial_audio_mode_select", CHOICES.spatial_audio_mode, {"tooltip_text":
							"Enables a spatial panning profile for positional sounds, including authored area emitters and voices. Uses your current output device."})]),
					preference_check("spatial_audio_distance", "spatial_audio_distance"),
					preference_check("spatial_audio_walls", "spatial_audio_walls"),
					preference_check("spatial_audio_reverb", "spatial_audio_reverb"),
				]),
				control("column", "enhancements_visual_accessibility", {"name": "Visual accessibility"}, [
					label("Visual accessibility"),
					preference_check("reduced_flash_enabled_toggle", "reduced_flash_enabled"),
					control("row", "", {}, [label("Selection highlight style"),
						choice("hilite_style_select", CHOICES.hilite_style, {
							"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
							"tooltip_text": "Choose the standard soft glow or a wider outline for supported hover and Tab highlights. Set individual colors under Accessibility.",
						})]),
				]),
			]),
		]),
		control("column", "debug", {"name": "Debug"}, [
			label("Debug"),
			control("column","graphics",{"name":"Graphics"},[
				label("Graphics"),
				control("row","fov_row",{},[label("Vertical field of view"),control("label","fov_value",{"custom_minimum_size":Vector2(45,0)}),button("fov_reset","Original")]),
				control("row","",{},[label("Gamma"),control("number","gamma_control",{"min_value":GammaPreference.MINIMUM,"max_value":GammaPreference.MAXIMUM,"step":GammaPreference.STEP,"value":GammaPreference.DEFAULT,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
				check("tile_borders_toggle","Show scenery beyond area edges"),
				label("Applies on next load."),
				check("particles_toggle","Enable particles"),
				preference_check("show_dust_light_bounds_toggle", "show_dust_light_bounds"),
				choice("gore_select",VIOLENCE_LABELS),
				control("column", "graphics_world_loading", {"name": "World loading"}, [
					label("World loading"),
					preference_check("recover_invalid_visuals_toggle", "recover_invalid_visuals"),
				]),
			]),
			control("column","diagnostics",{"name":"Performance"},[
				label("Performance"),
				check("profile_toggle","Detailed frame profiling"),
				label("Profiling has overhead. Timings are saved to the session log.\nCPU spans and asynchronous GPU timings overlap."),
				check("show_blockers_toggle","Show invisible blockers (diagnostic)"),
				button("entity_inspector_button","Entity inspector…"),
				control("rich","performance"),
				control("column", "diagnostics_status", {"name": "Status overlays"}, [
					label("Status overlays"),
					preference_check("show_server_ping_toggle", "show_server_ping"),
					preference_check("show_asset_streaming_toggle", "show_asset_streaming"),
				]),
			]),
			control("column","interface",{"name":"Interface"},[
				label("Interface"),
				check("hide_host_and_single_player_options_toggle","Hide host-only and single-player options"),
				control("row", "", {}, [label("UI scale"), choice("client_ui_scale_select", [], {"size_flags_horizontal": Control.SIZE_EXPAND_FILL, "focus_mode": Control.FOCUS_ALL})]),
				control("check", "native_window_placement_toggle", {"text": "Use native window placement", "tooltip_text": "Arrange supported gameplay windows in slots. Turn this off to use independent saved window positions."}),
				control("check", "manual_minimap_placement_toggle", {"text": "Keep minimap movable", "tooltip_text": "Use the saved position for the area minimap while other gameplay windows use native slots."}),
				control("row", "", {}, [
					control("check", "show_world_while_loading_toggle", {
						"text": "Show world while loading",
						"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
						"tooltip_text": "Shows the area as it loads. Movement and interaction stay blocked until the normal loading checks pass."
					}),
					button("show_world_while_loading_reset", "Reset")
				]),
				check("creature_toggle","Show creature equipment slots"),button("login_profiles_button","Login profiles…"),button("chat_settings_button","Chat settings…"),
				check("dialog_text_shadow_toggle","Dialogue and item count shadows"),
				control("row","",{},[label("Text shadow thickness"),choice("dialog_text_shadow_thickness_select",CHOICES.dialog_text_shadow_thickness,{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL})]),
				check("inventory_click_pickup_toggle","Click to pick up and place inventory items"),
				control("row","",{},[label("Menu background"),choice("inventory_background_select",CHOICES.inventory_background,{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL,"tooltip_text":"Applies to inventory, shops, containers, spell menus, and the character sheet."})]),
				control("row","",{},[label("Menu backdrop opacity (%)"),control("number","inventory_opacity_control",{"min_value":0,"max_value":100,"step":1,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
				control("row","",{},[label("Tooltip delay (ms)"),control("number","tooltip_delay_control",{"min_value":TooltipPreferences.MIN_USEC/1000.0,"max_value":TooltipPreferences.MAX_USEC/1000.0,"step":0.001,"value":TooltipPreferences.DEFAULT_USEC/1000.0,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
				control("row","",{},[label("Highlight double-tap (ms)"),control("number","tooltip_doubletap_control",{"min_value":TooltipPreferences.Highlight.MIN_MS,"max_value":TooltipPreferences.Highlight.MAX_MS,"step":1,"value":TooltipPreferences.Highlight.DEFAULT_MS,"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"tooltip_text":"Double-tap the highlight key to keep highlighting on. Set 0 to disable double-tap."})]),
				check("radial_group_abilities","Always group class abilities"),check("radial_group_spells","Always group spellcasting classes"),
				label("Radial submenu previews"),choice("radial_submenu_mode",CHOICES.radial_submenu_mode),
				label("Radial action text"),choice("radial_text_mode",CHOICES.radial_text_mode),
				check("radial_hide_icons","Hide radial icons"),check("radial_text_in_center","Radial text in center"),check("radial_center_align_text","Center-align radial text"),
				check("radial_screen_center","Open radial at screen center"),check("radial_left_mirror","Left button mirrors right in radial menus"),
			]),
		])])]

static func world_visual_choice(caption: String, id: String, choices: Array) -> Dictionary:
	return control("row", "", {}, [
		control("label", "", {"text": caption, "size_flags_horizontal": Control.SIZE_EXPAND_FILL}),
		choice(id, choices, {"custom_minimum_size": Vector2(106, 0)}),
		control("label", id + "_status", {"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
		control("button", id + "_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
	])

static func world_visual_range(caption: String, id: String, minimum: float, maximum: float, step: float,
		indent: bool = true) -> Dictionary:
	var bounds := {"min_value": minimum, "max_value": maximum, "step": step}
	return control("row", "", {}, [
		control("label", "", {"custom_minimum_size": Vector2(14 if indent else 0, 0)}),
		label(caption),
		control("slider", id + "_slider", bounds.merged({
			"custom_minimum_size": Vector2(140, 0), "size_flags_horizontal": Control.SIZE_EXPAND_FILL})),
		control("number", id, bounds.merged({"custom_minimum_size": Vector2(82, 0)})),
		control("label", id + "_status", {"custom_minimum_size": Vector2(18, 0), "mouse_filter": Control.MOUSE_FILTER_PASS}),
		control("button", id + "_reset", {"text": "Reset", "tooltip_text": "Reset to default"}),
	])

static func preference_check(id: String, field: String) -> Dictionary:
	return help_check(id, CHECKS[field][0], CHECKS[field][1])

static func help_check(id: String, text: String, tooltip: String) -> Dictionary:
	return control("check", id, {"text": text, "tooltip_text": tooltip})
