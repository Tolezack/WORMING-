extends StaticBody3D
## Collision proxy for one destructible terrain chunk.

var generator: Node3D


func dig(world_position: Vector3, radius: float = 2.6) -> void:
	if is_instance_valid(generator):
		generator.call("dig", world_position, radius)
