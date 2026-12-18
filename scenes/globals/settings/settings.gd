# SPDX-FileCopyrightText: The Threadbare Authors
# SPDX-License-Identifier: MPL-2.0
extends Node

const SETTINGS_PATH := "user://settings.cfg"

const META_SECTION := "Meta"
const VERSION_KEY := "Version"

## Version of the settings, with semantic versioning: "MAJOR.MINOR.PATCH".
## [br]- MAJOR: increase it for an incompatible change, like renaming or removing
## a key, or changing what its values mean. Settings of another major version
## are discarded, both from the settings file and from another game, see
## [method apply_settings_text].
## [br]- MINOR: increase it when adding a key. Settings of another minor version
## are still applied: a game that doesn't know a key ignores it, and a key that
## is missing keeps its default. This way a StoryQuest created from an older
## StoryQuest Kit still receives the settings of the main game.
## [br]- PATCH: increase it for a compatible fix, like a default value.
## [br][br]
## Before semantic versioning, the version was an integer, which counts as the
## major version. See [method is_compatible_version].
const VERSION := "1.0.0"

## Name of the query string parameter that carries the settings in the URL of a
## web build, as made by [method get_settings_text].
const URL_PARAMETER := "settings"

const VOLUME_SECTION := "Volume"

const DISPLAY_SECTION := "Display"
const SHOW_HUD_KEY := "Show HUD"

const LANGUAGE_SECTION := "Language"
const LOCALE_KEY := "Locale"
const DEFAULT_LOCALE := "en"

## 5:4 ratio of 1280×1024, 1024×768, and other pre-widescreen monitors.
const MINIMUM_ASPECT_RATIO := 1.25

## An arbitrary wide ratio, lower than 21:9 ("ultrawide").
const MAXIMUM_ASPECT_RATIO := 2.2

@export var fullscreen: bool:
	get = is_fullscreen,
	set = set_fullscreen

@export var show_input_hud := true:
	get:
		return _settings.get_value(DISPLAY_SECTION, SHOW_HUD_KEY, true)
	set(new_value):
		_settings.set_value(DISPLAY_SECTION, SHOW_HUD_KEY, new_value)
		_save()

var _settings := ConfigFile.new()

var _overrides_path: String
var _overrides := ConfigFile.new()

var _default_volumes: Dictionary[String, float]


func _ready() -> void:
	var err := _settings.load(SETTINGS_PATH)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_error("Failed to load %s: %s" % [SETTINGS_PATH, err])

	var file_version: Variant = _settings.get_value(META_SECTION, VERSION_KEY, 0)
	if not is_compatible_version(file_version):
		_settings.clear()
	_settings.set_value(META_SECTION, VERSION_KEY, VERSION)

	_restore_volumes()
	_restore_locale()
	_apply_settings_from_url()
	_load_project_settings_overrides()
	_set_minimum_window_size()


func _restore_volumes() -> void:
	for bus_idx in AudioServer.bus_count:
		var bus := AudioServer.get_bus_name(bus_idx)
		# The default bus layout volumes double as the max volumes
		var max_volume_linear := AudioServer.get_bus_volume_linear(bus_idx)
		_default_volumes[bus] = max_volume_linear
		var volume_linear: float = _settings.get_value(VOLUME_SECTION, bus, max_volume_linear)
		_set_volume(bus_idx, clampf(volume_linear, 0.0, max_volume_linear))


## Return the major version of [param version], which is a string like
## [code]"1.2.3"[/code], or an integer from before semantic versioning. Return
## -1 if it isn't a valid version.
static func get_major_version(version: Variant) -> int:
	if version is int:
		return version
	if version is not String:
		return -1
	var parts := (version as String).split(".")
	if parts.size() != 3:
		return -1
	for part in parts:
		if not part.is_valid_int() or part.to_int() < 0:
			return -1
	return parts[0].to_int()


## Return true if settings of [param version] can be used by this game, which
## is when the major version is the same as in [constant VERSION].
static func is_compatible_version(version: Variant) -> bool:
	var major := get_major_version(version)
	return major != -1 and major == get_major_version(VERSION)


## On the web, apply the settings passed in the query string by the game that
## opened this one, see [ExternalQuest].
func _apply_settings_from_url() -> void:
	if not OS.has_feature("web"):
		return
	var query := "new URLSearchParams(window.location.search).get('%s')"
	var settings_text: Variant = JavaScriptBridge.eval(query % URL_PARAMETER)
	if settings_text is String and settings_text:
		apply_settings_text(settings_text)


