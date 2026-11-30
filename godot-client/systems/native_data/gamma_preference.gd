extends RefCounted

# Stock graphics.gamma ConfigWindow registration at 0x140825ce9.
const DEFAULT := 2.2
const MINIMUM := 0.0
const MAXIMUM := 10.0
const STEP := 0.1

static func clean(value: Variant) -> float:
	if not (value is float or value is int) or not is_finite(float(value)):
		return DEFAULT
	return roundf(clampf(float(value), MINIMUM, MAXIMUM) / STEP) / (1.0 / STEP)
