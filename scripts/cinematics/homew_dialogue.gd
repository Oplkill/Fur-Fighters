extends RefCounted
## Source FPP byte offsets and speaker banks drive subtitle and sample timing.

const ROOT := "res://generated/"
const CATALOG_ROOT := "res://localization/imported/"
const MEDIA := "res://scenes/cinematics/homew_cs_media.json"
const FIRST_BANK := "dialog1"
const BUS := &"Cinematic"
const ACTIVE_CAPTIONS := &"prototype_active_dialogue"
const FAST_RATE := 3
const CP1252 := [
	0x20ac, 0xfffd, 0x201a, 0x0192, 0x201e, 0x2026, 0x2020, 0x2021,
	0x02c6, 0x2030, 0x0160, 0x2039, 0x0152, 0xfffd, 0x017d, 0xfffd,
	0xfffd, 0x2018, 0x2019, 0x201c, 0x201d, 0x2022, 0x2013, 0x2014,
	0x02dc, 0x2122, 0x0161, 0x203a, 0x0153, 0xfffd, 0x017e, 0x0178,
]

static var fast_playback_enabled := false
static var _last_started := 0

var fault := ""
var level_key := "homew_cs"
var media_path := MEDIA
var active := false
var extra_skip_action: StringName
var _dialogues: Dictionary
var _variant_groups: Dictionary = {}
var _line_cursors: Dictionary[String, int] = {}
var _initial_speaker := -1
var _bank_names: Dictionary
var _configured_voice_banks: Dictionary = {FIRST_BANK: true}
var _banks: Dictionary
var _font: PackedByteArray
var _lengths: PackedByteArray
var _random := 1
var _subtitle: Label
var _output: AudioStreamPlayer
var _voices: Array[AudioStreamPlayer] = []
var _streams: Dictionary = {}
var _events: Array[Vector3i] = []
var _pages: Array[String] = []
var _cursor := 0
var _page := 0
var _sample_age := 0
var _duration := 0
var _deadline := 0
var _page_wait := 0
var _age := 0
var _close := 0
var _staged_bank := -1
var _active_bank := -1
var _loaded_bank := -1
var _speaker_hold := 0
var _speaker_hold_limit := 0
var _interactive := false
var _confirm_down := false
var _confirm_armed := false
var _extended_timing := false
var _started_at := 0
var _skip_requested := false
var _voice_rate := 1.0
var _locale_context := ""
var _catalog_locale := ""
var _required_lines := PackedInt32Array()
var _allow_variants := false
const SPEAKING_FAMILIES := [0, 7, 7, 0, 0, 0, 0, 0, 0, 4, 6, 1, 1, 1, 1, 1, 1, 1, 3, 2, 6, 1, 1, 1, 1, 1, 1, 6, 1, 1, 1]


## The newest line in this session owns confirmation when multiple captions overlap.
static func active_for(host: Node) -> RefCounted:
	if not host.is_inside_tree():
		return null
	var latest: RefCounted
	for caption in host.get_tree().get_nodes_in_group(ACTIVE_CAPTIONS):
		if not host.is_ancestor_of(caption):
			continue
		var owner := caption.get_meta(ACTIVE_CAPTIONS, null) as WeakRef
		var dialogue := owner.get_ref() as RefCounted if owner != null else null
		if dialogue != null and dialogue.active and (latest == null or dialogue._started_at > latest._started_at):
			latest = dialogue
	return latest


