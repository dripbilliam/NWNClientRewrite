extends RefCounted
## Client inputs for GrassField. Distances are in squared world units.

const DISABLED := 0
const FAST := 1
const FULL := 2
const DEFAULT_MODE := FULL
const MAX_DENSITY_SCALE := 4.0
const MAX_WIND_SCALE := 4.0
const MIN_FAR_SQUARED := 900.0
const MAX_FAR_SQUARED := 30000.0
const DEFAULT_FAR_SQUARED := MIN_FAR_SQUARED
const NEAR_SQUARED := 225.0
