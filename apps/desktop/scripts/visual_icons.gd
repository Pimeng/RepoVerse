extends RefCounted

# All action glyphs share a 24-unit grid and round 1.7-unit strokes. Only local,
# fixed paths are accepted. DPITexture re-rasterizes them with the viewport scale.
const SIZE := 18
const PATHS := {
	"back": "M14 5l-7 7 7 7",
	"forward": "M10 5l7 7-7 7",
	"chevron_down": "M6 9l6 6 6-6",
	"repository": "M5 5a2 2 0 0 1 2-2h12v16H7a2 2 0 0 0-2 2V5Zm0 15a2 2 0 0 1 2-2h12M9 7h6M9 10h4",
	"folder": "M3 7V5a1 1 0 0 1 1-1h5l2 3h9a1 1 0 0 1 1 1v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V7Z",
	"file": "M5 3h9l5 5v13H5V3Zm9 0v6h5M8 13h8M8 16h6",
	"refresh": "M20 9a8 8 0 0 0-14-3L3 9m0-5v5h5m-4 6a8 8 0 0 0 14 3l3-3m0 5v-5h-5",
	"search": "M17 16l4 5M18 10.5a7 7 0 1 1-14 0 7 7 0 1 1 14 0Z",
	"settings": "M9.5 4 10 2.5h4l.5 1.5 2 .9 1.6-.4 2 3.4-1.2 1.2.2 2.3 1.6 1v3.6l-2 .7-1.1 2-1.9.2-1.8 1.1-1.9-.8-2.1.3-1.4-1.5-2-.6-.5-2-1.6-1.4.2-2.1-1-1.8 1.1-1.8.3-2 2-.7 1.4-1.5 2.1.3ZM15.2 11.8a3.2 3.2 0 1 1-6.4 0 3.2 3.2 0 1 1 6.4 0Z",
	"topology": "M6 3v4m0 4v4m0 4v2m2-5 8-5V7m-8 2a2 2 0 1 1-4 0 2 2 0 1 1 4 0Zm0 8a2 2 0 1 1-4 0 2 2 0 1 1 4 0ZM18 5a2 2 0 1 1-4 0 2 2 0 1 1 4 0Z",
	"spatial": "M12 2.7 21 8v9l-9 5-9-5V8l9-5.3ZM3 8l9 5 9-5m-9 5v8",
	"city": "M2 21h20M3 20v-8h5v8m0-14 4-3 4 3v14m0-10h5v10M11 9h2m-2 4h2m-2 4h2",
	"history": "M3 10a9 9 0 1 1 1 8M3 4v6h6m3-4v6l4 2",
	"branch": "M7 7v9m1-2c6 0 9-2 9-7M9 5a2 2 0 1 1-4 0 2 2 0 1 1 4 0Zm0 14a2 2 0 1 1-4 0 2 2 0 1 1 4 0Zm10-14a2 2 0 1 1-4 0 2 2 0 1 1 4 0Z",
	"diff": "M4 3h16v18H4V3Zm0 9h16M8 7h5m-2.5 7.5v4M8 16.5h5",
	"tag": "M3 4h8l10 10-8 8L3 12V4Zm5 3a1 1 0 1 0 .01 0",
	"remote": "M5 17a4 4 0 0 1-.8-7.9 7 7 0 0 1 13-1.6A4.8 4.8 0 0 1 19 17h-3m-4-6v10m-3-7 3-3 3 3",
	"fit": "M9 4H4v5m11-5h5v5M4 15v5h5m6 0h5v-5",
	"locate": "M12 2v4m0 12v4M2 12h4m12 0h4m-3-2a7 7 0 1 0 0 .01ZM13 12a1 1 0 1 1-2 0 1 1 0 1 1 2 0Z",
	"plus": "M12 5v14M5 12h14",
	"minus": "M5 12h14",
	"play": "M7 4l13 8-13 8V4Z",
	"pause": "M7.5 5v14m9-14v14",
	"more": "M5 11.8a.8.8 0 1 0 .1 0m6.5 0a.8.8 0 1 0 .1 0m6.5 0a.8.8 0 1 0 .1 0",
	"first": "M4 5v14M19 5l-11 7 11 7V5Z",
	"last": "M20 5v14M5 5l11 7-11 7V5Z",
	"previous": "M5 5v14m12-14-9 7 9 7",
	"next": "M19 5v14M7 5l9 7-9 7",
	"reverse": "M17 4 4 12l13 8V4Z",
	"close": "M6 6l12 12M18 6 6 18",
	"camera": "M3 8h4l2-3h6l2 3h4v12H3V8Zm13 5.5a4 4 0 1 1-8 0 4 4 0 1 1 8 0Z",
	"filter": "M3 5h18l-7 8v6l-4 2v-8L3 5Z",
	"layers": "M12 3 2 8l10 5 10-5-10-5ZM3 12l9 5 9-5m-18 4 9 5 9-5",
	"copy": "M8 8h12v13H8V8ZM4 16H3V3h12v1",
	"compare": "M3 7h17m-4-4 4 4-4 4M21 17H4m4-4-4 4 4 4",
	"clock": "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0Zm-9-5v5l4 2",
	"code": "m8 7-5 5 5 5m8-10 5 5-5 5m-3-13-2 20",
	"check": "m4 12 5 5L20 6",
	"info": "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0Zm-9-1v6m0-10v.1",
	"warning": "M12 3 22 21H2L12 3Zm0 7v5m0 3v.1",
	"help": "M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0Zm-12-3a3 3 0 1 1 5 2c-2 1-2 2-2 3m0 3v.1",
	"list": "M9 6h12M9 12h12M9 18h12M3 6h1m-1 6h1m-1 6h1",
	"pin": "m14 3 7 7m-6-6-6 6-4 1 8 8 1-5 6-5M4 20l5-5",
	"up": "M5 13l7-7 7 7m-7-7v14",
	"inspector": "M3 4h18v16H3V4Zm12 0v16",
	"symlink": "m10 13 4-4m-6 5-2 2a3 3 0 1 0 4 4l4-4a3 3 0 0 0 0-4m2-2 2-2a3 3 0 1 0-4-4l-4 4a3 3 0 0 0 0 4",
	"submodule": "M3 7V4h6l2 3h10v13H3V7Zm6 8h7m-3-3 3 3-3 3",
	"undo": "M3 5v6h6m-6 0c7-9 18-4 17 5",
	"redo": "M21 5v6h-6m6 0C14 2 3 7 4 16",
	"bookmark": "M6 3h12v18l-6-4-6 4V3Z",
}
const ALIASES := {
	"graph": "topology", "space": "spatial", "refs": "branch", "files": "folder", "inspect": "inspector",
	"focus": "locate", "filters": "filter", "reset": "refresh", "start": "first", "swap": "compare"
}
const BRAND_ART := '<rect x="1" y="1" width="62" height="62" rx="13" fill="#232e3a" stroke="#425163" stroke-width="1.5"/><path fill="none" stroke="#ffad8f" stroke-width="4" stroke-linejoin="round" stroke-linecap="round" d="M44 21 32 9 9 32l23 23 23-23-4-4"/><path fill="#ffad8f" d="m32 21 11 11-11 11-11-11z"/><circle cx="48" cy="25" r="2.5" fill="#f4d2b4"/>'
static var _cache := {}

static func brand_svg(size: int) -> String:
	return '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 64 64">%s</svg>' % [size, size, BRAND_ART]

static func glyph(key: String, size := SIZE) -> Texture2D:
	var name_key: String = ALIASES.get(key, key)
	var cache_key := "%s@%d" % [name_key, size]
	if not _cache.has(cache_key):
		var source := brand_svg(size)
		if name_key != "brand":
			var path: String = PATHS[name_key]
			source = '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 24 24"><path d="%s" fill="none" stroke="#ffffff" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/></svg>' % [size, size, path]
		_cache[cache_key] = DPITexture.create_from_string(source)
	return _cache[cache_key]
