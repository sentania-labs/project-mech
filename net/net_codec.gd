class_name NetCodec
extends RefCounted
## The LAN wire encoding: a small tagged binary format for the few value
## kinds the packets use. Written here rather than var_to_bytes so a hostile
## or broken packet is read with every length checked before it is used: it
## can never make the engine's decoder log errors, build an object, or
## allocate more than the packet's own size suggests.
##
##   0 null, 1 false, 2 true, 3 int (8 bytes), 4 float (8 bytes),
##   5 text (u16 length, printable ASCII only), 6 array (u16 count, values),
##   7 dictionary (u16 count, text key + value pairs),
##   8 number list (u32 count, 8-byte floats) -> PackedFloat64Array
## All little-endian. Nesting is at most MAX_DEPTH deep and a packet holds at
## most MAX_VALUES values in all.

const MAX_DEPTH := 4
const MAX_VALUES := 20000
const MAX_TEXT := 256

enum { T_NULL, T_FALSE, T_TRUE, T_INT, T_FLOAT, T_TEXT, T_ARRAY, T_DICT, T_FLOATS }


static func encode(v: Variant) -> PackedByteArray:
	var b := StreamPeerBuffer.new()
	b.big_endian = false
	_put(b, v, 0)
	return b.data_array


static func _put(b: StreamPeerBuffer, v: Variant, depth: int) -> void:
	if depth > MAX_DEPTH:
		push_error("NetCodec: nested too deep")
		b.put_u8(T_NULL)
		return
	match typeof(v):
		TYPE_NIL:
			b.put_u8(T_NULL)
		TYPE_BOOL:
			b.put_u8(T_TRUE if v else T_FALSE)
		TYPE_INT:
			b.put_u8(T_INT)
			b.put_64(v)
		TYPE_FLOAT:
			b.put_u8(T_FLOAT)
			b.put_double(v)
		TYPE_STRING, TYPE_STRING_NAME:
			var bytes := String(v).to_ascii_buffer()
			b.put_u8(T_TEXT)
			b.put_u16(mini(bytes.size(), MAX_TEXT))
			b.put_data(bytes.slice(0, MAX_TEXT))
		TYPE_ARRAY:
			b.put_u8(T_ARRAY)
			b.put_u16((v as Array).size())
			for x in v:
				_put(b, x, depth + 1)
		TYPE_DICTIONARY:
			b.put_u8(T_DICT)
			b.put_u16((v as Dictionary).size())
			for k in v:
				_put(b, String(k), depth + 1)
				_put(b, v[k], depth + 1)
		TYPE_PACKED_FLOAT64_ARRAY:
			var a: PackedFloat64Array = v
			b.put_u8(T_FLOATS)
			b.put_u32(a.size())
			b.put_data(a.to_byte_array())
		_:
			push_error("NetCodec: cannot send a %s" % type_string(typeof(v)))
			b.put_u8(T_NULL)


## [true, value] or [false, null] if `bytes` is not one well-formed value
## (truncated, trailing bytes, unknown tag, too deep, too many values, bad
## text). Never logs an engine error.
static func decode(bytes: PackedByteArray) -> Array:
	var b := StreamPeerBuffer.new()
	b.big_endian = false
	b.data_array = bytes
	var budget := [MAX_VALUES]
	var r := _read(b, 0, budget)
	if not r[0] or b.get_available_bytes() != 0:
		return [false, null]
	return r


static func _read(b: StreamPeerBuffer, depth: int, budget: Array) -> Array:
	budget[0] -= 1
	if budget[0] < 0 or depth > MAX_DEPTH or b.get_available_bytes() < 1:
		return [false, null]
	var tag := b.get_u8()
	match tag:
		T_NULL:
			return [true, null]
		T_FALSE:
			return [true, false]
		T_TRUE:
			return [true, true]
		T_INT:
			if b.get_available_bytes() < 8:
				return [false, null]
			return [true, b.get_64()]
		T_FLOAT:
			if b.get_available_bytes() < 8:
				return [false, null]
			return [true, b.get_double()]
		T_TEXT:
			return _get_text(b)
		T_ARRAY:
			if b.get_available_bytes() < 2:
				return [false, null]
			var n := b.get_u16()
			# Every value takes at least one byte.
			if n > b.get_available_bytes() or n > budget[0]:
				return [false, null]
			var out: Array = []
			for i in n:
				var r := _read(b, depth + 1, budget)
				if not r[0]:
					return [false, null]
				out.append(r[1])
			return [true, out]
		T_DICT:
			if b.get_available_bytes() < 2:
				return [false, null]
			var n := b.get_u16()
			if n * 2 > b.get_available_bytes() or n * 2 > budget[0]:
				return [false, null]
			var out := {}
			for i in n:
				budget[0] -= 1
				if b.get_available_bytes() < 1 or b.get_u8() != T_TEXT:
					return [false, null]
				var k := _get_text(b)
				if not k[0] or out.has(k[1]):
					return [false, null]
				var r := _read(b, depth + 1, budget)
				if not r[0]:
					return [false, null]
				out[k[1]] = r[1]
			return [true, out]
		T_FLOATS:
			if b.get_available_bytes() < 4:
				return [false, null]
			var n := b.get_u32()
			if n > b.get_available_bytes() / 8 or n > budget[0]:
				return [false, null]
			budget[0] -= n
			var got: Array = b.get_data(n * 8)
			return [true, (got[1] as PackedByteArray).to_float64_array()]
	return [false, null]


static func _get_text(b: StreamPeerBuffer) -> Array:
	if b.get_available_bytes() < 2:
		return [false, null]
	var n := b.get_u16()
	if n > MAX_TEXT or n > b.get_available_bytes():
		return [false, null]
	if n == 0:
		return [true, ""]
	var got: Array = b.get_data(n)
	var bytes: PackedByteArray = got[1]
	for c in bytes:
		if c < 32 or c > 126:
			return [false, null]
	return [true, bytes.get_string_from_ascii()]
