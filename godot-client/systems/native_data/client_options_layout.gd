extends "res://systems/native_data/menu_definition.gd"
const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
const TooltipPreferences = preload("res://systems/native_data/tooltip_preferences.gd")
const VIOLENCE_LABELS := ["Low", "Full", "Special"] # Stock TLK 66092, 66194, 66195
enum LootPlacement { DOCKED, FLOATING, INLINE }
# Replacement-only Client Options: contents, not widget construction or actions.
static func definition(combined_backpack_available: bool=false) -> Array:
	var enhancements: Array=[]
	if combined_backpack_available:
		enhancements.append(check("combined_backpack_toggle","Show all backpack pages in one window"))
		enhancements.append(control("row","",{},[label("Container and corpse loot"),choice("loot_placement",["Docked","Floating","Inline beside equipment"],{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL})]))
	enhancements.append(check("drawer_context_menu_toggle","Use drawer-style context menus"))
	return [control("tabs","tabs",{"custom_minimum_size":Vector2(550,480)},[
		control("scroll","graphics",{"name":"Graphics","horizontal_scroll_mode":ScrollContainer.SCROLL_MODE_DISABLED},[control("column","",{"size_flags_horizontal":Control.SIZE_EXPAND_FILL},[
			control("row","fov_row",{},[label("Vertical field of view"),control("label","fov_value",{"custom_minimum_size":Vector2(45,0)}),button("fov_reset","Original")]),
			label("Creature shadows"),choice("creature_shadow_select",[["All creatures",2],["Controlled creature",1],["Off",0]]),
			control("row","",{},[label("Gamma (2.2 is neutral)"),control("number","gamma_control",{"min_value":GammaPreference.MINIMUM,"max_value":GammaPreference.MAXIMUM,"step":GammaPreference.STEP,"value":GammaPreference.DEFAULT,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
			label("Match this to the original client's Gamma setting."),
			check("tile_borders_toggle","Show scenery beyond area edges"),
			label("Applies when the next area loads."),
			check("particles_toggle","Enable particles"),
			label("Turns particle simulation and drawing on or off.\nApplies immediately, including effects loaded later.\nModels, lights and gameplay are unchanged."),
			check("particle_shadows_toggle","Particle shadows"),
			check("particle_collision_toggle","Particle collision and bouncing"),
			label("When off, particles pass through scenery."),label("Blood effects"),
			choice("gore_select",VIOLENCE_LABELS),
			check("compact_scenery_toggle","Compact scenery (experimental)"),
			label("Uses fewer scene nodes.\nApplies when the next area loads.")])]),
		control("column","diagnostics",{"name":"Performance"},[
			check("profile_toggle","Detailed frame profiling"),
			label("Profiling has overhead. Timings are saved to the session log.\nCPU spans and asynchronous GPU timings overlap."),
			check("show_blockers_toggle","Show invisible blockers (diagnostic)"),
			control("row","",{},[label("Prediction group lookup cell size"),choice("drive_group_cell_size_select",[
				["Full scan",0],["5 NWN units",5],["10 NWN units",10],["20 NWN units",20],["40 NWN units",40]],
				{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL,"tooltip_text":"Grid size for finding collision candidates during movement prediction. Collision distances stay the same."})]),
			button("entity_inspector_button","Entity inspector…"),
			control("rich","performance",{"custom_minimum_size":Vector2(520,360),"size_flags_vertical":Control.SIZE_EXPAND_FILL})]),
		control("scroll","interface",{"name":"Interface","horizontal_scroll_mode":ScrollContainer.SCROLL_MODE_DISABLED},[control("column","",{},[
			check("creature_toggle","Show creature equipment slots"),button("login_profiles_button","Login profiles…"),button("chat_settings_button","Chat settings…"),
			check("inventory_click_pickup_toggle","Click to pick up and place inventory items"),
			control("row","",{},[label("Inventory background"),choice("inventory_background_select",["Installed artwork","Adjustable","Classic opaque"],{"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"focus_mode":Control.FOCUS_ALL})]),
			control("row","",{},[label("Inventory backdrop opacity (%)"),control("number","inventory_opacity_control",{"min_value":0,"max_value":100,"step":1,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
			control("row","",{},[label("Tooltip delay (ms)"),control("number","tooltip_delay_control",{"min_value":TooltipPreferences.MIN_USEC/1000.0,"max_value":TooltipPreferences.MAX_USEC/1000.0,"step":0.001,"value":TooltipPreferences.DEFAULT_USEC/1000.0,"size_flags_horizontal":Control.SIZE_EXPAND_FILL})]),
			control("row","",{},[label("Highlight double-tap (ms)"),control("number","tooltip_doubletap_control",{"min_value":TooltipPreferences.Highlight.MIN_MS,"max_value":TooltipPreferences.Highlight.MAX_MS,"step":1,"value":TooltipPreferences.Highlight.DEFAULT_MS,"size_flags_horizontal":Control.SIZE_EXPAND_FILL,"tooltip_text":"Double-tap the highlight key to keep highlighting on. Set 0 to disable double-tap."})]),
			check("radial_group_abilities","Always group class abilities"),check("radial_group_spells","Always group spellcasting classes"),
			label("Radial submenu previews"),choice("radial_submenu_mode",["Off","Hovered branch","All branches"]),
			label("Radial action text"),choice("radial_text_mode",["Off","Hovered action","All actions"]),
			check("radial_hide_icons","Hide radial icons"),check("radial_text_in_center","Radial text in center"),check("radial_center_align_text","Center-align radial text"),
			check("radial_screen_center","Open radial at screen center"),check("radial_left_mirror","Left button mirrors right in radial menus")])]),
		control("column","enhancements",{"name":"Enhancements"},enhancements)])]
