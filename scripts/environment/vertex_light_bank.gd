class_name PortVertexLightBank
extends Resource
## One ordered PGMS descriptor table shared by source-numbered D9FC actors.

## Canonical map key used for resource lookup and campaign routing.
@export var level_key: StringName
## Fingerprint of the source data associated with this resource.
@export var source_sha256: String
## Descriptors used by this scene, in authored order.
@export var descriptors: Array[PortVertexLightDescriptor] = []
