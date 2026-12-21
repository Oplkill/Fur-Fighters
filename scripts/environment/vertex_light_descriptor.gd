class_name PortVertexLightDescriptor
extends Resource
## Loaded source words and ordered (section, strip, corner, payload) groups.

## Initial byte used by the vertex light descriptor.
@export var initial_byte := 0
## Auxiliary byte used by the vertex light descriptor.
@export var auxiliary_byte := 0
## Source word used by the vertex light descriptor.
@export var source_word := 0
## Corner entries used by the vertex light descriptor.
@export var corner_entries: PackedInt32Array
