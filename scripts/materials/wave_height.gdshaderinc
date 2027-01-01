// Two signed fixed-point heights fit in one Compatibility RGBA8 texel.
float decode_height(vec2 bytes) {
	vec2 digits = round(bytes * 255.0);
	float value = digits.x * 256.0 + digits.y;
	return (value >= 32768.0 ? value - 65536.0 : value) / 32767.0;
}
