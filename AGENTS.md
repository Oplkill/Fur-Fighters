# Fur Fighters Godot port

- Pass `--audio-driver Dummy` before `--` whenever launching the game for a test.
- Pass `-- --no-mouse-capture` whenever launching the game for a test, including direct level launches.
- Use the left monitor for windowed checks and run only the focused checks needed for the changed behavior.
- In every change report, explicitly state whether separately distributed game resources changed. Use the selection rules in `scripts/pack_game_resources.py` and account for ignored files that Git status omits. If resources changed, identify the affected files or groups and say whether users need an updated archive.
