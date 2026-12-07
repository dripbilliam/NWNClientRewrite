extends "res://systems/native_data/menu_definition.gd"
const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
const TooltipPreferences = preload("res://systems/native_data/tooltip_preferences.gd")
const VIOLENCE_LABELS := ["Low", "Full", "Special"] # Stock TLK 66092, 66194, 66195
enum LootPlacement { DOCKED, FLOATING, INLINE }
# Replacement-only Client Options: contents, not widget construction or actions.
static func definition(combined_backpack_available: bool=false) -> Array:
	var enhancements: Array=[label("Enhancements")]
	if combined_backpack_available:
		enhancements.append(check("combined_backpack_toggle","Show all backpack pages in one window"))
		enhancements.append(control("row","",{},[label("Container and corpse loot"),choice("loot_placement",["Docked","Floating","Inline beside equipment"],{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL})]))
	enhancements.append(check("drawer_context_menu_toggle","Use drawer-style context menus"))
	enhancements.append(control("row","",{},[
		label("Visible quickbar banks"),
		choice("quickbar_banks_select",[["One",1],["Two",2],["Three",3]],{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL})
	]))
	enhancements.append(check("quickbar_side_by_side_toggle","Arrange quickbar banks side by side"))
	enhancements.append(control("row","",{},[
		label("Quickbar key labels"),
		choice("quickbar_labels_select",[["Always show",1],["Occupied slots only",0]],{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL})
	]))
	enhancements.append(control("row","",{},[
		label("Quickbar scale"),
		control("number","quickbar_scale_control",{"min_value":50.0,"max_value":200.0,"step":1.0,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})
	]))
	enhancements.append(check("quickbar_lock_slots_toggle","Lock quickbar slots"))
	enhancements.append(check("quickbar_position_lock_toggle","Lock quickbar position"))
	enhancements.append(control("button","quickbar_position_reset",{"text":"Reset quickbar positions","size_flags_horizontal":Control.SIZE_SHRINK_BEGIN}))
	return [control("column","sections",{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"size_flags_vertical":Control.SIZE_EXPAND_FILL},[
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
			check("radial_screen_center","Open radial at screen center"),check("radial_left_mirror","Left button mirrors right in radial menus")]),
		control("column","enhancements",{"name":"Enhancements"},enhancements)])]
