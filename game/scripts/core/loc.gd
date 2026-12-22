extends RefCounted
## Game language. Korean is the source language: every text in the code and data is written in
## Korean and passed through t(), which looks it up in the translation of the chosen language
## (res://locale/<lang>.po). A text without a translation stays Korean.
## The choice is saved in user://settings.cfg; the first start follows the OS language.

const LANGUAGES := [["ko", "한국어"], ["en", "English"]]
const SETTINGS_PATH := "user://settings.cfg"

## Values kept across the scene reload that applies a new language (the chosen pool, the difficulty).
static var carry := {}
## Set by the tests: the main scene then keeps the language the test chose instead of the saved one.
static var keep_locale := false


static func t(text: String) -> String:
	return String(TranslationServer.translate(text))


## Translates every Korean string in parsed JSON data, skipping the notes (keys starting with "_").
static func data(value: Variant) -> Variant:
	if value is String:
		return t(value) if _has_hangul(value) else value
	if value is Array:
		var out: Array = []
		for v in value:
			out.append(data(v))
		return out
	if value is Dictionary:
		var out := {}
		for k in value:
			out[k] = value[k] if String(k).begins_with("_") else data(value[k])
		return out
	return value


static func _has_hangul(s: String) -> bool:
	for i in s.length():
		var c := s.unicode_at(i)
		if c >= 0xAC00 and c <= 0xD7A3:
			return true
	return false


static func language() -> String:
	return TranslationServer.get_locale().substr(0, 2)


static func set_language(code: String, save: bool = true) -> void:
	TranslationServer.set_locale(code)
	if save:
		var cfg := ConfigFile.new()
		cfg.load(SETTINGS_PATH)
		cfg.set_value("game", "language", code)
		cfg.save(SETTINGS_PATH)


## The saved language, or Korean when the OS language is Korean and English otherwise.
static func apply_saved() -> void:
	if keep_locale:
		return
	var cfg := ConfigFile.new()
	var code := "ko" if OS.get_locale_language() == "ko" else "en"
	if cfg.load(SETTINGS_PATH) == OK:
		code = String(cfg.get_value("game", "language", code))
	set_language(code, false)
