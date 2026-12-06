extends RefCounted

const DIRECTORY := Color("#22d3ee")
const SOURCE := Color("#38bdf8")
const DOCUMENT := Color("#fbbf24")
const CONFIG := Color("#818cf8")
const MEDIA := Color("#f472b6")
const LINK := Color("#34d399")
const EXTERNAL := Color("#c084fc")
const OTHER := Color("#64748b")
const STATUS := {"added": Color("#34d399"), "deleted": Color("#fb7185"),
	"modified": Color("#fbbf24"), "renamed": Color("#38bdf8"), "type_changed": Color("#c084fc")}

static func is_dir(kind: String) -> bool:
	return kind == "tree" or kind == "directory"

static func color_for(kind: String, label: String) -> Color:
	if is_dir(kind):
		return DIRECTORY
	if kind == "symlink" or kind == "symbolic_link":
		return LINK
	if kind == "submodule":
		return EXTERNAL
	match label.get_extension().to_lower():
		"rs", "gd", "gdshader", "c", "h", "cpp", "hpp", "cc", "py", "js", "jsx", "ts", "tsx", "cs", "java", "go", "rb", "swift", "kt", "sh", "ps1", "css", "html", "lua": return SOURCE
		"md", "rst", "txt", "pdf", "adoc": return DOCUMENT
		"toml", "json", "yml", "yaml", "ini", "cfg", "xml", "godot", "lock": return CONFIG
		"png", "svg", "jpeg", "jpg", "webp", "gif", "mp4", "mp3", "ogg", "wav": return MEDIA
	return OTHER

static func key(path: PackedByteArray) -> String:
	return "" if path.is_empty() else Marshalls.raw_to_base64(path)

static func parent(path: PackedByteArray) -> PackedByteArray:
	var cut := path.rfind(47)
	return path.slice(0, cut) if cut >= 0 else PackedByteArray()

static func display_path(path: PackedByteArray) -> String:
	# A readable breadcrumb only. All navigation uses the original byte array.
	if path.is_empty():
		return "/"
	var printable := ""
	for byte: int in path:
		if byte >= 0x20 and byte < 0x7f and byte != 0x25:
			printable += String.chr(byte)
		else:
			printable += "%%%02X" % byte
	return "/" + printable
