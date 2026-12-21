extends RefCounted
## Centralizes permission to capture the gameplay pointer, including the no-capture launch argument.

const NO_CAPTURE_ARGUMENT := "--no-mouse-capture"

static var capture_disabled := NO_CAPTURE_ARGUMENT in OS.get_cmdline_user_args() \
	or NO_CAPTURE_ARGUMENT in OS.get_cmdline_args()


## Return whether the gameplay pointer accepts input.
static func accepts_input(window: Window) -> bool:
	if capture_disabled:
		return window.has_focus()
	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
