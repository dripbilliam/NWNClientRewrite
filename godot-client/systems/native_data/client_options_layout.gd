extends RefCounted
const GammaPreference = preload("res://systems/native_data/gamma_preference.gd")
const TooltipPreferences = preload("res://systems/native_data/tooltip_preferences.gd")
const VIOLENCE_LABELS := ["Low", "Full", "Special"] # Stock TLK 66092, 66194, 66195
# Source captions shared with the local Game Options editor.
const CHOICES := {
	"atmosphere_torch_dust_density": [["Off", 0], ["Low", 1], ["Medium", 2], ["High", 3]],
	"spatial_audio_mode": ["Original", "Headphones", "Speakers"],
	"radial_submenu_mode": ["Off","Hovered branch","All branches"],
	"radial_text_mode": ["Off","Hovered action","All actions"],
}
const CHECKS := {
	"quickbar_hover_bind_enabled": ["Shift-right-click to bind quickbar keys",
		"Start CX binding mode by Shift-right-clicking a slot or right-clicking the grip."],
	"quickbar_hidden_bindings_enabled": ["Keep hidden quickbar keys active",
		"Allows quickbar shortcuts while the bars are hidden. Typing and modal windows still take priority."],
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
}
