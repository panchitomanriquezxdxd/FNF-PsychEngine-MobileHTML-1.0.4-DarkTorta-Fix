package backend.web;

#if html5
import haxe.io.Bytes;

/** Web stand-in for `sys.io.File`, backed by `WebFS`. Aliased in import.hx so engine code doesn't change. */
class File
{
	public static inline function getContent(path:String):String
		return WebFS.getContent(path);

	public static inline function getBytes(path:String):Bytes
		return WebFS.getBytes(path);

	public static inline function saveContent(path:String, content:String):Void
		WebFS.saveBytes(path, Bytes.ofString(content));

	public static inline function saveBytes(path:String, bytes:Bytes):Void
		WebFS.saveBytes(path, bytes);
}
#end
