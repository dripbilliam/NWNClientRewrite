extends RefCounted
## Compare the full captured frames, outside timing windows. Use the union
## of nonblack pixels so an omitted object cannot improve the result.
const VIEWS := ["", ".t_door01", ".opening", ".opened", ".gi_armor01", ".gui_walkto"]

static func _stem(path: String) -> String:
	if path.is_relative_path():
		path = "res://".path_join(path)
	return ProjectSettings.globalize_path(path).simplify_path().get_basename().to_lower()

static func separate_captures(reference: String, custom: String) -> bool:
	if not reference.ends_with(".png") or not custom.ends_with(".png"):
		return false
	# Also protect sibling images and the filtered sample from overwritten
	# inputs, including when only one name is relative to the client root.
	var source := _stem(reference)
	var target := _stem(custom)
	var outputs := VIEWS + [".sampling"]
	for view in outputs:
		for other in outputs:
			if source + view == target + other:
				return false
	return true

static func compare(reference: String, custom: String) -> String:
	for view in VIEWS:
		var expected := Image.load_from_file(reference.get_basename() + view + ".png")
		var actual := Image.load_from_file(custom.get_basename() + view + ".png")
		if expected == null or actual == null or expected.is_empty() or expected.get_size() != actual.get_size():
			return "Missing or mismatched images for " + view
		expected.convert(Image.FORMAT_RGB8)
		actual.convert(Image.FORMAT_RGB8)
		var a := expected.get_data()
		var b := actual.get_data()
		var pixels := 0
		var total := 0
		var outliers := 0
		var peak := 0
		for i in range(0, a.size(), 3):
			if (a[i] | a[i+1] | a[i+2] | b[i] | b[i+1] | b[i+2]) == 0:
				continue
			var r := absi(int(a[i]) - int(b[i]))
			var g := absi(int(a[i+1]) - int(b[i+1]))
			var blue := absi(int(a[i+2]) - int(b[i+2]))
			var worst := maxi(r, maxi(g, blue))
			total += r + g + blue
			peak = maxi(peak, worst)
			outliers += int(worst > 3)
			pixels += 1
		var label: String = "area" if view.is_empty() else view.substr(1)
		if pixels == 0:
			return "Both images are blank for " + label
		var mean := total / (3.0 * pixels)
		print("Surface comparison • %s • %d pixels • mean %.4f • peak %d • over 3 %d" % [
			label, pixels, mean, peak, outliers])
		# Allow a small number of silhouette and coplanar depth differences.
		if mean > 0.5 or outliers > 0.002 * pixels:
			return "Surface image differs from the supplied reference for " + label
	return ""