## Return the settings as the text of a [ConfigFile], for passing them to
## another game with [method apply_settings_text].
func get_settings_text() -> String:
	return _settings.encode_to_text()


## Replace the settings with the ones in [param settings_text], made by
## [method get_settings_text] in this game or another one, and save them.
## Settings missing from the text are kept. Text of another major
## [constant VERSION] is ignored.
func apply_settings_text(settings_text: String) -> Error:
	var received := ConfigFile.new()
	var err := received.parse(settings_text)
	if err != OK:
		push_warning("Failed to parse the settings text: ", error_string(err))
		return err
	var received_version: Variant = received.get_value(META_SECTION, VERSION_KEY, 0)
	if not is_compatible_version(received_version):
		push_warning(
			"Ignoring settings text of version %s, expected %s" % [received_version, VERSION]
		)
		return ERR_INVALID_DATA

	for section in received.get_sections():
		if section == META_SECTION:
			continue
		for key in received.get_section_keys(section):
			_settings.set_value(section, key, received.get_value(section, key))
	_save()

	for bus_idx in AudioServer.bus_count:
		var bus := AudioServer.get_bus_name(bus_idx)
		var volume_linear: float = _settings.get_value(VOLUME_SECTION, bus, get_max_volume(bus))
		_set_volume(bus_idx, clampf(volume_linear, 0.0, get_max_volume(bus)))
	_restore_locale()
	return OK


func _load_project_settings_overrides() -> void:
	_overrides_path = ProjectSettings.globalize_path(
		ProjectSettings.get_setting("application/config/project_settings_override")
	)
	print_verbose("Project settings override path: ", _overrides_path)
	if _overrides_path:
		var ret := _overrides.load(_overrides_path)
		match ret:
			OK, ERR_FILE_NOT_FOUND:
				pass
			_:
				push_warning("Failed to load ", _overrides_path, ": ", error_string(ret))
	else:
		push_warning("project_settings_override not configured")


func _set_minimum_window_size() -> void:
	var minimum_window_size := Vector2i(
		ProjectSettings.get_setting("display/window/size/viewport_width"),
		ProjectSettings.get_setting("display/window/size/viewport_height")
	)
	get_window().min_size = minimum_window_size


func get_volume(bus: String) -> float:
	var bus_idx := AudioServer.get_bus_index(bus)
	return AudioServer.get_bus_volume_linear(bus_idx)


func get_max_volume(bus: String) -> float:
	return _default_volumes.get(bus, 1.0)


func set_volume(bus: String, volume_linear: float) -> void:
	var bus_idx := AudioServer.get_bus_index(bus)
	_set_volume(bus_idx, volume_linear)

	_settings.set_value(VOLUME_SECTION, bus, volume_linear)
	_save()


func is_fullscreen() -> bool:
	return DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN


func set_fullscreen(toggled_on: bool) -> void:
	if toggled_on:
		set_window_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
	else:
		set_window_mode(DisplayServer.WINDOW_MODE_WINDOWED)


func get_locale() -> String:
	return TranslationServer.get_locale()


func set_locale(locale: String) -> void:
	TranslationServer.set_locale(locale)
	_settings.set_value(LANGUAGE_SECTION, LOCALE_KEY, locale)
	_save()


func set_window_mode(window_mode: int) -> void:
	if window_mode == DisplayServer.window_get_mode():
		return
	DisplayServer.window_set_mode(window_mode)

	if _overrides_path:
		_overrides.set_value("display", "window/size/mode", window_mode)
		var ret := _overrides.save(_overrides_path)
		if ret != OK:
			push_warning("Failed to save to", _overrides_path, ": ", error_string(ret))


func _restore_locale() -> void:
	var locale: String = _settings.get_value(LANGUAGE_SECTION, LOCALE_KEY, DEFAULT_LOCALE)
	TranslationServer.set_locale(locale)


func _set_volume(bus_idx: int, volume_linear: float) -> void:
	AudioServer.set_bus_volume_linear(bus_idx, volume_linear)


func _save() -> void:
	var err := _settings.save(SETTINGS_PATH)
	if err != OK:
		push_error("Failed to save settings to %s: %s" % [SETTINGS_PATH, err])
