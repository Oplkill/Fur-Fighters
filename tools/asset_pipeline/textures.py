"""Additional offline decoders for the prototype's inline textures."""

import struct

from PIL import Image


def decode_embedded_texture(header, payload, base_decoder):
    width, height, kind = struct.unpack_from("<3H", header, 36)
    if kind != 6 or payload.startswith(b"DDS "):
        return base_decoder(header, payload)
    return decode_argb1555_vq(width, height, payload)


def spread_bits(value):
    interleaved = 0
    for bit in range(value.bit_length()):
        interleaved |= ((value >> bit) & 1) << (2 * bit)
    return interleaved


def decode_argb1555_vq(width, height, payload):
    """Read a square, mipmapped PowerVR VQ image of the retained kind-6 layout."""
    if width != height or not 8 <= width <= 1024 or width & (width - 1):
        raise ValueError("VQ texture size must be square and a supported power of two")
    codebook_bytes = 256 * 4 * 2
    blocks = (width // 2) ** 2
    # The 1x1 level occupies one index. Larger levels use one index per 2x2 block.
    start = codebook_bytes + 1 + (blocks - 1) // 3
    end = start + blocks
    aligned = (end + 31) & ~31
    if len(payload) not in {end, aligned} or any(payload[end:]):
        raise ValueError("Invalid VQ mipmap data or padding")

    codebook = [tuple((component << 3) | (component >> 2)
                      for component in ((value >> 10) & 31, (value >> 5) & 31, value & 31))
                + (255 if value & 0x8000 else 0,)
                for value, in struct.iter_unpack("<H", payload[:codebook_bytes])]
    pixels = bytearray(width * height * 4)
    keyed = False
    for block_y in range(height // 2):
        for block_x in range(width // 2):
            index = spread_bits(block_y) | (spread_bits(block_x) << 1)
            color = payload[start + index] * 4
            for x in range(2):
                for y in range(2):
                    rgba = codebook[color + x * 2 + y]
                    destination = ((block_y * 2 + y) * width + (block_x * 2 + x)) * 4
                    pixels[destination:destination + 4] = bytes(rgba)
                    keyed |= rgba[3] == 0
    image = Image.frombytes("RGBA", (width, height), bytes(pixels))
    image.info["native_alpha"] = int(keyed)
    return image
