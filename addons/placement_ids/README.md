# Campaign Placement IDs

Campaign Placement IDs is a Godot 4 editor add-on that assigns stable IDs to campaign placements. Script commands and triggers use these IDs to refer to objects independently of their node names.

## Enable the add-on

The project enables the add-on by default. To enable it manually, open **Project → Project Settings → Plugins** and enable **Campaign Placement IDs**.

## Add or duplicate a placement

1. Open a campaign level scene. The scene root must have a direct child named `Placements`.
2. Add a node with the `PortPlacement` script directly under `Placements`, or duplicate an existing placement in the Scene dock. The node must be owned by the edited scene.
3. Select the placement and check **Source Id** in the Inspector. If the field was empty or another placement already used the value, the add-on assigns a new ID such as `local_4f3c19a7b6028e1d`.
4. To reference the placement from a script command, copy its **Source Id** into the command's **Target Id**. After duplicating a placement, use the copy's new ID for commands intended for that copy.
5. Save the scene to persist the assigned ID. The add-on marks the scene as modified when it assigns one.

## How IDs are checked

The add-on checks newly added placement nodes against their siblings in the same `Placements` container. A unique ID stays the same when the node is renamed or moved, and imported IDs such as `apos_0042` are preserved while they are unique. Opening a level selects the container to watch. Checks run when a node is added.

The add-on runs in the Godot editor. The game reads the IDs saved in the scene when it loads the level.
