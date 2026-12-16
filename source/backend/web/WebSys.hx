package backend.web;

#if html5
/** The bits of `Sys` the engine uses, for a browser. Aliased as `Sys` in import.hx. */
class WebSys
{
	public static inline function getCwd():String
		return '';

	public static inline function setCwd(s:String):Void {}

	public static inline function time():Float
		return haxe.Timer.stamp();

	public static inline function cpuTime():Float
		return haxe.Timer.stamp();

	/** Browsers can't block the thread; callers that need to wait must not run on the web. */
	public static inline function sleep(seconds:Float):Void {}

	public static inline function println(v:Dynamic):Void
		trace(v);

	public static inline function command(cmd:String, ?args:Array<String>):Int
		return -1;

	public static inline function programPath():String
		return '';

	public static inline function getEnv(s:String):String
		return null;

	public static inline function putEnv(s:String, v:String):Void {}

	public static inline function systemName():String
		return 'Web';
}
#end
