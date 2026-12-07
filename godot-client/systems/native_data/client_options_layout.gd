extends "res://systems/native_data/menu_definition.gd"
const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
const TooltipPreferences = preload("res://systems/native_data/tooltip_preferences.gd")
const VIOLENCE_LABELS := ["Low", "Full", "Special"] # Stock TLK 66092, 66194, 66195
enum LootPlacement { DOCKED, FLOATING, INLINE }
# Replacement-only Client Options: contents, not widget construction or actions.
static func definition(combined_backpack_available: bool=false) -> Array:
	var inventory: Array = [
		label("Inventory"),
		help_check("backpack_search_enabled_toggle", "Search all backpack tabs",
			"Adds a search box to your inventory. Type an item name to see match counts on each tab. Press Enter to jump between matches."),
	]
	if combined_backpack_available:
		inventory.append(help_check("combined_backpack_toggle", "Show all backpack pages in one window",
			"Shows all six backpack pages together. Items stay in their original pages and slots."))
		inventory.append(control("row", "", {}, [label("Container and corpse loot"),
			choice("loot_placement", ["Docked", "Floating", "Inline beside equipment"], {
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
				"focus_mode": Control.FOCUS_ALL,
				"tooltip_text": "Choose whether loot opens against the backpack, in a separate window, or beside equipment.",
			})]))
	var spacing_help := "Adds space between quickbar slots before scaling. Set to 0 to use the standard spacing."
	var quickbars: Array = [
		label("Quickbars and compass"),
		control("row", "", {}, [label("Visible quickbar banks"),
			choice("quickbar_banks_select", [["One", 1], ["Two", 2], ["Three", 3]], {
				"size_flags_horizontal": Control.SIZE_EXPAND_FILL,
				"focus_mode": Control.FOCUS_ALL,
				"tooltip_text": "Choose how many of the regular, Shift, and Ctrl quickbar banks to show at once.",
			})]),
		help_check("quickbar_side_by_side_toggle", "Arrange quickbar banks side by side",
			"Place multiple visible banks in a row. Turn this off to stack them vertically."),
		control("row", "", {}, [label("Quickbar key labels"),
			choice("quickbar_labels_select", [["Always show", 1], ["Occupied slots only", 0]], {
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
		help_check("quickbar_lock_slots_toggle", "Lock quickbar slots",
			"Prevents dragging existing shortcuts between quickbar slots."),
		help_check("quickbar_position_lock_toggle", "Lock quickbar position",
			"Prevents moving the quickbar banks by dragging them."),
		help_check("quickbar_hover_bind_enabled_toggle", "Enable quickbar hover-to-bind mode",
			"Adds a Bind keys button. Click it, hover a slot, then press a key or key combination. Backspace clears the binding. Esc exits binding mode."),
		help_check("quickbar_hidden_toggle", "Hide quickbars",
			"Hides the quickbars to free up HUD space. Use Keep hidden quickbar keys active to keep their shortcuts working."),
		help_check("quickbar_hidden_bindings_enabled_toggle", "Keep hidden quickbar keys active",
			"Allows quickbar shortcuts while the bars are hidden. Typing and modal windows still take priority."),
		help_check("quickbar_compass_visible_toggle", "Show a compass",
			"Shows the direction the camera is facing in the lower-right corner, even when the quickbars are hidden."),
		control("button", "quickbar_position_reset", {
			"text": "Reset quickbar positions", "size_flags_horizontal": Control.SIZE_SHRINK_BEGIN,
			"tooltip_text": "Returns the quickbar banks to their default positions.",
		}),
	]
	return [control("column","sections",{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"size_flags_vertical":Control.SIZE_EXPAND_FILL},[
		control("column", "enhancements", {"name": "Enhancements"}, [
			label("Enhancements"),
			control("column", "enhancements_inventory", {"name": "Inventory"}, inventory),
			control("column", "enhancements_quickbars", {"name": "Quickbars and compass"}, quickbars),
			control("column", "enhancements_context", {"name": "Context menus"}, [
				label("Context menus"),
				check("drawer_context_menu_toggle", "Use drawer-style context menus"),
			]),
			control("column", "enhancements_status", {"name": "Status overlays"}, [
				label("Status overlays"),
				help_check("show_server_ping_toggle", "Show server ping",
					"Shows an estimate of your round-trip time to the game server. A dash means a recent estimate is unavailable."),
				help_check("show_asset_streaming_toggle", "Show asset streaming status",
					"Shows queued and active asset work, plus pending tiles or placements while the area loads."),
			]),
		]),
		control("column","graphics",{"name":"Graphics"},[
			label("Graphics"),
			control("row","fov_row",{},[label("Vertical field of view"),control("label","fov_value",{"custom_minimum_size":Vector2(45,0)}),button("fov_reset","Original")]),
			label("Creature shadows"),choice("creature_shadow_select",[["All creatures",2],["Controlled creature",1],["Off",0]]),
			control("row","",{},[label("Gamma"),control("number","gamma_control",{"min_value":GammaPreference.MINIMUM,"max_value":GammaPreference.MAXIMUM,"step":GammaPreference.STEP,"value":GammaPreference.DEFAULT,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
			check("tile_borders_toggle","Show scenery beyond area edges"),
			label("Applies on next load."),
			check("particles_toggle","Enable particles"),
			check("particle_shadows_toggle","Particle shadows"),
			check("particle_collision_toggle","Particle collision and bouncing"),
			choice("gore_select",VIOLENCE_LABELS),
			check("compact_scenery_toggle","Compact scenery (experimental)"),
			label("Uses fewer scene nodes.\nApplies on next load.")]),
		control("column","diagnostics",{"name":"Performance"},[
			label("Performance"),
			check("profile_toggle","Detailed frame profiling"),
			label("Profiling has overhead. Timings are saved to the session log.\nCPU spans and asynchronous GPU timings overlap."),
			check("show_blockers_toggle","Show invisible blockers (diagnostic)"),
			button("entity_inspector_button","Entity inspector…"),
			control("rich","performance")]),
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
			control("row","",{},[label("Text shadow thickness"),choice("dialog_text_shadow_thickness_select",[["Standard",1],["Thick",2],["Extra thick",3]],{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL})]),
			check("inventory_click_pickup_toggle","Click to pick up and place inventory items"),
			control("row","",{},[label("Menu background"),choice("inventory_background_select",["Installed artwork","Adjustable","Classic opaque"],{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL,"tooltip_text":"Applies to inventory, shops, containers, spell menus, and the character sheet."})]),
			control("row","",{},[label("Menu backdrop opacity (%)"),control("number","inventory_opacity_control",{"min_value":0,"max_value":100,"step":1,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
			control("row","",{},[label("Tooltip delay (ms)"),control("number","tooltip_delay_control",{"min_value":TooltipPreferences.MIN_USEC/1000.0,"max_value":TooltipPreferences.MAX_USEC/1000.0,"step":0.001,"value":TooltipPreferences.DEFAULT_USEC/1000.0,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
			control("row","",{},[label("Highlight double-tap (ms)"),control("number","tooltip_doubletap_control",{"min_value":TooltipPreferences.Highlight.MIN_MS,"max_value":TooltipPreferences.Highlight.MAX_MS,"step":1,"value":TooltipPreferences.Highlight.DEFAULT_MS,"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"tooltip_text":"Double-tap the highlight key to keep highlighting on. Set 0 to disable double-tap."})]),
			check("radial_group_abilities","Always group class abilities"),check("radial_group_spells","Always group spellcasting classes"),
			label("Radial submenu previews"),choice("radial_submenu_mode",["Off","Hovered branch","All branches"]),
			label("Radial action text"),choice("radial_text_mode",["Off","Hovered action","All actions"]),
			check("radial_hide_icons","Hide radial icons"),check("radial_text_in_center","Radial text in center"),check("radial_center_align_text","Center-align radial text"),
			check("radial_screen_center","Open radial at screen center"),check("radial_left_mirror","Left button mirrors right in radial menus")])])]

static func help_check(id: String, text: String, tooltip: String) -> Dictionary:
	return control("check", id, {"text": text, "tooltip_text": tooltip})