## Read the object from the requested path. Return an empty record when the data is unavailable.
static func read_object(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return data if data is Dictionary else {}


## Connect the dialogue player to the supplied locale, the supplied subtitle, and the supplied
## output. Return false when its required bindings cannot be resolved.
func configure(locale: String, subtitle: Label, output: AudioStreamPlayer, selected_level := "homew_cs",
		source_media := "", required_lines := PackedInt32Array(), extended_timing := false,
		allow_variants := false) -> bool:
	_subtitle = subtitle
	_subtitle.auto_translate_mode = Node.AUTO_TRANSLATE_MODE_DISABLED
	_output = output
	level_key = selected_level
	_extended_timing = extended_timing or level_key == "homew_bs"
	_initial_speaker = 1 if allow_variants or level_key == "homew_bs" else -1
	media_path = source_media if not source_media.is_empty() else "res://scenes/cinematics/%s_media.json" % level_key
	var config := read_object(media_path)
	_speaker_hold_limit = int(config.get("speaker_hold_ticks", 0))
	_font = str(config.get("font", "")).hex_decode()
	_lengths = str(config.get("control_lengths", "")).hex_decode()
	if _font.size() != 780 or _lengths.size() != 32:
		fault = "HomeW_CS source font or control-width table is missing."
		return false
	_banks = read_object(ROOT + "audio/manifest.json").get("banks", {})
	_bank_names = read_object(CATALOG_ROOT + "manifest.json").get("speaker_banks", {})
	if _bank_names.get("0") == "current":
		_bank_names["0"] = level_key
	_bank_names["-2"] = FIRST_BANK
	_bank_names["1"] = FIRST_BANK
	_allow_variants = allow_variants
	_required_lines = required_lines
	_locale_context = TranslationServer.get_locale()
	return _load_locale(locale)


## Select a catalog per dialogue ID, preferring the regional locale, then its language, then English.
func _load_locale(locale: String) -> bool:
	fault = ""
	_dialogues.clear()
	_variant_groups.clear()
	_configured_voice_banks = {FIRST_BANK: true}
	var language := TranslationServer.standardize_locale(locale)
	_catalog_locale = language
	var base := language.get_slice("_", 0)
	var candidates: Array[String] = [language]
	if base != language:
		candidates.append(base)
	if not "en" in candidates:
		candidates.append("en")
	var groups := {}
	for candidate in candidates:
		var path := CATALOG_ROOT + "dialogues/%s.%s.json" % [level_key, candidate]
		for group: Dictionary in read_object(path).get("groups", []):
			var identifier := int(group["id"])
			if not groups.has(identifier) and not group.get("variants", []).is_empty():
				groups[identifier] = group
	if groups.is_empty():
		fault = "Missing %s FPP locale and English fallback." % level_key
		return false
	for group: Dictionary in groups.values():
		if not _required_lines.is_empty() and int(group["id"]) not in _required_lines:
			continue
		var variants: Array = group["variants"]
		if not _allow_variants and (variants.size() != 1 or variants[0]["lines"].size() != 1):
			fault = "Unsupported HomeW_CS FPP variant for %s." % group["id"]
			return false
		if _allow_variants:
			_variant_groups[int(group["id"])] = variants
		else:
			_dialogues[int(group["id"])] = variants[0]["lines"][0]
		for variant: Dictionary in variants:
			for line: Dictionary in variant["lines"]:
				if not _require_speakers(line):
					return false
	for id in _required_lines:
		if not has_dialogue(id):
			fault = "Missing %s FPP dialogue %d." % [level_key, id]
			return false
	for bank: String in _configured_voice_banks:
		for i in range(19):
			if not _sample_exists(sample(bank, i)):
				fault = "Missing HomeW_CS voice sample %s:%d." % [bank, i]
				return false
	var level_samples: Array = _banks.get(level_key, {}).get("samples", [])
	if level_samples.is_empty():
		fault = "Missing HomeW_CS level SRF bank."
		return false
	for record: Dictionary in level_samples:
		if not _sample_exists(record):
			fault = "Missing HomeW_CS effect sample " + str(record.get("path", ""))
			return false
	return true


## Return whether the dialogue player has a dialogue.
func has_dialogue(identifier: int) -> bool:
	return _dialogues.has(identifier) or _variant_groups.has(identifier)


## Test the require speakers condition for the supplied state.
func _require_speakers(line: Dictionary) -> bool:
	for control: Dictionary in line["controls"]:
		if int(control["opcode"]) != 10:
			continue
		var speaker := int(control["arguments"][0]) - 1
		if not _bank_names.has(str(speaker)) or not _banks.has(_bank_names[str(speaker)]):
			fault = "Missing %s FPP voice bank %d." % [level_key, speaker]
			return false
		_configured_voice_banks[_bank_names[str(speaker)]] = true
	return true


## Start the dialogue player.
func start(identifier: int, timeout: int, character := 0) -> void:
	var current := TranslationServer.get_locale()
	if current != _locale_context:
		if not _load_locale(current):
			return
		_locale_context = current
	if not has_dialogue(identifier) or timeout < 0 or (timeout != 1 and not _extended_timing):
		fault = "Unsupported HomeW_CS dialogue %d (timeout %d)." % [identifier, timeout]
		return
	var line := _choose_line(identifier, character)
	if line.is_empty():
		return
	_interactive = timeout == 0
	_confirm_down = false
	_confirm_armed = false
	_skip_requested = false
	_events.clear()
	_pages.assign([""])
	_cursor = 0
	_page = 0
	_page_wait = 45
	_age = 0
	_deadline = maxi(1, timeout)
	_close = 0
	_duration = 0
	_sample_age = 0
	_active_bank = -1
	_staged_bank = -2
	var raw: PackedByteArray = str(line["source_bytes"]).hex_decode()
	var text := _localized_text(line, raw)
	_wrap_words(raw)
	_preprocess(raw)
	if not text.is_empty():
		_replace_page_text(text)
	active = true
	_last_started += 1
	_started_at = _last_started
	_subtitle.set_meta(ACTIVE_CAPTIONS, weakref(self))
	_subtitle.add_to_group(ACTIVE_CAPTIONS)
	_show_page()


## Read a project PO override first, then an optional edit to the imported UTF-8 text.
func _localized_text(line: Dictionary, raw: PackedByteArray) -> String:
	var key := str(line.get("translation_key", ""))
	var text := str(line.get("text", ""))
	if not key.is_empty():
		var catalog := TranslationServer.get_translation_object(_catalog_locale)
		if catalog != null and catalog.locale.get_slice("_", 0) == _catalog_locale.get_slice("_", 0):
			var translated := str(catalog.get_message(StringName(key)))
			if translated != key and not translated.is_empty():
				text = translated
	if text.is_empty():
		return ""
	var source := ""
	var offset := 0
	while offset < raw.size():
		var code := raw[offset]
		if code >= 32:
			source += _decode_character(code)
		offset += maxi(1, _lengths[code]) if code < 32 else 1
	return text if text != source else ""


## Keep native voice and page timing. Fit replacement text into the same pages.
func _replace_page_text(text: String) -> void:
	var authored := text.split("\n\n")
	if authored.size() == _pages.size():
		_pages.assign(authored)
		return
	var words := text.split(" ", false)
	if words.is_empty():
		return
	var weights := PackedInt32Array()
	var total := 0
	for page in _pages:
		total += maxi(1, page.length())
		weights.append(total)
	var first := 0
	for index in _pages.size():
		var last := roundi(float(weights[index]) * words.size() / total)
		_pages[index] = " ".join(words.slice(first, last))
		first = last


## Decode one source glyph without changing the native control stream.
func _decode_character(code: int) -> String:
	return String.chr(CP1252[code - 128] if code >= 128 and code < 160 else code)


## Choose line.
func _choose_line(identifier: int, character: int) -> Dictionary:
	if not _variant_groups.has(identifier):
		return _dialogues.get(identifier, {})
	var key := "%d.%d" % [identifier, character]
	for variant: Dictionary in _variant_groups[identifier]:
		var lines: Array = variant["lines"]
		if int(variant["category"]) not in [0, character + 1] or lines.is_empty():
			continue
		var current := clampi(_line_cursors.get(key, 0), 0, lines.size() - 1)
		_line_cursors[key] = current + 1 if current + 1 < lines.size() else int(variant["reset"])
		return lines[current]
	return {}


## Return whether the dialogue player accepts skip.
func accepts_skip(event: InputEvent) -> bool:
	return event.is_action_pressed(&"ui_accept") \
		or (not extra_skip_action.is_empty() and event.is_action_pressed(extra_skip_action))


## Advance in step() so the owner releases its existing waiters after the final page.
func request_skip() -> void:
	if active:
		_skip_requested = true


## Preserve recorded attract-mode control for interactive source pages.
func confirm(down: bool) -> void:
	if active and _interactive and _close == 0:
		if down and not _confirm_down and _page_released():
			_confirm_armed = true
		elif not down and _confirm_down and _confirm_armed:
			_confirm_armed = false
			if _page + 1 < _pages.size():
				_next_page()
			else:
				_close = 2
	_confirm_down = down


## Perform the wrap words step for the dialogue player.
func _wrap_words(raw: PackedByteArray) -> void:
	var offset := 0
	var width := 0
	var last_space := -1
	while offset < raw.size():
		var code := raw[offset]
		if code < 32:
			if code == 6 or code == 13:
				width = 0
			offset += maxi(1, _lengths[code])
			continue
		if code == 32:
			last_space = offset
		width += _font[256 + _font[code]]
		if width > 505 and last_space >= 0:
			raw[last_space] = 6
			width = 0
			offset = last_space
			last_space = -1
		offset += 1


## Update deadline and page wait.
func _preprocess(raw: PackedByteArray) -> void:
	var offset := 0
	var lines := 0
	var page := 0
	var word_size := 0
	var word_page := 0
	var speaker := _initial_speaker
	var committed := 0
	var height := floori(_font.decode_s16(768) * 7.0 / 8.0)
	var max_lines := maxi(1, floori(70.0 / maxi(1, height)))
	var page_data: Array[PackedByteArray] = [PackedByteArray()]
	while offset <= raw.size():
		var code := raw[offset] if offset < raw.size() else 0
		var punctuation := code == 0 or code in [44, 46, 59, 63, 33]
		if code < 33 or punctuation:
			if word_size > 0:
				var category := 0 if word_size <= 4 else (1 if word_size <= 6 else 2)
				_events.append(Vector3i(category * 6 + _next_random() % 6, speaker, word_page))
				word_size = 0
			if punctuation:
				_events.append(Vector3i(18, speaker, page))
				for i in range(committed, _events.size() - 1):
					if _events[i].x >= 0 and _events[i].x < 18:
						committed = _events.size()
						break
		match code:
			0:
				break
			10:
				if offset + 1 >= raw.size():
					fault = "Truncated HomeW_CS speaker control."
					return
				speaker = int(raw[offset + 1]) - 1
				_events.append(Vector3i(-1, speaker, word_page))
			14, 15:
				if _extended_timing and offset + 2 < raw.size():
					var time := (raw[offset + 1] & 127) + (raw[offset + 2] & 127) * 128
					if code == 14:
						_deadline = time
					else:
						_page_wait = time
			6, 13:
				lines += 1
				if code == 13 or lines == max_lines:
					lines = 0
					page += 1
					page_data.append(PackedByteArray())
				else:
					page_data[page].append(10)
			_:
				if code >= 32:
					page_data[page].append(code)
					if code != 32 and not punctuation:
						if word_size == 0:
							word_page = page
						word_size += 1
		offset += maxi(1, _lengths[code]) if code < 32 else 1
	_events.resize(committed)
	_pages.clear()
	for data in page_data:
		var decoded := ""
		for code in data:
			decoded += _decode_character(code)
		_pages.append(decoded)


## Advance the dialogue player through one update.
func step() -> void:
	if _skip_requested:
		_skip_page()
		return
	# Non-blocking speech can run faster without accelerating movement or
	# multiplying the rate of a cinematic timeline already running at 3x.
	var steps := FAST_RATE if active and fast_playback_enabled and Engine.time_scale < FAST_RATE else 1
	if _voice_rate != float(steps):
		_voice_rate = float(steps)
		for voice in _voices:
			voice.pitch_scale = _voice_rate
	for tick in steps:
		_step()
		if not active:
			break


## Advance the dialogue player through one update.
func _step() -> void:
	_next_random()
	_retire_voices()
	if not active:
		return
	_age += 1
	if _close > 0:
		_close -= 1
		if _close == 0:
			active = false
			_hide_subtitle()
	if _page + 1 < _pages.size() and _page_wait > 0:
		_page_wait -= 1
	if _active_bank == -1 and _staged_bank != -1 and _voices.is_empty():
		_active_bank = _staged_bank
		_loaded_bank = _active_bank
		_staged_bank = -1
	_update_queue()
	if not _interactive and _page + 1 < _pages.size() and _page_wait == 0 and _page_released():
		_next_page()
	if active and not _interactive and _deadline < _age and _close == 0:
		if _cursor == _events.size() and _page + 1 == _pages.size():
			_close = 2
		else:
			_duration = 0
			_deadline = _age + 40
	_update_queue()
	if _duration > 0:
		if _sample_age >= _duration - 1 and _sample_age != 0:
			_duration = 0
		else:
			_sample_age += 1


## Return the speaking family from the current state.
func speaking_family() -> int:
	if not active:
		return 7
	if _duration > 0:
		_speaker_hold = _speaker_hold_limit
	elif _speaker_hold > 0:
		_speaker_hold -= 1
	else:
		return 7
	return SPEAKING_FAMILIES[_loaded_bank] if _loaded_bank >= 0 and _loaded_bank < SPEAKING_FAMILIES.size() else 7


## Cancel the dialogue player.
func cancel() -> void:
	active = false
	_skip_requested = false
	_hide_subtitle()
	_stop_voices()


## Update skip requested, cursor, and active bank.
func _skip_page() -> void:
	_skip_requested = false
	if _page + 1 >= _pages.size():
		cancel()
		return
	_stop_voices()
	while not _page_released():
		var event := _events[_cursor]
		_cursor += 1
		if event.x < 0:
			# Speaker controls can occur within the skipped speech samples.
			_active_bank = -1
			_staged_bank = event.y
	_duration = 0
	_sample_age = 0
	_next_page()


## Update page and page wait.
func _next_page() -> void:
	_page += 1
	_page_wait = 45
	_show_page()


## Stop the voices. Release owned nodes.
func _stop_voices() -> void:
	for voice in _voices:
		voice.stop()
		voice.queue_free()
	_voices.clear()


## Hide the subtitle. Update visibility.
func _hide_subtitle() -> void:
	if not is_instance_valid(_subtitle):
		return
	_subtitle.hide()
	if _subtitle.is_in_group(ACTIVE_CAPTIONS):
		_subtitle.remove_from_group(ACTIVE_CAPTIONS)
		_subtitle.remove_meta(ACTIVE_CAPTIONS)


## Read a value from the indicated position in the sampled data.
func sample(bank: String, index: int) -> Dictionary:
	var samples: Array = _banks.get(bank, {}).get("samples", [])
	return samples[index] if index >= 0 and index < samples.size() else {}


## Configure the effect bank.
func configure_effect_bank(key: String, config: String) -> void:
	level_key = key
	media_path = config
	_banks = read_object(ROOT + "audio/manifest.json").get("banks", {})


## Sample the exists.
func _sample_exists(record: Dictionary) -> bool:
	return not record.is_empty() and ResourceLoader.exists(ROOT + "audio/" + str(record["path"]), "AudioStreamWAV")


## Return [code]null[/code] when [code]record.is_empty()[/code].
func stream(record: Dictionary) -> AudioStreamWAV:
	if record.is_empty():
		return null
	var path := ROOT + "audio/" + str(record["path"])
	if not _streams.has(path) and _sample_exists(record):
		_streams[path] = load(path) as AudioStreamWAV
	return _streams.get(path)


## Return the next random from the current state.
func _next_random() -> int:
	_random = (_random * 214013 + 2531011) & 0xffffffff
	return (_random >> 16) & 32767


## Show the page. Update visibility.
func _show_page() -> void:
	_subtitle.text = _pages[_page]
	_subtitle.show()


## Report whether the page released condition is satisfied.
func _page_released() -> bool:
	return _cursor == _events.size() or _events[_cursor].z > _page


## Retire the voices. Release owned nodes.
func _retire_voices() -> void:
	for i in range(_voices.size() - 1, -1, -1):
		if not _voices[i].playing:
			_voices[i].queue_free()
			_voices.remove_at(i)


## Update the queue. Update cursor, staged bank, and active bank.
func _update_queue() -> void:
	if not active or _active_bank == -1 or _duration != 0 or _page_released():
		return
	var event := _events[_cursor]
	_cursor += 1
	if event.x < 0:
		_staged_bank = event.y
		_active_bank = -1
		return
	var bank := str(_bank_names.get(str(_active_bank), ""))
	var data := sample(bank, event.x)
	var sound := stream(data)
	if sound == null:
		fault = "Missing cinematic voice sample %s:%d." % [bank, event.x]
		return
	if DisplayServer.get_name() != "headless":
		var voice := AudioStreamPlayer.new()
		voice.bus = BUS
		voice.stream = sound
		voice.pitch_scale = _voice_rate
		_output.add_child(voice)
		voice.play()
		_voices.append(voice)
	_sample_age = 0
	_duration = maxi(1, floori(float(data["source_record"][2]) * 30.0 / 44100.0))
