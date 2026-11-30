extends RefCounted

# Stock Arturo's height field and source-image kernels. The caller owns the
# original shared phase schedule, CRT random sequence, and texture binding.
const Scalar := preload("res://systems/native_data/tile_surface.gd")

static func mix(a: float, b: float, weight: float) -> float:
	return Scalar.f(Scalar.f(Scalar.f(1.0-weight)*a) + Scalar.f(weight*b))

static func seed_field(width: int, height: int) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	if width<=0 or height<=0:return result
	result.resize(width*height)
	for y in height:
		var v := Scalar.f(float(y)/height)
		v = Scalar.f(Scalar.f(v+v)-1.0)
		for x in width:
			var u := Scalar.f(float(x)/width)
			u = Scalar.f(Scalar.f(u+u)-1.0)
			var radius := Scalar.f(sqrt(Scalar.f(Scalar.f(u*u)+Scalar.f(v*v))))
			result[y*width+x] = Scalar.f(Scalar.f(sin(radius))*127.0)
	return result

static func build_next(current: PackedFloat32Array, previous: PackedFloat32Array, width: int, height: int, random: Callable) -> PackedFloat32Array:
	var result := PackedFloat32Array()
	if width<=0 or height<=0 or current.size()!=width*height or previous.size()!=current.size():return result
	var impulse_x := int(random.call())%width
	var impulse_y := int(random.call())%height
	result.resize(current.size())
	for y in height:
		var row := y*width
		var up := ((y+height-1)%height)*width
		var down := ((y+1)%height)*width
		for x in width:
			var around := Scalar.f(current[row+(x+width-1)%width]+0.0)
			around = Scalar.f(around+current[row+(x+1)%width])
			around = Scalar.f(around+current[up+x])
			around = Scalar.f(around+current[down+x])
			var value := Scalar.f(Scalar.f(around*0.5)-previous[row+x])
			if x==impulse_x and y==impulse_y:value=Scalar.f(value+float((int(random.call())&255)-128))
			result[row+x]=Scalar.f(clampf(Scalar.f(value+127.0),0.0,255.0)-127.0)
	return result

static func interpolate(field: PackedFloat32Array, width: int, height: int, x: float, y: float) -> float:
	var left := int(Scalar.f(x-0.5))
	var top := int(Scalar.f(y-0.5))
	var right := (left+1)%width
	var lower := ((top+1)%height)*width
	var horizontal := Scalar.f(x-float(left))
	var vertical := Scalar.f(y-float(top))
	return mix(mix(field[top*width+left],field[top*width+right],horizontal),mix(field[lower+left],field[lower+right],horizontal),vertical)

static func render_band(current: PackedFloat32Array, previous: PackedFloat32Array, grid: Vector2i, size: Vector2i, weight: float, phase: int, scratch: PackedByteArray) -> PackedByteArray:
	if grid.x<=0 or grid.y<=0 or size.x<=0 or size.y<=0 or current.size()!=grid.x*grid.y or previous.size()!=current.size() or scratch.size()!=size.x*size.y or phase not in [0,1]:
		return scratch
	var first := (size.y/2)*phase
	var stop := size.y if phase==1 else size.y/2
	var step_x := Scalar.f(float(grid.x)/size.x)
	var step_y := Scalar.f(float(grid.y)/size.y)
	var v := Scalar.f(float(first)*step_y)
	for y in range(first,stop):
		var u := 0.0
		for x in size.x:
			var a := interpolate(previous,grid.x,grid.y,u,v)
			var b := interpolate(current,grid.x,grid.y,u,v)
			scratch[y*size.x+x] = int(Scalar.f(mix(a,b,weight)+127.0))&255
			u=Scalar.f(u+step_x)
		v=Scalar.f(v+step_y)
	return scratch

static func distortion_offsets(amplitude: float, angular: bool) -> Array[Vector2i]:
	var offsets: Array[Vector2i] = []
	for sample in 256:
		if angular:
			var argument := Scalar.f(float(sample)*Scalar.f(0.024543693))
			var entry := int(Scalar.f(Scalar.f(argument/Scalar.f(0.19634955))+0.5))&31
			var angle := TAU*float(entry)/32.0
			var sine := Scalar.f(sin(angle)) if (entry&15)!=0 else 0.0
			var cosine := Scalar.f(cos(angle)) if (entry&15)!=8 else 0.0
			offsets.append(Vector2i(int(Scalar.f(Scalar.f(sine*amplitude)-0.5)),int(Scalar.f(Scalar.f(cosine*amplitude)-0.5))))
		else:
			var offset := int(Scalar.f(Scalar.f(Scalar.f((sample-127)*0.0078125)*amplitude)-0.5))
			offsets.append(Vector2i(offset,offset))
	return offsets

static func distort(source: PackedByteArray, field: PackedByteArray, size: Vector2i, channels: int, offsets: Array[Vector2i]) -> PackedByteArray:
	var result := PackedByteArray()
	if channels<=0 or size.x<=0 or size.y<=0 or field.size()!=size.x*size.y or source.size()!=field.size()*channels or offsets.size()!=256:return result
	result.resize(source.size())
	for y in size.y:
		for x in size.x:
			var index := y*size.x+x
			var offset := offsets[field[index]]
			# The original bitwise wrap is significant for non-power-of-two
			# dimensions as well as for the ordinary authored image sizes.
			var sample := (((y+offset.y)&(size.y-1))*size.x+((x+offset.x)&(size.x-1)))*channels
			for channel in channels:result[index*channels+channel]=source[sample+channel]
	return result

static func channel_value(values: PackedFloat32Array, lane: int, fallback: float) -> float:
	return values[lane] if lane<values.size() else fallback

static func height_to_channels(field: PackedByteArray, bytes_per_pixel: int, scales: PackedFloat32Array, translations: PackedFloat32Array) -> PackedByteArray:
	var result := PackedByteArray()
	if bytes_per_pixel<=0 or bytes_per_pixel>4:return result
	result.resize(field.size()*bytes_per_pixel)
	for index in field.size():
		var sample := int(field[index])
		for channel in bytes_per_pixel:
			if bytes_per_pixel==4:
				var scale := channel_value(scales,channel,1.0)
				var translation := channel_value(translations,channel,0.0)
				var value := int(Scalar.f(sample*scale)) if scale>0.0 else 0
				if translation>0.0:value += int(Scalar.f(translation*255.0))
				result[index*4+channel]=value&255
			else:
				var low_scale := channel_value(scales,channel*2,1.0)
				var high_scale := channel_value(scales,channel*2+1,1.0)
				var low_translation := channel_value(translations,channel*2,0.0)
				var high_translation := channel_value(translations,channel*2+1,0.0)
				var bits := int(Scalar.f((sample>>4)*low_scale))&15 if low_scale>0.0 else 0
				if low_translation>0.0:bits=(int(Scalar.f(low_translation*15.0))+bits)&15
				var value := bits
				if high_scale>0.0:
					bits=(int(Scalar.f((sample>>4)*high_scale))<<4)&255
					value=bits
				if high_translation>0.0:value=((int(Scalar.f(high_translation*15.0))<<4)+bits)&240
				result[index*bytes_per_pixel+channel]=value
	return result
