class_name AudioAssetLoader
extends RefCounted

## 外部与项目内音频的统一读取入口。只返回可播放的 AudioStream 或 null，
## 不修改播放器、不判断谱面语义。

static func load_stream(path: String) -> AudioStream:
	if path.is_empty():
		return null
	if path.begins_with("res://") or path.begins_with("user://"):
		return ResourceLoader.load(path) as AudioStream
	if not FileAccess.file_exists(path):
		return null
	var bytes := FileAccess.get_file_as_bytes(path)
	if bytes.is_empty():
		return null
	match path.get_extension().to_lower():
		"mp3":
			var stream := AudioStreamMP3.new()
			stream.data = bytes
			return stream
		"ogg":
			return AudioStreamOggVorbis.load_from_file(path)
		"wav":
			return AudioStreamWAV.load_from_file(path)
	return null
