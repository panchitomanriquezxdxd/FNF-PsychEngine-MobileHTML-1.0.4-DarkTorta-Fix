package backend.web;

#if html5
/** Web stand-in for `sys.FileSystem`, backed by `WebFS`. Aliased in import.hx so engine code doesn't change. */
class FileSystem
{
	public static inline function exists(path:String):Bool
		return WebFS.exists(path);

	public static inline function isDirectory(path:String):Bool
		return WebFS.isDirectory(path);

	public static inline function readDirectory(path:String):Array<String>
		return WebFS.readDirectory(path);

	public static inline function createDirectory(path:String):Void
		WebFS.createDirectory(path);

	public static inline function deleteFile(path:String):Void
		WebFS.deleteFile(path);

	public static inline function fullPath(path:String):String
		return WebFS.norm(path);

	public static inline function absolutePath(path:String):String
		return WebFS.norm(path);
}
#end
