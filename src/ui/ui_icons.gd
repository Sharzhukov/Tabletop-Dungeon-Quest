class_name UiIcons
extends RefCounted

static var _cache: Dictionary = {}

static func get_icon(name_key: String) -> Texture2D:
	if _cache.has(name_key):
		return _cache[name_key]
	var path := "res://assets/icons/%s.svg" % name_key
	if ResourceLoader.exists(path):
		var tex := load(path) as Texture2D
		_cache[name_key] = tex
		return tex
	return null
