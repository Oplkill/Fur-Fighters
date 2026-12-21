@tool
extends RefCounted
## AnimationPlayer keys used by skeletons that retain their source clip numbering.


## Format a native clip index using the spelling preserved in the imported animation library.
static func numbered(index: int) -> StringName:
	return StringName("clip_%02d" % index)
